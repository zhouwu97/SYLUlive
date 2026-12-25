import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shenliyuan/models/post.dart';
import 'package:shenliyuan/models/reply.dart';
import 'package:shenliyuan/models/user.dart';
import 'package:shenliyuan/providers/auth_provider.dart';
import 'package:shenliyuan/providers/post_provider.dart';
import 'package:shenliyuan/providers/theme_provider.dart';
import 'package:shenliyuan/screens/post_detail/reply_timeline.dart';
import 'package:shenliyuan/screens/post_detail_screen.dart';

/// 可控回复排序 Dio：hot 慢 / latest 快，用于验证 requestVersion。
class SortRaceDio extends Fake implements Dio {
  SortRaceDio({
    this.postDelay = Duration.zero,
    this.hotDelay = Duration.zero,
    this.latestDelay = Duration.zero,
  });

  final Duration postDelay;
  bool postCompleted = false;
  int account = 1;
  bool failFirst = false;
  bool paging = false;
  int pageAttempts = 0;

  final Duration hotDelay;
  final Duration latestDelay;

  final List<String> requestedSorts = [];
  int hotRequests = 0;
  int latestRequests = 0;

  @override
  Future<Response<T>> get<T>(
    String path, {
    Object? data,
    Map<String, dynamic>? queryParameters,
    Options? options,
    CancelToken? cancelToken,
    void Function(int, int)? onReceiveProgress,
  }) async {
    if (path.startsWith('/posts/300/replies')) {
      final sort = queryParameters?['sort'] as String? ?? 'hot';
      requestedSorts.add(sort);
      final owner = account;
      if (failFirst) {
        failFirst = false;
        throw DioException(requestOptions: RequestOptions(path: path));
      }
      if (queryParameters?['cursor'] == 'p2') {
        if (++pageAttempts == 1) {
          throw DioException(requestOptions: RequestOptions(path: path));
        }
        return Response<T>(
            requestOptions: RequestOptions(path: path),
            data: {
              'replies': [
                _reply(1, '重复首条'),
                _reply(2, '下一页'),
                _reply(2, '重复下一页')
              ],
              'total': 2,
              'next_cursor': '',
            } as dynamic);
      }
      final delay = owner == 2
          ? Duration.zero
          : (sort == 'latest' ? latestDelay : hotDelay);
      await Future<void>.delayed(delay);
      if (sort == 'latest') latestRequests++;
      if (sort == 'hot') hotRequests++;
      final data = <String, dynamic>{
        'replies': <Map<String, dynamic>>[
          _reply(
              1,
              owner == 2
                  ? '新账号评论'
                  : sort == 'latest'
                      ? '最新第一条'
                      : '热门第一条'),
        ],
        'total': paging ? 2 : 1,
        'next_cursor': paging ? 'p2' : '',
      };
      return Response<T>(
        requestOptions: RequestOptions(path: path),
        data: data as dynamic,
      );
    }
    if (path.endsWith('/featured-application-status')) {
      return Response<T>(
        requestOptions: RequestOptions(path: path),
        data: {'has_pending': false} as dynamic,
      );
    }
    if (path.startsWith('/posts/300')) {
      await Future<void>.delayed(postDelay);
      postCompleted = true;
      return Response<T>(
        requestOptions: RequestOptions(path: path),
        data: {
          'id': 300,
          'title': '排序测试帖',
          'reply_count': paging ? 2 : 1,
          'content': '内容',
          'board_id': 1,
          'author_id': 1,
          'created_at': '2026-08-01T00:00:00.000Z',
          'images': <dynamic>[],
        } as dynamic,
      );
    }
    return Response<T>(
      requestOptions: RequestOptions(path: path),
      data: {} as dynamic,
    );
  }

  Map<String, dynamic> _reply(int id, String content) => {
        'id': id,
        'post_id': 300,
        'author_id': 2,
        'content': content,
        'status': 'normal',
        'like_count': 0,
        'is_liked': false,
        'images': <dynamic>[],
        'created_at': '2026-08-01T00:00:00.000Z',
      };
}

