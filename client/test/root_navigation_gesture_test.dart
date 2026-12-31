import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shenliyuan/features/gift/gift_home.dart';
import 'package:shenliyuan/models/user.dart';
import 'package:shenliyuan/providers/auth_provider.dart';
import 'package:shenliyuan/providers/edu_provider.dart';
import 'package:shenliyuan/providers/message_provider.dart';
import 'package:shenliyuan/providers/post_provider.dart';
import 'package:shenliyuan/providers/theme_provider.dart';
import 'package:shenliyuan/providers/water_section_provider.dart';
import 'package:shenliyuan/config/private_chat_policy.dart';
import 'package:shenliyuan/screens/chat_detail_screen.dart';
import 'package:shenliyuan/screens/home_screen.dart';
import 'package:shenliyuan/screens/market_screen.dart';
import 'package:shenliyuan/screens/notifications_screen.dart';
import 'package:shenliyuan/screens/post_detail_screen.dart';
import 'package:shenliyuan/services/app_update_coordinator.dart';
import 'package:shenliyuan/services/root_page_state_service.dart';
import 'package:shenliyuan/utils/app_navigator.dart';
import 'package:shenliyuan/widgets/bottom_nav.dart';
import 'package:shenliyuan/widgets/liquid_bottom_nav.dart';
import 'package:shenliyuan/widgets/system_navigation_region.dart';
import 'package:shenliyuan/platform/contracts/preferences_store.dart';
import 'helpers/golden_viewport.dart';

/// 未登录的 AuthProvider 假实现：首页 bootstrap 与各 Tab 的登录守卫
/// 只读取 isLoggedIn / user / token / dio，其余成员通过 noSuchMethod 兜底。
class _HomeAuthProvider extends ChangeNotifier implements AuthProvider {
  _HomeAuthProvider({required this.client});

  final Dio client;

  @override
  User? get user => null;

  @override
  String? get token => null;

  @override
  bool get isLoggedIn => false;

  @override
  int get sessionGeneration => 0;

  @override
  int get accountSessionEpoch => 0;

  @override
  bool get hasRecoverableSession => false;

  @override
  Dio get dio => client;

