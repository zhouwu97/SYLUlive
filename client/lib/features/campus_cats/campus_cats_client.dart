import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart' show kReleaseMode;

import '../../config/api_constants.dart';

class CampusCatsApiException implements Exception {
  final String message;

  const CampusCatsApiException(this.message);

  @override
  String toString() => message;
}

/// 正式环境未注入团队校园猫档案服务地址时抛出，避免静默回退到本地联调旧域名。
class CampusCatsUnconfiguredException extends CampusCatsApiException {
  const CampusCatsUnconfiguredException([
    super.message = '正式环境尚未配置团队校园猫档案服务地址，维护者接入后即可浏览公开图鉴。',
  ]);
}

/// 服务端返回 404 时表示该猫咪档案不存在或已被维护者撤回/合并。
class CampusCatWithdrawnException extends CampusCatsApiException {
  const CampusCatWithdrawnException([super.message = '档案不存在或已撤回。']);
}

class CampusCatsStats {
  final int cats;
  final int active;
  final int pending;

  const CampusCatsStats({
    required this.cats,
    required this.active,
    required this.pending,
  });

  factory CampusCatsStats.fromJson(Map<String, dynamic> json) {
    return CampusCatsStats(
      cats: _readInt(json['cats']),
      active: _readInt(json['active']),
      pending: _readInt(json['pending']),
    );
  }
}

class CampusCatSummary {
  final int id;
  final String name;
  final String coat;
  final String breed;
  final String breedStatus;
  final String sex;
  final String neutered;
  final String careStatus;
  final String temperament;
  final int? coverSightingId;
  final String area;
  final String lastSeen;
  final int sightings;
  final List<String> aliases;
  final String photoUrl;
  final String thumbnailUrl;

  const CampusCatSummary({
    required this.id,
    required this.name,
    required this.coat,
    required this.breed,
    required this.breedStatus,
    required this.sex,
    required this.neutered,
    required this.careStatus,
    required this.temperament,
    required this.coverSightingId,
    required this.area,
    required this.lastSeen,
    required this.sightings,
    required this.aliases,
    required this.photoUrl,
    required this.thumbnailUrl,
  });

  factory CampusCatSummary.fromJson(
    Map<String, dynamic> json, {
    required String baseUrl,
  }) {
    final rawAliases = json['aliases'];
    final aliases = rawAliases is List
        ? rawAliases
            .map((item) => item?.toString().trim() ?? '')
            .where((item) => item.isNotEmpty)
            .toList(growable: false)
        : const <String>[];

    final breed = _readString(json['breed']);
    final rawBreedStatus = _readString(json['breed_status']);

    return CampusCatSummary(
      id: _readInt(json['id']),
      name: _readString(json['name'], fallback: '未命名猫咪'),
      coat: _readString(json['coat']),
      breed: breed,
      breedStatus: rawBreedStatus.isNotEmpty
          ? rawBreedStatus
          : (breed.isNotEmpty ? 'verified' : 'unknown'),
      sex: _readString(json['sex'], fallback: 'unknown'),
      neutered: _readString(json['neutered'], fallback: 'unknown'),
      careStatus: _readString(json['care_status'], fallback: 'school'),
      temperament: _readString(json['temperament']),
      coverSightingId: _readNullableInt(json['cover_sighting_id']),
      area: _readString(json['area']),
      lastSeen: _readString(json['last_seen']),
      sightings: _readInt(json['sightings']),
      aliases: aliases,
      photoUrl: CampusCatsClient.resolveMediaUrl(
        _readString(json['photo_url']),
        baseUrl: baseUrl,
      ),
      thumbnailUrl: CampusCatsClient.resolveMediaUrl(
        _readString(json['thumbnail_url']),
        baseUrl: baseUrl,
      ),
    );
  }

  String get listImageUrl => thumbnailUrl.isNotEmpty ? thumbnailUrl : photoUrl;

  String get detailCoverUrl => photoUrl.isNotEmpty ? photoUrl : thumbnailUrl;

  String get sexLabel => switch (sex) {
        'female' => '母猫',
        'male' => '公猫',
        _ => '性别待确认',
      };

  String get neuteredLabel => switch (neutered) {
        'neutered' => '已绝育',
        'intact' => '未绝育',
        _ => '绝育待确认',
      };

  String get careStatusLabel => switch (careStatus) {
        'attention' => '需关注健康',
        'adopted' => '已领养毕业',
        'memorial' => '喵星纪念',
        _ => '在校活跃',
      };

