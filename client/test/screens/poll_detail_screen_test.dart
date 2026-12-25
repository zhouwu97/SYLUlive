import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:visibility_detector/visibility_detector.dart';
import 'package:provider/provider.dart';
import 'package:shenliyuan/models/post.dart';
import 'package:shenliyuan/models/user.dart';
import 'package:shenliyuan/providers/auth_provider.dart';
import 'package:shenliyuan/providers/poll_provider.dart';
import 'package:shenliyuan/providers/post_provider.dart';
import 'package:shenliyuan/services/poll_service.dart';
import 'package:shenliyuan/screens/poll/poll_detail_screen.dart';
import 'package:shenliyuan/widgets/post_reply/post_reply_list.dart';

Map<String, dynamic> _pollJson() => {
      'id': 1,
      'title': '评论失败也应显示投票',
      'content': '',
      'board_id': 1,
      'author_id': 2,
      'post_type': 'poll',
      'content_kind': 'poll',
      'created_at': '2026-07-18T12:00:00Z',
      'poll_meta': {
        'id': 1,
        'post_id': 1,
        'category': 'other',
        'selection_mode': 'single',
        'max_choices': 1,
        'results_visibility': 'always',
        'allow_change': true,
        'status': 'active',
        'effective_status': 'active',
        'ends_at': '2026-07-20T12:00:00Z',
        'remaining_seconds': 3600,
        'participant_count': 0,
        'has_voted': false,
        'results_visible': true,
        'can_vote': false,
        'can_change': false,
        'is_owner': false,
        'options': [
          {
            'id': 10,
            'text': '选项一',
            'sort_order': 0,
            'vote_count': 0,
            'ratio': 0
          }
        ],
      },
    };

Map<String, dynamic> _replyJson() => {
      'id': 21,
      'post_id': 1,
      'author_id': 7,
      'content': '这是统一后的评论',
      'created_at': DateTime.now()
          .subtract(const Duration(minutes: 3))
          .toUtc()
          .toIso8601String(),
      'author': {
        'id': 7,
        'nickname': '测试同学',
        'avatar': '',
        'exp': 2500,
      },
    };

class _NotificationAuth extends AuthProvider {
  _NotificationAuth(super.dio) : super(loadStoredAuth: false);
  int account = 7;
  int generation = 0;
  @override
  User? get user => User(
      id: account, studentId: '', nickname: '通知测试', createdAt: DateTime(2026));
  @override
  int get sessionGeneration => generation;
  @override
  bool get isLoggedIn => true;
}

Widget _buildScreen(Dio dio,
    {Post? initialPost, int? targetReplyId, AuthProvider? notificationAuth}) {
  final auth = notificationAuth ?? AuthProvider(dio, loadStoredAuth: false);
  return MultiProvider(
    providers: [
      ChangeNotifierProvider.value(value: auth),
      ChangeNotifierProvider(create: (_) => PollProvider(PollService(dio))),
      ChangeNotifierProvider(create: (_) => PostProvider(dio)),
    ],
    child: MaterialApp(
      home: PollDetailScreen(
          pollId: 1, initialPost: initialPost, targetReplyId: targetReplyId),
    ),
  );
}

