import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image_picker_platform_interface/image_picker_platform_interface.dart';
import 'package:provider/provider.dart';
import 'package:shenliyuan/app_bootstrap.dart';
import 'package:shenliyuan/features/campus_cats/campus_cat_detail_screen.dart';
import 'package:shenliyuan/features/campus_cats/campus_cats_atlas_screen.dart';
import 'package:shenliyuan/features/campus_cats/campus_cats_client.dart';
import 'package:shenliyuan/features/campus_cats/campus_cats_ballot_screen.dart';
import 'package:shenliyuan/features/campus_cats/campus_cats_recognition_screen.dart';
import 'package:shenliyuan/models/user.dart';
import 'package:shenliyuan/providers/auth_provider.dart';

import '../../helpers/mock_public_image_http.dart';

/// 拦截 dart:io HttpClient 请求：一旦访问旧联调域名 thickearth.online 立即抛错，
/// 同时记录实际发出的全部图片/HTTP 目标 URI。
class _BlockingLegacyHostHttpOverrides extends HttpOverrides {
  final HttpOverrides inner;
  final List<Uri> requestedUris = <Uri>[];

  _BlockingLegacyHostHttpOverrides(this.inner);

  @override
  HttpClient createHttpClient(SecurityContext? context) {
    return _BlockingLegacyHostHttpClient(
      inner.createHttpClient(context),
      requestedUris,
    );
  }
}

class _BlockingLegacyHostHttpClient extends Fake implements HttpClient {
  final HttpClient inner;
  final List<Uri> requestedUris;

  _BlockingLegacyHostHttpClient(this.inner, this.requestedUris);

  @override
  bool get autoUncompress => inner.autoUncompress;

  @override
  set autoUncompress(bool value) => inner.autoUncompress = value;

  @override
  Duration get idleTimeout => inner.idleTimeout;

  @override
  set idleTimeout(Duration value) => inner.idleTimeout = value;

  @override
  Future<HttpClientRequest> openUrl(String method, Uri url) {
    requestedUris.add(url);
    if (CampusCatsClient.isLegacyDevHost(url.host)) {
      throw SocketException('Blocked legacy host: ${url.host}');
    }
    return inner.openUrl(method, url);
  }

  @override
  void close({bool force = false}) => inner.close(force: force);
}

typedef _RouteHandler = Future<ResponseBody> Function(RequestOptions options);

class _RecognitionAuth extends ChangeNotifier implements AuthProvider {
  _RecognitionAuth(this.dio);

  @override
  final Dio dio;
  @override
  int accountSessionEpoch = 1;

  @override
  User? user = User(
      id: 1, studentId: 'test', nickname: '测试', createdAt: DateTime.utc(2026));

  @override
  bool get isLoggedIn => user != null;

  void switchTo(User next) {
    user = next;
    accountSessionEpoch++;
    notifyListeners();
  }

