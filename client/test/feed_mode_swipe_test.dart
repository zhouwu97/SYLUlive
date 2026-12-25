import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shenliyuan/models/user.dart';
import 'package:shenliyuan/providers/auth_provider.dart';
import 'package:shenliyuan/providers/message_provider.dart';
import 'package:shenliyuan/providers/post_provider.dart';
import 'package:shenliyuan/providers/theme_provider.dart';
import 'package:shenliyuan/providers/water_section_provider.dart';
import 'package:shenliyuan/screens/shuitie_screen.dart';
import 'package:shenliyuan/platform/contracts/preferences_store.dart';
import 'package:visibility_detector/visibility_detector.dart';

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
}

FontWeight? _modeWeight(WidgetTester tester, String label) {
  return tester.widget<Text>(find.text(label)).style?.fontWeight;
}

Future<_FeedTestPage> _pumpFeed(WidgetTester tester) async {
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
  final themeProvider = ThemeProvider(loadOnStart: false);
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
    child: const MaterialApp(home: ShuitieScreen()),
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
