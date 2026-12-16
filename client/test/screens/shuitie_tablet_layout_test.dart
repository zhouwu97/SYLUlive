import 'package:shenliyuan/widgets/bottom_nav.dart';
import 'package:shenliyuan/screens/post_detail_screen.dart';
import 'package:shenliyuan/screens/user_home_screen.dart';
import '../helpers/golden_test_app.dart';
import '../helpers/golden_viewport.dart';
import '../helpers/load_test_fonts.dart';
import '../helpers/mock_public_image_http.dart';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shenliyuan/models/user.dart';
import 'package:shenliyuan/providers/auth_provider.dart';
import 'package:shenliyuan/providers/message_provider.dart';
import 'package:shenliyuan/providers/post_provider.dart';
import 'package:shenliyuan/providers/social_provider.dart';
import 'package:shenliyuan/providers/theme_provider.dart';
import 'package:shenliyuan/providers/water_section_provider.dart';
import 'package:shenliyuan/screens/shuitie_screen.dart';
import 'package:shenliyuan/theme/app_theme_tokens.dart';
import 'package:shenliyuan/platform/contracts/preferences_store.dart';
import 'package:shenliyuan/widgets/app_card.dart';
import 'package:shenliyuan/widgets/community_post_card.dart';
import 'package:shenliyuan/widgets/global_background_wrapper.dart';
import 'package:visibility_detector/visibility_detector.dart';

class _FeedAuthProvider extends ChangeNotifier implements AuthProvider {
  _FeedAuthProvider({required this.client});

  final Dio client;

  @override
  User? get user => User(
      id: 1, studentId: 'test', nickname: '测试用户', createdAt: DateTime(2026));

  @override
  bool get isLoggedIn => true;

  @override
  int get sessionGeneration => 0;
  @override
  int get accountSessionEpoch => 0;

  @override
  Dio get dio => client;

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

Map<String, dynamic> _post(int id, String title, DateTime createdAt) => {
      'id': id,
      'title': title,
      'content': '内容 $id',
      'board_id': 1,
      'author_id': 1,
      'created_at': createdAt.toUtc().toIso8601String(),
    };

/// `/posts` 按 `sort` 返回不同数据：`time` 返回调用方传入的顺序，
/// 其余 sort 返回空列表。这样能证明客户端没有对 time 结果做二次加工。
Dio _feedDio({
  required List<Map<String, dynamic>> timePosts,
  bool authorSucceeds = false,
  bool authorCover = true,
}) {
  final dio = Dio();
  dio.interceptors.add(
    InterceptorsWrapper(
      onRequest: (options, handler) {
        if (authorSucceeds &&
            (options.path == '/user/2' ||
                options.path == '/user/2/posts' ||
                options.path == '/user/2/market-posts')) {
          handler.resolve(Response(
            requestOptions: options,
            statusCode: 200,
            data: options.path == '/user/2'
                ? {
                    'id': 2,
                    'nickname': '分栏作者',
                    'student_id': 'test2',
                    'background': authorCover
                        ? 'https://example.test/uploads/author-cover.jpg'
                        : ''
                  }
                : options.path.endsWith('/market-posts')
                    ? {'items': [], 'total': 0, 'sold': 0}
                    : [_post(201, '个人主页测试帖', DateTime(2026, 10, 8))],
          ));
          return;
        }
        if (options.path == '/posts/100' || options.path == '/posts/201') {
          handler.resolve(Response(
              requestOptions: options,
              statusCode: 200,
              data: options.path.endsWith('/201')
                  ? _post(201, '个人主页测试帖', DateTime(2026, 10, 8))
                  : _post(100, '平板测试帖 100', DateTime(2026, 10, 8))));
          return;
        }
        if (options.path == '/posts/100/replies' ||
            options.path == '/posts/201/replies') {
          handler.resolve(Response(
              requestOptions: options,
              statusCode: 200,
              data: {'replies': [], 'total': 0, 'next_cursor': ''}));
          return;
        }
        if (options.path == '/posts') {
          final sort = options.queryParameters['sort'];
          final posts = sort == 'time' ? timePosts : <dynamic>[];
          handler.resolve(
            Response(
              requestOptions: options,
              statusCode: 200,
              data: <String, dynamic>{
                'posts': posts,
                'pinned_posts': <dynamic>[],
                'total': posts.length,
              },
            ),
          );
          return;
        }
        handler.resolve(
          Response(
            requestOptions: options,
            statusCode: 200,
            data: <dynamic>[],
          ),
        );
      },
    ),
  );
  return dio;
}

Future<_FeedTestPage> _pumpFeed(
  WidgetTester tester, {
  required List<Map<String, dynamic>> timePosts,
  bool dark = false,
  bool authorSucceeds = false,
  bool authorCover = true,
  VoidCallback? onPublish,
}) async {
  AppPreferencesStore.setMockInitialValues({});
  tester.view.devicePixelRatio = 1;
  await setGoldenViewport(tester, auditFeedSize);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);