  @override
  Future<void> refreshUser() async {}

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

void main() {
  testWidgets('普通弹层保留首页发布键，礼盒打开才隐藏，收好后恢复', (tester) async {
    final page = await _pumpHome(tester);
    await page.themeProvider.setBottomNavStyle(BottomNavStyle.normal);
    for (final size in [
      GoldenViewports.phone390x844,
      GoldenViewports.tabletLandscape1280x800
    ]) {
      await setGoldenViewport(tester, size);
      await tester.pumpAndSettle();
      final context = tester.element(find.byType(HomeScreen));
      final publish = find.byType(FloatingActionButton);
      final onScene =
          tester.widget<GiftHome>(find.byType(GiftHome)).onSceneChanged;
      unawaited(showDialog<void>(
          context: context, builder: (_) => const AlertDialog()));
      await tester.pumpAndSettle();
      expect(publish, findsOneWidget);
      Navigator.pop(context);
      await tester.pumpAndSettle();
      onScene(true);
      await tester.pump();
      expect(publish, findsNothing);
      onScene(false);
      await tester.pumpAndSettle();
      expect(publish, findsOneWidget);
    }
    await _disposeHome(tester, page);
  });

  testWidgets('详情返回与侧栏底栏快速切换重叠时，首页发布按钮不产生重复 Hero', (tester) async {
    final page = await _pumpHome(tester);
    await page.themeProvider.setBottomNavStyle(BottomNavStyle.normal);
    await tester.pumpAndSettle();
    final navigator = Navigator.of(tester.element(find.byType(HomeScreen)));
    unawaited(navigator.push<void>(MaterialPageRoute(
      builder: (_) => const Scaffold(body: Text('详情页')),
    )));
    await tester.pumpAndSettle();

    tester.view.physicalSize = const Size(800, 400);
    await tester.pump();
    tester.view.physicalSize = const Size(400, 800);
    await tester.pump(const Duration(milliseconds: 16));
    navigator.pop();
    await tester.pumpAndSettle();

    expect(find.byType(HomeScreen), findsOneWidget);
    expect(tester.takeException(), isNull);
    await _disposeHome(tester, page);
  });

  testWidgets('液态底栏接入真实首页后松手切页，Pad 切换保留页面状态', (tester) async {
    final page = await _pumpHome(tester);
    await page.themeProvider.setBottomNavStyle(BottomNavStyle.liquidGlass);
    await tester.pumpAndSettle();
    final start =
        tester.getCenter(find.byKey(const ValueKey('bottom-nav-item-0')));
    final end =
        tester.getCenter(find.byKey(const ValueKey('bottom-nav-item-1')));
    final drag = await tester.startGesture(start);
    for (var i = 1; i <= 10; i++) {
      await drag.moveTo(Offset.lerp(start, end, i / 10)!);
      await tester.pump(const Duration(milliseconds: 20));
    }
    expect(_rootTabIndex(tester), 0);
    await drag.up();
    await tester.pumpAndSettle();
    expect(_rootTabIndex(tester), 1);
    final state = tester.state(find.byType(MarketScreen));
    await page.themeProvider.setBottomNavStyle(BottomNavStyle.normal);
    await setGoldenViewport(tester, GoldenViewports.tabletLandscape1280x800);
    await tester.pumpAndSettle();
    expect(tester.state(find.byType(MarketScreen)), same(state));
    expect(tester.widget<BottomNavWrapper>(find.byType(BottomNavWrapper)).axis,
        Axis.vertical);
    expect(tester.takeException(), isNull);
    await _disposeHome(tester, page);
  });

  testWidgets('Pad 首页切换 rail 与底栏时保留当前页面和搜索草稿', (tester) async {
    final page = await _pumpHome(tester, initialTab: 1);
    final screenState = tester.state(find.byType(MarketScreen));
    await tester.tap(find.byTooltip('搜索'));
    await tester.pumpAndSettle();
    final input = find.byType(TextField).first;
    await tester.enterText(input, '自行车草稿');
    await tester.pump(const Duration(milliseconds: 400));
    await page.themeProvider.setBottomNavStyle(BottomNavStyle.normal);
    for (final size in [
      GoldenViewports.tabletPortrait834x1194,
      GoldenViewports.tabletLandscape1280x800,
      GoldenViewports.tabletSplit600x800,
      const Size(599, 800),
      GoldenViewports.phone390x844,
    ]) {
      await setGoldenViewport(tester, size);
      await tester.pumpAndSettle();
      expect(tester.state(find.byType(MarketScreen)), same(screenState));
      expect(tester.widget<TextField>(input).controller!.text, '自行车草稿');
      expect(
          tester.widget<BottomNavWrapper>(find.byType(BottomNavWrapper)).axis,
          size.width >= 600 ? Axis.vertical : Axis.horizontal);
      expect(_rootTabIndex(tester), 1);
      expect(tester.takeException(), isNull);
    }
    await _disposeHome(tester, page);
  });
  testWidgets('平板液态侧栏上下拖动松手切页，关闭后保留点击和当前页', (tester) async {
    final page = await _pumpHome(tester);
    await setGoldenViewport(tester, GoldenViewports.tabletLandscape1280x800);
    await tester.pumpAndSettle();
    final start =
        tester.getCenter(find.byKey(const ValueKey('bottom-nav-item-0')));
    final end =
        tester.getCenter(find.byKey(const ValueKey('bottom-nav-item-1')));
    expect(end.dx, start.dx);
    expect(end.dy, greaterThan(start.dy));
    final gesture = await tester.startGesture(start);
    for (var i = 1; i <= 12; i++) {
      await gesture.moveTo(Offset.lerp(start, end, i / 12)!);
      await tester.pump(const Duration(milliseconds: 20));
    }
    expect(_rootTabIndex(tester), 0);
    await gesture.up();
    await tester.pumpAndSettle();
    expect(_rootTabIndex(tester), 1);
    final marketState = tester.state(find.byType(MarketScreen));
    await page.themeProvider
        .setBottomNavPerformanceMode(BottomNavPerformanceMode.off);
    await tester.pumpAndSettle();
    expect(find.byType(LiquidBottomNav), findsNothing);
    expect(tester.state(find.byType(MarketScreen)), same(marketState));
    await tester.tap(find.byKey(const ValueKey('bottom-nav-item-4')));
    await tester.pumpAndSettle();
    expect(_rootTabIndex(tester), 4);
    await _disposeHome(tester, page);
  });

  testWidgets('平板拖动中收窄为手机，旧指针松手不切页且页面草稿保留', (tester) async {
    final page = await _pumpHome(tester, initialTab: 1);
    final marketState = tester.state(find.byType(MarketScreen));
    await tester.tap(find.byTooltip('搜索'));
    await tester.pumpAndSettle();
    final input = find.byType(TextField).first;
    await tester.enterText(input, '平板导航草稿');
    await setGoldenViewport(tester, GoldenViewports.tabletPortrait834x1194);
    await tester.pumpAndSettle();
    final start =
        tester.getCenter(find.byKey(const ValueKey('bottom-nav-item-1')));
    final gesture = await tester.startGesture(start);
    await gesture.moveBy(const Offset(0, 180));
    await tester.pump(const Duration(milliseconds: 60));
    await setGoldenViewport(tester, GoldenViewports.phone390x844);
    await tester.pumpAndSettle();
    await gesture.up();
    await tester.pumpAndSettle();
    expect(_rootTabIndex(tester), 1);
    expect(tester.state(find.byType(MarketScreen)), same(marketState));
    expect(tester.widget<TextField>(input).controller!.text, '平板导航草稿');
    expect(tester.takeException(), isNull);
    await _disposeHome(tester, page);
  });
  testWidgets('首页内容区域横滑不切换根 Tab', (tester) async {
    final page = await _pumpHome(tester);

    // 从首页信息流中部向左快速横滑：旧行为会切到集市，新行为必须停留首页。
    await tester.dragFrom(const Offset(300, 400), const Offset(-160, 0));
    await tester.pumpAndSettle();

    expect(_rootTabIndex(tester), 0);
    expect(find.byType(MarketScreen), findsNothing);

    await _disposeHome(tester, page);
  });

  testWidgets('首页内容区域向右横滑也不切换根 Tab', (tester) async {
    final page = await _pumpHome(tester);

    await tester.dragFrom(const Offset(100, 400), const Offset(160, 0));
    await tester.pumpAndSettle();

    expect(_rootTabIndex(tester), 0);
    expect(find.byType(MarketScreen), findsNothing);

    await _disposeHome(tester, page);
  });

  testWidgets('底部导航切换首页、集市、课表、校园和我时保持手势区透明', (tester) async {
    tester.view.viewPadding = const FakeViewPadding(top: 44, bottom: 24);
    tester.view.padding = tester.view.viewPadding;
    addTearDown(tester.view.resetViewPadding);
    final page = await _pumpHome(tester);
    await page.themeProvider.setBackgroundImage('morenbeijing.jpeg');
    await tester.pumpAndSettle();

    void expectTransparentNavigation(String label,
        {Brightness icons = Brightness.dark}) {
      final style = SystemChrome.latestStyle!;
      expect(style.systemNavigationBarColor, Colors.transparent, reason: label);
      expect(style.systemNavigationBarDividerColor, Colors.transparent,
          reason: label);
      expect(style.systemNavigationBarContrastEnforced, isFalse, reason: label);
      expect(style.systemNavigationBarIconBrightness, icons, reason: label);
    }

    expectTransparentNavigation('首页');
    const labels = ['集市', '课表', '校园', '我', '首页'];
    for (var index = 0; index < labels.length; index++) {
      final label = labels[index];
      final expectedIndex = (index + 1) % 5;
      await tester.tap(_navLabel(label));
      // 占位灰块会一直呼吸，只等切换走完。
      for (var i = 0; i < 6; i++) {
        await tester.pump(const Duration(milliseconds: 150));
      }
      expect(_rootTabIndex(tester), expectedIndex,
          reason: '点击「$label」后应切到 Tab $expectedIndex');
      expectTransparentNavigation(label);
    }

    final dispatcher = tester.platformDispatcher;
    addTearDown(dispatcher.clearPlatformBrightnessTestValue);
    dispatcher.platformBrightnessTestValue = Brightness.dark;
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expectTransparentNavigation('首页切换深色', icons: Brightness.light);

    await _disposeHome(tester, page);
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));

  testWidgets('冷启动 start_on_timetable=true 不被上次停留的一级 Tab 覆盖', (tester) async {
    AppPreferencesStore.setMockInitialValues({
      'start_on_timetable': true,
      'navigation_last_root_tab': 4,
    });
    // HomeInitialTabResolver: start_on_timetable=true -> 课表(2)
    final page = await _pumpHome(tester, initialTab: 2);
    await tester.pump();
    expect(_rootTabIndex(tester), 2);
    await _disposeHome(tester, page);
  });

  testWidgets('冷启动 start_on_timetable=false 不被上次停留的一级 Tab 覆盖', (tester) async {
    AppPreferencesStore.setMockInitialValues({
      'start_on_timetable': false,
      'navigation_last_root_tab': 4,
    });
    // HomeInitialTabResolver: start_on_timetable=false -> 首页(0)
    final page = await _pumpHome(tester, initialTab: 0);
    await tester.pump();
    expect(_rootTabIndex(tester), 0);
    await _disposeHome(tester, page);
  });

  testWidgets('桌面小组件明确要求课表时优先于任何启动偏好', (tester) async {
    AppPreferencesStore.setMockInitialValues({
      'start_on_timetable': false,
      'navigation_last_root_tab': 4,
    });
    widgetTabSwitch.value++;
    final page = await _pumpHome(tester, initialTab: 0);
    await tester.pump();
    expect(_rootTabIndex(tester), 2);
    await _disposeHome(tester, page);
  });

  testWidgets('恢复深层私信页面：Route 覆盖后即解除遮罩，返回首页绝不闪烁 Gate 与进度圈', (tester) async {
    const deepChat = RestorablePageState(
      type: RestorablePageType.chat,
      arguments: <String, dynamic>{
        'conversationId': 42,
        'targetUserId': 3,
        'targetNickname': '小明',
        'underlyingRootTab': 3,
      },
      accountId: 1,
    );

    final page = await _pumpHome(
      tester,
      initialTab: 3,
      initialDeepPage: deepChat,
      settleAfterPump: false,
    );

    // 第一帧（postFrameCallback 执行前）：StartupNavigationGate 遮罩存在，完全挡住底层内容
    expect(
        find.byKey(const ValueKey('startup-navigation-gate')), findsOneWidget);

    // 执行 postFrameCallback 后，只有私聊开放时才压栈 ChatDetailScreen。
    await tester.pump();
    if (PrivateChatPolicy.enabled) {
      expect(find.byType(ChatDetailScreen), findsOneWidget);

      // 压栈下一帧：Route 已经覆盖，Gate 遮罩必须在此帧立即解除，无需等待深层页 pop
      await tester.pump();
      expect(
          find.byKey(const ValueKey('startup-navigation-gate')), findsNothing);

      // 退出私信页面（模拟用户返回）
      Navigator.of(tester.element(find.byType(ChatDetailScreen))).pop();
      await tester.pumpAndSettle();
    } else {
      // 私聊关闭时丢弃持久化深层页，但仍必须释放启动门禁，不能卡在遮罩上。
      expect(find.byType(ChatDetailScreen), findsNothing);
      await tester.pump();
    }

    // 返回首页后：遮罩与转圈彻底不存在，干净展示 underlyingRootTab = 3 (校园)
    expect(find.byKey(const ValueKey('startup-navigation-gate')), findsNothing);
    expect(find.byType(CircularProgressIndicator), findsNothing);
    expect(_rootTabIndex(tester), 3);

    await _disposeHome(tester, page);
  });

  testWidgets('恢复深层帖子页面：Route 覆盖后解除遮罩，pop 返回首页无残留遮罩与进度圈', (tester) async {
    const deepPost = RestorablePageState(
      type: RestorablePageType.post,
      arguments: <String, dynamic>{
        'postId': 88,
        'underlyingRootTab': 1,
      },
      accountId: 1,
    );

    final page = await _pumpHome(
      tester,
      initialTab: 1,
      initialDeepPage: deepPost,
      settleAfterPump: false,
    );

    expect(
        find.byKey(const ValueKey('startup-navigation-gate')), findsOneWidget);

    await tester.pump();
    expect(find.byType(PostDetailScreen), findsOneWidget);

    await tester.pump();
    expect(find.byKey(const ValueKey('startup-navigation-gate')), findsNothing);

    Navigator.of(tester.element(find.byType(PostDetailScreen))).pop();
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('startup-navigation-gate')), findsNothing);
    expect(find.byType(CircularProgressIndicator), findsNothing);
    expect(_rootTabIndex(tester), 1);

    await _disposeHome(tester, page);
  });

  testWidgets('恢复深层通知页面：Route 覆盖后解除遮罩，pop 返回首页无残留遮罩与进度圈', (tester) async {
    const deepNotification = RestorablePageState(
      type: RestorablePageType.notification,
      arguments: <String, dynamic>{
        'underlyingRootTab': 0,
      },
      accountId: 1,
    );

    final page = await _pumpHome(
      tester,
      initialTab: 0,
      initialDeepPage: deepNotification,
      settleAfterPump: false,
    );

    expect(
        find.byKey(const ValueKey('startup-navigation-gate')), findsOneWidget);

    await tester.pump();
    expect(find.byType(NotificationsScreen), findsOneWidget);

    await tester.pump();
    expect(find.byKey(const ValueKey('startup-navigation-gate')), findsNothing);

    Navigator.of(tester.element(find.byType(NotificationsScreen))).pop();
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('startup-navigation-gate')), findsNothing);
    expect(find.byType(CircularProgressIndicator), findsNothing);
    expect(_rootTabIndex(tester), 0);

    await _disposeHome(tester, page);
  });
}

