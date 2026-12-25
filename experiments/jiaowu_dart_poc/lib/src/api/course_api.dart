import 'dart:convert';

import 'package:dio/dio.dart';

import '../auth/login_page_detector.dart';
import '../core/jiaowu_endpoints.dart';
import '../core/jiaowu_headers.dart';
import '../core/jiaowu_request_validator.dart';
import '../error/jiaowu_exception.dart';
import '../model/course_fetch_result.dart';
import '../network/transport_error_mapper.dart';
import '../parser/course_parser.dart';
import '../session/jiaowu_session.dart';
import '../session/session_state.dart';

/// 课表接口：Desktop 优先，只有可恢复的解析/网络失败才回退 Mobile。
final class CourseApi {
  CourseApi({required Dio dio, required JiaowuSession session})
      : _dio = dio,
        _session = session;

  final Dio _dio;
  final JiaowuSession _session;

  Future<CourseFetchResult> fetch({
    required String year,
    required int semester,
    Duration totalBudget = const Duration(seconds: 12),
  }) async {
    JiaowuRequestValidator.validateAcademicRequest(
      year: year,
      semester: semester,
    );
    _requireAuthenticated();
    final stopwatch = Stopwatch()..start();
    final failures = <String>[];
    JiaowuException? transportFailure;
    var sawValidEmpty = false;

    final desktopTimeout = _remainingTimeout(stopwatch, totalBudget);
    if (desktopTimeout != null) {
      try {
        final outcome = await _fetchEndpoint(
          endpoint: JiaowuEndpoints.courseDesktop,
          source: 'DESKTOP',
          form: {
            'xnm': year,
            'xqm': semester.toString(),
            'kblx': '1',
          },
          headers: _desktopHeaders(),
          timeout: desktopTimeout,
        );
        if (outcome.payload != null && !outcome.payload!.validEmpty) {
          return CourseFetchResult(
            courses: outcome.payload!.courses,
            source: CourseSource.desktop,
          );
        }
        if (outcome.payload?.validEmpty == true) {
          sawValidEmpty = true;
        } else if (outcome.failure != null) {
          failures.add(outcome.failure!);
        }
      } on SessionExpiredException {
        rethrow;
      } on JiaowuException catch (error) {
        transportFailure ??= error;
        failures.add(_failure('DESKTOP', error));
      } catch (error) {
        failures.add(_failure('DESKTOP', error));
      }
    } else {
      failures.add('DESKTOP:budget_exhausted');
    }

    final mobileTimeout = _remainingTimeout(stopwatch, totalBudget);
    if (mobileTimeout != null) {
      try {
        final outcome = await _fetchEndpoint(
          endpoint: JiaowuEndpoints.courseMobile,
          source: 'MOBILE',
          form: {
            'xnm': year,
            'zs': '1',
            'doType': 'app',
            'xqm': semester.toString(),
            'kblx': '1',
          },
          headers: _mobileHeaders(),
          timeout: mobileTimeout,
        );
        if (outcome.payload != null && !outcome.payload!.validEmpty) {
          return CourseFetchResult(
            courses: outcome.payload!.courses,
            source: CourseSource.mobile,
          );
        }
        if (outcome.payload?.validEmpty == true) {
          sawValidEmpty = true;
        } else if (outcome.failure != null) {
          failures.add(outcome.failure!);
        }
      } on SessionExpiredException {
        rethrow;
      } on JiaowuException catch (error) {
        transportFailure ??= error;
        failures.add(_failure('MOBILE', error));
      } catch (error) {
        failures.add(_failure('MOBILE', error));
      }
    } else {
      failures.add('MOBILE:budget_exhausted');
    }

    if (sawValidEmpty) {
      throw const CourseNotOpenException();
    }
    if (transportFailure != null) {
      throw transportFailure;
    }
    final detail = failures.isEmpty ? 'no_response' : failures.join(',');
    throw NetworkException(
      message: '教务课表接口无法解析($detail)',
      code: 'COURSE_FETCH_UNPARSABLE',
    );
  }

  Future<List<SchoolExam>> exams(String year, int semester) async {
    JiaowuRequestValidator.validateAcademicRequest(
        year: year, semester: semester);
    _requireAuthenticated();
    final now = DateTime.now().millisecondsSinceEpoch.toString();
    try {
      final response = await _dio.post<String>('/kwgl/kscx_cxXsksxxIndex.html',
          queryParameters: {'doType': 'query', 'gnmkdm': 'N358105'},
          data: {
            'xnm': year,
            'xqm': '$semester',
            'ksmcdmb_id': '',
            'kch': '',
            'kc': '',
            'ksrq': '',
            'kkbm_id': '',
            '_search': 'false',
            'nd': now,
            'time': now,
            'queryModel.showCount': '1000',
            'queryModel.currentPage': '1',
            'queryModel.sortName': ' ',
            'queryModel.sortOrder': 'asc'
          },
          options: Options(
              headers: JiaowuHeaders.course,
              responseType: ResponseType.plain,
              followRedirects: false));
      final body = response.data ?? '';
      if (response.statusCode == 302 ||
          response.statusCode == 901 ||
          LoginPageDetector.isLoginPage(body)) {
        _session.markExpired();
        throw const SessionExpiredException();
      }
      if (response.statusCode != 200)
        throw const ProtocolChangedException(message: '考试查询失败');
      return SchoolExam.parse(body, year, semester);
    } on DioException catch (error) {
      throw TransportErrorMapper.map(error, '考试查询');
    }
  }