  final dio = _feedDio(timePosts: timePosts, authorSucceeds: authorSucceeds,
      authorCover: authorCover);
  final auth = _FeedAuthProvider(client: dio);
  final postProvider = PostProvider(dio, enableCache: false);
  final messageProvider = MessageProvider(dio);
  final themeProvider = ThemeProvider(loadOnStart: false);
  if (auditFeedRail) {
    await themeProvider.setBottomNavStyle(BottomNavStyle.normal);
  }
  final sectionProvider = WaterSectionProvider(null);

  await tester.pumpWidget(
    MultiProvider(
      providers: [
        ChangeNotifierProvider<AuthProvider>.value(value: auth),
        ChangeNotifierProvider<PostProvider>.value(value: postProvider),
        ChangeNotifierProvider(create: (_) => SocialProvider(dio)),
        ChangeNotifierProvider<MessageProvider>.value(value: messageProvider),
        ChangeNotifierProvider<ThemeProvider>.value(value: themeProvider),
        ChangeNotifierProvider<WaterSectionProvider>.value(
          value: sectionProvider,
        ),
      ],
      child: GoldenTestApp(
          themeMode: dark ? ThemeMode.dark : ThemeMode.light,
          home: RepaintBoundary(
              key: feedBoundary,
              child: Scaffold(
                  extendBody: true,
                  body: Row(children: [
                    if (auditFeedRail) const SizedBox(width: 104),
                    Expanded(child: ShuitieScreen(onPublish: onPublish))
                  ]),
                  bottomNavigationBar: auditFeedRail
                      ? null
                      : BottomNavWrapper(
                          currentIndex: 0,
                          visualIndexListenable: feedIndex,
                          onTap: (_) {},
                          authProvider: auth)))),
    ),
  );
  await tester.pumpAndSettle();

  return _FeedTestPage(
    auth: auth,
    postProvider: postProvider,
    messageProvider: messageProvider,
    themeProvider: themeProvider,
    sectionProvider: sectionProvider,
  );
}

Future<void> _dispose(WidgetTester tester, _FeedTestPage page) async {
  await tester.pumpWidget(const SizedBox.shrink());
  await tester.pump(const Duration(milliseconds: 100));
  page.auth.dispose();
  page.postProvider.dispose();
  page.messageProvider.dispose();
  page.themeProvider.dispose();
  page.sectionProvider.dispose();
}

final feedBoundary = GlobalKey();
final feedIndex = ValueNotifier<double>(0);
bool auditFeedRail = false;
Size auditFeedSize = const Size(840, 1024);

