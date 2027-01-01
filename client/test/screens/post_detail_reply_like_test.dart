import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shenliyuan/models/post.dart';
import 'package:shenliyuan/models/reply.dart';
import 'package:shenliyuan/services/reply_like_state.dart';
import 'package:shenliyuan/models/user.dart';
import 'package:shenliyuan/providers/auth_provider.dart';
import 'package:shenliyuan/providers/post_provider.dart';
import 'package:shenliyuan/providers/theme_provider.dart';
import 'package:shenliyuan/screens/post_detail_screen.dart';

import '../helpers/golden_viewport.dart';
import 'package:shenliyuan/theme/app_icons.dart';

/// 可控 FakeDio：按场景返回回复列表 / 点赞结果 / 失败。
class LikeScenarioDio extends Fake implements Dio {
  LikeScenarioDio({
    this.likeShouldFail = false,
    this.likeConflict = false,
    this.likeDelay = Duration.zero,
    this.replies = const [],
  });

  final bool likeShouldFail;
  bool likeConflict;
  int pageReads = 0;
  final Duration likeDelay;
  final List<Map<String, dynamic>> replies;

  List<Map<String, dynamic>> children = [];
  int likeRequests = 0;
  int unlikeRequests = 0;
  String? lastPath;
  Map<String, dynamic>? lastQuery;

  @override
  Future<Response<T>> get<T>(
    String path, {
    Object? data,
    Map<String, dynamic>? queryParameters,
    Options? options,
    CancelToken? cancelToken,
    void Function(int, int)? onReceiveProgress,
  }) async {
    lastPath = path;
    lastQuery = queryParameters;
    if (path.startsWith('/posts/200/replies')) {
      if (!path.endsWith('/children')) pageReads++;
      final items = path.endsWith('/children') ? children : replies;
      return Response<T>(
        requestOptions: RequestOptions(path: path),
        data: {
          'replies': items,
          'total': items.length,
          'next_cursor': '',
        } as dynamic,
      );
    }
    if (path.endsWith('/featured-application-status')) {
      return Response<T>(
        requestOptions: RequestOptions(path: path),
        data: {'has_pending': false} as dynamic,
      );
    }
    if (path.startsWith('/posts/200')) {
      return Response<T>(
        requestOptions: RequestOptions(path: path),
        data: {
          'id': 200,
          'title': '测试帖子',
          'content': '内容',
          'board_id': 1,
          'author_id': 1,
          'created_at': '2026-08-01T00:00:00.000Z',
          'images': <dynamic>[],
          'reply_count': replies.length,
        } as dynamic,
      );
    }
    return Response<T>(
      requestOptions: RequestOptions(path: path),
      data: {} as dynamic,
    );
  }

  @override
  Future<Response<T>> post<T>(
    String path, {
    Object? data,
    Map<String, dynamic>? queryParameters,
    Options? options,
    CancelToken? cancelToken,
    void Function(int, int)? onSendProgress,
    void Function(int, int)? onReceiveProgress,
  }) async {
    lastPath = path;
    likeRequests++;
    await Future<void>.delayed(likeDelay);
    if (likeShouldFail) {
      throw DioException(
        requestOptions: RequestOptions(path: path),
        error: 'network down',
      );
    }
    if (likeConflict) {
      throw DioException(
        requestOptions: RequestOptions(path: path),
        response: Response(
          requestOptions: RequestOptions(path: path),
          statusCode: 409,
          data: {'error': '该回复当前不允许点赞'},
        ),
        type: DioExceptionType.badResponse,
      );
    }
    return Response<T>(
      requestOptions: RequestOptions(path: path),
      statusCode: 200,
      data: {'message': '已点赞'} as dynamic,
    );
  }

  @override
  Future<Response<T>> delete<T>(
    String path, {
    Object? data,
    Map<String, dynamic>? queryParameters,
    Options? options,
    CancelToken? cancelToken,
    void Function(int, int)? onSendProgress,
    void Function(int, int)? onReceiveProgress,
  }) async {
    lastPath = path;
    unlikeRequests++;
    await Future<void>.delayed(likeDelay);
    if (likeShouldFail) {
      throw DioException(
        requestOptions: RequestOptions(path: path),
        error: 'network down',
      );
    }
    return Response<T>(
      requestOptions: RequestOptions(path: path),
      statusCode: 200,
      data: {'message': '已取消点赞'} as dynamic,
    );
  }
}

class LikeTestAuthProvider extends Fake
    with ChangeNotifier
    implements AuthProvider {
  LikeTestAuthProvider(this._dio);
  final LikeScenarioDio _dio;

  @override
  bool get isLoggedIn => true;

  @override
  int get accountSessionEpoch => 0;

  @override
  String? get token => 'test-token';

  @override
  User? get user => User(
        id: 1,
        studentId: '123',
        nickname: 'Test',
        avatar: '',
        createdAt: DateTime.now(),
      );

  @override
  Dio get dio => _dio;
}