void main() {
  setUp(() {
    final previous = VisibilityDetectorController.instance.updateInterval;
    VisibilityDetectorController.instance.updateInterval = Duration.zero;
    addTearDown(
        () => VisibilityDetectorController.instance.updateInterval = previous);
  });
  testWidgets('投票回复深链定位后兼容旧服务消费单条通知并同步原生', (tester) async {
    final nativeCalls = <MethodCall>[];
    final writes = <Object?>[];
    const channel = MethodChannel('shenliyuan/notification_open');
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel,
        (call) async {
      nativeCalls.add(call);
      return null;
    });
    addTearDown(() => tester.binding.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null));
    final dio = Dio()
      ..interceptors.add(InterceptorsWrapper(onRequest: (o, h) {
        Object? data;
        if (o.path == '/polls/1') {
          data = _pollJson();
        } else if (o.path == '/posts/1/replies') {
          data = {'replies': [], 'total': 1};
        } else if (o.path.endsWith('/context')) {
          data = {'reply': _replyJson(), 'root_reply': _replyJson()};
        } else if (o.path == '/notifications') {
          data = [
            {'id': 12, 'type': 'reply', 'post_id': 1, 'related_id': 21}
          ];
        } else if (o.method == 'POST' &&
            o.path == '/notifications/read-selected') {
          writes.add(o.data);
          if ((o.data as Map).containsKey('post_id')) {
            h.reject(DioException(
                requestOptions: o,
                response: Response(requestOptions: o, statusCode: 400)));
            return;
          }
          data = {'updated': 1};
        } else {
          h.reject(DioException(requestOptions: o));
          return;
        }
        h.resolve(Response(requestOptions: o, statusCode: 200, data: data));
      }));
    await tester.pumpWidget(_buildScreen(dio,
        initialPost: Post.fromJson(_pollJson()),
        targetReplyId: 21,
        notificationAuth: _NotificationAuth(dio)));
    await tester.pumpAndSettle();
    expect(find.text('这是统一后的评论'), findsOneWidget);
    await tester.ensureVisible(find.text('这是统一后的评论'));
    await tester.pumpAndSettle();
    await tester.pump(const Duration(milliseconds: 550));
    await tester.pump(const Duration(milliseconds: 700));
    await tester.pump(const Duration(milliseconds: 60));
    expect(writes, [
      {'post_id': 1, 'reply_id': 21},
      {
        'ids': [12]
      }
    ]);
    expect(nativeCalls.single.arguments, {
      'recipient_user_id': 7,
      'ids': [12],
      'reply_ids': [21]
    });
    expect(tester.takeException(), isNull);
  });

  testWidgets('目标读取期间切换账号不消费投票回复通知', (tester) async {
    final gate = Completer<void>();
    var writes = 0;
    var locating = false;
    final dio = Dio()
      ..interceptors.add(InterceptorsWrapper(onRequest: (o, h) async {
        if (o.method == 'POST') {
          writes++;
        }
        Object? data;
        if (o.path == '/polls/1') {
          data = _pollJson();
        } else if (o.path.endsWith('/context')) {
          locating = true;
          await gate.future;
          data = {'reply': _replyJson(), 'root_reply': _replyJson()};
        } else if (o.path == '/posts/1/replies') {
          data = {'replies': [], 'total': 1};
        } else {
          h.reject(DioException(requestOptions: o));
          return;
        }
        h.resolve(Response(requestOptions: o, statusCode: 200, data: data));
      }));
    final auth = _NotificationAuth(dio);
    await tester.pumpWidget(_buildScreen(dio,
        initialPost: Post.fromJson(_pollJson()),
        targetReplyId: 21,
        notificationAuth: auth));
    await tester.pumpAndSettle();
    expect(locating, isTrue);
    auth.account = 8;
    auth.generation++;
    auth.notifyListeners();
    gate.complete();
    await tester.pumpAndSettle();
    expect(writes, 0);
    expect(find.text('这是统一后的评论'), findsNothing);
  });
  testWidgets('评论接口失败时投票主体仍然显示', (tester) async {
    final dio = Dio();
    dio.interceptors.add(InterceptorsWrapper(onRequest: (options, handler) {
      if (options.path == '/polls/1') {
        handler.resolve(Response(
            requestOptions: options, statusCode: 200, data: _pollJson()));
      } else {
        handler.reject(DioException(
            requestOptions: options, type: DioExceptionType.connectionError));
      }
    }));
    await tester.pumpWidget(_buildScreen(dio));
    await tester.pumpAndSettle();
    expect(find.text('评论失败也应显示投票'), findsOneWidget);
    expect(find.text('投票不存在或已删除'), findsNothing);
  });

  testWidgets('投票详情始终显示评论栏且默认不聚焦', (tester) async {
    final dio = Dio();
    dio.interceptors.add(InterceptorsWrapper(onRequest: (options, handler) {
      if (options.path == '/polls/1') {
        handler.resolve(
          Response(
            requestOptions: options,
            statusCode: 200,
            data: _pollJson(),
          ),
        );
        return;
      }
      if (options.path == '/posts/1/replies') {
        handler.resolve(
          Response(
            requestOptions: options,
            statusCode: 200,
            data: const {
              'replies': <dynamic>[],
              'total': 0,
              'next_cursor': '',
            },
          ),
        );
        return;
      }
      handler.reject(DioException(requestOptions: options));
    }));

    await tester.pumpWidget(_buildScreen(dio));
    await tester.pumpAndSettle();

    expect(
        find.byKey(const ValueKey('post-reply-image-button')), findsOneWidget);
    final input = find.byKey(const ValueKey('post-reply-input'));
    expect(input, findsOneWidget);
    expect(
        find.byKey(const ValueKey('post-reply-emoji-button')), findsOneWidget);
    expect(
        find.byKey(const ValueKey('post-reply-send-button')), findsNothing);
    expect(tester.widget<TextField>(input).focusNode?.hasFocus, isFalse);
  });

  testWidgets('主体加载失败时展示错误和重试，而不是误报不存在', (tester) async {
    final dio = Dio();
    dio.interceptors.add(InterceptorsWrapper(onRequest: (options, handler) {
      if (options.path == '/posts/1/replies') {
        handler.resolve(
            Response(requestOptions: options, statusCode: 200, data: const {
          'replies': <dynamic>[],
          'total': 0,
          'next_cursor': '',
        }));
        return;
      }
      handler.reject(DioException(
        requestOptions: options,
        response: Response(
          requestOptions: options,
          statusCode: 503,
          data: {'code': 'temporarily_unavailable', 'error': '服务暂时不可用'},
        ),
      ));
    }));
    await tester.pumpWidget(_buildScreen(dio));
    await tester.pumpAndSettle();
    expect(find.text('服务暂时不可用'), findsOneWidget);
    expect(find.text('投票不存在或已删除'), findsNothing);
    expect(find.text('重试'), findsOneWidget);
  });

  testWidgets('刷新失败时保留已有投票并显示顶部错误', (tester) async {
    final dio = Dio();
    dio.interceptors.add(InterceptorsWrapper(onRequest: (options, handler) {
      if (options.path == '/posts/1/replies') {
        handler.resolve(
            Response(requestOptions: options, statusCode: 200, data: const {
          'replies': <dynamic>[],
          'total': 0,
          'next_cursor': '',
        }));
        return;
      }
      handler.reject(DioException(
        requestOptions: options,
        response: Response(
          requestOptions: options,
          statusCode: 500,
          data: {'code': 'server_error', 'error': '服务端暂时不可用'},
        ),
      ));
    }));
    await tester.pumpWidget(
      _buildScreen(dio, initialPost: Post.fromJson(_pollJson())),
    );
    await tester.pumpAndSettle();
    expect(find.text('评论失败也应显示投票'), findsOneWidget);
    expect(find.text('服务端暂时不可用'), findsOneWidget);
  });

  testWidgets('已有投票数据时优先加载评论再刷新详情', (tester) async {
    final dio = Dio();
    final requestOrder = <String>[];
    dio.interceptors.add(InterceptorsWrapper(onRequest: (options, handler) {
      requestOrder.add(options.path);
      if (options.path == '/posts/1/replies') {
        handler.resolve(
          Response(requestOptions: options, statusCode: 200, data: const {
            'replies': <dynamic>[],
            'total': 0,
            'next_cursor': '',
          }),
        );
        return;
      }
      if (options.path == '/polls/1') {
        handler.resolve(
          Response(
            requestOptions: options,
            statusCode: 200,
            data: _pollJson(),
          ),
        );
        return;
      }
      handler.reject(DioException(requestOptions: options));
    }));

    await tester.pumpWidget(
      _buildScreen(dio, initialPost: Post.fromJson(_pollJson())),
    );
    await tester.pumpAndSettle();

    expect(
      requestOrder.take(2),
      orderedEquals(['/posts/1/replies', '/polls/1']),
    );
  });

  testWidgets('投票评论使用普通帖子公共评论项', (tester) async {
    final dio = Dio();
    dio.interceptors.add(InterceptorsWrapper(onRequest: (options, handler) {
      if (options.path == '/polls/1') {
        handler.resolve(
          Response(
            requestOptions: options,
            statusCode: 200,
            data: _pollJson(),
          ),
        );
        return;
      }
      if (options.path == '/posts/1/replies') {
        handler.resolve(
          Response(
            requestOptions: options,
            statusCode: 200,
            data: {
              'replies': <dynamic>[_replyJson()],
              'total': 1,
              'next_cursor': '',
            },
          ),
        );
        return;
      }
      handler.reject(DioException(requestOptions: options));
    }));

    await tester.pumpWidget(
      _buildScreen(dio, initialPost: Post.fromJson(_pollJson())),
    );
    await tester.pumpAndSettle();

    expect(find.byType(PostReplyItem), findsOneWidget);
    expect(find.text('测试同学'), findsOneWidget);
    expect(find.text('Lv.6'), findsOneWidget);
    expect(find.text('这是统一后的评论'), findsOneWidget);
    expect(find.bySemanticsLabel('回复'), findsOneWidget);
    expect(find.text('3分钟前'), findsOneWidget);
  });

  testWidgets('评论刷新失败时继续显示已有评论', (tester) async {
    final dio = Dio();
    var replyRequestCount = 0;
    dio.interceptors.add(InterceptorsWrapper(onRequest: (options, handler) {
      if (options.path == '/polls/1') {
        handler.resolve(
          Response(
            requestOptions: options,
            statusCode: 200,
            data: _pollJson(),
          ),
        );
        return;
      }
      if (options.path == '/posts/1/replies') {
        replyRequestCount++;
        if (replyRequestCount == 1) {
          handler.resolve(
            Response(
              requestOptions: options,
              statusCode: 200,
              data: {
                'replies': <dynamic>[_replyJson()],
                'total': 1,
                'next_cursor': '',
              },
            ),
          );
        } else {
          handler.reject(
            DioException(
              requestOptions: options,
              response: Response(
                requestOptions: options,
                statusCode: 503,
                data: {'error': '评论服务暂时不可用'},
              ),
            ),
          );
        }
        return;
      }
      handler.reject(DioException(requestOptions: options));
    }));

    await tester.pumpWidget(
      _buildScreen(dio, initialPost: Post.fromJson(_pollJson())),
    );
    await tester.pumpAndSettle();
    expect(find.text('这是统一后的评论'), findsOneWidget);

    await tester.drag(find.byType(ListView).first, const Offset(0, 560));
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pumpAndSettle();

    expect(replyRequestCount, 2);
    expect(find.text('这是统一后的评论'), findsOneWidget);
    expect(find.textContaining('刷新失败，仍显示上次的回复'), findsOneWidget);
  });

  testWidgets('刷新抢占加载更多回复时清理旧的分页 loading 状态', (tester) async {
    final dio = Dio();
    final loadMoreStarted = Completer<void>();
    final releaseLoadMore = Completer<void>();
    var replyRequestCount = 0;
    dio.interceptors.add(
      InterceptorsWrapper(
        onRequest: (options, handler) {
          if (options.path == '/polls/1') {
            handler.resolve(
              Response(
                requestOptions: options,
                statusCode: 200,
                data: _pollJson(),
              ),
            );
            return;
          }
          if (options.path == '/posts/1/replies') {
            replyRequestCount++;
            final cursor = options.queryParameters['cursor']?.toString();
            if (cursor == 'next') {
              loadMoreStarted.complete();
              releaseLoadMore.future.then((_) {
                handler.resolve(
                  Response(
                    requestOptions: options,
                    statusCode: 200,
                    data: const {
                      'replies': <dynamic>[],
                      'total': 1,
                      'next_cursor': '',
                    },
                  ),
                );
              });
              return;
            }
            if (replyRequestCount == 1) {
              handler.resolve(
                Response(
                  requestOptions: options,
                  statusCode: 200,
                  data: {
                    'replies': <dynamic>[_replyJson()],
                    'total': 2,
                    'next_cursor': 'next',
                  },
                ),
              );
            } else {
              handler.reject(
                DioException(
                  requestOptions: options,
                  response: Response(
                    requestOptions: options,
                    statusCode: 503,
                    data: {'error': '评论服务暂时不可用'},
                  ),
                ),
              );
            }
            return;
          }
          handler.reject(DioException(requestOptions: options));
        },
      ),
    );

    await tester.pumpWidget(
      _buildScreen(dio, initialPost: Post.fromJson(_pollJson())),
    );
    await tester.pumpAndSettle();

    expect(replyRequestCount, 1);
    expect(find.text('这是统一后的评论'), findsOneWidget);
    await tester.drag(find.byType(ListView).first, const Offset(0, -600));
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.text('加载更多回复'), findsOneWidget);
    await tester.tap(find.text('加载更多回复'));
    await tester.pump(const Duration(milliseconds: 100));
    expect(loadMoreStarted.isCompleted, isTrue);

    final state = tester.state(find.byType(PollDetailScreen)) as dynamic;
    unawaited(state.reloadForTesting());
    await tester.pump(const Duration(milliseconds: 500));

    expect(find.text('这是统一后的评论'), findsOneWidget);
    expect(find.byType(CircularProgressIndicator), findsNothing);

    releaseLoadMore.complete();
    await tester.pumpAndSettle();
  });

  testWidgets('软键盘弹起时投票页面通过 bottom padding 避让输入栏', (tester) async {
    final dio = Dio();
    dio.interceptors.add(InterceptorsWrapper(onRequest: (options, handler) {
      if (options.path == '/polls/1') {
        handler.resolve(Response(
            requestOptions: options, statusCode: 200, data: _pollJson()));
        return;
      }
      if (options.path == '/posts/1/replies') {
        handler.resolve(Response(
            requestOptions: options, statusCode: 200, data: {'replies': []}));
        return;
      }
      handler.reject(DioException(requestOptions: options));
    }));

    await tester.pumpWidget(
      _buildScreen(dio, initialPost: Post.fromJson(_pollJson())),
    );
    await tester.pumpAndSettle();

    final initialComposerBottom = tester
        .getBottomLeft(
          find.byKey(const ValueKey('post-reply-composer')),
        )
        .dy;

    final dpr = tester.view.devicePixelRatio;
    // 注入系统软键盘高度 300 逻辑像素 (300 * dpr 物理像素)
    tester.view.viewInsets = FakeViewPadding(bottom: 300 * dpr);
    await tester.pump();

    final raisedComposerBottom = tester
        .getBottomLeft(
          find.byKey(const ValueKey('post-reply-composer')),
        )
        .dy;

    // 输入栏应被整体抬起 300 逻辑像素
    expect(initialComposerBottom - raisedComposerBottom, 300 - 12);

    tester.view.resetViewInsets();
    await tester.pump();
  });
}
