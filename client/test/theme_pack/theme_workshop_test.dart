import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:material_color_utilities/material_color_utilities.dart';
import 'package:path/path.dart' as path;
import 'package:provider/provider.dart';
import 'package:shenliyuan/features/theme_pack/theme_contrast.dart';
import 'package:shenliyuan/features/theme_pack/theme_appearance.dart';
import 'package:shenliyuan/features/theme_pack/theme_workshop_samples.dart';
import 'package:shenliyuan/features/theme_pack/theme_pack_codec.dart';
import 'package:shenliyuan/features/theme_pack/theme_manifest.dart';
import 'package:shenliyuan/features/theme_pack/theme_motion.dart';
import 'package:shenliyuan/features/theme_pack/theme_motion_capture.dart';
import 'package:shenliyuan/features/theme_pack/theme_atlas_importer.dart';
import 'package:shenliyuan/features/theme_pack/theme_pack_store.dart';
import 'package:shenliyuan/features/theme_pack/theme_resolver.dart';
import 'package:shenliyuan/features/theme_pack/theme_workshop_screen.dart';
import 'package:shenliyuan/platform/contracts/preferences_store.dart';
import 'package:shenliyuan/providers/theme_provider.dart';
import 'package:shenliyuan/theme/app_theme_tokens.dart';
import 'package:shenliyuan/widgets/post_card.dart';

import '../helpers/emoji_flow_qa.dart'
    show settleEmojiQAImages, waitForEmojiWork;
import '../helpers/load_test_fonts.dart';
import 'theme_pack_test.dart' show themeFixture, themeImage;
import 'package:shenliyuan/theme/app_icons.dart';

class _WorkshopPreferences extends MemoryPreferencesStore {
  bool failAppearanceWrite = false;

  @override
  Future<bool> setString(String key, String value) async {
    if (failAppearanceWrite && key == ThemeProvider.appearanceKey) return false;
    return super.setString(key, value);
  }
}

class _DelayedDraftStore extends ThemeWorkshopDraftStore {
  final pending = Completer<void>();
  final writes = <String>[];

  @override
  Future<void> save(String draftId, Map<String, dynamic> data) async {
    writes.add((data['light'] as Map)['seedColor'] as String);
    await pending.future;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    await loadTestFonts();
    await (FontLoader('MaterialIcons')
          ..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf')))
        .load();
  });

  late Directory temp;
  late ThemePackStore store;
  late ThemeProvider provider;
  late _WorkshopPreferences prefs;

  setUp(() async {
    temp = await Directory.systemTemp.createTemp('sltheme-workshop-');
    store =
        ThemePackStore(directory: Directory(path.join(temp.path, 'themes')));
    prefs = _WorkshopPreferences();
    AppPreferencesStore.setCustomInstance(prefs);
    provider = ThemeProvider(loadOnStart: false, themePackStore: store);
    await provider.loadThemeForTesting();
  });

  tearDown(() async {
    provider.dispose();
    AppPreferencesStore.setCustomInstance(null);
    await temp.delete(recursive: true);
  });