  void signOut() {
    user = null;
    accountSessionEpoch++;
    notifyListeners();
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _CatPicker extends ImagePickerPlatform {
  bool denied = false;

  @override
  Future<XFile?> getImageFromSource({
    required ImageSource source,
    ImagePickerOptions options = const ImagePickerOptions(),
  }) async {
    if (denied) throw StateError('permission denied');
    return XFile.fromData(Uint8List.fromList(_onePixelPng), name: 'cat.png');
  }
}

Future<_RecognitionAuth> _openRecognition(
    WidgetTester tester, _RecordingAdapter adapter) async {
  final auth = _RecognitionAuth(
      Dio(BaseOptions(baseUrl: 'https://example.test/api'))
        ..httpClientAdapter = adapter);
  await tester.pumpWidget(ChangeNotifierProvider<AuthProvider>.value(
    value: auth,
    child: MaterialApp(
      routes: {'/login': (_) => const Scaffold(body: Text('主账号登录页'))},
      home: CampusCatsRecognitionScreen(
        atlas: CampusCatsClient(baseUrl: 'https://example.test/cats'),
      ),
    ),
  ));
  for (var frame = 0; frame < 4; frame++) {
    await tester.pump(const Duration(milliseconds: 20));
  }
  return auth;
}

class _RecordingAdapter implements HttpClientAdapter {
  final _RouteHandler onFetch;
  final List<RequestOptions> recorded = [];

  _RecordingAdapter(this.onFetch);

  @override
  void close({bool force = false}) {}

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<List<int>>? requestStream,
    Future<void>? cancelFuture,
  ) {
    recorded.add(options);
    return onFetch(options);
  }
}

ResponseBody _jsonResponse(Object body, {int statusCode = 200}) {
  return ResponseBody.fromString(
    jsonEncode(body),
    statusCode,
    headers: {
      Headers.contentTypeHeader: ['application/json; charset=utf-8'],
    },
  );
}

Map<String, dynamic> _catFixture({
  required int id,
  required String name,
  String coat = '橘白短毛',
  String breed = '',
  String breedStatus = 'unknown',
  String sex = 'female',
  String neutered = 'neutered',
  String careStatus = 'school',
  String temperament = '亲人可轻摸',
  String area = '琴园绿地',
  String lastSeen = '2026-11-23T12:43:00+00:00',
  int sightings = 3,
  List<String> aliases = const ['橘座'],
  String photoUrl = '',
  String thumbnailUrl = '',
}) {
  return <String, dynamic>{
    'id': id,
    'name': name,
    'coat': coat,
    'breed': breed,
    'breed_status': breedStatus,
    'sex': sex,
    'neutered': neutered,
    'care_status': careStatus,
    'temperament': temperament,
    'cover_sighting_id': null,
    'area': area,
    'last_seen': lastSeen,
    'sightings': sightings,
    'aliases': aliases,
    'photo_url': photoUrl,
    'thumbnail_url': thumbnailUrl,
  };
}

const _onePixelPng = <int>[
  0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, //
  0x00, 0x00, 0x00, 0x0D, 0x49, 0x48, 0x44, 0x52,
  0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x01,
  0x08, 0x06, 0x00, 0x00, 0x00, 0x1F, 0x15, 0xC4,
  0x89, 0x00, 0x00, 0x00, 0x0A, 0x49, 0x44, 0x41,
  0x54, 0x78, 0x9C, 0x63, 0x00, 0x01, 0x00, 0x00,
  0x05, 0x00, 0x01, 0x0D, 0x0A, 0x2D, 0xB4, 0x00,
  0x00, 0x00, 0x00, 0x49, 0x45, 0x4E, 0x44, 0xAE,
  0x42, 0x60, 0x82,
];

void main() {
  testWidgets('校园猫图鉴的管理员入口可审核，审核冲突后刷新', (tester) async {
    var listCalls = 0;
    final auth = _RecognitionAuth(
      Dio(BaseOptions(baseUrl: 'https://example.test/api'))
        ..httpClientAdapter = _RecordingAdapter((request) async {
          switch (request.path) {
            case '/campus-cats/reviews':
              listCalls++;
              return _jsonResponse({
                'sightings': listCalls == 1
                    ? [
                        {'id': 7, 'area': '北区', 'observed_at': '2026-12-01'}
                      ]
                    : [],
                'cats': [],
              });
            case '/campus-cats/reviews/7/photo':
              return ResponseBody.fromBytes(_onePixelPng, 200);
            case '/campus-cats/reviews/7':
              expect(request.data, {'action': 'reject', 'reason': '重复目击'});
              return _jsonResponse({'message': '这条记录已处理，请刷新后再查看。'},
                  statusCode: 409);
          }
          throw StateError(request.path);
        }),
    );
    auth.user = User(
      id: 3,
      studentId: 'admin-test',
      nickname: '测试管理员',
      createdAt: DateTime.utc(2026),
      role: 'admin',
    );
    await tester.pumpWidget(ChangeNotifierProvider<AuthProvider>.value(
      value: auth,
      child: MaterialApp(
        home: CampusCatsAtlasScreen(
          client: CampusCatsClient(
            baseUrl: 'https://cats.fixture.test',
            httpClientAdapter: _RecordingAdapter((_) async => _jsonResponse({
                  'cats': [],
                  'stats': {'cats': 0, 'active': 0, 'pending': 0},
                })),
          ),
        ),
      ),
    ));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('目击审核'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('目击 #7 · 北区'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), '重复目击');
    await tester.pumpAndSettle();
    await tester.tap(find.text('驳回'));
    await tester.pumpAndSettle();
    expect(find.text('这条记录已处理，请刷新后再查看。'), findsOneWidget);
    expect(find.text('暂无待审核目击。'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('投票请求返回前切换主账号，页面只显示新账号的投票', (tester) async {
    final oldResponse = Completer<ResponseBody>();
    final auth = _RecognitionAuth(
      Dio(BaseOptions(baseUrl: 'https://example.test/api'))
        ..httpClientAdapter = _RecordingAdapter((request) async {
          final userId = request.extra['expectedAuthUserId'];
          if (request.path.endsWith('/photo')) {
            return ResponseBody.fromBytes(_onePixelPng, 200);
          }
          if (userId == 1) return oldResponse.future;
          expect(userId, 2);
          return _jsonResponse({'ballots': []});
        }),
    );
    await tester.pumpWidget(ChangeNotifierProvider<AuthProvider>.value(
      value: auth,
      child: const MaterialApp(home: CampusCatsBallotScreen()),
    ));
    await tester.pump();
    auth.switchTo(User(
      id: 2,
      studentId: 'second-test',
      nickname: '测试账号二',
      createdAt: DateTime.utc(2026),
    ));
    await tester.pumpAndSettle();
    oldResponse.complete(_jsonResponse({
      'ballots': [
        {
          'id': 9,
          'area': '旧账号区域',
          'my_vote': 1,
          'options': [
            {'id': 1, 'name': '旧猫', 'cat_id': 1}
          ],
        },
      ]
    }));
    await tester.pumpAndSettle();
    expect(find.text('目前没有待辨认的猫咪。'), findsOneWidget);
    expect(find.textContaining('旧账号区域'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  test('公开 JPEG 下载只请求校园猫档案同源地址且禁止重定向', () async {
    final adapter = _RecordingAdapter(
        (_) async => ResponseBody.fromBytes([255, 216, 255, 217], 200));
    final client = CampusCatsClient(
      baseUrl: 'https://example.test/cats',
      httpClientAdapter: adapter,
    );
    expect(await client.fetchPublicPhoto('/media/crop/7.jpg'),
        [255, 216, 255, 217]);
    await expectLater(
      client.fetchPublicPhoto('https://other.test/cats/media/crop/7.jpg'),
      throwsA(isA<CampusCatsApiException>()),
    );
    expect(adapter.recorded.single.followRedirects, isFalse);
    expect(adapter.recorded.single.uri.path, '/cats/media/crop/7.jpg');
    expect(
        adapter.recorded.single.headers.containsKey('Authorization'), isFalse);
  });

  group('拍照识猫', () {
    testWidgets('识猫会话过期后可以打开主账号登录页', (tester) async {
      final auth = await _openRecognition(tester, _RecordingAdapter((_) async {
        return _jsonResponse({'message': '登录已过期'}, statusCode: 401);
      }));
      expect(auth.isLoggedIn, isTrue);
      await tester.tap(find.text('去登录'));
      await tester.pumpAndSettle();
      expect(find.text('主账号登录页'), findsOneWidget);
      Navigator.of(tester.element(find.text('主账号登录页'))).pop();
      await tester.pumpAndSettle();
      expect(find.text('去登录'), findsOneWidget);
    });

    testWidgets('两端模型均未启用时告知照片未分析', (tester) async {
      await _openRecognition(
          tester,
          _RecordingAdapter((_) async => _jsonResponse({
                'id': 'cat-task',
                'state': 'done',
                'result': {
                  'cloud_enabled': false,
                  'cloud_status': 'disabled',
                  'scene_status': 'unavailable',
                  'cats': [],
                },
              })));
      expect(find.textContaining('本次照片未分析'), findsOneWidget);
      expect(find.textContaining('本地初筛'), findsNothing);
      expect(find.textContaining('换一张'), findsNothing);
    });
    for (final scopedSession in [false, true]) {
      testWidgets('图鉴相机入口正确处理页面级主账号，提供会话=$scopedSession', (tester) async {
        final publicApi = _RecordingAdapter(
            (_) async => _jsonResponse({'stats': {}, 'cats': []}));
        final jobs =
            _RecordingAdapter((_) async => _jsonResponse({}, statusCode: 404));
        final auth = _RecognitionAuth(
            Dio(BaseOptions(baseUrl: 'https://example.test/api'))
              ..httpClientAdapter = jobs);
        final atlas = CampusCatsAtlasScreen(
            client: CampusCatsClient(
          baseUrl: 'https://example.test/cats',
          httpClientAdapter: publicApi,
        ));
        await tester.pumpWidget(MaterialApp(
          home: scopedSession
              ? ChangeNotifierProvider<AuthProvider>.value(
                  value: auth, child: atlas)
              : atlas,
          routes: {'/login': (_) => const Scaffold(body: Text('主账号登录页'))},
        ));
        await tester.pumpAndSettle();
        await tester.tap(find.byTooltip('拍照识猫'));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        if (scopedSession) {
          expect(find.text('从相册选图'), findsOneWidget);
          expect(jobs.recorded.single.path, endsWith('/latest'));
          auth.signOut();
          await tester.pumpAndSettle();
          await tester.tap(find.text('登录后识猫'));
          await tester.pumpAndSettle();
          expect(find.text('主账号登录页'), findsOneWidget);
        } else {
          expect(find.textContaining('请从沈理校园'), findsOneWidget);
          expect(jobs.recorded, isEmpty);
        }
      });
    }
    testWidgets('换图失败保留原照片和同意按钮，重发仍沿用同一任务编号', (tester) async {
      final original = ImagePickerPlatform.instance;
      final picker = _CatPicker();
      ImagePickerPlatform.instance = picker;
      addTearDown(() => ImagePickerPlatform.instance = original);
      var uploads = 0;
      final adapter = _RecordingAdapter((request) async {
        if (request.method == 'GET') return _jsonResponse({}, statusCode: 404);
        uploads++;
        expect(request.data['cloud_photo'], isTrue);
        if (uploads == 1) {
          return _jsonResponse({'message': '识别繁忙'}, statusCode: 503);
        }
        return _jsonResponse({
          'id': request.uri.pathSegments.last,
          'state': 'done',
          'result': {
            'cloud_enabled': false,
            'scene_status': 'unconfirmed',
            'cats': []
          },
        });
      });
      await _openRecognition(tester, adapter);
      await tester.tap(find.text('从相册选图'));
      await tester.pumpAndSettle();
      expect(find.text('同意并开始识别'), findsOneWidget);
      picker.denied = true;
      await tester.tap(find.text('拍照'));
      await tester.pumpAndSettle();
      expect(find.textContaining('请检查权限'), findsOneWidget);
      expect(find.text('重新查询'), findsNothing);
      expect(uploads, 0);
      for (var i = 0; i < 2; i++) {
        await tester.tap(find.text('同意并开始识别'));
        await tester.pumpAndSettle();
      }
      final puts = adapter.recorded.where((r) => r.method == 'PUT').toList();
      expect(puts, hasLength(2));
      expect(puts.first.path, puts.last.path);
      expect(find.text('识别结果'), findsOneWidget);
    });

    testWidgets('恢复中的任务过期时说明如何继续', (tester) async {
      final adapter = _RecordingAdapter((request) async =>
          request.path.endsWith('/latest')
              ? _jsonResponse({'id': 'cat-task', 'state': 'running'})
              : _jsonResponse({}, statusCode: 404));
      await _openRecognition(tester, adapter);
      expect(find.textContaining('正在识别'), findsOneWidget);
      await tester.pump(const Duration(seconds: 2));
      await tester.pumpAndSettle();
      expect(find.text('这次识别已过期，请重新选图。'), findsOneWidget);
      expect(
          tester
              .widget<OutlinedButton>(
                  find.widgetWithText(OutlinedButton, '从相册选图'))
              .onPressed,
          isNotNull);
    });

    testWidgets('多人共用设备时退出账号立即清除多猫结果与候选', (tester) async {
      final adapter = _RecordingAdapter((request) async => _jsonResponse({
            'id': 'cat-task',
            'state': 'done',
            'result': {
              'cloud_enabled': true,
              'cloud_status': 'partial',
              'cats': [
                {
                  'box': [0, 0, 0.2, 0.2],
                  'status': 'possible_match',
                  'cat_name': '小橘',
                  'candidates': [
                    {'name': '小橘', 'id': 1}
                  ]
                },
                {
                  'box': [0.7, 0.7, 0.2, 0.2],
                  'status': 'unconfirmed',
                  'candidates': []
                },
              ]
            },
          }));
      final auth = await _openRecognition(tester, adapter);
      expect(find.textContaining('仅完成部分云端复核'), findsOneWidget);
      expect(find.text('画面左上'), findsOneWidget);
      expect(find.text('画面右下'), findsOneWidget);
      expect(find.textContaining('可能是 小橘'), findsOneWidget);
      expect(find.textContaining('暂未确认身份'), findsOneWidget);
      expect(find.textContaining('外观相似的档案'), findsOneWidget);
      auth.signOut();
      await tester.pumpAndSettle();
      expect(find.text('登录后识猫'), findsOneWidget);
      expect(find.textContaining('小橘'), findsNothing);
      expect(adapter.recorded, hasLength(1));
    });
  });
  group('CampusCatsClient 契约解析与凭据隔离', () {
    test('正式环境与本地联调地址分离，正式环境未配置不回退旧域名且拒绝 thickearth.online', () async {
      // 1. 正式环境未配置任何地址：返回空，不发请求且抛出未配置异常。
      expect(
        CampusCatsClient.resolveConfiguredBaseUrl(
          prodBaseUrl: '',
          devBaseUrl: 'https://thickearth.online',
          isRelease: true,
        ),
        isEmpty,
      );

      final unconfigured = CampusCatsClient(baseUrl: '', isRelease: true);
      expect(unconfigured.isConfigured, isFalse);
      await expectLater(
        unconfigured.fetchHome(),
        throwsA(isA<CampusCatsUnconfiguredException>()),
      );
      await expectLater(
        unconfigured.fetchCatDetail(1),
        throwsA(isA<CampusCatsUnconfiguredException>()),
      );

      // 2. 正式环境显式传入旧联调域名（含子域）：立即拒绝。
      expect(
        () => CampusCatsClient.resolveConfiguredBaseUrl(
          prodBaseUrl: 'https://thickearth.online',
          isRelease: true,
        ),
        throwsArgumentError,
      );
      expect(
        () => CampusCatsClient(
          baseUrl: 'https://img.thickearth.online/cats',
          isRelease: true,
        ),
        throwsArgumentError,
      );

      // 3. 正式环境支持团队独立子域名与主域路径前缀两种路由。
      expect(
        CampusCatsClient.resolveConfiguredBaseUrl(
          prodBaseUrl: 'https://cats.sylulive.online/',
          devBaseUrl: 'https://thickearth.online',
          isRelease: true,
        ),
        'https://cats.sylulive.online',
      );
      expect(
        CampusCatsClient.resolveConfiguredBaseUrl(
          prodBaseUrl: 'https://sylulive.online/cats/api/',
          devBaseUrl: 'https://thickearth.online',
          isRelease: true,
        ),
        'https://sylulive.online/cats',
      );

      // 4. 非 Release 本地联调在未配正式地址时允许读取 devBaseUrl，配置正式地址时仍以正式地址优先。
      expect(
        CampusCatsClient.resolveConfiguredBaseUrl(
          prodBaseUrl: '',
          devBaseUrl: 'https://thickearth.online',
          isRelease: false,
        ),
        'https://thickearth.online',
      );
      expect(
        CampusCatsClient.resolveConfiguredBaseUrl(
          prodBaseUrl: 'https://sylulive.online/cats',
          devBaseUrl: 'https://thickearth.online',
          isRelease: false,
        ),
        'https://sylulive.online/cats',
      );
    });

    test('按校园猫档案服务同源与路径前缀规则解析媒体路径并拦截跨源/旧域名/越界地址（表格驱动）', () {
      const cases = <(String, String, String)>[
        (
          '/media/thumb/2.jpg',
          'https://cats.sylulive.online',
          'https://cats.sylulive.online/media/thumb/2.jpg',
        ),
        (
          'media/crop/2.jpg',
          'https://cats.sylulive.online/',
          'https://cats.sylulive.online/media/crop/2.jpg',
        ),
        (
          '/media/crop/9.jpg',
          'https://cats.sylulive.online/api',
          'https://cats.sylulive.online/media/crop/9.jpg',
        ),
        (
          'https://cats.sylulive.online:443/media/crop/2.jpg',
          'https://cats.sylulive.online',
          'https://cats.sylulive.online/media/crop/2.jpg',
        ),
        (
          '/media/thumb/2.jpg',
          'https://sylulive.online/cats',
          'https://sylulive.online/cats/media/thumb/2.jpg',
        ),
        (
          'media/crop/2.jpg?v=1',
          'https://sylulive.online/cats/',
          'https://sylulive.online/cats/media/crop/2.jpg?v=1',
        ),
        (
          '/cats/media/thumb/2.jpg',
          'https://sylulive.online/cats/api',
          'https://sylulive.online/cats/media/thumb/2.jpg',
        ),
        (
          'https://sylulive.online/cats/media/crop/2.jpg',
          'https://sylulive.online/cats',
          'https://sylulive.online/cats/media/crop/2.jpg',
        ),
        // 配置团队路由时拦截旧联调域名 thickearth.online。
        (
          'https://thickearth.online/media/crop/2.jpg',
          'https://cats.sylulive.online',
          '',
        ),
        (
          'https://thickearth.online/media/crop/2.jpg',
          'https://sylulive.online/cats',
          '',
        ),
        // 同主域但越出 /cats/ 路径前缀或尝试路径穿越时一律拦截。
        (
          'https://sylulive.online/uploads/other.jpg',
          'https://sylulive.online/cats',
          '',
        ),
        (
          'https://sylulive.online/cats-other/media/2.jpg',
          'https://sylulive.online/cats',
          '',
        ),
        (
          'https://sylulive.online/cats/../uploads/secret.jpg',
          'https://sylulive.online/cats',
          '',
        ),
        (
          '/../uploads/secret.jpg',
          'https://sylulive.online/cats',
          '',
        ),
        (
          'https://cdn.fixture.test/cat.jpg',
          'https://cats.sylulive.online',
          '',
        ),
        (
          '//cdn.fixture.test/cat.jpg',
          'https://cats.sylulive.online',
          '',
        ),
        (
          'http://cats.sylulive.online/media/crop/2.jpg',
          'https://cats.sylulive.online',
          '',
        ),
        (
          'https://cats.sylulive.online:8443/media/crop/2.jpg',
          'https://cats.sylulive.online',
          '',
        ),
        (
          'data:image/png;base64,AAAA',
          'https://cats.sylulive.online',
          '',
        ),
        (
          '/media/thumb/2.jpg',
          '',
          '',
        ),
        (
          '   ',
          'https://cats.sylulive.online',
          '',
        ),
      ];

      for (final (rawUrl, baseUrl, expected) in cases) {
        expect(
          CampusCatsClient.resolveMediaUrl(rawUrl, baseUrl: baseUrl),
          expected,
          reason: 'rawUrl=$rawUrl, baseUrl=$baseUrl',
        );
      }
    });

    test('UTC 时间统一按北京时间格式化日期（表格驱动）', () {
      const cases = <(String, String)>[
        ('2026-11-23T12:43:00+00:00', '2026年11月23日'),
        ('2026-11-23T18:30:00+00:00', '2026年11月24日'),
        ('', '日期待补'),
        ('not-a-date', '日期待补'),
      ];

      for (final (raw, expected) in cases) {
        expect(formatCampusCatsDate(raw), expected);
      }
    });

    test('始终内部自建独立 Dio，宿主共享 Dio 含凭据时亦不向校园猫档案域名发送任何宿主头', () async {
      final sharedDio = getSharedDio();
      final originalHeaders = Map<String, Object?>.from(
        sharedDio.options.headers,
      );
      sharedDio.options.headers.addAll(<String, Object>{
        'Authorization': 'Bearer host-jwt-token',
        'Cookie': 'session=host-cookie; jiaowu_sid=secret',
        'X-Auth-Transport': 'cookie',
        'X-Academic-Session': 'edu-secret',
        'X-User-Id': '10086',
      });
      addTearDown(() {
        sharedDio.options.headers
          ..clear()
          ..addAll(originalHeaders);
      });

      final adapter = _RecordingAdapter((options) async {
        if (options.uri.path == '/api/home') {
          return _jsonResponse({
            'stats': {'cats': 1, 'active': 1, 'pending': 2},
            'cats': [
              _catFixture(
                id: 1,
                name: '墨团',
                photoUrl: '/media/crop/2.jpg',
                thumbnailUrl: 'https://external.example.test/thumb.jpg',
              ),
            ],
          });
        }
        return _jsonResponse({
          'cat': _catFixture(
            id: 1,
            name: '墨团',
            breed: '中华田园猫',
            breedStatus: 'verified',
            photoUrl: '/media/crop/2.jpg',
            thumbnailUrl: '/media/thumb/2.jpg',
          ),
          'sightings': [
            {
              'id': 2,
              'status': 'confirmed',
              'cat_id': 1,
              'cat_name': '墨团',
              'identity_source': 'automatic',
              'observed_at': '2026-11-23T12:43:00+00:00',
              'area': '文体馆到寝室的路上',
              'note': '',
              'photo_url': '/media/crop/2.jpg',
            },
          ],
        });
      });

      final client = CampusCatsClient(
        baseUrl: 'https://cats.fixture.test',
        httpClientAdapter: adapter,
      );

      final home = await client.fetchHome();
      final detail = await client.fetchCatDetail(1);

      expect(home.stats.cats, 1);
      expect(home.stats.pending, 2);
      // 非同源缩略图被过滤为空，列表封面自动回退到同源 photoUrl。
      expect(home.cats.single.thumbnailUrl, isEmpty);
      expect(
        home.cats.single.listImageUrl,
        'https://cats.fixture.test/media/crop/2.jpg',
      );
      expect(detail.cat.breedDisplay, '中华田园猫（已核验）');
      expect(detail.sightings.single.verificationLabel, '已自动归档');

      expect(adapter.recorded, hasLength(2));
      for (final req in adapter.recorded) {
        final keys = req.headers.keys.map((k) => k.toLowerCase()).toSet();
        expect(keys.contains('authorization'), isFalse);
        expect(keys.contains('cookie'), isFalse);
        expect(keys.contains('x-auth-transport'), isFalse);
        expect(keys.contains('x-request-id'), isFalse);
        expect(keys.any((k) => k.startsWith('x-academic-')), isFalse);
        expect(keys.any((k) => k.startsWith('x-edu-')), isFalse);
        expect(keys.any((k) => k.startsWith('x-user-')), isFalse);
        expect(keys.any((k) => k.startsWith('x-session-')), isFalse);
        expect(keys.any((k) => k.startsWith('x-app-')), isFalse);
        expect(req.extra['withCredentials'], isFalse);
      }
    });

    test('详情返回 404 时抛出 CampusCatWithdrawnException', () async {
      final client = CampusCatsClient(
        baseUrl: 'https://cats.fixture.test',
        httpClientAdapter: _RecordingAdapter(
          (_) async => _jsonResponse({'error': '档案不存在或已撤回。'}, statusCode: 404),
        ),
      );

      await expectLater(
        client.fetchCatDetail(404),
        throwsA(
          isA<CampusCatWithdrawnException>().having(
            (e) => e.message,
            'message',
            '档案不存在或已撤回。',
          ),
        ),
      );
    });
  });

  group('CampusCats 图鉴与档案界面状态', () {
    testWidgets('正式环境未注入团队路由时明确提示暂未接入且不回退旧域名', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: CampusCatsAtlasScreen(
            client: CampusCatsClient(baseUrl: '', isRelease: true),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(
        find.byKey(const ValueKey('campus-cats-atlas-unconfigured')),
        findsOneWidget,
      );
      expect(find.text('校园猫档案服务暂未接入'), findsOneWidget);
      expect(find.text('返回'), findsOneWidget);
      expect(find.text('点击重试'), findsNothing);
    });

    testWidgets('屏蔽旧域名 thickearth.online 后仍可通过团队路由完整浏览图鉴、详情和图片',
        (tester) async {
      await tester.runAsync(
        () => installMockPublicImageHttp(
          apiHandler: (options) async {
            if (!options.path.startsWith('/cats/media/')) {
              return ResponseBody.fromBytes(const [], 404);
            }
            return ResponseBody.fromBytes(
              _onePixelPng,
              200,
              headers: {
                Headers.contentTypeHeader: ['image/png'],
              },
            );
          },
        ),
      );
      final guardOverrides = _BlockingLegacyHostHttpOverrides(
        HttpOverrides.current!,
      );
      HttpOverrides.global = guardOverrides;
      addTearDown(uninstallMockPublicImageHttp);

      final apiAdapter = _RecordingAdapter((options) async {
        if (CampusCatsClient.isLegacyDevHost(options.uri.host)) {
          throw DioException.connectionError(
            requestOptions: options,
            reason: 'blocked legacy host',
          );
        }
        if (options.uri.path == '/cats/api/home') {
          return _jsonResponse({
            'stats': {'cats': 2, 'active': 2, 'pending': 0},
            'cats': [
              _catFixture(
                id: 1,
                name: '团队猫团子',
                photoUrl: '/media/crop/1.jpg',
                thumbnailUrl: '/media/thumb/1.jpg',
              ),
              _catFixture(
                id: 2,
                name: '旧链兜底猫',
                photoUrl: 'https://thickearth.online/media/crop/2.jpg',
                thumbnailUrl: 'https://thickearth.online/media/thumb/2.jpg',
              ),
            ],
          });
        }
        if (options.uri.path == '/cats/api/cats/1') {
          return _jsonResponse({
            'cat': _catFixture(
              id: 1,
              name: '团队猫团子',
              photoUrl: '/media/crop/1.jpg',
              thumbnailUrl: '/media/thumb/1.jpg',
            ),
            'sightings': [
              {
                'id': 10,
                'status': 'confirmed',
                'cat_id': 1,
                'cat_name': '团队猫团子',
                'identity_source': 'reviewed',
                'observed_at': '2026-11-23T12:43:00+00:00',
                'area': '琴园绿地',
                'note': '团队服务器图片加载成功',
                'photo_url': '/cats/media/crop/10.jpg',
              },
            ],
          });
        }
        return _jsonResponse({'error': 'not found'}, statusCode: 404);
      });

      final client = CampusCatsClient(
        baseUrl: 'https://sylulive.online/cats',
        httpClientAdapter: apiAdapter,
        isRelease: true,
      );

      await tester.pumpWidget(
        MaterialApp(home: CampusCatsAtlasScreen(client: client)),
      );
      await tester.pump();
      await driveMockPublicImageLoads(
        tester,
        until: () => guardOverrides.requestedUris.any(
          (u) => u.path == '/cats/media/thumb/1.jpg',
        ),
      );

      expect(find.text('团队猫团子'), findsOneWidget);
      expect(find.text('旧链兜底猫'), findsOneWidget);
      // 旧域名图片在解析层已被拦截并展示现有占位，不会发出图片请求。
      expect(find.text('暂无照片'), findsOneWidget);
      expect(find.text('照片暂不可用'), findsNothing);

      // 进入猫咪档案详情并验证封面与目击照均走团队路由。
      await tester.tap(find.text('团队猫团子'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      await driveMockPublicImageLoads(
        tester,
        until: () => guardOverrides.requestedUris.any(
          (u) => u.path == '/cats/media/crop/1.jpg',
        ),
      );
      await tester.scrollUntilVisible(
        find.text('团队服务器图片加载成功'),
        160,
        scrollable: find.descendant(
          of: find.byType(CampusCatDetailScreen),
          matching: find.byType(Scrollable),
        ),
      );
      await driveMockPublicImageLoads(
        tester,
        until: () => guardOverrides.requestedUris.any(
          (u) => u.path == '/cats/media/crop/10.jpg',
        ),
      );
      expect(find.text('团队服务器图片加载成功'), findsOneWidget);
      expect(find.text('照片暂不可用'), findsNothing);

      // 返回原列表。
      await tester.tap(
        find.descendant(
          of: find.byType(CampusCatDetailScreen),
          matching: find.byType(BackButton),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byType(CampusCatDetailScreen), findsNothing);
      expect(find.text('校园猫档案'), findsOneWidget);
      expect(find.text('团队猫团子'), findsOneWidget);

      // 断言接口与图片全链路零请求 thickearth.online，且全部落到团队服务器。
      expect(
        apiAdapter.recorded.map((r) => r.uri.toString()).toList(),
        <String>[
          'https://sylulive.online/cats/api/home',
          'https://sylulive.online/cats/api/cats/1',
          // 详情返回后主动刷新图鉴，保证目击计数与封面是最新数据。
          'https://sylulive.online/cats/api/home',
        ],
      );
      expect(
        guardOverrides.requestedUris
            .any((u) => CampusCatsClient.isLegacyDevHost(u.host)),
        isFalse,
      );
      expect(
        guardOverrides.requestedUris.map((u) => u.toString()).toSet(),
        containsAll(<String>[
          'https://sylulive.online/cats/media/thumb/1.jpg',
          'https://sylulive.online/cats/media/crop/1.jpg',
          'https://sylulive.online/cats/media/crop/10.jpg',
        ]),
      );

      await flushMockPublicImageTimers(tester);
    });

    testWidgets('区分加载态与空库态', (tester) async {
      final completer = Completer<ResponseBody>();
      final client = CampusCatsClient(
        baseUrl: 'https://cats.fixture.test',
        httpClientAdapter: _RecordingAdapter((_) => completer.future),
      );

      await tester.pumpWidget(
        MaterialApp(home: CampusCatsAtlasScreen(client: client)),
      );
      await tester.pump();

      expect(
        find.byKey(const ValueKey('campus-cats-atlas-loading')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('campus-cats-atlas-empty')),
        findsNothing,
      );

      completer.complete(
        _jsonResponse({
          'stats': {'cats': 0, 'active': 0, 'pending': 1},
          'cats': <Object>[],
        }),
      );
      await tester.pumpAndSettle();

      expect(
        find.byKey(const ValueKey('campus-cats-atlas-loading')),
        findsNothing,
      );
      expect(
        find.byKey(const ValueKey('campus-cats-atlas-empty')),
        findsOneWidget,
      );
      expect(find.text('还没有已建档的校园猫'), findsOneWidget);
    });

    testWidgets('图鉴断网失败展示重试入口，重试后恢复正常列表', (tester) async {
      var attempts = 0;
      final client = CampusCatsClient(
        baseUrl: 'https://cats.fixture.test',
        httpClientAdapter: _RecordingAdapter((options) async {
          attempts++;
          if (attempts == 1) {
            throw DioException.connectionError(
              requestOptions: options,
              reason: 'offline',
            );
          }
          return _jsonResponse({
            'stats': {'cats': 1, 'active': 1, 'pending': 0},
            'cats': [_catFixture(id: 1, name: '年糕')],
          });
        }),
      );

      await tester.pumpWidget(
        MaterialApp(home: CampusCatsAtlasScreen(client: client)),
      );
      await tester.pumpAndSettle();

      expect(
        find.byKey(const ValueKey('campus-cats-atlas-error')),
        findsOneWidget,
      );
      expect(find.text('图鉴暂时无法连接'), findsOneWidget);

      await tester.tap(find.text('点击重试'));
      await tester.pumpAndSettle();

      expect(find.text('年糕'), findsOneWidget);
      expect(attempts, 2);
    });

    testWidgets('详情区分断网重试与档案撤回，撤回页可返回图鉴', (tester) async {
      var detailAttempts = 0;
      final client = CampusCatsClient(
        baseUrl: 'https://cats.fixture.test',
        httpClientAdapter: _RecordingAdapter((options) async {
          if (options.uri.path == '/api/home') {
            return _jsonResponse({
              'stats': {'cats': 2, 'active': 2, 'pending': 0},
              'cats': [
                _catFixture(id: 1, name: '雪球'),
                _catFixture(id: 2, name: '旧档案猫'),
              ],
            });
          }
          if (options.uri.path == '/api/cats/2') {
            return _jsonResponse({'error': '档案不存在或已撤回。'}, statusCode: 404);
          }
          detailAttempts++;
          if (detailAttempts == 1) {
            throw DioException.connectionError(
              requestOptions: options,
              reason: 'offline',
            );
          }
          return _jsonResponse({
            'cat': _catFixture(id: 1, name: '雪球'),
            'sightings': <Object>[],
          });
        }),
      );

      await tester.pumpWidget(
        MaterialApp(home: CampusCatsAtlasScreen(client: client)),
      );
      await tester.pumpAndSettle();

      // 1. 打开已被撤回的档案 #2 -> 显示撤回状态而非断网错误，点击返回图鉴
      await tester.tap(find.text('旧档案猫'));
      await tester.pumpAndSettle();

      expect(
        find.byKey(const ValueKey('campus-cat-detail-withdrawn')),
        findsOneWidget,
      );
      expect(find.text('档案不存在或已撤回'), findsOneWidget);
      expect(
        find.byKey(const ValueKey('campus-cat-detail-error')),
        findsNothing,
      );

      await tester.tap(find.text('返回图鉴'));
      await tester.pumpAndSettle();
      expect(find.text('校园猫档案'), findsOneWidget);

      // 2. 打开断网的档案 #1 -> 显示断网重试，重试后展示档案与空目击提示
      await tester.tap(find.text('雪球'));
      await tester.pumpAndSettle();

      expect(
        find.byKey(const ValueKey('campus-cat-detail-error')),
        findsOneWidget,
      );
      expect(find.text('档案读取失败'), findsOneWidget);

      await tester.tap(find.text('点击重试'));
      await tester.pumpAndSettle();

      expect(find.text('档案 #1 · 3 次目击'), findsOneWidget);
      await tester.scrollUntilVisible(
        find.text('暂无已确认的目击记录'),
        120,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.text('暂无已确认的目击记录'), findsOneWidget);
    });

    testWidgets('单张图片失败仅在该图片区域展示局部占位，不影响同页其他卡片', (tester) async {
      await tester.runAsync(
        () => installMockPublicImageHttp(
          apiHandler: (options) async {
            if (options.path.contains('broken')) {
              return ResponseBody.fromBytes(
                const [],
                404,
                headers: {
                  Headers.contentTypeHeader: ['image/jpeg'],
                },
              );
            }
            return ResponseBody.fromBytes(
              _onePixelPng,
              200,
              headers: {
                Headers.contentTypeHeader: ['image/png'],
              },
            );
          },
        ),
      );
      addTearDown(uninstallMockPublicImageHttp);

      final client = CampusCatsClient(
        baseUrl: 'https://cats.fixture.test',
        httpClientAdapter: _RecordingAdapter((_) async {
          return _jsonResponse({
            'stats': {'cats': 2, 'active': 2, 'pending': 0},
            'cats': [
              _catFixture(
                id: 1,
                name: '坏图猫',
                photoUrl: '/media/crop/broken.jpg',
                thumbnailUrl: '/media/thumb/broken.jpg',
              ),
              _catFixture(
                id: 2,
                name: '好图猫',
                photoUrl: '/media/crop/ok.jpg',
                thumbnailUrl: '/media/thumb/ok.jpg',
              ),
            ],
          });
        }),
      );

      await tester.pumpWidget(
        MaterialApp(home: CampusCatsAtlasScreen(client: client)),
      );
      await tester.pump();
      await driveMockPublicImageLoads(
        tester,
        until: () => find.text('照片暂不可用').evaluate().isNotEmpty,
      );

      expect(find.text('坏图猫'), findsOneWidget);
      expect(find.text('好图猫'), findsOneWidget);
      expect(find.text('照片暂不可用'), findsOneWidget);
      expect(
        find.byKey(
          const ValueKey(
            'campus-cat-photo-error-https://cats.fixture.test/media/crop/broken.jpg',
          ),
        ),
        findsOneWidget,
      );

      await flushMockPublicImageTimers(tester);
    });

    testWidgets('非同源猫图与目击图不发起外部图片请求并展示现有占位', (tester) async {
      final client = CampusCatsClient(
        baseUrl: 'https://cats.fixture.test',
        httpClientAdapter: _RecordingAdapter((options) async {
          if (options.uri.path == '/api/home') {
            return _jsonResponse({
              'stats': {'cats': 1, 'active': 1, 'pending': 0},
              'cats': [
                _catFixture(
                  id: 7,
                  name: '跨源测试猫',
                  photoUrl: 'http://cats.fixture.test/media/crop/7.jpg',
                  thumbnailUrl: 'https://other-cdn.example.com/thumb/7.jpg',
                ),
              ],
            });
          }
          return _jsonResponse({
            'cat': _catFixture(
              id: 7,
              name: '跨源测试猫',
              photoUrl: 'https://other-cdn.example.com/crop/7.jpg',
              thumbnailUrl: '//other-cdn.example.com/thumb/7.jpg',
            ),
            'sightings': [
              {
                'id': 9,
                'status': 'confirmed',
                'cat_id': 7,
                'cat_name': '跨源测试猫',
                'identity_source': 'reviewed',
                'observed_at': '2026-11-23T12:43:00+00:00',
                'area': '琴园绿地',
                'note': '外链照片已拦截',
                'photo_url': 'https://cats.fixture.test:8443/media/crop/9.jpg',
              },
            ],
          });
        }),
      );

      await tester.pumpWidget(
        MaterialApp(home: CampusCatsAtlasScreen(client: client)),
      );
      await tester.pumpAndSettle();

      expect(find.text('跨源测试猫'), findsOneWidget);
      expect(find.byType(CachedNetworkImage), findsNothing);
      expect(find.text('暂无照片'), findsOneWidget);

      await tester.tap(find.text('跨源测试猫'));
      await tester.pumpAndSettle();

      expect(find.byType(CachedNetworkImage), findsNothing);
      await tester.scrollUntilVisible(
        find.text('外链照片已拦截'),
        120,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.text('暂无照片'), findsNWidgets(2));
    });

    testWidgets('浏览靠后猫咪进入详情再返回图鉴后保留原滚动位置', (tester) async {
      tester.view.physicalSize = const Size(390, 760);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final cats = [
        for (var i = 1; i <= 16; i++)
          _catFixture(
            id: i,
            name: '校园猫$i号',
            area: '志学堂南侧$i区',
          ),
      ];

      final client = CampusCatsClient(
        baseUrl: 'https://cats.fixture.test',
        httpClientAdapter: _RecordingAdapter((options) async {
          if (options.uri.path == '/api/home') {
            return _jsonResponse({
              'stats': {'cats': 16, 'active': 12, 'pending': 1},
              'cats': cats,
            });
          }
          return _jsonResponse({
            'cat': _catFixture(id: 12, name: '校园猫12号', area: '志学堂南侧12区'),
            'sightings': [
              {
                'id': 88,
                'status': 'confirmed',
                'cat_id': 12,
                'cat_name': '校园猫12号',
                'identity_source': 'reviewed',
                'observed_at': '2026-11-23T08:00:00+00:00',
                'area': '志学堂南侧12区',
                'note': '午后晒太阳',
                'photo_url': '',
              },
            ],
          });
        }),
      );

      await tester.pumpWidget(
        MaterialApp(home: CampusCatsAtlasScreen(client: client)),
      );
      await tester.pumpAndSettle();

      await tester.scrollUntilVisible(
        find.text('校园猫12号'),
        220,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();

      final scrollableState = tester.state<ScrollableState>(
        find.byType(Scrollable).first,
      );
      final offsetBefore = scrollableState.position.pixels;
      expect(offsetBefore, greaterThan(200));

      await tester.tap(find.text('校园猫12号'));
      await tester.pumpAndSettle();

      expect(find.byType(CampusCatDetailScreen), findsOneWidget);
      expect(find.text('午后晒太阳'), findsOneWidget);

      await tester.tap(find.byType(BackButton));
      await tester.pumpAndSettle();

      final scrollableAfter = tester.state<ScrollableState>(
        find.byType(Scrollable).first,
      );
      expect(scrollableAfter.position.pixels, offsetBefore);
      expect(find.text('校园猫12号'), findsOneWidget);
    });

    testWidgets('320px 窄屏、深色模式与两倍字号渲染图鉴和详情无溢出', (tester) async {
      tester.view.physicalSize = const Size(320, 740);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final client = CampusCatsClient(
        baseUrl: 'https://cats.fixture.test',
        httpClientAdapter: _RecordingAdapter((options) async {
          if (options.uri.path == '/api/home') {
            return _jsonResponse({
              'stats': {'cats': 1, 'active': 1, 'pending': 3},
              'cats': [
                _catFixture(
                  id: 1,
                  name: '长名字测试狸花猫墨团',
                  careStatus: 'attention',
                  area: '兵器博物馆与琴园环路交界石阶旁',
                ),
              ],
            });
          }
          return _jsonResponse({
            'cat': _catFixture(
              id: 1,
              name: '长名字测试狸花猫墨团',
              careStatus: 'attention',
              breed: '狸花猫',
              breedStatus: 'verified',
              area: '兵器博物馆与琴园环路交界石阶旁',
              aliases: const ['大狸子', '馆长', '台阶王'],
            ),
            'sightings': [
              {
                'id': 5,
                'status': 'confirmed',
                'cat_id': 1,
                'cat_name': '长名字测试狸花猫墨团',
                'identity_source': 'automatic',
                'observed_at': '2026-11-23T12:43:00+00:00',
                'area': '兵器博物馆与琴园环路交界石阶旁',
                'note': '左耳剪耳清晰，精神尚可但右前爪微跛，维护者持续观察中。',
                'photo_url': '',
              },
            ],
          });
        }),
      );

      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData.dark(useMaterial3: true),
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(textScaler: const TextScaler.linear(2)),
            child: child!,
          ),
          home: CampusCatsAtlasScreen(client: client),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);

      await tester.tap(find.text('长名字测试狸花猫墨团'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.text('狸花猫（已核验）'), findsOneWidget);
      expect(find.text('大狸子、馆长、台阶王'), findsOneWidget);
    });
  });
}