class RaceAuthProvider extends Fake
    with ChangeNotifier
    implements AuthProvider {
  RaceAuthProvider(this._dio);
  final SortRaceDio _dio;

  @override
  bool get isLoggedIn => true;

  @override
  int get accountSessionEpoch => _dio.account;
  void reLogin() {
    _dio.account++;
    notifyListeners();
  }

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

class RacePostProvider extends Fake
    with ChangeNotifier
    implements PostProvider {
  @override
  Post? postFor(int postId) => null;

  @override
  void updatePostInCache(Post post) {}
}

class RaceThemeProvider extends ThemeProvider {
  RaceThemeProvider() : super(loadOnStart: false);
}

Widget buildRaceApp(SortRaceDio dio) {
  return MultiProvider(
    providers: [
      ChangeNotifierProvider<AuthProvider>(
        create: (_) => RaceAuthProvider(dio),
      ),
      ChangeNotifierProvider<PostProvider>(
        create: (_) => RacePostProvider(),
      ),
      ChangeNotifierProvider<ThemeProvider>(
        create: (_) => RaceThemeProvider(),
      ),
    ],
    child: const MaterialApp(
      home: PostDetailScreen(postId: 300),
    ),
  );
}

void main() {
  test('自己刚发的回复重新拉取后仍排最前，切换排序后按服务器顺序', () async {
    final timeline = ReplyTimeline(RaceAuthProvider(SortRaceDio()), 300);
    addTearDown(timeline.dispose);
    Reply mine(int id) => Reply(
        id: id,
        postId: 300,
        authorId: 1,
        content: '刚发的',
        createdAt: DateTime(2026, 8, 2));
    await timeline.load();
    timeline.insertDraft(mine(-1), 1);
    timeline.finishDraft(-1, mine(9));
    await timeline.load();
    expect(timeline.roots.map((r) => r.id), [9, 1]);
    await timeline.load(order: 'latest');
    expect(timeline.roots.map((r) => r.id), [1]);
  });

  testWidgets('同一账号重新登录后，旧首屏请求不得覆盖新会话', (tester) async {
    final dio = SortRaceDio(hotDelay: const Duration(seconds: 2));
    await tester.pumpWidget(buildRaceApp(dio));
    await tester.pump(const Duration(milliseconds: 30));
    final auth = tester
        .element(find.byType(PostDetailScreen))
        .read<AuthProvider>() as RaceAuthProvider;
    expect(dio.requestedSorts, ['hot']);
    auth.reLogin();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    await tester.pump(const Duration(milliseconds: 50));
    expect(find.textContaining('新账号评论'), findsOneWidget);
    await tester.pump(const Duration(seconds: 3));
    await tester.pumpAndSettle();
    expect(dio.requestedSorts, ['hot', 'hot']);
    expect(find.textContaining('热门第一条'), findsNothing);
    expect(find.textContaining('新账号评论'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('首屏和翻页失败均能原地重试，重复评论不改变已有行', (tester) async {
    final dio = SortRaceDio()
      ..failFirst = true
      ..paging = true;
    await tester.pumpWidget(buildRaceApp(dio));
    await tester.pumpAndSettle();
    Future<void> tap(String label) async {
      final target = find.text(label);
      await tester.ensureVisible(target);
      await tester.pumpAndSettle();
      await tester.tap(target);
      await tester.pumpAndSettle();
    }

    const retry = '回复加载失败，点击重试';
    await tap(retry);
    expect(find.textContaining('热门第一条'), findsOneWidget);
    await tap('加载更多回复');
    expect(find.textContaining('热门第一条'), findsOneWidget);
    await tap(retry);
    expect(dio.pageAttempts, 2);
    expect(find.textContaining('热门第一条'), findsOneWidget);
    expect(find.textContaining('下一页'), findsOneWidget);
    expect(find.textContaining('重复'), findsNothing);
    expect(find.text('加载更多回复'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('评论与正文并行请求，短时间重新打开不重复下载评论', (tester) async {
    final dio = SortRaceDio(postDelay: const Duration(seconds: 1));
    await tester.pumpWidget(buildRaceApp(dio));
    await tester.pump(const Duration(milliseconds: 100));
    expect(dio.hotRequests, 1);
    expect(dio.postCompleted, isFalse);
    await tester.pumpAndSettle();
    expect(find.textContaining('热门第一条'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    await tester.pumpWidget(buildRaceApp(dio));
    await tester.pumpAndSettle();
    expect(find.textContaining('热门第一条'), findsOneWidget);
    expect(dio.hotRequests, 1);
  });

  testWidgets('Hot 慢 / Latest 快：最终显示最后一次选择的结果', (tester) async {
    final dio = SortRaceDio(
      hotDelay: const Duration(milliseconds: 300),
      latestDelay: const Duration(milliseconds: 50),
    );
    await tester.pumpWidget(buildRaceApp(dio));
    await tester.pumpAndSettle();

    // 默认 hot（首次加载完成）
    expect(dio.requestedSorts.first, 'hot');
    expect(find.textContaining('热门第一条'), findsOneWidget);

    // 打开排序弹层并切到 Latest
    await tester.tap(find.byKey(const ValueKey('reply-sort-selector')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('最新回复').last);
    await tester.pumpAndSettle();
    expect(dio.latestRequests, greaterThanOrEqualTo(1));
    expect(find.textContaining('最新第一条'), findsOneWidget);

    // 切到 Hot（慢请求），马上又切 Latest（快请求）
    await tester.tap(find.byKey(const ValueKey('reply-sort-selector')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('热门回复').last);
    await tester.pump(const Duration(milliseconds: 30));
    await tester.tap(find.byKey(const ValueKey('reply-sort-selector')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('最新回复').last);
    await tester.pumpAndSettle();

    // 最终选择的是最新，必须显示最新内容（不能被慢的 hot 响应覆盖）
    expect(find.textContaining('最新第一条'), findsWidgets);
    expect(find.textContaining('热门第一条'), findsNothing);
  });

  testWidgets('切换排序只刷新回复，不重新请求帖子详情', (tester) async {
    final dio = SortRaceDio();
    await tester.pumpWidget(buildRaceApp(dio));
    await tester.pumpAndSettle();

    final repliesRequestsBefore = dio.requestedSorts.length;

    // 当前已是最新（默认 hot 后切一次），再切回 hot，只应多一次 replies 请求。
    await tester.tap(find.byKey(const ValueKey('reply-sort-selector')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('最新回复').last);
    await tester.pumpAndSettle();
    expect(dio.requestedSorts.length, repliesRequestsBefore + 1);
  });
}