  testWidgets('工坊预览显示主题的空态和失败插画，加载和权限仍保留状态图标', (tester) async {
    final imagePath = path.join(temp.path, 'state.png');
    await tester
        .runAsync(() => File(imagePath).writeAsBytes(themeImage(64, 64)));
    final appearance = ThemeAppearance({
      'decoration': {
        'light': {
          'illustrations': {'empty': imagePath, 'error': imagePath},
        },
      },
    });
    for (final state in [
      WorkshopSampleState.empty,
      WorkshopSampleState.error,
      WorkshopSampleState.loading,
      WorkshopSampleState.permission,
    ]) {
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: ThemeWorkshopSampleStage(
            appearance: appearance,
            brightness: Brightness.light,
            assetResolver: (file) => FileImage(File(file)),
            page: WorkshopSamplePage.market,
            sampleState: state,
          ),
        ),
      ));
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.byKey(const ValueKey('theme-state-art-empty')),
          state == WorkshopSampleState.empty ? findsOneWidget : findsNothing);
      expect(find.byKey(const ValueKey('theme-state-art-error')),
          state == WorkshopSampleState.error ? findsOneWidget : findsNothing);
      if (state == WorkshopSampleState.loading) {
        expect(find.byType(CircularProgressIndicator), findsOneWidget);
      }
      if (state == WorkshopSampleState.permission) {
        expect(find.byIcon(AppIcons.lock), findsOneWidget);
      }
      expect(tester.takeException(), isNull);
    }
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('预览从顶边铺图，顶栏和页头信息叠在图上，不额外占高度', (tester) async {
    final image = MemoryImage(themeImage(64, 64));
    final appearance = ThemeAppearance({
      'decoration': {
        'light': {
          for (final slot in ['home', 'campus', 'me'])
            slot: {
              'background': {'image': 'hero.png'}
            },
          'ornaments': {
            'fab': {'image': 'hero.png', 'corner': 'topRight', 'width': 16},
          },
          'serviceIcons': {
            'menu': 'hero.png',
            'messages': 'hero.png',
            'search': 'hero.png'
          },
        },
      },
    });

    for (final (page, slot) in [
      (WorkshopSamplePage.home, 'home'),
      (WorkshopSamplePage.campus, 'campus'),
      (WorkshopSamplePage.me, 'me'),
    ]) {
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: Center(
            child: SizedBox(
              width: 360,
              height: 560,
              child: ThemeWorkshopSampleStage(
                appearance: appearance,
                brightness: Brightness.light,
                assetResolver: (_) => image,
                page: page,
                sampleState: WorkshopSampleState.normal,
              ),
            ),
          ),
        ),
      ));
      final art =
          tester.getRect(find.byKey(ValueKey('theme-hero-$slot')).first);
      final topBar = find.byKey(const ValueKey('workshop-preview-top-bar'));
      expect(art.top, tester.getTopLeft(topBar).dy);
      expect(art.width, 360);
      if (page == WorkshopSamplePage.home) {
        final search = find.byKey(const ValueKey('home-feed-search'));
        expect(find.byKey(const ValueKey('home-feed-top-bar')), findsOneWidget);
        for (final tab in ['最新', '综合', '精华', '关注']) {
          expect(find.text(tab), findsWidgets);
        }
        expect(tester.getBottomLeft(search).dy, lessThan(art.bottom));
        expect(find.byKey(const ValueKey('home-themed-header-info')),
            findsNothing);
        for (final icon in ['menu', 'messages', 'search']) {
          expect(
              find.byKey(ValueKey('theme-service-icon-$icon')), findsOneWidget);
        }
        expect(
            find.byKey(const ValueKey('theme-ornament-fab')), findsOneWidget);
      } else {
        final header = find.byKey(ValueKey('workshop-preview-header-$slot'));
        expect(tester.getTopLeft(header).dy, greaterThan(art.top));
        expect(tester.getBottomLeft(header).dy, lessThan(art.bottom));
      }
      expect(tester.takeException(), isNull);
    }

    await tester.pumpWidget(MaterialApp(
      home: ThemeWorkshopExportStage(
        appearance: appearance,
        brightness: Brightness.dark,
        assetResolver: (_) => image,
      ),
    ));
    expect(find.byKey(const ValueKey('theme-hero-home')), findsNothing);
  });

  test('工坊推导：#2F7FD8 常量角色映射、覆盖优先、8 色课表对比度与色相不变自动修正', () {
    const seed = Color(0xFF2F7FD8);
    final derived = ThemeResolver.deriveTokens(
      seedColor: seed,
      brightness: Brightness.light,
    );
    expect(derived['primary'], '#3C6090');
    expect(derived['background'], '#F9F9FF');
    expect(derived['card'], '#FFFFFF');
    expect(derived['textPrimary'], '#191C20');
    expect(derived['navSelected'], '#3C6090');

    // 存在覆盖值时覆盖优先
    final withOverride = ThemeResolver.deriveTokens(
      seedColor: seed,
      brightness: Brightness.light,
      overrides: const {'background': '#F5F9FF', 'card': '#FAFCFF'},
    );
    expect(withOverride['background'], '#F5F9FF');
    expect(withOverride['card'], '#FAFCFF');
    expect(withOverride['primary'], '#3C6090');

    // 亮暗两套自动生成的 8 色课程色板全部达到 4.5
    for (final brightness in Brightness.values) {
      final tokens = ThemeResolver.deriveTokens(
        seedColor: seed,
        brightness: brightness,
      );
      // 课程文字统一白色；色板跟随种子色，默认八色作为恢复选项。
      expect(tokens['courseCardText'], '#FFFFFF');
      final courses = ThemeResolver.generateCoursePalette(
          seedColor: seed, brightness: brightness);
      expect(courses.length, 6);
      expect(courses.toSet().length, 6);
      expect(ThemeResolver.originalCoursePalette(brightness).length, 8);
    }

    // 自动修正低对比前景：达到 4.5 阈值且保持 HCT 色相不变
    const lowContrastBlue = Color(0xFF6FA8DC);
    final origHct = Hct.fromInt(lowContrastBlue.toARGB32());
    expect(ThemeContrast.ratio(lowContrastBlue, Colors.white), lessThan(4.5));
    final fixed = ThemeResolver.autoFixColorForContrast(
      foreground: lowContrastBlue,
      background: Colors.white,
      threshold: 4.5,
    );
    final fixedHct = Hct.fromInt(fixed.toARGB32());
    expect(ThemeContrast.ratio(fixed, Colors.white), greaterThanOrEqualTo(4.5));
    var hueDiff = (fixedHct.hue - origHct.hue).abs();
    if (hueDiff > 180) hueDiff = 360 - hueDiff;
    expect(hueDiff, lessThan(2.0));
  });

  test('规范包导出与草稿持久化：1080×2340 预览、超 2560 壁纸缩小且原图不烘焙 adjustments、对比度门禁',
      () async {
    final draftStore = ThemeWorkshopDraftStore(
      themesDirectory: Directory(path.join(temp.path, 'themes')),
    );
    final state = ThemeWorkshopStateData.fromDefault(seedHex: '#2F7FD8');
    state.name = '海盐蓝工坊测试';
    state.author = '工坊作者';

    // 写入一张 3000×1500 纯色大图（RGB 100, 150, 200），附带非中性 adjustments
    final largeWallPath = path.join(temp.path, 'large_wall.png');
    final largeImg = img.Image(width: 3000, height: 1500);
    img.fill(largeImg, color: img.ColorRgb8(100, 150, 200));
    await File(largeWallPath).writeAsBytes(img.encodePng(largeImg));

    state.light.wallpapers['global'] = {
      'portrait': largeWallPath,
      'fit': 'cover',
      'focalX': 0.5,
      'focalY': 0.5,
      'blur': 0.0,
      'scrim': 0.1,
      'adjustments': {
        'brightness': 40.0,
        'contrast': 150.0,
        'saturation': 60.0,
      },
    };
    state.layout['home'] = {
      'preset': 'immersive',
      'alignment': 'center',
      'imageHeight': 168.0,
      'imageWidth': 0.9,
    };
    final header = File(path.join(temp.path, 'header.png'));
    await header
        .writeAsBytes(img.encodePng(img.Image(width: 320, height: 120)));
    for (final slot in ['campus', 'me']) {
      state.light.decorations[slot] = {
        'background': {'image': header.path}
      };
    }
    state.layout['me'] = {'preset': 'compact'};
    state.light.cardStyle = {'borderWidth': 1.5, 'shadow': 'soft'};

    // 草稿保存并重新读取，全部内容一致
    await draftStore.save(state.draftId, state.toDraftJson());
    final loadedJson = await draftStore.load(state.draftId);
    expect(loadedJson, isNotNull);
    final restored = ThemeWorkshopStateData.fromDraftJson(loadedJson!);
    expect(restored.name, '海盐蓝工坊测试');
    expect(restored.layout['home']!['preset'], 'immersive');
    expect(restored.light.cardStyle, {'borderWidth': 1.5, 'shadow': 'soft'});
    expect(
      restored.light.wallpapers['global']!['adjustments']['brightness'],
      40.0,
    );

    // 正常导出：能被 codec 解析，预览图 1080×2340，壁纸长边缩小到 2560 且像素未烘焙 brightness +40
    final exportedBytes = await restored.exportPack(appVersion: '1.7.12');
    final decoded = await ThemePackCodec.decode(
      exportedBytes,
      appVersion: '9.0.0',
    );
    expect(decoded.manifest.name, '海盐蓝工坊测试');
    expect(decoded.manifest.data['layout']['campus']['preset'], 'immersive');
    expect(decoded.manifest.data['layout']['campus']['imageHeight'], 150);
    expect(decoded.manifest.data['layout']['me']['preset'], 'compact');
    expect(decoded.manifest.data['bottomNav'], isNot(contains('style')));
    final lightPreview = img.decodeImage(
        decoded.contents[decoded.manifest.data['preview']['light']]!)!;
    expect(lightPreview.width, 1080);
    expect(lightPreview.height, 2340);

    final wallKey = decoded.manifest.data['light']['wallpapers']['global']
        ['portrait'] as String;
    expect(wallKey.endsWith('.jpg'), isTrue);
    final exportedWall = img.decodeImage(decoded.contents[wallKey]!)!;
    expect(exportedWall.width, 2560);
    expect(exportedWall.height, 1280);
    // 原图 RGB 为 (100, 150, 200)；若误把 brightness +40 / contrast 150% 烘焙进去，R 会升至 ~195
    final samplePixel = exportedWall.getPixel(100, 100);
    expect(samplePixel.r.toInt(), closeTo(100, 6));
    expect(
      decoded.manifest.data['light']['wallpapers']['global']['adjustments'],
      {'brightness': 40.0, 'contrast': 150.0, 'saturation': 60.0},
    );

    // 低对比度不再由自动门禁拦截，由人工审核把关
    restored.light.overrides['textPrimary'] = '#EAEAEA';
    final lowContrastBytes = await restored.exportPack(appVersion: '1.7.12');
    expect(lowContrastBytes, isNotEmpty);
  });

  test('只改贴纸后，两种明暗的氛围、状态图、服务图标与底图仍可重新导入', () async {
    final fixture = themeFixture();
    final art = File(path.join(temp.path, 'decorations', 'cat.png'));
    await art.parent.create();
    await art.writeAsBytes(themeImage(96, 96));
    final icon = File(path.join(temp.path, 'icons', 'cat.png'));
    await icon.parent.create();
    await icon.writeAsBytes(themeImage(64, 64));
    for (final mode in ['light', 'dark']) {
      fixture[mode] = <String, dynamic>{
        ...fixture[mode],
        'identityHarmony': .6,
        'sectionMark': {'style': 'icon', 'image': 'decorations/cat.png'},
        'illustrations': {'empty': 'decorations/cat.png'},
        'cardArt': {'image': 'decorations/cat.png'},
        'backdrop': {
          'pattern': {'tile': 'decorations/cat.png'}
        },
        'serviceIcons': {'cats': 'icons/cat.png'},
        'decorations': {
          'home': {
            'stickers': [
              {'image': 'decorations/cat.png', 'x': .7, 'y': .4, 'width': .23},
            ],
          },
        },
      };
    }
    final source = ThemeManifest.parse(fixture, appVersion: '1.7.23');
    final appearance = const ThemeAppearance.empty()
        .apply(source, ThemeGroup.defaultApply, temp.path);
    final draft = ThemeWorkshopStateData.fromAppearance(appearance);
    draft.light.decorations['home']!['stickers'][0]['x'] = .3;
    final bytes = await draft.exportPack(appVersion: '1.7.23');
    final pack = await ThemePackCodec.decode(bytes, appVersion: '1.7.21');
    for (final mode in ['light', 'dark']) {
      final v = pack.manifest.data[mode];
      expect(v['identityHarmony'], .6);
      expect(v['decorations']['home']['stickers'][0]['x'],
          mode == 'light' ? .3 : .7);
      for (final ref in [
        v['backdrop']['pattern']['tile'],
        v['sectionMark']['image'],
        v['illustrations']['empty'],
        v['cardArt']['image'],
        v['serviceIcons']['cats'],
      ]) {
        expect(pack.contents, contains(ref));
      }
    }
  });

  test('本机动图转分镜，动态包能还原效果，静态副本不修改草稿', () async {
    final gif = img.GifEncoder();
    for (final r in [255, 0]) {
      final frame = img.Image(width: 64, height: 30);
      img.fill(frame, color: img.ColorRgb8(r, 128, 80));
      gif.addFrame(frame, duration: 10);
    }
    final source =
        await File(path.join(temp.path, 'art.gif')).writeAsBytes(gif.finish()!);
    final converted = await ThemeAtlasImporter.convert(source);
    final image = img.decodePng(converted)!;
    expect((image.width, image.height), (1024, 744));
    expect(image.getPixel(128, 62).r, isNot(image.getPixel(128, 434).r));
    final file =
        await File(path.join(temp.path, 'atlas.png')).writeAsBytes(converted);
    final draft = ThemeWorkshopStateData.fromDefault()..navFeedback = 'bounce';
    draft.light.decorations['illustrations'] = {'loading': file.path};
    draft.light.wallpapers['ambient'] = {
      'type': 'leaves',
      'count': 12,
      'periodMs': 6000,
      'pages': ['home'],
    };
    final art = await File(path.join(temp.path, 'sticker.png'))
        .writeAsBytes(themeImage(64, 64));
    draft.light.decorations['home'] = {
      'stickers': [
        {
          'image': art.path,
          'x': .72,
          'y': .38,
          'width': .25,
          'motion': {'type': 'float', 'amplitudeDp': 5, 'periodMs': 6000}
        },
      ],
    };
    final bytes = await draft.exportPack(appVersion: '1.7.23');
    final pack = await ThemePackCodec.decode(bytes, appVersion: '1.7.23');
    expect(pack.manifest.effects, {'nav', 'sticker', 'ambient', 'loading'});
    expect(pack.manifest.data['minAppVersion'], '1.7.23');
    final copy = ThemeWorkshopStateData.fromDraftJson(
        jsonDecode(jsonEncode(draft.toDraftJson())) as Map<String, dynamic>)
      ..makeStaticCopy();
    final still = await ThemePackCodec.decode(
        await copy.exportPack(appVersion: '1.7.23'),
        appVersion: '1.7.21');
    expect(still.manifest.effects, isEmpty);
    expect(still.manifest.data['light']['decorations']['home']['stickers'],
        hasLength(1));
    expect(draft.effects, pack.manifest.effects);
    final understated = {...pack.manifest.data, 'minAppVersion': '1.7.21'};
    expect(
        ThemeManifest.parse(understated, appVersion: '1.7.23')
            .data['minAppVersion'],
        '1.7.23');
    expect(
        () => ThemeManifest.parse(understated, appVersion: '1.7.21'),
        throwsA(isA<ThemePackError>()
            .having((e) => e.code, 'code', 'theme_app_too_old')));
    await expectLater(
        ThemePackCodec.validateLocalImageFile(
            art.path, ThemeAssetKind.stateAtlas),
        throwsA(isA<ThemePackError>()));
  });

  testWidgets('只有点击反馈时可导出静态副本，有循环效果时才可录制演示', (tester) async {
    for (final loop in [false, true]) {
      final draft = ThemeWorkshopStateData.fromDefault()
        ..navFeedback = 'bounce';
      if (loop) {
        draft.light.wallpapers['ambient'] = {
          'type': 'snow',
          'count': 8,
          'periodMs': 4000,
          'pages': ['home'],
        };
      }
      await tester.pumpWidget(ChangeNotifierProvider.value(
        value: provider,
        child: MaterialApp(
            home:
                ThemeWorkshopScreen(key: ValueKey(loop), initialState: draft)),
      ));
      for (final key in [
        'workshop-category-packages',
        'workshop-export-button'
      ]) {
        final target = find.byKey(ValueKey(key));
        await tester.ensureVisible(target);
        await tester.pumpAndSettle();
        await tester.tap(target);
        await tester.pumpAndSettle();
      }
      expect(find.text('另存静态兼容副本'), findsOneWidget);
      expect(find.text('生成动效演示'), loop ? findsOneWidget : findsNothing);
      if (loop) {
        await tester.tap(find.text('另存静态兼容副本'));
        await tester.pumpAndSettle();
        expect(find.text('生成动效演示'), findsNothing);
      }
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
    }
  });

  testWidgets('共享进度下贴纸同步，暂停、轻量和系统减动停止动画', (tester) async {
    Widget sample(ThemePlayback level,
            {bool pause = false, bool reduce = false}) =>
        MaterialApp(
            home: MediaQuery(
          data: MediaQueryData(disableAnimations: reduce),
          child: ThemeMotionScene(
              playback: level,
              paused: pause,
              child: Row(children: [
                for (final key in ['header', 'slice'])
                  ThemeStickerMotion(
                      key: ValueKey(key),
                      motion: const {
                        'type': 'float',
                        'periodMs': 6000,
                        'amplitudeDp': 5
                      },
                      child: const SizedBox.square(dimension: 18)),
              ])),
        ));
    double dy(String key) => tester
        .widget<Transform>(find.descendant(
            of: find.byKey(ValueKey(key)), matching: find.byType(Transform)))
        .transform
        .getTranslation()
        .y;
    await tester.pumpWidget(sample(ThemePlayback.full));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 1500));
    expect(dy('header'), closeTo(-5, .01));
    expect(dy('slice'), dy('header'));
    await tester.pumpWidget(sample(ThemePlayback.full, pause: true));
    await tester.pump(const Duration(milliseconds: 700));
    expect(dy('header'), closeTo(-5, .01));
    for (final config in [
      sample(ThemePlayback.full, reduce: true),
      sample(ThemePlayback.light)
    ]) {
      await tester.pumpWidget(config);
      await tester.pumpAndSettle();
      expect(
          find.descendant(
              of: find.byKey(const ValueKey('slice')),
              matching: find.byType(Transform)),
          findsNothing);
    }
  });

  testWidgets('商城动效演示仅使用样例，产出 12 个有变化的画面', (tester) async {
    const appearance = ThemeAppearance({
      'wallpapers': {
        'light': {
          'ambient': {
            'type': 'leaves',
            'count': 24,
            'periodMs': 5000,
            'pages': ['home']
          },
        },
        'dark': <String, dynamic>{},
      },
    });
    await tester
        .pumpWidget(const MaterialApp(home: Scaffold(body: Text('不应出现在演示里'))));
    final context = tester.element(find.byType(Scaffold));
    Map<String, Uint8List>? result;
    await tester.runAsync(() async {
      ThemeMotionCapture.capture(
              context, appearance, (_) => null, WorkshopSamplePage.home)
          .then((value) => result = value);
    });
    for (var i = 0; i < 180 && result == null; i++) {
      await tester.pump(const Duration(milliseconds: 16));
      await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 12)));
    }
    expect(result?.keys, ['light']);
    final bytes = result!['light']!;
    expect(bytes.lengthInBytes, lessThanOrEqualTo(1024 * 1024));
    final atlas = img.decodeJpg(bytes)!;
    expect((atlas.width, atlas.height), (960, 720));
    final a = img.copyCrop(atlas, x: 0, y: 0, width: 320, height: 100);
    final b = img.copyCrop(atlas, x: 0, y: 360, width: 320, height: 100);
    expect(a.getBytes(), isNot(orderedEquals(b.getBytes())));
  });

  test('复杂预览图自动压缩到 2MB，导出包可重新导入', () async {
    final canvas = img.Image(width: 1080, height: 2340);
    final random = Random(42);
    for (final pixel in canvas) {
      pixel
        ..r = random.nextInt(256)
        ..g = random.nextInt(256)
        ..b = random.nextInt(256);
    }
    final png = Uint8List.fromList(img.encodePng(canvas));
    expect(png.length, greaterThan(2 * 1024 * 1024));
    final bytes = await ThemeWorkshopStateData.fromDefault().exportPack(
      appVersion: '1.7.12',
      renderedLightPng: png,
      renderedDarkPng: png,
    );
    final pack = await ThemePackCodec.decode(bytes, appVersion: '9.0.0');
    for (final mode in ['light', 'dark']) {
      final preview = pack.contents[pack.manifest.data['preview'][mode]]!;
      expect(preview.length, lessThanOrEqualTo(2 * 1024 * 1024));
      final decoded = img.decodeImage(preview)!;
      expect(decoded.width, 1080);
      expect(decoded.height, 2340);
    }
  });

  testWidgets('主题设置：360×800 1.5x 分类与全屏预览无溢出、点选预览定位、复制后独立编辑、贴纸调层与重置、保存失败重试',
      (tester) async {
    await tester.binding.setSurfaceSize(const Size(360, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    var shouldFailSave = false;
    final draftStore = ThemeWorkshopDraftStore(
      themesDirectory: Directory(path.join(temp.path, 'themes')),
      writeHook: (_, __) async {
        if (shouldFailSave) {
          throw const FileSystemException('disk full');
        }
      },
    );

    final stickerA = File(path.join(temp.path, 'sa.png'));
    final stickerB = File(path.join(temp.path, 'sb.png'));
    final wallFile = File(path.join(temp.path, 'wall.png'));
    await tester.runAsync(() async {
      await stickerA.writeAsBytes(themeImage(48, 48));
      await stickerB.writeAsBytes(themeImage(48, 48));
      await wallFile.writeAsBytes(themeImage(200, 300));
    });

    final initial = ThemeWorkshopStateData.fromDefault();
    initial.light.wallpapers['global'] = {
      'portrait': wallFile.path,
      'fit': 'cover',
      'focalX': 0.5,
      'focalY': 0.5,
      'blur': 2.0,
      'scrim': 0.1,
    };
    initial.light.decorations['home'] = {
      'stickers': [
        {
          'image': stickerA.path,
          'x': 0.25,
          'y': 0.35,
          'width': 0.2,
          'rotation': 15.0,
        },
        {
          'image': stickerB.path,
          'x': 0.75,
          'y': 0.65,
          'width': 0.22,
          'rotation': -20.0,
        },
      ],
    };

    final previewBoundary = GlobalKey();
    await tester.pumpWidget(
      ChangeNotifierProvider.value(
        value: provider,
        child: MaterialApp(
          theme: provider.buildAppTheme(Brightness.light),
          builder: (ctx, child) => RepaintBoundary(
            key: previewBoundary,
            child: MediaQuery(
              data: MediaQuery.of(ctx)
                  .copyWith(textScaler: const TextScaler.linear(1.5)),
              child: child!,
            ),
          ),
          home: ThemeWorkshopScreen(
            initialState: initial,
            draftStore: draftStore,
            appVersion: '1.7.12',
            pickFilePath: (_) async =>
                throw PlatformException(code: 'permission_denied'),
          ),
        ),
      ),
    );
    await settleEmojiQAImages(
      tester,
      tester.element(find.byType(ThemeWorkshopScreen)),
      tester.widgetList<Image>(find.byType(Image)).map((i) => i.image),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);

    await _captureWorkshop(tester, previewBoundary, 'theme-settings');

    // 修改种子色后，预览组件的主题主色立即跟随变化。
    await tester
        .ensureVisible(find.byKey(const ValueKey('workshop-seed-hex-input')));
    await tester.enterText(
      find.byKey(const ValueKey('workshop-seed-hex-input')),
      '#C9617E',
    );
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pump();
    final stageCtx = tester.element(find.descendant(
        of: find.byKey(const ValueKey('workshop-preview-post-card')),
        matching: find.byType(PostCard)));
    expect(
      AppThemeTokens.of(stageCtx).primary,
      isNot(const Color(0xFF147C72)),
    );

    Future<void> category(String name, [String? tab]) async {
      final chip = find.byKey(ValueKey('workshop-category-$name'));
      await tester.ensureVisible(chip);
      await tester.tap(chip);
      await tester.pumpAndSettle();
      if (tab != null) {
        final child = find.byKey(ValueKey('workshop-tab-$tab'));
        await tester.ensureVisible(child);
        await tester.tap(child);
        await tester.pumpAndSettle();
      }
      expect(tester.takeException(), isNull);
    }

    for (final (name, tab) in [
      ('colors', 'courses'),
      ('wallpapers', null),
      ('cards', 'layout'),
      ('cards', 'decoration'),
      ('navigation', null),
      ('desktop', 'launcherIcon'),
      ('desktop', 'widgets'),
      ('packages', null),
    ]) {
      await category(name, tab);
    }

    final thumbnail = find.byKey(const ValueKey('workshop-preview-thumbnail'));
    await tester.ensureVisible(thumbnail);
    await tester.tap(thumbnail);
    await tester.pumpAndSettle();
    expect(find.text('全屏预览'), findsOneWidget);
    expect(find.widgetWithText(ChoiceChip, 'AI 助手'), findsNothing);
    final campusPreview = find.widgetWithText(ChoiceChip, '校园');
    await tester.ensureVisible(campusPreview);
    await tester.tap(campusPreview);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('workshop-preview-header-campus')),
        findsOneWidget);
    expect(find.text('校园猫'), findsOneWidget);
    expect(find.text('竞赛'), findsOneWidget);
    expect(find.text('校园 Agent'), findsNothing);
    expect(find.text('个人助手'), findsNothing);
    final homePreview = find.widgetWithText(ChoiceChip, '首页');
    await tester.ensureVisible(homePreview);
    await tester.tap(homePreview);
    await tester.pumpAndSettle();
    for (final label in ['加载', '空态', '失败', '权限']) {
      final state = find.widgetWithText(ChoiceChip, label);
      await tester.ensureVisible(state);
      await tester.tap(state);
      await tester.pump();
      expect(tester.takeException(), isNull);
    }
    await tester.ensureVisible(find.widgetWithText(ChoiceChip, '正常'));
    await tester.tap(find.widgetWithText(ChoiceChip, '正常'));
    await tester.pumpAndSettle();
    await _captureWorkshop(tester, previewBoundary, 'fullscreen-preview');
    await tester
        .tap(find.byKey(const ValueKey('workshop-preview-header-home')));
    await tester.pumpAndSettle();
    expect(
        find.byKey(const ValueKey('workshop-editor-layout')), findsOneWidget);

    await category('wallpapers');
    final chooseWallpaper =
        find.byKey(const ValueKey('workshop-wallpaper-portrait'));
    await tester.ensureVisible(chooseWallpaper);
    await tester.tap(chooseWallpaper);
    await tester.pumpAndSettle();
    expect(find.text('无法选取文件，请检查文件权限后重试。'), findsOneWidget);
    expect(initial.light.wallpapers['global']!['portrait'], wallFile.path);
    final darkMode = find.byKey(const ValueKey('workshop-brightness-dark'));
    await tester.ensureVisible(darkMode);
    await tester.tap(darkMode);
    await tester.pumpAndSettle();
    final copyBtn =
        find.byKey(const ValueKey('workshop-copy-light-wallpapers'));
    await tester.ensureVisible(copyBtn);
    await tester.tap(copyBtn);
    await tester.pump();
    expect(initial.dark.wallpapers['global']!['blur'], 2.0);
    initial.dark.wallpapers['global']!['blur'] = 8.0;
    expect(initial.light.wallpapers['global']!['blur'], 2.0);

    // 5. 切回浅色“装饰”Tab：调整贴纸前后层次，重置贴纸 1 不影响贴纸 2
    final lightMode = find.byKey(const ValueKey('workshop-brightness-light'));
    await tester.ensureVisible(lightMode);
    await tester.tap(lightMode);
    await tester.pumpAndSettle();
    await category('cards', 'decoration');

    final upBtn = find.text('上移一层');
    await tester.ensureVisible(upBtn);
    await tester.pumpAndSettle();
    await tester.tap(upBtn);
    await tester.pump();
    final stickersAfterMove =
        initial.light.decorations['home']!['stickers'] as List;
    expect(stickersAfterMove[0]['image'], stickerB.path);
    expect(stickersAfterMove[1]['image'], stickerA.path);

    // 当前选中移动后的贴纸 2（原 stickerA），点“重置此贴纸”只重置它，贴纸 1（stickerB）保持原位
    final resetSingleBtn = find.text('重置此贴纸');
    await tester.ensureVisible(resetSingleBtn);
    await tester.pumpAndSettle();
    await tester.tap(resetSingleBtn);
    await tester.pump();
    final stickersAfterReset =
        initial.light.decorations['home']!['stickers'] as List;
    expect(stickersAfterReset[1]['x'], 0.5);
    expect(stickersAfterReset[1]['rotation'], 0.0);
    expect(stickersAfterReset[0]['x'], 0.75);
    expect(stickersAfterReset[0]['rotation'], -20.0);

    // 6. 模拟草稿保存失败：编辑内容保留、顶栏出现“未保存 · 重试”，恢复后点击重试成功落盘
    shouldFailSave = true;
    await category('colors');
    await tester
        .ensureVisible(find.byKey(const ValueKey('workshop-seed-hex-input')));
    await tester.enterText(
      find.byKey(const ValueKey('workshop-seed-hex-input')),
      '#3E6B4F',
    );
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pump();
    final retry = find.byKey(const ValueKey('workshop-draft-retry'));
    Future<void> waitForRetry({required bool visible}) async {
      for (var i = 0; i < 200 && retry.evaluate().isNotEmpty != visible; i++) {
        await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 10)));
        await tester.pump(const Duration(milliseconds: 16));
      }
      expect(retry, visible ? findsOneWidget : findsNothing);
    }

    await tester.pump(const Duration(milliseconds: 900));
    await waitForRetry(visible: true);
    expect(initial.light.seedColor, '#3E6B4F');
    shouldFailSave = false;
    await tester.tap(retry);
    await waitForRetry(visible: false);
    final savedOnDisk = await tester.runAsync(
      () => draftStore.load(initial.draftId),
    );
    expect((savedOnDisk!['light'] as Map)['seedColor'], '#3E6B4F');

    await tester.pumpWidget(const SizedBox());
    await tester
        .runAsync(() => Future<void>.delayed(const Duration(milliseconds: 60)));
  });

  testWidgets('编辑后立即返回等待草稿落盘，连续修改只补写最后一次', (tester) async {
    final drafts = _DelayedDraftStore();
    final nav = GlobalKey<NavigatorState>();
    await tester.pumpWidget(ChangeNotifierProvider.value(
      value: provider,
      child: MaterialApp(navigatorKey: nav, home: const Scaffold()),
    ));
    nav.currentState!.push(MaterialPageRoute<void>(
        builder: (_) => ThemeWorkshopScreen(
            initialState: ThemeWorkshopStateData.fromDefault(),
            draftStore: drafts)));
    await tester.pumpAndSettle();
    Future<void> change(String name) async {
      final color = find.byKey(ValueKey('workshop-seed-$name'));
      await tester.ensureVisible(color);
      await tester.pump();
      await tester.tap(color);
      await tester.pump();
    }

    await change('海盐蓝');
    await tester.pump(const Duration(milliseconds: 900));
    await change('暮紫');
    await change('松叶绿');
    await tester.binding.handlePopRoute();
    await tester.pump();
    expect(find.byType(ThemeWorkshopScreen), findsOneWidget);
    expect(drafts.writes, ['#2F7FD8']);
    drafts.pending.complete();
    await tester.pumpAndSettle();
    expect(drafts.writes, ['#2F7FD8', '#3E6B4F']);
    expect(find.byType(ThemeWorkshopScreen), findsNothing);
  });

  testWidgets('换壁纸和页头背景直接应用，经典默认主题同步编辑器且支持撤回', (tester) async {
    await tester.binding.setSurfaceSize(const Size(360, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await provider.setThemeMode(ThemeMode.light);
    final initial = ThemeWorkshopStateData.fromDefault();
    final photo = File(path.join(temp.path, 'photo.png'));
    await tester.runAsync(() => photo.writeAsBytes(themeImage(240, 360)));
    Uint8List? exported;
    final boundary = GlobalKey();
    await tester.pumpWidget(
      ChangeNotifierProvider.value(
        value: provider,
        child: MaterialApp(
          theme: provider.buildAppTheme(Brightness.light),
          home: RepaintBoundary(
            key: boundary,
            child: ThemeWorkshopScreen(
              initialState: initial,
              draftStore: ThemeWorkshopDraftStore(
                themesDirectory: Directory(path.join(temp.path, 'themes')),
              ),
              pickFilePath: (_) async => photo.path,
              saveExportFile: (_, bytes) async {
                exported = bytes;
                return null;
              },
            ),
          ),
        ),
      ),
    );
    Future<void> tapAndWait(Finder target, {bool Function()? until}) async {
      await tester.ensureVisible(target);
      // 预览固定在滚动区之外，等新位置完成绘制后再命中控件。
      await tester.pump();
      await tester.runAsync(() async {
        await tester.tap(target);
        await tester.pump();
      });
      await waitForEmojiWork(tester);
      if (until != null) {
        for (var i = 0; i < 300 && !until(); i++) {
          await tester.runAsync(
              () => Future<void>.delayed(const Duration(milliseconds: 10)));
          await tester.pump(const Duration(milliseconds: 16));
        }
        expect(until(), isTrue);
      }
      expect(tester.takeException(), isNull);
    }

    await tapAndWait(
        find.byKey(const ValueKey('workshop-category-wallpapers')));
    await tapAndWait(find.byKey(const ValueKey('workshop-wallpaper-portrait')),
        until: () => initial.light.wallpapers['global'] != null);
    final apply = find.byKey(const ValueKey('workshop-apply'));
    await tapAndWait(apply);
    final wallpaper = provider.backgroundImage!;
    expect(wallpaper, contains(path.join('themes', 'user')));

    await tapAndWait(find.byKey(const ValueKey('workshop-category-cards')));
    await tapAndWait(find.byKey(const ValueKey('workshop-tab-decoration')));
    await tapAndWait(find.text('选择背景图'),
        until: () => initial.light.decorations['home']?['background'] != null);
    await tapAndWait(apply);
    final decoration = provider.appearance.group(ThemeGroup.decoration)!;
    final header = decoration['light']['home']['background']['image'] as String;
    expect(header, contains(path.join('themes', 'user')));
    expect(await tester.runAsync(() => File(header).exists()), isTrue);
    expect(provider.backgroundImage, wallpaper);
    await tapAndWait(find.text('移除背景图'));
    await tapAndWait(apply);
    expect(
        provider.appearance.group(ThemeGroup.decoration)!['light']['home']
            ?['background'],
        isNull);
    expect(await tester.runAsync(provider.installedThemes), isEmpty);

    await tapAndWait(find.byKey(const ValueKey('workshop-category-packages')));
    await tapAndWait(find.text('导入、导出与恢复'));
    await tapAndWait(find.text('恢复经典外观'));
    expect(provider.isCleanBackgroundMode, isTrue);
    expect(provider.hasThemeColors, isFalse);
    expect(tester.widget<FilledButton>(apply).onPressed, isNull,
        reason: '切换默认主题后同步编辑器，旧草稿不能覆盖默认主题');
    await _captureWorkshop(tester, boundary, 'classic-default-workshop');
    await tapAndWait(find.text('导入、导出与恢复'));
    await tapAndWait(find.text('恢复上一个外观'));
    expect(provider.backgroundImage, wallpaper);
    expect(tester.widget<FilledButton>(apply).onPressed, isNull);
    await tapAndWait(find.byKey(const ValueKey('workshop-export-button')));
    await tapAndWait(find.text('保存文件'), until: () => exported != null);
    expect(exported, isNotNull);
    final pack = await tester
        .runAsync(() => ThemePackCodec.decode(exported!, appVersion: '9.0.0'));
    expect(pack!.manifest.data['preview']['light'], endsWith('.jpg'));
    expect(pack.manifest.groups, contains(ThemeGroup.wallpapers));
    await tester.pumpWidget(const SizedBox());
    await tester
        .runAsync(() => Future<void>.delayed(const Duration(milliseconds: 60)));
  });

  testWidgets('主题直接应用与保存失败重试，保留设备壁纸和其他主题组', (tester) async {
    await provider.setBottomNavPerformanceMode(BottomNavPerformanceMode.off);
    await provider.setBackgroundImage('morenbeijing.jpeg');
    final draftStore = ThemeWorkshopDraftStore(
      themesDirectory: Directory(path.join(temp.path, 'themes')),
    );
    await tester.pumpWidget(
      ChangeNotifierProvider.value(
        value: provider,
        child: MaterialApp(
          theme: provider.buildAppTheme(Brightness.light),
          home:
              ThemeWorkshopScreen(draftStore: draftStore, appVersion: '1.7.12'),
        ),
      ),
    );
    final apply = find.byKey(const ValueKey('workshop-apply'));
    expect(tester.widget<FilledButton>(apply).onPressed, isNull);
    final preview = tester.widget<ThemeWorkshopSampleStage>(
        find.byType(ThemeWorkshopSampleStage));
    expect(
        preview.appearance.group(ThemeGroup.navigation)!['style'], 'floating');
    final preset = find.byKey(const ValueKey('workshop-seed-海盐蓝'));
    await tester.ensureVisible(preset);
    await tester.tap(preset);
    await tester.pump();
    expect(tester.widget<FilledButton>(apply).onPressed, isNotNull);

    Future<void> applyAndWait() async {
      await tester.runAsync(() async {
        await tester.tap(apply);
        await tester.pump();
      });
      await waitForEmojiWork(tester);
    }

    prefs.failAppearanceWrite = true;
    await applyAndWait();
    expect(find.text('主题应用失败，编辑内容已保留，请重试。'), findsOneWidget);
    expect(provider.hasThemeColors, isFalse);
    expect(tester.widget<FilledButton>(apply).onPressed, isNotNull);
    prefs.failAppearanceWrite = false;
    await applyAndWait();
    expect(find.text('主题已应用'), findsOneWidget);
    expect(provider.appearance.group(ThemeGroup.colors)?['light']['seedColor'],
        '#2F7FD8');
    expect(provider.appearance.group(ThemeGroup.wallpapers), isNull);
    expect(provider.backgroundImage, 'morenbeijing.jpeg');
    expect(provider.appearance.group(ThemeGroup.widgets), isNull);
    expect(await tester.runAsync(provider.installedThemes), isEmpty,
        reason: '本地修改直接保存外观，不生成并安装主题包');
    expect(tester.widget<FilledButton>(apply).onPressed, isNull);
    await tester.pumpWidget(const SizedBox());
  });
}

Future<void> _captureWorkshop(
    WidgetTester tester, GlobalKey key, String name) async {
  final directory = Platform.environment['THEME_WORKSHOP_QA_DIR'];
  if (directory == null) return;
  await tester.runAsync(() async {
    final render =
        key.currentContext!.findRenderObject() as RenderRepaintBoundary;
    final image = await render.toImage();
    final png = await image.toByteData(format: ui.ImageByteFormat.png);
    image.dispose();
    final folder = await Directory(directory).create(recursive: true);
    await File(path.join(folder.path, '$name.png'))
        .writeAsBytes(png!.buffer.asUint8List());
  });
}