  String get breedDisplay =>
      breedStatus == 'verified' && breed.isNotEmpty ? '$breed（已核验）' : '尚未确认';

  String get lastSeenDateLabel => formatCampusCatsDate(lastSeen);
}

class CampusCatSighting {
  final int id;
  final String status;
  final int? catId;
  final String catName;
  final String? identitySource;
  final String observedAt;
  final String area;
  final String note;
  final String photoUrl;

  const CampusCatSighting({
    required this.id,
    required this.status,
    required this.catId,
    required this.catName,
    required this.identitySource,
    required this.observedAt,
    required this.area,
    required this.note,
    required this.photoUrl,
  });

  factory CampusCatSighting.fromJson(
    Map<String, dynamic> json, {
    required String baseUrl,
  }) {
    final source = _readString(json['identity_source']);
    return CampusCatSighting(
      id: _readInt(json['id']),
      status: _readString(json['status'], fallback: 'confirmed'),
      catId: _readNullableInt(json['cat_id']),
      catName: _readString(json['cat_name']),
      identitySource: source.isEmpty ? null : source,
      observedAt: _readString(json['observed_at']),
      area: _readString(json['area']),
      note: _readString(json['note']),
      photoUrl: CampusCatsClient.resolveMediaUrl(
        _readString(json['photo_url']),
        baseUrl: baseUrl,
      ),
    );
  }

  String get observedDateLabel => formatCampusCatsDate(observedAt);

  String get verificationLabel {
    if (identitySource == 'automatic') return '已自动归档';
    return switch (status) {
      'confirmed' => '身份已确认',
      'pending' => '待辨认',
      'rejected' => '未采纳',
      _ => '待处理',
    };
  }
}

class CampusCatsHomeData {
  final CampusCatsStats stats;
  final List<CampusCatSummary> cats;

  const CampusCatsHomeData({
    required this.stats,
    required this.cats,
  });
}

class CampusCatDetailData {
  final CampusCatSummary cat;
  final List<CampusCatSighting> sightings;

  const CampusCatDetailData({
    required this.cat,
    required this.sightings,
  });
}

/// 校园猫档案服务端存储 UTC ISO-8601 时间，展示统一转换为北京时间（UTC+8）。
String formatCampusCatsDate(String raw) {
  final trimmed = raw.trim();
  if (trimmed.isEmpty) return '日期待补';
  final parsed = DateTime.tryParse(trimmed);
  if (parsed == null) return '日期待补';
  final cst = parsed.toUtc().add(const Duration(hours: 8));
  return '${cst.year}年${cst.month}月${cst.day}日';
}

int _readInt(Object? raw) {
  if (raw is int) return raw;
  if (raw is num) return raw.toInt();
  if (raw is String) return int.tryParse(raw.trim()) ?? 0;
  return 0;
}

int? _readNullableInt(Object? raw) {
  if (raw == null) return null;
  if (raw is int) return raw;
  if (raw is num) return raw.toInt();
  if (raw is String) return int.tryParse(raw.trim());
  return null;
}

String _readString(Object? raw, {String fallback = ''}) {
  if (raw == null) return fallback;
  final text = raw.toString().trim();
  return text.isEmpty ? fallback : text;
}

/// 专用于校园猫档案公开服务的只读 HTTP 客户端。
///
/// 始终在内部自建独立 [Dio] 实例，不接受外部注入 [Dio]，不挂载 CookieJar、浏览器凭据、
/// 宿主 Bearer Token、教务会话或个人账号标识；仅开放 [baseUrl] 与 [httpClientAdapter] 供测试替身注入。
///
/// 正式环境地址（`CAMPUS_CATS_BASE_URL`）与本地联调地址（`CAMPUS_CATS_DEV_BASE_URL`）分离：
/// 正式包暂不内置默认域名，未配置时抛出 [CampusCatsUnconfiguredException]，绝不回退旧域名
/// `thickearth.online`。
class CampusCatsClient {
  /// 正式环境团队校园猫档案路由，构建时通过 `--dart-define=CAMPUS_CATS_BASE_URL=...` 注入。
  static const String productionBaseUrl = String.fromEnvironment(
    'CAMPUS_CATS_BASE_URL',
  );