Finder _navLabel(String label) {
  return find.descendant(
    of: find.byType(BottomNavWrapper),
    matching: find.byKey(ValueKey('bottom-nav-item-${const [
      '首页',
      '集市',
      '课表',
      '校园',
      '我'
    ].indexOf(label)}')),
  );
}

int _rootTabIndex(WidgetTester tester) {
  return tester
      .widget<HomeTabKeepAliveStage>(find.byType(HomeTabKeepAliveStage))
      .index;
}

Future<_HomeTestPage> _pumpHome(
  WidgetTester tester, {
  int initialTab = 0,
  RestorablePageState? initialDeepPage,
  bool settleAfterPump = true,
  Map<String, Object> prefs = const {},
}) async {
  AppPreferencesStore.setMockInitialValues({...prefs});
  tester.view.physicalSize = const Size(400, 800);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);

  final dio = Dio();
  dio.interceptors.add(
    InterceptorsWrapper(
      onRequest: (options, handler) {
        handler.resolve(
          Response(
            requestOptions: options,
            statusCode: 200,
            data: options.path == '/posts'
                ? <String, dynamic>{
                    'posts': <dynamic>[],
                    'pinned_posts': <dynamic>[],
                    'total': 0,
                  }
                : <dynamic>[],
          ),
        );
      },
    ),
  );

  final auth = _HomeAuthProvider(client: dio);
  final postProvider = PostProvider(dio, enableCache: false);
  final messageProvider = MessageProvider(Dio());
  final themeProvider = ThemeProvider(loadOnStart: false);
  final sectionProvider = WaterSectionProvider(null);
  final eduProvider = EduProvider(Dio());
  final updateCoordinator = AppUpdateCoordinator();

  final widget = MultiProvider(
    providers: [
      ChangeNotifierProvider<AuthProvider>.value(value: auth),
      ChangeNotifierProvider<PostProvider>.value(value: postProvider),
      ChangeNotifierProvider<MessageProvider>.value(value: messageProvider),
      ChangeNotifierProvider<ThemeProvider>.value(value: themeProvider),
      ChangeNotifierProvider<WaterSectionProvider>.value(
          value: sectionProvider),
      ChangeNotifierProvider<EduProvider>.value(value: eduProvider),
      ChangeNotifierProvider<AppUpdateCoordinator>.value(
          value: updateCoordinator),
    ],
    child: MaterialApp(
      darkTheme: ThemeData.dark(),
      builder: (context, child) => SystemNavigationRegion(child: child!),
      navigatorObservers: [appRouteObserver],
      home: HomeScreen(
        initialTab: initialTab,
        initialDeepPage: initialDeepPage,
      ),
    ),
  );
  await tester.pumpWidget(widget);
  if (settleAfterPump) {
    await tester.pump();
    // 消耗 _bootstrapHome 里的 500ms / 1200ms 延迟任务，避免测试结束时残留 Timer。
    await tester.pump(const Duration(milliseconds: 1500));
  }
  return _HomeTestPage(
    auth: auth,
    postProvider: postProvider,
    messageProvider: messageProvider,
    themeProvider: themeProvider,
    sectionProvider: sectionProvider,
    eduProvider: eduProvider,
    updateCoordinator: updateCoordinator,
  );
}

Future<void> _disposeHome(WidgetTester tester, _HomeTestPage page) async {
  await tester.pumpWidget(const SizedBox.shrink());
  await tester.pump(const Duration(milliseconds: 100));
  // 课表 Tab 的后台保活检查带 2s 超时定时器，放行它避免遗留 pending timer。
  await tester.pump(const Duration(seconds: 2));
  page.auth.dispose();
  page.postProvider.dispose();
  page.messageProvider.dispose();
  page.themeProvider.dispose();
  page.sectionProvider.dispose();
  page.eduProvider.dispose();
  page.updateCoordinator.dispose();
}

class _HomeTestPage {
  const _HomeTestPage({
    required this.auth,
    required this.postProvider,
    required this.messageProvider,
    required this.themeProvider,
    required this.sectionProvider,
    required this.eduProvider,
    required this.updateCoordinator,
  });

  final _HomeAuthProvider auth;
  final PostProvider postProvider;
  final MessageProvider messageProvider;
  final ThemeProvider themeProvider;
  final WaterSectionProvider sectionProvider;
  final EduProvider eduProvider;
  final AppUpdateCoordinator updateCoordinator;
}
