import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shenliyuan/features/theme_pack/theme_appearance.dart';
import 'package:shenliyuan/features/theme_pack/theme_motion.dart';
import 'package:shenliyuan/features/theme_pack/theme_presentation.dart';
import 'package:shenliyuan/models/user.dart';
import 'package:shenliyuan/providers/auth_provider.dart';
import 'package:shenliyuan/providers/message_provider.dart';
import 'package:shenliyuan/providers/post_provider.dart';
import 'package:shenliyuan/providers/theme_provider.dart';
import 'package:shenliyuan/providers/water_section_provider.dart';
import 'package:shenliyuan/screens/shuitie_screen.dart';
import 'package:shenliyuan/widgets/feed/feed_post_layout.dart';
import 'package:shenliyuan/platform/contracts/preferences_store.dart';
import 'package:visibility_detector/visibility_detector.dart';
import 'theme_pack/theme_pack_test.dart' show themeImage;

class _FeedAuthProvider extends ChangeNotifier implements AuthProvider {
  _FeedAuthProvider({required this.client, required this.loggedIn});

  final Dio client;
  final bool loggedIn;

  @override
  User? get user => null;

  @override
  bool get isLoggedIn => loggedIn;

  @override
  int get sessionGeneration => 0;

  @override
  Dio get dio => client;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  // visibility_detector 在测试里用帧末回调而非内部 Timer，避免残留 pending timer。
  VisibilityDetectorController.instance.updateInterval = Duration.zero;

  testWidgets('Feed 中部横滑切换 mode', (tester) async {
    final page = await _pumpFeed(tester);

    // 默认「综合」(index 1)，向左横滑应切到「精华」(index 2)。
    await tester.dragFrom(const Offset(300, 400), const Offset(-160, 0));
    await tester.pumpAndSettle();

    expect(_modeWeight(tester, '精华'), FontWeight.w700);
    expect(_modeWeight(tester, '综合'), FontWeight.w400);

    await _disposeFeed(tester, page);
  });

  testWidgets('Feed 底部 120px 区域横滑仍可切换 mode', (tester) async {
    final page = await _pumpFeed(tester);

    // 屏幕高度 800，底部 120px 即 y >= 680。旧行为在这里拒绝 mode 横滑。
    await tester.dragFrom(const Offset(300, 760), const Offset(-160, 0));
    await tester.pumpAndSettle();

    expect(_modeWeight(tester, '精华'), FontWeight.w700);
    expect(_modeWeight(tester, '综合'), FontWeight.w400);

    await _disposeFeed(tester, page);
  });

  testWidgets('横滑时两个列表首尾相接跟着手指走，往回甩则取消', (tester) async {
    final page = await _pumpFeed(tester);
    Finder list(String mode) => find.byKey(ValueKey('feed-page-$mode'));
    double x(String mode) => tester
        .getTopLeft(find.descendant(
            of: list(mode), matching: find.byType(RepaintBoundary)).first)
        .dx;
    expect(list('featured'), findsNothing);

    final drag = await tester.startGesture(const Offset(300, 400));
    await drag.moveBy(const Offset(-40, 0));
    await drag.moveBy(const Offset(-120, 0));
    await tester.pump();
    final dragged = x('all');
    expect(dragged, lessThan(-100));
    expect(x('featured'), closeTo(dragged + 400, .5));
    await tester.pump(const Duration(milliseconds: 300));
    await drag.up();
    await tester.pump();
    expect(x('featured'), closeTo(dragged + 400, .5), reason: '松手时不能跳位');
    await tester.pumpAndSettle();
    expect(x('featured'), 0);
    expect(list('all'), findsNothing);

    // 往左拖开后快速往右甩，留在原来的列表。
    final back = await tester.startGesture(const Offset(300, 400));
    await back.moveBy(const Offset(-40, 0),
        timeStamp: const Duration(milliseconds: 50));
    await back.moveBy(const Offset(-200, 0),
        timeStamp: const Duration(milliseconds: 100));
    for (var i = 1; i <= 4; i++) {
      await back.moveBy(const Offset(25, 0),
          timeStamp: Duration(milliseconds: 100 + i * 10));
    }
    await back.up(timeStamp: const Duration(milliseconds: 141));
    await tester.pumpAndSettle();
    expect(x('featured'), 0);
    expect(_modeWeight(tester, '精华'), FontWeight.w700);

    await _disposeFeed(tester, page);
  });

