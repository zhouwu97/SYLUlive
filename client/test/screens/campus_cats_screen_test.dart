import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as image;
import 'package:image_picker_platform_interface/image_picker_platform_interface.dart';
import 'package:provider/provider.dart';
import 'package:shenliyuan/widgets/settings/settings_switch.dart';
import 'package:shenliyuan/app_bootstrap.dart' show getSharedDio;
import 'package:shenliyuan/screens/campus_screen.dart';
import 'package:shenliyuan/features/campus_cats/campus_cats_screen.dart';
import 'package:shenliyuan/features/campus_cats/cat_api.dart';
import 'package:shenliyuan/features/campus_cats/cat_sighting_map_screen.dart';
import 'package:shenliyuan/platform/contracts/external_navigator.dart';
import 'package:shenliyuan/models/user.dart';
import 'package:shenliyuan/platform/contracts/preferences_store.dart';
import 'package:shenliyuan/platform/app_platform.dart';
import 'package:shenliyuan/providers/auth_provider.dart';

import '../helpers/emoji_flow_qa.dart';
import '../helpers/golden_test_app.dart';
import '../helpers/mock_public_image_http.dart';

class _ExternalNavigator implements ExternalNavigator {
  _ExternalNavigator(this.opened);
  final bool opened;
  final urls = <Uri>[];

  @override
  Future<bool> open(Uri uri) async {
    urls.add(uri);
    return opened;
  }
}

class _Auth extends AuthProvider {
  _Auth(super.dio) : super(loadStoredAuth: false);

  int? _id = 20;
  int _epoch = 0;
  @override
  bool get isLoggedIn => _id != null;
  @override
  int get accountSessionEpoch => _epoch;
  @override
  User? get user => _id == null
      ? null
      : User(
          id: _id!,
          studentId: '',
          nickname: '联调用例',
          createdAt: DateTime(2026),
        );

  void switchAccount(int? id) {
    _id = id;
    _epoch++;
    notifyListeners();
  }
}

class _Picker extends ImagePickerPlatform {
  _Picker(this.bytes);
  final Uint8List bytes;
  bool allowCamera = false;
  Completer<XFile?>? pending;

  @override
  Future<XFile?> getImageFromSource({
    required ImageSource source,
    ImagePickerOptions options = const ImagePickerOptions(),
  }) async {
    if (source == ImageSource.camera && !allowCamera) {
      throw PlatformException(code: 'camera_access_denied');
    }
    if (pending != null) return pending!.future;
    return XFile.fromData(bytes, name: 'cats.jpg', mimeType: 'image/jpeg');
  }
}

const _seen = '2026-11-29T11:20:00Z';
const _photo = '/cats/media/crop/12.jpg';
const _thumb = '/cats/media/thumb/12.jpg';
const _cat = {
  'id': 2,
  'name': '校园猫 #2',
  'last_seen': _seen,
  'sightings': 1,
  'photo_url': _photo,
  'thumbnail_url': _thumb
};

Future<void> _awaitWidget(WidgetTester tester, Finder finder) async {
  for (var i = 0; i < 30 && finder.evaluate().isEmpty; i++) {
    await tester
        .runAsync(() => Future<void>.delayed(const Duration(milliseconds: 18)));
    await tester.pump(const Duration(milliseconds: 80));
  }
  expect(finder, findsWidgets);
}

Future<void> _capture(
    WidgetTester tester, GlobalKey boundary, String name) async {
  final directory = Platform.environment['CAMPUS_CATS_QA_DIR'];
  if (directory == null) return;
  for (var i = 0; i < 6; i++) {
    await tester
        .runAsync(() => Future<void>.delayed(const Duration(milliseconds: 28)));
    await tester.pump(const Duration(milliseconds: 32));
  }
  await tester.runAsync(() async {
    final render =
        boundary.currentContext!.findRenderObject()! as RenderRepaintBoundary;
    final frame = await render.toImage(pixelRatio: 1.5);
    final png = await frame.toByteData(format: ui.ImageByteFormat.png);
    await Directory(directory).create(recursive: true);
    await File('$directory/$name.png').writeAsBytes(png!.buffer.asUint8List());
    frame.dispose();
  });
}