  /// 本地联调专用校园猫档案地址（仅非 Release 构建生效；Release 构建完全忽略）。
  static const String localDevBaseUrl = String.fromEnvironment(
    'CAMPUS_CATS_DEV_BASE_URL',
  );

  /// 仅用于本地联调的旧域名；正式包禁止指向该域名或其子域。
  static const String legacyDevHost = 'thickearth.online';

  final String baseUrl;
  final Dio? _dio;

  bool get isConfigured => _dio != null;

  factory CampusCatsClient({
    String? baseUrl,
    HttpClientAdapter? httpClientAdapter,
    bool isRelease = kReleaseMode,
  }) {
    final resolved = resolveConfiguredBaseUrl(
      overrideBaseUrl: baseUrl,
      isRelease: isRelease,
    );
    if (resolved.isEmpty) {
      return const CampusCatsClient._unconfigured();
    }
    return CampusCatsClient._(
      baseUrl: resolved,
      dio: _createDio(
        baseUrl: resolved,
        httpClientAdapter: httpClientAdapter,
      ),
    );
  }

  const CampusCatsClient._unconfigured()
      : baseUrl = '',
        _dio = null;

  CampusCatsClient._({
    required this.baseUrl,
    required Dio dio,
  }) : _dio = dio;

  static bool isLegacyDevHost(String host) {
    final normalized = host.trim().toLowerCase();
    return normalized == legacyDevHost ||
        normalized.endsWith('.$legacyDevHost');
  }

  /// 按运行环境解析校园猫档案基础地址。
  ///
  /// - 显式传入 [overrideBaseUrl] 时直接使用（传空字符串表示显式构造未配置状态）；
  /// - [isRelease] 为 true 时仅读取 [prodBaseUrl]，忽略 [devBaseUrl]，并拒绝旧联调域名；
  /// - [isRelease] 为 false 时优先读取 [prodBaseUrl]，为空再回退 [devBaseUrl]。
  static String resolveConfiguredBaseUrl({
    String? overrideBaseUrl,
    String prodBaseUrl = productionBaseUrl,
    String devBaseUrl = localDevBaseUrl,
    bool isRelease = kReleaseMode,
  }) {
    final candidate = overrideBaseUrl != null
        ? overrideBaseUrl.trim()
        : isRelease
            ? prodBaseUrl.trim()
            : (prodBaseUrl.trim().isNotEmpty
                ? prodBaseUrl.trim()
                : devBaseUrl.trim());
    if (candidate.isEmpty) return '';

    final normalized = normalizeBaseUrl(candidate);
    final uri = Uri.parse(normalized);
    if (isRelease && isLegacyDevHost(uri.host)) {
      throw ArgumentError.value(
        candidate,
        'baseUrl',
        '正式环境禁止使用本地联调域名 $legacyDevHost',
      );
    }
    return normalized;
  }

  static Dio _createDio({
    required String baseUrl,
    required HttpClientAdapter? httpClientAdapter,
  }) {
    final dio = Dio(
      BaseOptions(
        baseUrl: baseUrl,
        connectTimeout: ApiConstants.connectTimeout,
        receiveTimeout: ApiConstants.receiveTimeout,
        responseType: ResponseType.json,
        headers: const <String, Object>{
          Headers.acceptHeader: 'application/json',
        },
        extra: const <String, Object>{
          'withCredentials': false,
        },
      ),
    );
    if (httpClientAdapter != null) {
      dio.httpClientAdapter = httpClientAdapter;
    }
    return dio;
  }

  /// 规范化校园猫档案服务基础地址，同时支持独立子域名（如 `https://cats.sylulive.online`）
  /// 与主域路径前缀（如 `https://sylulive.online/cats`），自动去除末尾 `/` 与 `/api`。
  static String normalizeBaseUrl(String rawBaseUrl) {
    final trimmed = rawBaseUrl.trim();
    if (trimmed.isEmpty) {
      throw ArgumentError.value(rawBaseUrl, 'baseUrl', '校园猫档案服务地址不能为空');
    }
    final uri = Uri.tryParse(trimmed);
    if (uri == null ||
        (uri.scheme != 'http' && uri.scheme != 'https') ||
        uri.host.isEmpty ||
        uri.userInfo.isNotEmpty ||
        uri.hasQuery ||
        uri.hasFragment ||
        uri.pathSegments.any((segment) => segment == '..' || segment == '.')) {
      throw ArgumentError.value(
        rawBaseUrl,
        'baseUrl',
        '校园猫档案服务地址必须为合法 HTTP/HTTPS URL',
      );
    }

    var path = uri.path;
    while (path.endsWith('/')) {
      path = path.substring(0, path.length - 1);
    }
    if (path == '/api') {
      path = '';
    } else if (path.endsWith('/api')) {
      path = path.substring(0, path.length - '/api'.length);
    }
    return '${uri.origin}$path';
  }