class LikeTestPostProvider extends Fake
    with ChangeNotifier
    implements PostProvider {
  LikeTestPostProvider(this._dio);
  final LikeScenarioDio _dio;

  @override
  Post? postFor(int postId) => null;

  @override
  void updatePostInCache(Post post) {}

  @override
  Future<ReplyLikeRequestResult> likeReply(int replyId) =>
      _dioLike(replyId, like: true);

  @override
  Future<ReplyLikeRequestResult> unlikeReply(int replyId) =>
      _dioLike(replyId, like: false);

  Future<ReplyLikeRequestResult> _dioLike(int replyId,
      {required bool like}) async {
    try {
      if (like) {
        await _dio.post('/replies/$replyId/like');
      } else {
        await _dio.delete('/replies/$replyId/like');
      }
      return const ReplyLikeRequestResult(success: true, conflict: false);
    } on DioException catch (e) {
      final statusCode = e.response?.statusCode;
      return ReplyLikeRequestResult(
        success: false,
        conflict: statusCode != null && statusCode >= 400 && statusCode < 500,
        errorMessage: '点赞失败',
      );
    }
  }
}

class LikeTestThemeProvider extends ThemeProvider {
  LikeTestThemeProvider() : super(loadOnStart: false);
}

Map<String, dynamic> replyJson(int id,
    {int likeCount = 12, bool isLiked = false}) {
  return {
    'id': id,
    'post_id': 200,
    'parent_reply_id': id == 2 ? 1 : null,
    'author_id': 2,
    'content': '评论内容 $id',
    'status': 'normal',
    'like_count': likeCount,
    'is_liked': isLiked,
    'images': <dynamic>[],
    'author': {
      'id': 2,
      'student_id': 'S2',
      'nickname': '小张',
      'avatar': '',
      'created_at': '2026-01-01T00:00:00.000Z',
    },
    'created_at': '2026-08-01T00:00:00.000Z',
  };
}

Widget buildApp(LikeScenarioDio dio) {
  return MultiProvider(
    providers: [
      ChangeNotifierProvider<AuthProvider>(
        create: (_) => LikeTestAuthProvider(dio),
      ),
      ChangeNotifierProvider<PostProvider>(
        create: (_) => LikeTestPostProvider(dio),
      ),
      ChangeNotifierProvider<ThemeProvider>(
        create: (_) => LikeTestThemeProvider(),
      ),
    ],
    child: const MaterialApp(
      home: PostDetailScreen(postId: 200),
    ),
  );
}

Future<LikeScenarioDio> pumpDetailWithReply(WidgetTester tester,
    {LikeScenarioDio? dio}) async {
  final d = dio ??
      LikeScenarioDio(replies: [
        replyJson(1, likeCount: 12, isLiked: false),
      ]);
  await tester.pumpWidget(buildApp(d));
  await tester.pumpAndSettle();
  return d;
}

