import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shenliyuan/models/poll.dart';
import 'package:shenliyuan/models/post.dart';
import 'package:shenliyuan/models/user.dart';
import 'package:shenliyuan/models/water_section.dart';
import 'package:shenliyuan/providers/auth_provider.dart';
import 'package:shenliyuan/providers/post_provider.dart';
import 'package:shenliyuan/providers/theme_provider.dart';
import 'package:shenliyuan/providers/water_section_provider.dart';
import 'package:shenliyuan/screens/post_detail_screen.dart';
import 'package:shenliyuan/widgets/post_card.dart';
import 'package:shenliyuan/widgets/water_section/section_post_card.dart';
import 'package:shenliyuan/theme/app_icons.dart';

class _CardAuthProvider extends ChangeNotifier implements AuthProvider {
  _CardAuthProvider({required this.client, required this.loggedIn});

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
  dynamic noSuchMethod(Invocation invocation) => null;
}

Post _post({int likeCount = 12, bool isLiked = false, int replyCount = 3}) {
  return Post(
    id: 1,
    title: '测试帖子',
    content: '测试内容',
    boardId: 1,
    authorId: 1,
    author: User(
      id: 1,
      studentId: '1',
      nickname: '作者',
      createdAt: DateTime(2026),
    ),
    createdAt: DateTime(2026, 8, 1),
    isLiked: isLiked,
    likeCount: likeCount,
    replyCount: replyCount,
  );
}