  testWidgets('套上页头图后顶栏和列表位置不变', (tester) async {
    Map<String, Rect> layout() => {
          for (final label in ['最新', '综合', '精华', '关注'])
            label: tester.getRect(find.text(label)),
          for (final tip in ['校园服务', '搜索', '通知'])
            tip: tester.getRect(find.byTooltip(tip)),
          'indicator': tester
              .getRect(find.byKey(const ValueKey('home-feed-tab-indicator'))),
          'list': tester.getRect(find.byType(CustomScrollView).first),
        };
    final plain = await _pumpFeed(tester);
    final before = layout();
    await _disposeFeed(tester, plain);

    final themed = await _pumpFeed(tester, headerArt: true);
    expect(find.byKey(const ValueKey('theme-hero-home')), findsNWidgets(2));
    expect(layout(), before);
    expect(tester.takeException(), isNull);
    await _disposeFeed(tester, themed);
  });

  testWidgets('首页环境动效画在实色底和帖子之间，关闭动态效果后不显示', (tester) async {
    final on = await _pumpFeed(tester, theme: _AmbientTheme());
    final feed = find.byType(ShuitieScreen);
    final ambient =
        find.descendant(of: feed, matching: find.byType(ThemeAmbientLayer));
    expect(ambient, findsOneWidget);
    expect(
        FeedSharedSurface.colorOf(
            tester.element(find.byType(CustomScrollView).first)),
        Colors.transparent);
    await _disposeFeed(tester, on);

    final off = await _pumpFeed(tester);
    expect(ambient, findsNothing);
    await _disposeFeed(tester, off);
  });
}

class _AmbientTheme extends ThemeProvider {
  _AmbientTheme() : super(loadOnStart: false);

  @override
  ThemePlayback get playback => ThemePlayback.full;

  @override
  Map<String, dynamic>? get themeAmbient => const {
        'type': 'snow',
        'count': 3,
        'periodMs': 6000,
        'pages': ['home'],
      };
}

FontWeight? _modeWeight(WidgetTester tester, String label) {
  return tester.widget<Text>(find.text(label)).style?.fontWeight;
}

Future<_FeedTestPage> _pumpFeed(WidgetTester tester,
    {bool headerArt = false, ThemeProvider? theme}) async {
  AppPreferencesStore.setMockInitialValues({});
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

  final auth = _FeedAuthProvider(client: dio, loggedIn: false);
  final postProvider = PostProvider(dio, enableCache: false);
  final messageProvider = MessageProvider(Dio());
  final themeProvider = theme ?? ThemeProvider(loadOnStart: false);
  final sectionProvider = WaterSectionProvider(null);
  final widget = MultiProvider(
    providers: [
      ChangeNotifierProvider<AuthProvider>.value(value: auth),
      ChangeNotifierProvider<PostProvider>.value(value: postProvider),
      ChangeNotifierProvider<MessageProvider>.value(value: messageProvider),
      ChangeNotifierProvider<ThemeProvider>.value(value: themeProvider),
      ChangeNotifierProvider<WaterSectionProvider>.value(
          value: sectionProvider),
    ],
    child: MaterialApp(
      home: headerArt
          ? ThemePresentationOverride(
              appearance: const ThemeAppearance({
                'decoration': {
                  'light': {
                    'home': {
                      'background': {'image': 'hero.png'},
                    },
                  },
                },
              }),
              assetResolver: (_) => MemoryImage(themeImage(260, 100)),
              child: const ShuitieScreen(),
            )
          : const ShuitieScreen(),
    ),
  );
  await tester.pumpWidget(widget);
  await tester.pump();
  return _FeedTestPage(
    auth: auth,
    postProvider: postProvider,
    messageProvider: messageProvider,
    themeProvider: themeProvider,
    sectionProvider: sectionProvider,
  );
}

Future<void> _disposeFeed(WidgetTester tester, _FeedTestPage page) async {
  await tester.pumpWidget(const SizedBox.shrink());
  await tester.pump(const Duration(milliseconds: 100));
  page.auth.dispose();
  page.postProvider.dispose();
  page.messageProvider.dispose();
  page.themeProvider.dispose();
  page.sectionProvider.dispose();
}

class _FeedTestPage {
  const _FeedTestPage({
    required this.auth,
    required this.postProvider,
    required this.messageProvider,
    required this.themeProvider,
    required this.sectionProvider,
  });

  final _FeedAuthProvider auth;
  final PostProvider postProvider;
  final MessageProvider messageProvider;
  final ThemeProvider themeProvider;
  final WaterSectionProvider sectionProvider;
}