void main() {
  test('迟到的读取不能撤销点赞，服务端确认后可同步其他设备的变化', () {
    final likes = ReplyLikeState();
    final old = Reply.fromJson(replyJson(3, likeCount: 5));
    final previous = likes.begin(old)!;
    final delayed = likes.startRead();
    likes.finish(previous, success: true);
    likes.observe([old], delayed);
    likes.observe([old], 0);
    expect(likes.current(old).likeCount, 6);
    likes.observe(
        [old.copyWith(isLiked: true, likeCount: 8)], likes.startRead());
    likes.observe([old], delayed);
    expect(likes.current(old).likeCount, 8);
    likes.observe([old], likes.startRead());
    expect(likes.current(old).likeCount, 5);
    expect(likes.current(old).isLiked, isFalse);
  });

  test('点赞后另一设备直接取消，首个新请求可以同步相反状态', () {
    final likes = ReplyLikeState();
    final old = Reply.fromJson(replyJson(9, likeCount: 2));
    final previous = likes.begin(old)!;
    final stale = likes.startRead();
    likes.finish(previous, success: true);
    likes.observe([], likes.startRead());
    expect(likes.current(old).isLiked, isTrue);
    likes.observe([old.copyWith(likeCount: 4)], likes.startRead());
    likes.observe([old.copyWith(isLiked: true, likeCount: 3)], stale);
    expect(likes.current(old).isLiked, isFalse);
    expect(likes.current(old).likeCount, 4);
  });

  testWidgets('只在楼中楼补拉到的回复支持连续点赞和取消', (tester) async {
    await setGoldenViewport(tester, GoldenViewports.phone390x844);
    final dio = LikeScenarioDio(replies: [
      {...replyJson(1), 'child_reply_count': 2},
      replyJson(2),
    ])
      ..children = [
        {...replyJson(3, likeCount: 5), 'parent_reply_id': 1},
      ];
    await pumpDetailWithReply(tester, dio: dio);
    await tester.tap(find.textContaining('评论内容 2'));
    await tester.pumpAndSettle();

    final sheet = find.byKey(const ValueKey('reply-thread-surface'));
    Finder inside(Finder match) => find.descendant(of: sheet, matching: match);
    await tester.ensureVisible(inside(find.text('5')));
    await tester.pumpAndSettle();
    await tester.tap(inside(find.byIcon(AppIcons.heart)).last);
    await tester.pumpAndSettle();
    expect(inside(find.text('6')), findsOneWidget);
    // 另一条评论冲突会触发主列表强刷，强刷结果中没有第 3 条。
    final reads = dio.pageReads;
    dio.likeConflict = true;
    await tester.tap(inside(find.byIcon(AppIcons.heart)).first);
    await tester.pumpAndSettle();
    expect(dio.pageReads, greaterThan(reads));
    expect(inside(find.text('6')), findsOneWidget);
    dio.likeConflict = false;
    await tester.tap(inside(find.byIcon(AppIcons.heartFill)));
    await tester.pumpAndSettle();
    expect(inside(find.text('5')), findsOneWidget);
    expect((dio.likeRequests, dio.unlikeRequests), (2, 1));
  });

  testWidgets('成功：♡12 → 点击 → 立即 ♥13 → 2xx → 保持 ♥13', (tester) async {
    final dio = await pumpDetailWithReply(tester);

    // 初始：未点赞，显示空心
    expect(find.byIcon(AppIcons.heart), findsWidgets);
    expect(find.text('12'), findsWidgets);

    await tester.tap(find.byKey(const ValueKey('reply-like-icon-1-false')));
    await tester.pump();

    // 乐观更新：立即变成实心
    expect(find.byIcon(AppIcons.heartFill), findsWidgets);
    expect(find.text('13'), findsWidgets);

    // 请求完成
    await tester.pumpAndSettle();
    expect(find.byIcon(AppIcons.heartFill), findsWidgets);
    expect(find.text('13'), findsWidgets);
    expect(dio.likeRequests, 1);
  });

  testWidgets('网络失败：♡12 → ♥13 → fail → 回滚 ♡12', (tester) async {
    await pumpDetailWithReply(
      tester,
      dio: LikeScenarioDio(
        replies: [replyJson(1, likeCount: 12, isLiked: false)],
        likeShouldFail: true,
      ),
    );

    await tester.tap(find.byKey(const ValueKey('reply-like-icon-1-false')));
    await tester.pump();
    expect(find.byIcon(AppIcons.heartFill), findsWidgets);

    await tester.pumpAndSettle();
    // 回滚
    expect(find.byIcon(AppIcons.heart), findsWidgets);
    expect(find.byIcon(AppIcons.heartFill), findsNothing);
    expect(find.text('12'), findsWidgets);
  });

  testWidgets('取消点赞失败：♥13 → ♡12 → fail → 回滚 ♥13', (tester) async {
    final dio = await pumpDetailWithReply(
      tester,
      dio: LikeScenarioDio(
        replies: [replyJson(1, likeCount: 13, isLiked: true)],
        likeShouldFail: true,
      ),
    );

    await tester.tap(find.byIcon(AppIcons.heartFill).first);
    await tester.pump();
    expect(find.byIcon(AppIcons.heart), findsWidgets);
    expect(find.text('12'), findsWidgets);

    await tester.pumpAndSettle();
    // 回滚到已点赞
    expect(find.byIcon(AppIcons.heartFill), findsWidgets);
    expect(find.text('13'), findsWidgets);
    expect(dio.unlikeRequests, 1);
  });

  testWidgets('pending：请求未结束前二次点击不发第二个请求', (tester) async {
    final dio = await pumpDetailWithReply(
      tester,
      dio: LikeScenarioDio(
        replies: [replyJson(1, likeCount: 12, isLiked: false)],
        likeDelay: const Duration(milliseconds: 200),
      ),
    );

    await tester.tap(find.byKey(const ValueKey('reply-like-icon-1-false')));
    await tester.pump(const Duration(milliseconds: 50));

    // 在途期间再点一次：应被 pending 拦截
    await tester.tap(find.byIcon(AppIcons.heartFill).first, warnIfMissed: false);
    await tester.pump(const Duration(milliseconds: 50));
    await tester.pumpAndSettle();

    expect(dio.likeRequests, 1, reason: '防连点：只能发一个请求');
  });

  testWidgets('409 冲突：回滚并重新拉取回复列表', (tester) async {
    await pumpDetailWithReply(
      tester,
      dio: LikeScenarioDio(
        replies: [replyJson(1, likeCount: 12, isLiked: false)],
        likeConflict: true,
      ),
    );

    await tester.tap(find.byKey(const ValueKey('reply-like-icon-1-false')));
    await tester.pumpAndSettle();

    // 回滚到服务端一致的旧状态
    expect(find.byIcon(AppIcons.heart), findsWidgets);
    expect(find.text('12'), findsWidgets);
  });
}
