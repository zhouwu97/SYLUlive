import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shenliyuan/features/theme_pack/theme_appearance.dart';
import 'package:shenliyuan/features/theme_pack/theme_manifest.dart';
import 'package:shenliyuan/features/theme_pack/theme_presentation.dart';
import 'package:shenliyuan/models/campus_calendar.dart';
import 'package:shenliyuan/platform/app_platform.dart';
import 'package:shenliyuan/providers/campus_calendar_provider.dart';
import 'package:shenliyuan/screens/campus_calendar_screen.dart';
import 'package:shenliyuan/screens/campus_screen.dart';
import 'package:shenliyuan/services/campus_article_service.dart';
import 'package:shenliyuan/services/campus_calendar_service.dart';
import 'package:shenliyuan/theme/app_theme_style.dart';
import 'package:shenliyuan/widgets/app_art_icon.dart';
import 'package:shenliyuan/widgets/campus/campus_service_item.dart';

import '../helpers/golden_test_app.dart';
import '../helpers/golden_viewport.dart';
import '../helpers/load_test_fonts.dart';
import '../theme_pack/theme_pack_test.dart' show themeFixture;

class _LocalCalendar extends CampusCalendarService {
  _LocalCalendar() : super(Dio());
  @override
  Future<CampusCalendar?> loadCached() async => null;
  @override
  Future<CampusCalendar?> fetchCurrent() async => null;
}