void main() {
  setUpAll(loadEmojiQAFonts);
  setUp(() => AppPreferencesStore.setMockInitialValues({}));

  for (final opened in [true, false]) {
    testWidgets('高德隐私政策通过平台导航打开，结果 $opened', (tester) async {
      final navigator = _ExternalNavigator(opened);
      ExternalNavigator.register(navigator);
      AppPlatforms.currentOverrides = AppPlatform.android;
      addTearDown(() {
        ExternalNavigator.register(const UnsupportedExternalNavigator());
        AppPlatforms.currentOverrides = null;
      });
      final dio = Dio(BaseOptions(baseUrl: 'https://fixture.invalid/api'));
      addTearDown(() => dio.close(force: true));
      dio.interceptors.add(InterceptorsWrapper(onRequest: (options, handler) {
        handler.resolve(Response(
          requestOptions: options,
          statusCode: 200,
          data: options.path.endsWith('/map-config')
              ? {'android_key': 'fixture-map-key'}
              : {'sightings': <Object>[], 'next_after_id': 0},
        ));
      }));
      await tester.pumpWidget(GoldenTestApp(
        home: CatSightingMapScreen(
          api: CatApi(dio),
          openCat: (_, __) async {},
        ),
      ));
      await tester.pumpAndSettle();
      await tester.tap(find.text('高德隐私政策'));
      await tester.pumpAndSettle();
      expect(
          navigator.urls, [Uri.parse('https://lbs.amap.com/pages/privacy/')]);
      expect(find.text('未能打开高德隐私政策'), opened ? findsNothing : findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }

  Future<void> exercisePublication(
      WidgetTester tester, bool gps, bool shareLocation) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final boundary = GlobalKey();
    final sample = Platform.environment['CAMPUS_CATS_QA_PHOTO'];
    final photo = sample == null
        ? image.Image(width: 170, height: 112)
        : image.decodeJpg(File(sample).readAsBytesSync())!;
    photo.exif.clear();
    if (gps) {
      final g = photo.exif.gpsIfd;
      g[0x1f] = image.IfdValueRational(71, 10);
      g[1] = image.IfdValueAscii('N');
      g[3] = image.IfdValueAscii('E');
      g[2] = image.IfdValueRational.list([
        image.IfdValueRational(41, 1).toRational(),
        image.IfdValueRational(43, 1).toRational(),
        image.IfdValueRational(385, 10).toRational()
      ]);
      g[4] = image.IfdValueRational.list([
        image.IfdValueRational(123, 1).toRational(),
        image.IfdValueRational(29, 1).toRational(),
        image.IfdValueRational(158, 10).toRational()
      ]);
    }
    final photos = image.encodeJpg(photo);
    var requests = 0;
    const channel = MethodChannel('shenliyuan/cat_location');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    const photoChannel = MethodChannel('shenliyuan/cat_photo');
    messenger.setMockMethodCallHandler(photoChannel, (call) async {
      expect(call.method, 'releasePickerCopy');
      return null;
    });
    messenger.setMockMethodCallHandler(channel, (call) async {
      expect(call.method, 'current');
      if (++requests == 1) throw PlatformException(code: 'DENIED');
      return [41.724, 123.485, 30.0, DateTime.now().millisecondsSinceEpoch];
    });
    addTearDown(() {
      AppPlatforms.currentOverrides = null;
      messenger.setMockMethodCallHandler(channel, null);
      messenger.setMockMethodCallHandler(photoChannel, null);
    });
    final pair = image.decodeJpg(photos)!;
    final left = image.encodeJpg(image.copyCrop(pair,
        x: 0, y: 0, width: pair.width ~/ 2, height: pair.height));
    final right = image.encodeJpg(image.copyCrop(pair,
        x: pair.width ~/ 2,
        y: 0,
        width: pair.width - pair.width ~/ 2,
        height: pair.height));
    await tester.runAsync(() => installMockPublicImageHttp(
          apiHandler: (options) async => ResponseBody.fromBytes(
            options.path.endsWith('12.jpg') ? left : right,
            200,
            headers: {
              Headers.contentTypeHeader: ['image/jpeg']
            },
          ),
        ));
    addTearDown(uninstallMockPublicImageHttp);
    final picker = _Picker(photos);
    final previousPicker = ImagePickerPlatform.instance;
    ImagePickerPlatform.instance = picker;
    addTearDown(() => ImagePickerPlatform.instance = previousPicker);

    final dio = getSharedDio();
    final previousBase = dio.options.baseUrl;
    dio.options.baseUrl = 'http://127.0.0.1:9/api';
    addTearDown(() {
      dio.interceptors.removeAt(0);
      dio.options.baseUrl = previousBase;
    });
    AppPreferencesStore.setMockInitialValues({
      'campus_cats_bookmarks_u_20': ['2'],
      'campus_cats_bookmarks_u_20_seen_2': 1
    });
    final now = DateTime.now();
    final morning = DateTime(now.year, now.month, now.day, 8);
    final yesterday = morning.subtract(const Duration(days: 1));
    final auth = _Auth(dio);
    addTearDown(auth.dispose);
    var failHome = true;
    var submitted = false;
    var recognitions = 0;
    final publications = <Map<String, dynamic>>[];
    final suggestions = <Map<String, dynamic>>[];
    dio.interceptors.insert(0,
        InterceptorsWrapper(onRequest: (options, handler) {
      final path = options.uri.path;
      void reply(Object data) => handler.resolve(
          Response(requestOptions: options, statusCode: 200, data: data));
      void fail(int status, String text) => handler.reject(DioException(
            requestOptions: options,
            type: DioExceptionType.badResponse,
            response: Response(
                requestOptions: options,
                statusCode: status,
                data: {'message': text}),
          ));
      if (path.endsWith('/campus/articles/latest')) {
        return reply({'article': null});
      }
      if (path.endsWith('/campus/articles')) return reply({'articles': []});
      if (path == '/cats/api/feed') {
        Map<String, dynamic> sighting(
                int id, int cat, String name, DateTime time, String note) =>
            {
              'id': id,
              'cat_id': cat,
              'cat_name': name,
              'observed_at': time.toIso8601String(),
              'photo_url': _photo,
              'thumbnail_url': cat == 2 ? _thumb : '/cats/media/thumb/13.jpg',
              'observation': note
            };
        return reply({
          'sightings': [
            sighting(32, 2, '校园猫 #2', morning, '在草地上打了一个滚。'),
            sighting(31, 3, '花卷', morning, ''),
            sighting(28, 2, '校园猫 #2', morning, '另一条目击'),
            sighting(25, 2, '校园猫 #2', yesterday, '昨天也见到了。')
          ],
          'next_after_id': 0
        });
      }
      if (path == '/cats/api/home') {
        if (failHome) return fail(503, '图鉴暂时无法加载');
        final term = options.queryParameters['q'] as String?;
        final matches = term == null || term == '2';
        return reply({
          'cats': !matches
              ? <Object>[]
              : term != null
                  ? [_cat]
                  : [
                      _cat,
                      {
                        ..._cat,
                        'id': 3,
                        'name': '校园猫 #3',
                        'thumbnail_url': '/cats/media/thumb/13.jpg'
                      },
                    ],
          'stats': {'cats': 2, 'pending': 1},
          'next_after_id': 0,
        });
      }
      if (path == '/cats/api/cats/2') {
        return reply({
          'cat': {
            ..._cat,
            'last_seen': morning.toUtc().toIso8601String(),
            'sightings': 2,
            'area': '南区',
            'coat': '橘白'
          },
          'sightings': [
            {
              'id': 12,
              'observed_at': morning.toIso8601String(),
              'observation': '在草地上打了一个滚。',
              'photo_url': _photo,
              'thumbnail_url': _thumb,
            },
            {
              'id': 11,
              'observed_at': yesterday.toIso8601String(),
              'photo_url': _photo,
              'thumbnail_url': _thumb,
              'observation': '昨天也见到了。'
            }
          ],
          'next_after_id': 0
        });
      }
      if (path.contains('/recognitions/')) {
        final stem = path.split('/')[4];
        final job = {
          'id': stem,
          'verified_site': gps
              ? {'source': 'photo', 'lat_e3': 41727, 'lon_e3': 123488}
              : {
                  'source': 'camera',
                  'lat_e3': 41724,
                  'lon_e3': 123485,
                  'captured_at': now.toUtc().toIso8601String()
                },
          'state': 'done',
          'result': {
            'cats': [
              {
                'box': [.12, .21, .40, .55],
                'publishable': true,
                'candidates': []
              },
              {
                'box': [.52, .18, .45, .55],
                'publishable': true,
                'candidates': [
                  {'id': 2, 'name': '校园猫 #2', 'thumbnail_url': _thumb},
                ]
              },
            ]
          }
        };
        if (options.method == 'PUT') {
          recognitions++;
          expect(options.data.containsKey('location'), false);
          expect(options.data['site']['accuracy_m'], gps ? 8 : 30);
          expect(options.data['site'].containsKey('capture'), !gps);
          final upload = image.decodeJpg(base64Decode(options.data['photo']))!;
          expect(upload.exif.gpsIfd[2], isNull);
          expect(upload.exif.gpsIfd[4], isNull);
          expect(options.data['cloud_photo'], true);
          expect(options.data['stage_publication'], true);
          expect(options.data['reference_cat_id'], 2);
          return reply(job);
        }
        if (path.contains('/crops/')) {
          return reply(path.endsWith('/0') ? left : right);
        }
        if (path.endsWith('/publish')) {
          publications.add(Map<String, dynamic>.from(options.data as Map));
          if (publications.length == 1) return fail(503, '投稿暂时失败');
          submitted = true;
          return reply({...job, 'published': true});
        }
      }
      if (path == '/api/campus-cats/cats/2/suggestions') {
        suggestions.add(Map<String, dynamic>.from(options.data as Map));
        return reply({'id': 7, 'status': 'pending'});
      }
      if (path.endsWith('/sightings')) {
        return reply({
          'sightings': submitted
              ? [
                  {'id': 23, 'status': 'review', 'observed_at': _seen},
                  {
                    'id': 19,
                    'status': 'rejected',
                    'observed_at': _seen,
                    'review_reason': '猫咪特征不清楚'
                  },
                ]
              : [],
          'next_after_id': 0
        });
      }
      throw StateError('意外请求 $path');
    }));

    await tester.pumpWidget(ChangeNotifierProvider<AuthProvider>.value(
      value: auth,
      child: RepaintBoundary(
        key: boundary,
        child: const GoldenTestApp(
          disableAnimations: true,
          home: CampusScreen(),
        ),
      ),
    ));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('校园猫'));
    await tester.tap(find.text('校园猫'));
    await tester.pumpAndSettle();
    expect(find.text('你收藏的校园猫 #2有了新目击'), findsOneWidget);
    expect(find.text('2 条目击'), findsOneWidget);
    expect(find.text('昨天也见到了。'), findsOneWidget);
    await _capture(tester, boundary, 'app-feed');
    await tester.tap(find.text('校园猫 #2').first);
    await tester.pumpAndSettle();
    expect(find.text('目击时间线'), findsOneWidget);
    await _capture(tester, boundary, 'app-diary');
    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();
    expect(find.text('你收藏的校园猫 #2有了新目击'), findsNothing);
    await tester.tap(find.text('图鉴'));
    await tester.pumpAndSettle();
    expect(find.text('图鉴暂时无法加载'), findsOneWidget);
    failHome = false;
    await tester.tap(find.text('重试'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), '999');
    await tester.pump(const Duration(milliseconds: 330));
    expect(find.text('未找到匹配档案'), findsOneWidget);
    await tester.enterText(find.byType(TextField), '2');
    await tester.pump(const Duration(milliseconds: 330));
    FocusManager.instance.primaryFocus?.unfocus();
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('取消收藏 校园猫 #2'));
    await _awaitWidget(tester, find.byTooltip('收藏 校园猫 #2'));
    await tester.tap(find.byTooltip('收藏 校园猫 #2'));
    await _awaitWidget(tester, find.byTooltip('取消收藏 校园猫 #2'));
    expect(
        (await AppPreferencesStore.getInstance())
            .getStringList('campus_cats_bookmarks_u_20'),
        ['2']);
    await tester.tap(find.text('校园猫 #2'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('查看档案 ›'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('提供名字 / 补充资料'));
    await tester.pumpAndSettle();
    await tester.enterText(find.widgetWithText(TextField, '猫咪名称'), '图书馆大橘');
    await tester.tap(find.text('提交审核'));
    await tester.pumpAndSettle();
    expect(suggestions.length, 1);
    expect(suggestions.first['name'], '图书馆大橘');
    await tester.tap(find.text('我也遇见它了'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('拍照'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.text('仅用照片自带 GPS'));
    await tester.pumpAndSettle();
    expect(find.text('相机权限未开启，可从相册选图。'), findsOneWidget);
    if (!gps && shareLocation) {
      picker.allowCamera = true;
      AppPlatforms.currentOverrides = AppPlatform.ohos;
      await tester.tap(find.text('拍照'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      await tester.tap(find.text('定位并拍照'));
      await tester.pumpAndSettle();
      expect(find.textContaining('未授权位置'), findsOneWidget);
      await tester.tap(find.text('拍照'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      await tester.tap(find.text('定位并拍照'));
    } else {
      await tester.tap(find.text('从相册选图'));
    }
    await _awaitWidget(tester, find.text('同意并识别'));
    AppPlatforms.currentOverrides = null;
    expect(recognitions, 0);
    if (!gps && !shareLocation) {
      expect(
          tester
              .widget<FilledButton>(find.widgetWithText(FilledButton, '同意并识别'))
              .onPressed,
          isNull);
      await tester.pumpWidget(const SizedBox.shrink());
      return;
    }
    await tester.tap(find.text('同意并识别'));
    await _awaitWidget(tester, find.text('找到 2 只猫'));
    await tester.tap(find.text('猫咪 2'));
    await tester.pumpAndSettle();
    expect(find.text('猫咪 2 的相似档案'), findsOneWidget);
    await tester.tap(find.text('预览投稿'));
    await tester.pumpAndSettle();
    Finder submit(String label) => find.widgetWithText(FilledButton, label);
    expect(tester.widget<FilledButton>(submit('投稿')).onPressed, isNull);
    final pick1 = find.byTooltip('选择猫咪 1投稿');
    final pick2 = find.byTooltip('选择猫咪 2投稿');
    await tester.tap(pick2);
    await tester.pumpAndSettle();
    await tester.tap(find.bySemanticsLabel('放大猫咪 1').first);
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('关闭照片'));
    await tester.pumpAndSettle();
    expect(submit('投稿 · 1 张'), findsOneWidget);
    await tester.tap(pick1);
    await tester.pumpAndSettle();
    expect(submit('投稿 · 2 张'), findsOneWidget);
    await tester.tap(pick1);
    final note = find.widgetWithText(TextField, '刚刚遇到了什么？（选填）');
    await tester.enterText(note, '  在草地上打了一个滚。  ');
    FocusManager.instance.primaryFocus?.unfocus();
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('收起编辑页'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('预览投稿'));
    await tester.pumpAndSettle();
    expect(
        tester.widget<TextField>(note).controller!.text.trim(), '在草地上打了一个滚。');
    expect(submit('投稿 · 1 张'), findsOneWidget);
    final share = find.byType(SettingsSwitchRow);
    if (shareLocation) {
      await tester.ensureVisible(share);
      expect(tester.widget<SettingsSwitchRow>(share).value, false);
      await tester.tap(share);
      await tester.pumpAndSettle();
    }
    expect(requests, gps ? 0 : 3);
    await tester.ensureVisible(find.text('目击时间'));
    await tester.pumpAndSettle();
    final footerGap =
        tester.getTopLeft(find.text('审核后照片可用于辨认投票，归档后照片与观察公开。')).dy -
            tester.getBottomLeft(find.widgetWithText(ListTile, '目击时间')).dy;
    expect(footerGap, inInclusiveRange(24, 32));
    await _capture(tester, boundary, 'app-publication');
    tester.view.physicalSize = const Size(320, 680);
    tester.view.viewInsets = const FakeViewPadding(bottom: 250);
    addTearDown(tester.view.resetViewInsets);
    await tester.pumpAndSettle();
    final before = tester.getRect(submit('投稿 · 1 张'));
    expect(before.bottom, lessThanOrEqualTo(430));
    expect(before.bottom, greaterThan(380));
    await tester.drag(find.text('投稿照片'), const Offset(0, -130));
    await tester.pumpAndSettle();
    expect(tester.getRect(submit('投稿 · 1 张')), before);
    expect(tester.takeException(), isNull);
    await tester.tap(submit('投稿 · 1 张'));
    await tester.pumpAndSettle();
    expect(find.text('投稿暂时失败'), findsOneWidget);
    expect(submit('重试投稿 · 1 张'), findsOneWidget);
    tester.view.resetViewInsets();
    tester.view.physicalSize = const Size(390, 844);
    await tester.pumpAndSettle();
    await tester.tap(submit('重试投稿 · 1 张'));
    await tester.pumpAndSettle();
    expect(publications.map((item) => item['regions']), [
      [1],
      [1]
    ]);
    expect(publications.first['share_location'], shareLocation);
    expect(publications.first.containsKey('location'), false);
    expect(publications.first['observation'], '在草地上打了一个滚。');
    expect(publications.first, publications.last);
    expect(find.text('猫咪日记'), findsOneWidget);
    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('我的投稿'));
    await tester.pumpAndSettle();
    expect(find.text('管理员审核通过后将归档或发起待辨认投票'), findsOneWidget);
    expect(find.text('猫咪特征不清楚'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('清除搜索'));
    await tester.pumpAndSettle();
    ScaffoldMessenger.of(tester.element(find.byType(CampusCatsScreen)))
        .clearSnackBars();
    await tester.pumpAndSettle();
    await _capture(tester, boundary, 'app-atlas');
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
  }

  for (final (name, gps, share) in [
    ('照片拍摄地', true, true),
    ('可选当前位置', false, true),
    ('相册无地点不受理', false, false),
    ('校内不公开地点', true, false)
  ]) {
    testWidgets('校园猫浏览、选图和逐只投稿：$name',
        (tester) => exercisePublication(tester, gps, share));
  }

  testWidgets('当前账号没有收藏时丢弃旧全局收藏', (tester) async {
    AppPreferencesStore.setMockInitialValues({
      'campus_cats_bookmarks': ['2'],
    });
    final dio = Dio(BaseOptions(baseUrl: 'http://127.0.0.1:9/api'));
    final auth = _Auth(dio);
    addTearDown(auth.dispose);
    dio.interceptors.add(InterceptorsWrapper(onRequest: (options, handler) {
      final data = options.path.endsWith('/feed')
          ? {'sightings': [], 'next_after_id': 0}
          : {
              'cats': [_cat],
              'stats': {'cats': 1, 'pending': 0},
              'next_after_id': 0,
            };
      handler.resolve(
          Response(requestOptions: options, statusCode: 200, data: data));
    }));
    await tester.pumpWidget(ChangeNotifierProvider<AuthProvider>.value(
      value: auth,
      child: GoldenTestApp(home: CampusCatsScreen(dio: dio)),
    ));
    await tester.pumpAndSettle();
    await tester.tap(find.text('图鉴'));
    await tester.pumpAndSettle();
    expect(find.byTooltip('收藏 校园猫 #2'), findsOneWidget);
    await tester.tap(find.text('已收藏'));
    await tester.pumpAndSettle();
    expect(find.text('还没有收藏'), findsOneWidget);
    final prefs = await AppPreferencesStore.getInstance();
    expect(prefs.containsKey('campus_cats_bookmarks'), isFalse);
  });

  testWidgets('320dp 大字号深色下待辨认照片和在途请求按会话隔离', (tester) async {
    tester.view.physicalSize = const Size(320, 760);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final dio = Dio(BaseOptions(baseUrl: 'http://127.0.0.1:9/api'));
    final auth = _Auth(dio);
    addTearDown(auth.dispose);
    final latePhoto = Completer<Object>();
    final paths = <String>[];
    dio.interceptors.insert(0,
        InterceptorsWrapper(onRequest: (options, handler) async {
      final path = options.uri.path;
      paths.add(path);
      final data = switch (path) {
        '/cats/api/feed' => {'sightings': [], 'next_after_id': 0},
        '/cats/api/home' => {
            'cats': [],
            'stats': {'cats': 0, 'pending': 1},
            'next_after_id': 0
          },
        '/api/campus-cats/ballots' => auth.user?.id == 20
            ? {
                'ballots': [
                  {
                    'id': 8,
                    'expires_at': DateTime.now()
                        .add(const Duration(hours: 1))
                        .toIso8601String(),
                    'options': [
                      {'id': 8, 'name': '校园猫 #2', 'votes': 3, 'cat_id': 2}
                    ]
                  }
                ],
                'next_after_id': 0
              }
            : {'ballots': [], 'next_after_id': 0},
        '/api/campus-cats/ballots/8/photo' => await latePhoto.future,
        _ => throw StateError('意外请求 $path'),
      };
      handler.resolve(
          Response(requestOptions: options, statusCode: 200, data: data));
    }));
    auth.switchAccount(null);
    await tester.pumpWidget(ChangeNotifierProvider<AuthProvider>.value(
      value: auth,
      child: GoldenTestApp(
        themeMode: ThemeMode.dark,
        textScaler: const TextScaler.linear(1.3),
        disableAnimations: true,
        home: CampusCatsScreen(dio: dio),
      ),
    ));
    await tester.pumpAndSettle();
    await tester.tap(find.textContaining('待辨认'));
    await tester.pumpAndSettle();
    expect(find.text('登录后参与辨认'), findsOneWidget);
    expect(paths, isNot(contains('/api/campus-cats/ballots')));
    auth.switchAccount(20);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 150));
    expect(find.text('校园猫 #2'), findsOneWidget);
    auth.switchAccount(21);
    latePhoto.complete(image.encodeJpg(image.Image(width: 48, height: 48)));
    await tester.pumpAndSettle();
    expect(find.text('校园猫 #2'), findsNothing);
    expect(find.text('暂时没有待辨认照片'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
  });
}