void main() {
  testWidgets('首页和版块分享只发送对应详情链接，分享面板失败后可再次点击', (tester) async {
    const channel = MethodChannel('dev.fluttercommunity.plus/share');
    final messenger = tester.binding.defaultBinaryMessenger;
    final shared = <String>[];
    var failShare = true;
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (failShare) throw PlatformException(code: 'unavailable');
      shared.add(call.arguments['text'] as String);
      return '';
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

    final dio = Dio();
    final post = _post();
    await tester.pumpWidget(MultiProvider(
      providers: [
        ChangeNotifierProvider<AuthProvider>(
          create: (_) => _CardAuthProvider(client: dio, loggedIn: false),
        ),
        ChangeNotifierProvider(
          create: (_) => PostProvider(dio, enableCache: false),
        ),
        ChangeNotifierProvider(create: (_) => ThemeProvider(loadOnStart: false)),
        ChangeNotifierProvider(create: (_) => WaterSectionProvider(null)),
      ],
      child: MaterialApp(
        home: Scaffold(
          body: ListView(
            children: [
              PostCard(post: post),
              SectionPostCard(
                post: post.copyWith(
                  contentKind: 'poll',
                  pollMeta: PollMeta.fromJson({'id': 42, 'post_id': post.id}),
                ),
                section: const WaterSection(id: 1, slug: 'general', title: '综合讨论'),
                accentColor: Colors.teal,
              ),
            ],
          ),
        ),
      ),
    ));
    final homeShare = find.byIcon(AppIcons.share).first;
    await tester.tap(homeShare);
    await tester.pumpAndSettle();
    expect(find.text('分享失败，请稍后重试'), findsOneWidget);

    failShare = false;
    await tester.tap(homeShare);
    final sectionShare = find.byIcon(AppIcons.share).last;
    await tester.ensureVisible(sectionShare);
    await tester.tap(sectionShare);
    await tester.pumpAndSettle();
    expect(shared, [
      'https://sylulive.online/web/post/1',
      'https://sylulive.online/web/polls/42',
    ]);
  });

  testWidgets('点击点赞立即 +1 且不进入详情', (tester) async {
    var onTapCount = 0;
    final dio = Dio();
    dio.interceptors.add(
      InterceptorsWrapper(
        onRequest: (options, handler) {
          handler.resolve(
            Response(
                requestOptions: options, statusCode: 200, data: <dynamic>[]),
          );
        },
      ),
    );
    final auth = _CardAuthProvider(client: dio, loggedIn: true);
    final postProvider = PostProvider(dio, enableCache: false);

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<AuthProvider>.value(value: auth),
          ChangeNotifierProvider<PostProvider>.value(value: postProvider),
          ChangeNotifierProvider<ThemeProvider>.value(
            value: ThemeProvider(loadOnStart: false),
          ),
          ChangeNotifierProvider<WaterSectionProvider>.value(
            value: WaterSectionProvider(null),
          ),
        ],
        child: MaterialApp(
          home: Scaffold(
            body: PostCard(post: _post(), onTap: () => onTapCount++),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('12'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('post-card-like')));
    await tester.pumpAndSettle();

    expect(find.text('13'), findsOneWidget);
    expect(onTapCount, 0, reason: '点赞不应进入详情');
  });

  testWidgets('点赞失败回滚原状态', (tester) async {
    final dio = Dio();
    dio.interceptors.add(
      InterceptorsWrapper(
        onRequest: (options, handler) {
          if (options.path == '/posts/1/like') {
            handler.reject(
              DioException(
                requestOptions: options,
                type: DioExceptionType.connectionError,
                message: 'offline',
              ),
            );
            return;
          }
          handler.resolve(
            Response(
                requestOptions: options, statusCode: 200, data: <dynamic>[]),
          );
        },
      ),
    );
    final auth = _CardAuthProvider(client: dio, loggedIn: true);
    final postProvider = PostProvider(dio, enableCache: false);

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<AuthProvider>.value(value: auth),
          ChangeNotifierProvider<PostProvider>.value(value: postProvider),
          ChangeNotifierProvider<ThemeProvider>.value(
            value: ThemeProvider(loadOnStart: false),
          ),
          ChangeNotifierProvider<WaterSectionProvider>.value(
            value: WaterSectionProvider(null),
          ),
        ],
        child: MaterialApp(
          home: Scaffold(body: PostCard(post: _post())),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey('post-card-like')));
    await tester.pumpAndSettle();

    expect(find.text('12'), findsOneWidget, reason: '失败应回滚到 12');
  });

  testWidgets('点击评论触发 onCommentTap 回调', (tester) async {
    Post? captured;
    final dio = Dio();
    final auth = _CardAuthProvider(client: dio, loggedIn: true);
    final postProvider = PostProvider(dio, enableCache: false);

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<AuthProvider>.value(value: auth),
          ChangeNotifierProvider<PostProvider>.value(value: postProvider),
          ChangeNotifierProvider<ThemeProvider>.value(
            value: ThemeProvider(loadOnStart: false),
          ),
          ChangeNotifierProvider<WaterSectionProvider>.value(
            value: WaterSectionProvider(null),
          ),
        ],
        child: MaterialApp(
          home: Scaffold(
            body: PostCard(
              post: _post(),
              onCommentTap: (post) => captured = post,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey('post-card-comment')));
    await tester.pumpAndSettle();

    expect(captured?.id, 1);
    expect(captured?.replyCount, 3);
  });

  testWidgets('默认评论入口进入详情但不自动聚焦评论输入框', (tester) async {
    final dio = Dio();
    dio.interceptors.add(
      InterceptorsWrapper(
        onRequest: (options, handler) {
          handler.reject(
            DioException(
              requestOptions: options,
              type: DioExceptionType.connectionError,
            ),
          );
        },
      ),
    );
    final auth = _CardAuthProvider(client: dio, loggedIn: true);
    final postProvider = PostProvider(dio, enableCache: false);

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<AuthProvider>.value(value: auth),
          ChangeNotifierProvider<PostProvider>.value(value: postProvider),
          ChangeNotifierProvider<ThemeProvider>.value(
            value: ThemeProvider(loadOnStart: false),
          ),
          ChangeNotifierProvider<WaterSectionProvider>.value(
            value: WaterSectionProvider(null),
          ),
        ],
        child: MaterialApp(home: Scaffold(body: PostCard(post: _post()))),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey('post-card-comment')));
    await tester.pumpAndSettle();

    expect(find.byType(PostDetailScreen), findsOneWidget);
    expect(
      tester
          .widget<TextField>(find.byKey(const ValueKey('post-reply-input')))
          .focusNode
          ?.hasFocus,
      isFalse,
    );
  });

  testWidgets('未登录点赞提示登录且不改计数', (tester) async {
    final dio = Dio();
    final auth = _CardAuthProvider(client: dio, loggedIn: false);
    final postProvider = PostProvider(dio, enableCache: false);

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<AuthProvider>.value(value: auth),
          ChangeNotifierProvider<PostProvider>.value(value: postProvider),
          ChangeNotifierProvider<ThemeProvider>.value(
            value: ThemeProvider(loadOnStart: false),
          ),
          ChangeNotifierProvider<WaterSectionProvider>.value(
            value: WaterSectionProvider(null),
          ),
        ],
        child: MaterialApp(
          home: Scaffold(body: PostCard(post: _post())),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey('post-card-like')));
    await tester.pumpAndSettle();

    expect(find.text('请先登录'), findsOneWidget);
    expect(find.text('12'), findsOneWidget);
  });

  testWidgets('长按信息流正文复制完整内容且不进入详情', (tester) async {
    String? copiedText;
    var onTapCount = 0;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          copiedText = (call.arguments as Map)['text'] as String;
        }
        return null;
      },
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      ),
    );

    final dio = Dio();
    final auth = _CardAuthProvider(client: dio, loggedIn: true);
    final postProvider = PostProvider(dio, enableCache: false);

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<AuthProvider>.value(value: auth),
          ChangeNotifierProvider<PostProvider>.value(value: postProvider),
          ChangeNotifierProvider<ThemeProvider>.value(
            value: ThemeProvider(loadOnStart: false),
          ),
          ChangeNotifierProvider<WaterSectionProvider>.value(
            value: WaterSectionProvider(null),
          ),
        ],
        child: MaterialApp(
          home: Scaffold(
            body: PostCard(
              post: _post(),
              onTap: () => onTapCount++,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.longPress(find.textContaining('测试内容'));
    await tester.pump();

    expect(copiedText, contains('测试内容'));
    expect(find.text('帖子正文已复制'), findsOneWidget);
    expect(onTapCount, 0);
  });

  testWidgets('信息流正文网址点击先确认且不触发卡片点击', (tester) async {
    var onTapCount = 0;
    final dio = Dio();
    final auth = _CardAuthProvider(client: dio, loggedIn: true);
    final postProvider = PostProvider(dio, enableCache: false);

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<AuthProvider>.value(value: auth),
          ChangeNotifierProvider<PostProvider>.value(value: postProvider),
          ChangeNotifierProvider<ThemeProvider>.value(
            value: ThemeProvider(loadOnStart: false),
          ),
          ChangeNotifierProvider<WaterSectionProvider>.value(
            value: WaterSectionProvider(null),
          ),
        ],
        child: MaterialApp(
          home: Scaffold(
            body: PostCard(
              post: _post().copyWith(content: '访问 https://example.com'),
              onTap: () => onTapCount++,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final linkText = find.byWidgetPredicate(
      (widget) =>
          widget is RichText &&
          widget.text.toPlainText().contains('https://example.com'),
    );
    expect(linkText, findsOneWidget);
    await tester.tapOnText(find.textRange.ofSubstring('https://example.com'));
    await tester.pumpAndSettle();

    expect(find.text('打开网页？'), findsOneWidget);
    expect(onTapCount, 0);
    await tester.tap(find.text('取消'));
  });
}