void main() {
  setUpAll(loadTestFonts);

  CampusScreen campus() {
    final dio = Dio()
      ..interceptors.add(InterceptorsWrapper(onRequest: (options, handler) {
        handler.resolve(Response(
          requestOptions: options,
          statusCode: 200,
          data: {'items': [], 'item': null, 'has_more': false},
        ));
      }));
    return CampusScreen(articleService: CampusArticleService(dio));
  }

  testWidgets('八宫格进入宿舍设备，访客可看指引，返回后右上角仍打开校历', (tester) async {
    tester.view.devicePixelRatio = 1;
    await setGoldenViewport(tester, GoldenViewports.phone390x844);
    final calendar = CampusCalendarProvider(_LocalCalendar());
    addTearDown(calendar.dispose);
    await calendar.load();
    await tester.pumpWidget(ChangeNotifierProvider.value(
      value: calendar,
      child: GoldenTestApp(home: campus()),
    ));
    await tester.pumpAndSettle();
    Future<void> tap(String label) async {
      await tester.tap(find.text(label).first);
      await tester.pumpAndSettle();
    }

    expect(find.byType(CampusServiceCard), findsNWidgets(8));
    expect(find.text('校历'), findsNothing);
    expect(find.text('宿舍设备'), findsOneWidget);
    expect(
        find.ancestor(
            of: find.text('宿舍设备'), matching: find.byType(CampusServiceCard)),
        findsOneWidget);
    await tap('宿舍设备');
    expect(find.textContaining('示例数据'), findsNothing);
    expect(find.text('登录沈理校园'), findsOneWidget);
    expect(find.text('我的洗衣'), findsNothing);
    await tap('吹风');
    expect(find.text('企鹅共享'), findsNothing);
    expect(find.widgetWithText(FilledButton, '扫码吹头发'), findsOneWidget);
    expect(find.text('打开 U净'), findsNothing);
    await tap('洗衣');
    expect(find.text('登录沈理校园'), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('打开校历'));
    await tester.pumpAndSettle();
    expect(find.byType(CampusCalendarScreen), findsOneWidget);
    expect(find.byTooltip('更多操作'), findsOneWidget);
    expect(find.text('正在读取校历'), findsNothing);
  });

  testWidgets('旧主题 calendar 只替换校历，移动端宿舍设备保持独立图标', (tester) async {
    final fixture = themeFixture();
    fixture['light']['serviceIcons'] = {'calendar': 'icons/old-calendar.png'};
    final manifest = ThemeManifest.parse(fixture, appVersion: '9.0.0');
    final icons = manifest.variant(Brightness.light)['serviceIcons'] as Map;
    final style = AppThemeStyle(serviceIcons: icons.cast<String, String>());
    final previous = AppPlatforms.currentOverrides;
    addTearDown(() => AppPlatforms.currentOverrides = previous);
    for (final platform in [
      AppPlatform.web,
      AppPlatform.android,
      AppPlatform.ios
    ]) {
      AppPlatforms.currentOverrides = platform;
      await tester.pumpWidget(MaterialApp(
        key: ValueKey(platform),
        theme: ThemeData(extensions: [style]),
        home: ThemePresentationOverride(
          appearance: const ThemeAppearance.empty(),
          assetResolver: (_) => AssetImage(AppArt.calendar.asset),
          child: campus(),
        ),
      ));
      await tester.pumpAndSettle();
      final calendar =
          find.byKey(const ValueKey('theme-service-icon-calendar'));
      expect(find.byTooltip('扫一扫'),
          platform == AppPlatform.web ? findsNothing : findsOneWidget);
      if (platform == AppPlatform.web) {
        expect(find.text('宿舍设备'), findsNothing);
        expect(find.text('校历'), findsOneWidget);
        expect(calendar, findsOneWidget);
      } else {
        expect(find.text('宿舍设备'), findsOneWidget);
        expect(calendar, findsNothing);
        expect(
            find.byWidgetPredicate(
                (w) => w is AppArtIcon && w.art == AppArt.laundry),
            findsOneWidget);
      }
    }
  });

  group('CampusScreen 占位文案清除', () {
    testWidgets('不再出现"内容接入中"或"待接入"', (tester) async {
      await tester.pumpWidget(
        const MaterialApp(home: CampusScreen()),
      );

      // 等待初始帧和加载状态
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));

      // 搜索整个 widget 树中的文本
      final placeholderTexts = ['内容接入中', '待接入', '学校官方公告内容接入中', '校园资讯内容接入中'];

      for (final text in placeholderTexts) {
        expect(
          find.text(text),
          findsNothing,
          reason: '页面上不应再出现占位文案: "$text"',
        );
      }
    });

    testWidgets('保留"校园"标题和服务区域', (tester) async {
      await tester.pumpWidget(
        const MaterialApp(home: CampusScreen()),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));

      expect(find.text('校园'), findsOneWidget);
      expect(find.text('教务中心'), findsOneWidget);
    });

    testWidgets('保留资讯区域标题', (tester) async {
      await tester.pumpWidget(
        const MaterialApp(home: CampusScreen()),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));

      expect(find.text('资讯'), findsOneWidget);
    });

    testWidgets('校园首页不再显示校园 Agent 和个人助手', (tester) async {
      await tester.pumpWidget(
        const MaterialApp(home: CampusScreen()),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));

      expect(find.text('校园 Agent'), findsNothing);
      expect(find.text('个人助手'), findsNothing);
      expect(find.text('教务中心'), findsOneWidget);
    });

    testWidgets('加载状态下显示骨架屏而非占位文案', (tester) async {
      await tester.pumpWidget(
        const MaterialApp(home: CampusScreen()),
      );
      // pump 多帧让 Dio 异步请求的 error 回调执行完毕
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      await tester.pump(const Duration(milliseconds: 100));

      // 不应出现"内容接入中"
      expect(find.text('内容接入中'), findsNothing);
      // 不应出现"待接入"
      expect(find.text('待接入'), findsNothing);
    });

    testWidgets('1.3 倍字号下校园页不产生布局异常', (tester) async {
      await tester.pumpWidget(
        const MediaQuery(
          data: MediaQueryData(textScaler: TextScaler.linear(1.3)),
          child: MaterialApp(home: CampusScreen()),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));

      expect(tester.takeException(), isNull);
      expect(find.text('教务中心'), findsOneWidget);
    });

    testWidgets('暗色主题保留校园页结构与入口', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData.dark(useMaterial3: true),
          home: const CampusScreen(),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));

      expect(tester.takeException(), isNull);
      expect(find.text('校园'), findsOneWidget);
      expect(find.text('资讯'), findsOneWidget);
    });
  });
}