void main() {
  testWidgets('信息流个人主页点帖留在右栏，收窄后逐层返回主页和列表', (tester) async {
    auditFeedRail = true;
    auditFeedSize = GoldenViewports.tabletLandscape1280x800;
    final page = await _pumpFeed(tester,
        authorSucceeds: true,
        authorCover: false,
        timePosts: [_post(100, '平板测试帖 100', DateTime(2026, 10, 8))]);
    await tester.tap(find.text('最新').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('平板测试帖 100').first);
    await tester.pumpAndSettle();
    tester.widget<PostDetailScreen>(find.byType(PostDetailScreen)).onAuthorTap!(2);
    await tester.pumpAndSettle();
    final profileState = tester.state(find.byType(UserHomeScreen));
    await tester.tap(find.text('个人主页测试帖'));
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(find.byType(PostDetailScreen)).dx, 484);
    expect(find.text('最新'), findsOneWidget);
    final detailState = tester.state(find.byType(PostDetailScreen));
    final input = find.byKey(const ValueKey('post-reply-input'));
    await tester.enterText(input, '主页帖子草稿');
    await setGoldenViewport(tester, GoldenViewports.tabletSplit600x800);
    await tester.pumpAndSettle();
    expect(tester.state(find.byType(PostDetailScreen)), same(detailState));
    expect(tester.widget<TextField>(input).controller!.text, '主页帖子草稿');
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.byType(PostDetailScreen), findsNothing);
    expect(tester.state(find.byType(UserHomeScreen)), same(profileState));
    expect(find.text('个人主页测试帖'), findsOneWidget);
    await tester.tap(find.byIcon(Icons.arrow_back).first);
    await tester.pumpAndSettle();
    expect(find.byType(UserHomeScreen), findsNothing);
    expect(find.text('最新'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await _dispose(tester, page);
  });

  testWidgets('分栏用户主页请求失败并收窄后仍可返回水贴列表', (tester) async {
    auditFeedRail = false;
    auditFeedSize = GoldenViewports.tabletLandscape1280x800;
    final page = await _pumpFeed(tester,
        timePosts: [_post(100, '平板测试帖 100', DateTime(2026, 10, 8))]);
    await tester.tap(find.text('最新').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('平板测试帖 100').first);
    await tester.pumpAndSettle();
    tester
        .widget<PostDetailScreen>(find.byType(PostDetailScreen))
        .onAuthorTap!(2);
    await tester.pumpAndSettle();
    await setGoldenViewport(tester, GoldenViewports.tabletSplit600x800);
    await tester.pumpAndSettle();
    expect(find.byType(UserHomeScreen), findsOneWidget);
    expect(find.byType(BackButton), findsOneWidget);
    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();
    expect(find.byType(UserHomeScreen), findsNothing);
    expect(find.text('平板测试帖 100'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await _dispose(tester, page);
  });
  setUpAll(loadTestFonts);

  for (final dark in [false, true]) {
    testWidgets('帖子分栏保留个人封面、共享壁纸并对齐主页卡片 dark=$dark', (tester) async {
      await tester.runAsync(installMockPublicImageHttp);
      addTearDown(uninstallMockPublicImageHttp);
      auditFeedRail = true;
      auditFeedSize = GoldenViewports.tabletLandscape1280x800;
      final page = await _pumpFeed(tester,
          dark: dark,
          authorSucceeds: true,
          timePosts: [_post(100, '平板测试帖 100', DateTime(2026, 10, 8))]);
      await page.themeProvider.setBackgroundImage('morenbeijing.jpeg');
      await tester.tap(find.text('最新').first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('平板测试帖 100').first);
      await tester.pumpAndSettle();
      tester
          .widget<PostDetailScreen>(find.byType(PostDetailScreen))
          .onAuthorTap!(2);
      await tester.pumpAndSettle();
      final home = find.byType(UserHomeScreen);
      expect(find.text('分栏作者'), findsOneWidget);
      expect(find.text('个人主页测试帖'), findsOneWidget);
      final tabs = find.descendant(of: home, matching: find.byType(TabBar));
      final card = find.descendant(
          of: home, matching: find.byType(CommunityPostCard));
      expect(tester.getRect(card).left, tester.getRect(tabs).left);
      expect(tester.getRect(card).right, tester.getRect(tabs).right);
      expect(find.ancestor(of: home, matching: find.byType(SharedPageBackground)),
          findsOneWidget);
      expect(
          tester
              .widget<ColoredBox>(
                  find.ancestor(of: home, matching: find.byType(ColoredBox)).first)
              .color,
          Colors.transparent);
      final cover = find.descendant(
          of: home,
          matching: find.byWidgetPredicate((widget) =>
              widget is CachedNetworkImage &&
              widget.imageUrl ==
                  'https://example.test/uploads/author-cover.jpg'));
      expect(cover, findsOneWidget);
      bool coverLoaded() => tester
          .widgetList<RawImage>(
              find.descendant(of: cover, matching: find.byType(RawImage)))
          .any((image) => image.image != null);
      await driveMockPublicImageLoads(tester, until: coverLoaded);
      expect(coverLoaded(), isTrue);
      expect(
          find.descendant(
              of: home,
              matching: find.byWidgetPredicate((widget) =>
                  widget is Image &&
                  widget.image is AspectPreservingResizeImage)),
          findsNothing);
      for (final glass in [false, true]) {
        await page.themeProvider.setFrostedGlass(glass);
        await tester.pumpAndSettle();
        expect(cover, findsOneWidget);
        expect(tester.takeException(), isNull);
      }
      expect(tester.takeException(), isNull);
      await _dispose(tester, page);
      await flushMockPublicImageTimers(tester);
    });
  }
  setUp(() {
    VisibilityDetectorController.instance.updateInterval = Duration.zero;
  });
  tearDown(() {
    VisibilityDetectorController.instance.updateInterval =
        const Duration(milliseconds: 500);
  });
  for (final dark in [false, true]) {
    for (final glass in [false, true]) {
      testWidgets('水贴分类和搜索栏固定在滚动区外 dark=$dark glass=$glass',
          (tester) async {
        final narrow = dark && glass;
        auditFeedRail = false;
        auditFeedSize =
            narrow ? const Size(320, 760) : GoldenViewports.phone390x844;
        if (narrow) {
          tester.platformDispatcher.textScaleFactorTestValue = 1.3;
          addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        }
        final page = await _pumpFeed(tester,
            dark: dark,
            timePosts: List.generate(
                12, (i) => _post(100 + i, '测试帖 $i', DateTime(2026))));
        await page.themeProvider.setBackgroundImage('morenbeijing.jpeg');
        await page.themeProvider.setFrostedGlass(glass);
        tester.view.padding = const FakeViewPadding(top: 24);
        await tester.pumpAndSettle();
        await tester.tap(find.text('最新').first);
        await tester.pumpAndSettle();
        final field = find.byKey(const ValueKey('feed-search-field'));
        final topBar = find.byKey(const ValueKey('home-feed-top-bar'));
        final header = find.byKey(const ValueKey('home-feed-search'));
        final searchSurface =
            find.ancestor(of: field, matching: find.byType(AppCardSurface));
        final viewport =
            find.byKey(const PageStorageKey<String>('home-feed-scroll-new'));
        final scroll = tester.widget<CustomScrollView>(viewport);
        expect(scroll.controller!.position.maxScrollExtent, greaterThan(80));
        expect(find.descendant(of: viewport, matching: topBar), findsNothing);
        expect(find.descendant(of: viewport, matching: header), findsNothing);
        expect(tester.getTopLeft(topBar).dy, 24);
        expect(
          tester.getTopLeft(viewport).dy,
          tester.getBottomLeft(searchSurface).dy + 8,
        );
        final indicator = tester.getRect(
          find.byKey(const ValueKey('home-feed-tab-indicator')),
        );
        expect(indicator.size, Size(narrow ? 38 : 52, 32));
        final selectedLabel = tester.getRect(find.text('最新').first);
        expect(selectedLabel.left - indicator.left, greaterThanOrEqualTo(1));
        expect(indicator.right - selectedLabel.right, greaterThanOrEqualTo(1));
        final status = find.ancestor(
          of: topBar,
          matching: find.byType(AnnotatedRegion<SystemUiOverlayStyle>),
        );
        expect(
          tester
              .widget<AnnotatedRegion<SystemUiOverlayStyle>>(status)
              .value
              .statusBarIconBrightness,
          Brightness.light,
        );

        final topBarRect = tester.getRect(topBar);
        final fieldRect = tester.getRect(field);
        expect(fieldRect.height, greaterThanOrEqualTo(44));
        final tokens = AppThemeTokens.of(tester.element(field));
        final bar = Color.alphaBlend(tokens.appBarBackground, tokens.background);
        for (final offset in [0.0, 25.0, 80.0, 0.0]) {
          scroll.controller!.jumpTo(offset);
          await tester.pump();
          expect(tester.getRect(topBar), topBarRect);
          expect(tester.getRect(field), fieldRect);
          expect(
            find.descendant(
              of: header,
              matching: find.byWidgetPredicate((widget) =>
                  widget is ColoredBox &&
                  widget.color.withValues(alpha: 1).toARGB32() ==
                      bar.toARGB32()),
            ),
            findsNothing,
          );
          expect(
              find.descendant(
                  of: header,
                  matching: find.byWidgetPredicate(
                      (widget) => widget is Opacity && widget.opacity < 1)),
              findsNothing);
          expect(tester.takeException(), isNull);
        }
        await tester.enterText(field, '校园');
        final searchInput = tester.widget<TextField>(field);
        expect(searchInput.controller!.text, '校园');
        expect(searchInput.focusNode!.hasFocus, isTrue);
        await tester.dragFrom(tester.getCenter(viewport), const Offset(0, -96));
        await tester.pumpAndSettle();
        expect(searchInput.focusNode!.hasFocus, isFalse);

        await page.themeProvider.clearBackground();
        await tester.pumpAndSettle();
        expect(tester.getRect(topBar), topBarRect);
        expect(
          tester.widget<AnnotatedRegion<SystemUiOverlayStyle>>(status)
              .value.statusBarIconBrightness,
          dark ? Brightness.light : Brightness.dark,
        );
        await _dispose(tester, page);
      });
    }
  }
  for (final rail in [false, true]) {
    testWidgets('水贴按实际内容分栏，rail=$rail', (tester) async {
      auditFeedRail = rail;
      auditFeedSize = GoldenViewports.tabletBoundary840x1024;
      final page = await _pumpFeed(tester,
          timePosts: [_post(100, '平板测试帖 100', DateTime(2026, 10, 8))]);
      await tester.tap(find.text('最新').first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('平板测试帖 100').first);
      await tester.pumpAndSettle();
      expect(
          tester
              .widget<PostDetailScreen>(find.byType(PostDetailScreen))
              .hideBackButton,
          !rail);
      expect(
          tester
              .getSize(find.byKey(const ValueKey('post-reply-input-container')))
              .width,
          greaterThan(300));
      expect(tester.takeException(), isNull);
      await _dispose(tester, page);
    });
  }
  testWidgets('水贴分栏收窄后保留详情、回复草稿及焦点，返回可恢复列表', (tester) async {
    auditFeedRail = false;
    auditFeedSize = GoldenViewports.tabletLandscape1280x800;
    final page = await _pumpFeed(tester,
        timePosts: [_post(100, '平板测试帖 100', DateTime(2026, 10, 8))]);
    await tester.tap(find.text('最新').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('平板测试帖 100').first);
    await tester.pumpAndSettle();
    final detailState = tester.state(find.byType(PostDetailScreen));
    final input = find.byKey(const ValueKey('post-reply-input'));
    await tester.enterText(input, 'Pad 回复草稿');
    await tester.pump();
    tester.view.viewInsets = const FakeViewPadding(bottom: 240);
    addTearDown(tester.view.resetViewInsets);
    for (final size in [
      GoldenViewports.tabletSplit600x800,
      GoldenViewports.tabletLandscape1280x800,
      GoldenViewports.tabletPortrait834x1194
    ]) {
      await setGoldenViewport(tester, size);
      await tester.pumpAndSettle();
      expect(tester.state(find.byType(PostDetailScreen)), same(detailState));
      final field = tester.widget<TextField>(input);
      expect(field.controller!.text, 'Pad 回复草稿');
      expect(field.focusNode!.hasFocus, isTrue);
      expect(
          tester
              .getRect(find.byKey(const ValueKey('post-reply-input-container')))
              .bottom,
          lessThanOrEqualTo(size.height - 240));
      expect(tester.takeException(), isNull);
    }
    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();
    expect(find.byType(PostDetailScreen), findsNothing);
    expect(find.text('平板测试帖 100'), findsOneWidget);
    expect(find.text('最新'), findsOneWidget);
    await _dispose(tester, page);
  });

  testWidgets('平板侧栏首页保留发帖按钮，分栏详情保留顶栏更多菜单', (tester) async {
    auditFeedRail = true;
    auditFeedSize = GoldenViewports.tabletLandscape1280x800;
    var publishTaps = 0;
    final page = await _pumpFeed(
      tester,
      onPublish: () => publishTaps++,
      timePosts: [_post(100, '平板测试帖 100', DateTime(2026, 10, 8))],
    );
    final fab = find.byKey(const ValueKey('home-tablet-publish-fab'));
    expect(fab, findsOneWidget);
    expect(tester.getRect(fab).right, lessThanOrEqualTo(104 + 380));
    await tester.tap(fab);
    await tester.pump();
    expect(publishTaps, 1);

    await tester.tap(find.text('最新').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('平板测试帖 100').first);
    await tester.pumpAndSettle();
    final detail = find.byType(PostDetailScreen);
    final more = find.descendant(
      of: detail,
      matching: find.byIcon(Icons.more_horiz_rounded),
    );
    expect(more, findsOneWidget);
    await tester.tap(more);
    await tester.pumpAndSettle();
    expect(find.text('复制正文'), findsOneWidget);
    expect(find.text('编辑帖子'), findsOneWidget);
    expect(find.text('删除帖子'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await _dispose(tester, page);
  });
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