  /// 将 `/media/...` 等相对路径按校园猫档案服务基础地址解析，并限制在配置的同源与同路径前缀内；
  /// 其他域名、协议、端口或越界路径统一返回空字符串，由界面展示现有占位。
  static String resolveMediaUrl(
    String rawUrl, {
    required String baseUrl,
  }) {
    final trimmed = rawUrl.trim();
    if (trimmed.isEmpty || trimmed.startsWith('//')) return '';
    if (baseUrl.trim().isEmpty) return '';

    final normalizedBase = normalizeBaseUrl(baseUrl);
    final baseUri = Uri.parse(normalizedBase);
    final basePath = baseUri.path;
    final allowedPrefix = basePath.isEmpty ? '/' : '$basePath/';

    final parsed = Uri.tryParse(trimmed);
    if (parsed == null || parsed.userInfo.isNotEmpty) return '';

    final rawWithoutQueryOrFragment = trimmed.split(RegExp(r'[?#]')).first;
    final rawPathPart = parsed.hasScheme
        ? rawWithoutQueryOrFragment.replaceFirst(
            RegExp(r'^[a-zA-Z][a-zA-Z0-9+.-]*://[^/]*'), '')
        : rawWithoutQueryOrFragment;
    if (rawPathPart.split('/').any((segment) => segment == '..') ||
        parsed.pathSegments.any((segment) => segment == '..')) {
      return '';
    }

    final Uri resolved;
    if (parsed.hasScheme) {
      if (parsed.scheme != 'http' && parsed.scheme != 'https') return '';
      if (parsed.host.isEmpty) return '';
      resolved = parsed.normalizePath();
    } else {
      if (parsed.hasAuthority) return '';
      final rawPath = parsed.path;
      if (basePath.isEmpty) {
        final normalizedRelative = rawPath.startsWith('/')
            ? parsed
            : parsed.replace(path: '/$rawPath');
        resolved = Uri.parse(baseUri.origin)
            .resolveUri(normalizedRelative)
            .normalizePath();
      } else if (rawPath.startsWith('$basePath/')) {
        resolved = Uri.parse(baseUri.origin).resolveUri(parsed).normalizePath();
      } else {
        final relPath =
            rawPath.startsWith('/') ? rawPath.substring(1) : rawPath;
        final normalizedRelative = parsed.replace(path: relPath);
        resolved = Uri.parse('$normalizedBase/')
            .resolveUri(normalizedRelative)
            .normalizePath();
      }
    }

    if (resolved.origin != baseUri.origin) return '';
    if (!resolved.path.startsWith(allowedPrefix) ||
        resolved.path.length <= allowedPrefix.length) {
      return '';
    }
    return resolved.toString();
  }

  Options _requestOptions() => Options(
        responseType: ResponseType.json,
        headers: const <String, Object>{
          Headers.acceptHeader: 'application/json',
        },
        extra: const <String, Object>{
          'withCredentials': false,
        },
      );

  Future<CampusCatsHomeData> fetchHome() async {
    final dio = _dio;
    if (dio == null) {
      throw const CampusCatsUnconfiguredException();
    }
    try {
      final response = await dio.get<Object?>(
        '$baseUrl/api/home',
        options: _requestOptions(),
      );
      final map = _decodeMap(response.data);
      final rawStats = map['stats'];
      final rawCats = map['cats'];
      if (rawStats is! Map || rawCats is! List) {
        throw const CampusCatsApiException('校园猫档案数据格式异常，请稍后重试');
      }
      final stats = CampusCatsStats.fromJson(
        Map<String, dynamic>.from(rawStats),
      );
      final cats = rawCats
          .whereType<Map>()
          .map(
            (item) => CampusCatSummary.fromJson(
              Map<String, dynamic>.from(item),
              baseUrl: baseUrl,
            ),
          )
          .toList(growable: false);
      return CampusCatsHomeData(stats: stats, cats: cats);
    } on CampusCatsApiException {
      rethrow;
    } on DioException catch (e) {
      throw CampusCatsApiException(_mapDioError(e));
    } on FormatException {
      throw const CampusCatsApiException('校园猫档案响应无法解析，请稍后重试');
    }
  }

