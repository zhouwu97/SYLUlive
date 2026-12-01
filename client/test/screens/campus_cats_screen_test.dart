import 'dart:async';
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
import 'package:shenliyuan/features/campus_cats/campus_cats_screen.dart';
import 'package:shenliyuan/models/user.dart';
import 'package:shenliyuan/platform/contracts/preferences_store.dart';
import 'package:shenliyuan/providers/auth_provider.dart';

import '../helpers/emoji_flow_qa.dart';
import '../helpers/golden_test_app.dart';
import '../helpers/mock_public_image_http.dart';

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
  Completer<XFile?>? pending;

  @override
  Future<XFile?> getImageFromSource({
    required ImageSource source,
    ImagePickerOptions options = const ImagePickerOptions(),
  }) async {
    if (source == ImageSource.camera) {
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

  testWidgets('校园猫浏览、选图和逐只投稿，失败保留选择并显示审核状态', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final boundary = GlobalKey();
    final sample = Platform.environment['CAMPUS_CATS_QA_PHOTO'];
    final photos = sample == null
        ? image.encodeJpg(image.Image(width: 170, height: 112))
        : File(sample).readAsBytesSync();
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

    final dio = Dio(BaseOptions(baseUrl: 'http://127.0.0.1:9/api'));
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
          'cat': _cat,
          'sightings': [
            {
              'id': 12,
              'observed_at': _seen,
              'photo_url': _photo,
              'thumbnail_url': _thumb,
            }
          ],
          'next_after_id': 0
        });
      }
      if (path.contains('/recognitions/')) {
        final stem = path.split('/')[4];
        final job = {
          'id': stem,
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
        child: GoldenTestApp(
          disableAnimations: true,
          home: CampusCatsScreen(dio: dio),
        ),
      ),
    ));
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
    await tester.tap(find.byTooltip('收藏 校园猫 #2'));
    await _awaitWidget(tester, find.byTooltip('取消收藏 校园猫 #2'));
    expect(
        (await AppPreferencesStore.getInstance())
            .getStringList('campus_cats_bookmarks_u_20'),
        ['2']);
    await tester.tap(find.text('校园猫 #2'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('提供名字 / 补充资料'));
    await tester.pumpAndSettle();
    await tester.enterText(
        find.widgetWithText(TextField, '猫咪名称'), '图书馆大橘');
    await tester.tap(find.text('提交审核'));
    await tester.pumpAndSettle();
    expect(suggestions.length, 1);
    expect(suggestions.first['name'], '图书馆大橘');
    await tester.tap(find.text('补一条目击'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('拍照'));
    await tester.pumpAndSettle();
    expect(find.text('相机权限未开启，可从相册选图。'), findsOneWidget);
    await tester.tap(find.text('从相册选图'));
    await _awaitWidget(tester, find.text('同意并识别'));
    expect(recognitions, 0);
    await tester.tap(find.text('同意并识别'));
    await _awaitWidget(tester, find.text('找到 2 只猫'));
    await tester.tap(find.text('猫咪 2'));
    await tester.pumpAndSettle();
    expect(find.text('猫咪 2 的相似档案'), findsOneWidget);
    await tester.tap(find.text('预览投稿'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(CheckboxListTile, '猫咪 2'));
    await tester.pumpAndSettle();
    expect(find.text('本次将提交 1 张裁剪图'), findsOneWidget);
    await _capture(tester, boundary, 'app-publication');
    await tester.tap(find.text('确认公开投稿'));
    await tester.pumpAndSettle();
    expect(find.text('投稿暂时失败'), findsOneWidget);
    expect(
        find.widgetWithText(CheckboxListTile, '猫咪 2').evaluate().single.widget,
        isA<CheckboxListTile>().having((tile) => tile.value, '已选择', true));
    await tester.tap(find.text('重试提交'));
    await tester.pumpAndSettle();
    expect(publications.map((item) => item['regions']), [
      [1],
      [1]
    ]);
    expect(publications.first, publications.last);
    expect(find.text('猫咪档案'), findsOneWidget);
    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();
    await tester.tap(find.text('我的投稿'));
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
    await tester.tap(find.text('待辨认'));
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