  void _requireAuthenticated() {
    if (_session.state == SessionState.expired) {
      throw const SessionExpiredException();
    }
    if (_session.state != SessionState.authenticated ||
        _session.studentId == null) {
      throw const UnauthenticatedException();
    }
  }

  Future<_EndpointOutcome> _fetchEndpoint({
    required String endpoint,
    required String source,
    required Map<String, String> form,
    required Map<String, String> headers,
    required Duration timeout,
  }) async {
    try {
      final response = await _dio.post<String>(
        endpoint,
        queryParameters: {'gnmkdm': 'N2154'},
        data: form,
        options: Options(
          headers: headers,
          responseType: ResponseType.plain,
          followRedirects: false,
          connectTimeout: timeout,
          receiveTimeout: timeout,
          sendTimeout: timeout,
        ),
      );
      final status = response.statusCode ?? 0;
      final body = response.data ?? '';
      if (status == 901 ||
          status == 302 ||
          LoginPageDetector.isLoginPage(body)) {
        _session.markExpired();
        throw const SessionExpiredException();
      }
      if (status != 200) {
        return _EndpointOutcome.failure('$source:http_$status');
      }
      try {
        return _EndpointOutcome.success(CourseParser.parse(body));
      } on JiaowuException catch (error) {
        return _EndpointOutcome.failure('$source:${error.code}');
      }
    } on DioException catch (error) {
      throw TransportErrorMapper.map(error, '$source课表请求');
    }
  }

  Map<String, String> _desktopHeaders() => {
        ...JiaowuHeaders.course,
        'Referer': _baseUrl + '${JiaowuEndpoints.courseDesktop}?gnmkdm=N2154',
        'Origin': _origin,
      };

  Map<String, String> _mobileHeaders() => {
        ...JiaowuHeaders.course,
        'Referer': _baseUrl + '${JiaowuEndpoints.courseDesktop}?gnmkdm=N2154',
        'Origin': _origin,
      };

  String get _baseUrl => _dio.options.baseUrl.replaceFirst(RegExp(r'/$'), '');

  String get _origin {
    final uri = Uri.parse(_baseUrl);
    final port = uri.hasPort ? ':${uri.port}' : '';
    return '${uri.scheme}://${uri.host}$port';
  }

  Duration? _remainingTimeout(Stopwatch stopwatch, Duration budget) {
    final remaining = budget - stopwatch.elapsed;
    if (remaining <= Duration.zero) return null;
    final configured =
        _dio.options.receiveTimeout ?? const Duration(seconds: 8);
    return configured < remaining ? configured : remaining;
  }

  static String _failure(String source, Object error) {
    if (error is JiaowuException) return '$source:${error.code}';
    return '$source:${error.runtimeType}';
  }
}

final class _EndpointOutcome {
  const _EndpointOutcome._({this.payload, this.failure});

  final ParsedCoursePayload? payload;
  final String? failure;

  factory _EndpointOutcome.success(ParsedCoursePayload payload) =>
      _EndpointOutcome._(payload: payload);

  factory _EndpointOutcome.failure(String failure) =>
      _EndpointOutcome._(failure: failure);
}

final class SchoolExam {
  const SchoolExam(this.id, this.name, this.start, this.end, this.room);
  final String id, name, room;
  final DateTime start, end;
  static List<SchoolExam> parse(String body, String year, int semester) {
    const invalid = ProtocolChangedException(message: '考试安排格式异常，已保留原数据');
    final Object? data;
    try {
      data = jsonDecode(body);
    } on FormatException {
      throw invalid;
    }
    if (data is! Map || data['items'] is! List) throw invalid;
    final rows = data['items'] as List;
    if ((int.tryParse('${data['totalCount']}') ?? 0) > rows.length ||
        rows.length >= 1000) throw invalid;
    final seen = <String>{};
    return rows.map((row) {
      if (row is! Map) throw invalid;
      String field(String k) => row[k]?.toString().trim() ?? '';
      if ((field('xnm').isNotEmpty && field('xnm') != year) ||
          (field('xqm').isNotEmpty && field('xqm') != '$semester'))
        throw invalid;
      final m = RegExp(
              r'^(\d{4}-\d\d-\d\d)\s*[(（]\s*(\d\d?:\d\d)\s*-\s*(\d\d?:\d\d)\s*[)）]$')
          .firstMatch(field('kssj'));
      if (m == null || field('kcmc').isEmpty) throw invalid;
      DateTime at(String time) {
        final stamp = '${m[1]}T${time.padLeft(5, "0")}';
        final dt = DateTime.tryParse(stamp);
        if (dt == null || !dt.toIso8601String().startsWith(stamp))
          throw invalid;
        return dt;
      }

      final start = at(m[2]!), end = at(m[3]!);
      final id = field('sjbh').isNotEmpty
          ? field('sjbh')
          : jsonEncode([
              field('kch'),
              field('kcmc'),
              field('ksmc'),
              field('cxbj'),
              start.toIso8601String()
            ]);
      if (!end.isAfter(start) || !seen.add(id)) throw invalid;
      return SchoolExam(id, field('kcmc'), start, end,
          field('cdmc').isEmpty ? field('cdbh') : field('cdmc'));
    }).toList();
  }
}