  Future<CampusCatDetailData> fetchCatDetail(int catId) async {
    final dio = _dio;
    if (dio == null) {
      throw const CampusCatsUnconfiguredException();
    }
    try {
      final response = await dio.get<Object?>(
        '$baseUrl/api/cats/$catId',
        options: _requestOptions(),
      );
      final map = _decodeMap(response.data);
      final rawCat = map['cat'];
      final rawSightings = map['sightings'];
      if (rawCat is! Map || rawSightings is! List) {
        throw const CampusCatsApiException('猫咪档案数据格式异常，请稍后重试');
      }
      final cat = CampusCatSummary.fromJson(
        Map<String, dynamic>.from(rawCat),
        baseUrl: baseUrl,
      );
      final sightings = rawSightings
          .whereType<Map>()
          .map(
            (item) => CampusCatSighting.fromJson(
              Map<String, dynamic>.from(item),
              baseUrl: baseUrl,
            ),
          )
          .toList(growable: false);
      return CampusCatDetailData(cat: cat, sightings: sightings);
    } on CampusCatsApiException {
      rethrow;
    } on DioException catch (e) {
      if (e.response?.statusCode == 404) {
        final serverError = _extractErrorText(e.response?.data);
        throw CampusCatWithdrawnException(
          serverError ?? '档案不存在或已撤回。',
        );
      }
      throw CampusCatsApiException(_mapDioError(e));
    } on FormatException {
      throw const CampusCatsApiException('猫咪档案响应无法解析，请稍后重试');
    }
  }

  Future<Uint8List> fetchPublicPhoto(String value) async {
    final dio = _dio;
    if (dio == null) throw const CampusCatsUnconfiguredException();
    final url = resolveMediaUrl(value, baseUrl: baseUrl);
    if (url.isEmpty) throw const CampusCatsApiException('照片地址无效。');
    try {
      final response = await dio.get<ResponseBody>(
        url,
        options:
            Options(responseType: ResponseType.stream, followRedirects: false),
      );
      final body = response.data;
      if (body == null) throw const FormatException('Missing photo');
      final bytes = BytesBuilder(copy: false);
      await for (final chunk in body.stream) {
        if (bytes.length + chunk.length > 2 * 1024 * 1024) {
          throw const FormatException('Photo exceeds limit');
        }
        bytes.add(chunk);
      }
      final photo = bytes.takeBytes();
      if (photo.length < 3 ||
          photo[0] != 0xff ||
          photo[1] != 0xd8 ||
          photo[2] != 0xff) {
        throw const FormatException('Expected JPEG');
      }
      return photo;
    } on DioException catch (e) {
      throw CampusCatsApiException(_mapDioError(e));
    } on FormatException {
      throw const CampusCatsApiException('照片暂时无法读取，请稍后重试。');
    }
  }

  static Map<String, dynamic> _decodeMap(Object? data) {
    if (data is Map<String, dynamic>) return data;
    if (data is Map) return Map<String, dynamic>.from(data);
    if (data is String && data.trim().isNotEmpty) {
      final decoded = jsonDecode(data);
      if (decoded is Map) return Map<String, dynamic>.from(decoded);
    }
    throw const FormatException('Expected JSON object');
  }

  static String? _extractErrorText(Object? data) {
    try {
      final map = _decodeMap(data);
      final raw = map['error'] ?? map['message'] ?? map['detail'];
      final text = raw?.toString().trim();
      if (text != null && text.isNotEmpty) return text;
    } catch (_) {
      return null;
    }
    return null;
  }

  static String _mapDioError(DioException e) {
    final serverError = _extractErrorText(e.response?.data);
    if (serverError != null) return serverError;

    final statusCode = e.response?.statusCode;
    if (statusCode != null && statusCode >= 500) {
      return '校园猫档案服务暂时不可用，请稍后再试';
    }
    return switch (e.type) {
      DioExceptionType.connectionTimeout ||
      DioExceptionType.sendTimeout ||
      DioExceptionType.receiveTimeout ||
      DioExceptionType.connectionError =>
        '无法连接校园猫档案服务，请检查网络后重试',
      DioExceptionType.badCertificate => '校园猫档案服务证书异常，请稍后再试',
      _ => '读取校园猫档案数据失败，请稍后重试',
    };
  }
}
