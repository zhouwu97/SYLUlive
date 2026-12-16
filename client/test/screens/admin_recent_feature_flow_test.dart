import 'dart:async';
import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shenliyuan/models/user.dart';
import 'package:shenliyuan/providers/auth_provider.dart';
import 'package:shenliyuan/providers/theme_provider.dart';
import 'package:shenliyuan/screens/admin_security_center_screen.dart';
import 'package:shenliyuan/screens/admin_teacher_governance_screen.dart';
import '../helpers/golden_viewport.dart';

typedef _ResponseFactory = Future<ResponseBody> Function(
    RequestOptions options);

class _CallbackAdapter implements HttpClientAdapter {
  const _CallbackAdapter(this.factory);

  final _ResponseFactory factory;

  @override
  void close({bool force = false}) {}

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<List<int>>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    await requestStream?.drain<void>();
    return factory(options);
  }
}

ResponseBody _json(Object? data, {int statusCode = 200}) {
  return ResponseBody.fromString(
    jsonEncode(data),
    statusCode,
    headers: {
      Headers.contentTypeHeader: ['application/json'],
    },
  );
}

class _AdminAuth extends AuthProvider {
  _AdminAuth(this.requests) : super(Dio(), loadStoredAuth: false);
  final Dio requests;
  bool admin = true;
  void revoke() {
    admin = false;
    notifyListeners();
  }

  @override
  Dio get dio => requests;

  @override
  bool get isLoggedIn => true;

  @override
  User get user => User(
      id: 1,
      studentId: '',
      nickname: '测试管理员',
      role: admin ? 'admin' : 'user',
      createdAt: DateTime(2026));
}

Widget _app(Widget home, HttpClientAdapter adapter) {
  final dio = Dio(BaseOptions(baseUrl: 'https://example.test'));
  dio.httpClientAdapter = adapter;
  return MultiProvider(
    providers: [
      ChangeNotifierProvider<AuthProvider>.value(
        value: _AdminAuth(dio),
      ),
      ChangeNotifierProvider<ThemeProvider>(create: (_) => ThemeProvider()),
    ],
    child: MaterialApp(home: home),
  );
}

Map<String, dynamic> _securityEvent(int id, String target, String status) => {
      'id': id,
      'event_type': 'login_failed',
      'severity': 'high',
      'status': status,
      'route': '/api/login',
      'method': 'POST',
      'target_masked': target,
      'attempt_count': 2,
      'actionable': true,
      'first_seen_at': '2026-09-22T08:00:00Z',
      'last_seen_at': '2026-09-22T08:00:00Z',
    };

void main() {
  testWidgets('安全中心快速切换筛选时忽略较晚返回的旧请求', (tester) async {
    tester.view.physicalSize = const Size(1200, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final staleResponse = Completer<ResponseBody>();
    final adapter = _CallbackAdapter((options) async {
      if (options.uri.path == '/admin/security/overview') {
        return _json({
          'range': '24h',
          'actionable_high_count': 1,
          'actionable_pending_count': 1,
          'protection': <String, dynamic>{},
        });
      }
      if (options.uri.path == '/admin/security/events') {
        final status = options.queryParameters['status'];
        final actionable = options.queryParameters['actionable'];
        if (status == 'active') {
          return _json({
            'items': [_securityEvent(1, '待处置账号', 'active')],
          });
        }
        if (status == 'all' && actionable == 'all') {
          return staleResponse.future;
        }
        if (status == 'resolved') {
          return _json({
            'items': [_securityEvent(3, '已处理账号', 'resolved')],
          });
        }
      }
      return _json({'error': 'not found'}, statusCode: 404);
    });

    await tester.pumpWidget(
      _app(const AdminSecurityCenterScreen(), adapter),
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('待处置账号'), findsOneWidget);

    await tester.tap(find.text('全部记录'));
    await tester.pump();
    await tester.tap(find.text('已处理'));
    await tester.pumpAndSettle();
    expect(find.textContaining('已处理账号'), findsOneWidget);

    staleResponse.complete(_json({
      'items': [_securityEvent(2, '旧筛选账号', 'active')],
    }));
    await tester.pumpAndSettle();

    expect(find.textContaining('已处理账号'), findsOneWidget);
    expect(find.textContaining('旧筛选账号'), findsNothing);
  });

  testWidgets('教师姓名变化后旧预览立即失效，失败时不能继续提交', (tester) async {
    tester.view.physicalSize = const Size(900, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    var previewRequests = 0;
    final adapter = _CallbackAdapter((options) async {
      if (options.uri.path == '/version') {
        return _json({
          'capabilities': {'teacher_governance_v1': true},
        });
      }
      if (options.uri.path == '/admin/teacher-governance/teachers') {
        return _json({
          'teachers': const [
            {
              'id': 1,
              'name': '张三',
              'course_subject_id': 10,
              'course_subject_name': '高等数学',
              'rating_count': 8,
            },
            {
              'id': 2,
              'name': '张三老师',
              'course_subject_id': 10,
              'course_subject_name': '高等数学',
              'rating_count': 2,
            },
          ],
          'has_more': false,
        });
      }
      if (options.uri.path == '/admin/teacher-governance/merge-preview') {
        previewRequests++;
        if (previewRequests == 1) {
          return _json({
            'keeper': {'id': 1, 'name': '张三'},
            'loser_ids': [2],
            'snapshot_token': 'old-preview-token',
            'merge_allowed': true,
            'ratings_migrated': 2,
          });
        }
        return _json(
          {'error': '预览服务暂不可用'},
          statusCode: 503,
        );
      }
      return _json({'error': 'not found'}, statusCode: 404);
    });

    await tester.pumpWidget(
      _app(
        const AdminTeacherGovernanceScreen(initialTab: 1),
        adapter,
      ),
    );
    await tester.pumpAndSettle();

    final checkboxes = find.byType(Checkbox);
    expect(checkboxes, findsNWidgets(2));
    await tester.tap(checkboxes.at(0));
    await tester.pump();
    await tester.tap(find.byType(Checkbox).at(1));
    await tester.pumpAndSettle();

    final openMerge = find.text('发起合并治理');
    await tester.ensureVisible(openMerge);
    await tester.tap(openMerge);
    await tester.pumpAndSettle();

    final oldSubmit = find.widgetWithText(FilledButton, '确认合并为「张三」');
    expect(oldSubmit, findsOneWidget);
    expect(tester.widget<FilledButton>(oldSubmit).onPressed, isNotNull);

    final nameField = find.widgetWithText(TextField, '合并后的规范教师姓名 (必填)');
    await tester.enterText(nameField, '新名字');
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpAndSettle();

    expect(find.text('预览服务暂不可用'), findsOneWidget);
    final newSubmit = find.widgetWithText(FilledButton, '确认合并为「新名字」');
    expect(newSubmit, findsOneWidget);
    expect(tester.widget<FilledButton>(newSubmit).onPressed, isNull);
    final auth = tester.element(newSubmit).read<AuthProvider>() as _AdminAuth;
    auth.revoke();
    await tester.pumpAndSettle();
    expect(find.text('账号或权限已变更，关闭窗口'), findsOneWidget);
    expect(newSubmit, findsNothing);
    await tester.tap(find.text('账号或权限已变更，关闭窗口'));
    await tester.pumpAndSettle();
    expect(find.text('仅管理员可访问教师与课程治理'), findsOneWidget);
  });

  testWidgets('协议错误拒绝整页，重试只将合法空数组展示为空态', (tester) async {
    await setGoldenViewport(tester, GoldenViewports.phone390x844);
    final responses = <Object>[
      {'data': []},
      {'teachers': null, 'items': []},
      {
        'teachers': [
          {'id': 9, 'name': '不能显示的半页数据'},
          false
        ]
      },
      {
        'teachers': [
          {'name': '缺少编号'}
        ]
      },
      {
        'teachers': [
          {'id': 5, 'name': false}
        ]
      },
      {'teachers': [], 'has_more': true},
      {'teachers': []},
    ];
    final adapter = _CallbackAdapter((options) async {
      if (options.path == '/version') {
        return _json({
          'capabilities': {'teacher_governance_v1': true}
        });
      }
      return _json(responses.removeAt(0));
    });
    await tester.pumpWidget(
        _app(const AdminTeacherGovernanceScreen(initialTab: 1), adapter));
    await tester.pumpAndSettle();
    while (responses.isNotEmpty) {
      expect(find.text('治理数据格式错误，请重试'), findsOneWidget);
      expect(find.text('未找到符合条件的教师'), findsNothing);
      expect(find.text('不能显示的半页数据'), findsNothing);
      await tester.tap(find.text('重试'));
      await tester.pumpAndSettle();
    }
    expect(find.text('未找到符合条件的教师'), findsOneWidget);
    expect(find.text('重试'), findsNothing);
  });

  testWidgets('治理搜索使旧分页失效，失败重试后能够从空列表恢复', (tester) async {
    await setGoldenViewport(tester, GoldenViewports.phone390x844);
    final oldPage = Completer<ResponseBody>();
    final start = Completer<ResponseBody>();
    var attempts = 0;
    final adapter = _CallbackAdapter((options) async {
      if (options.path == '/version') {
        return _json({
          'capabilities': {'teacher_governance_v1': true}
        });
      }
      final params = options.queryParameters;
      if (params['cursor'] != null) {
        expect(params['cursor'], 7);
        return oldPage.future;
      }
      if (params['q'] == '新课') {
        attempts++;
        if (attempts == 1) return _json({'error': '教师列表暂不可用'}, statusCode: 503);
        if (attempts == 2) return _json({'teachers': []});
        return _json({
          'teachers': [
            {'id': 9, 'name': '新教师'}
          ]
        });
      }
      return start.future;
    });
    await tester.pumpWidget(
        _app(const AdminTeacherGovernanceScreen(initialTab: 1), adapter));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    start.complete(_json({
      'teachers': [
        {'id': 7, 'name': '旧教师'}
      ],
      'has_more': true,
      'next_cursor': 7
    }));
    await tester.pumpAndSettle();
    await tester.tap(find.text('加载更多教师'));
    await tester.pump();
    await tester.enterText(find.byType(TextField), '新课');
    await tester.pump(const Duration(milliseconds: 320));
    await tester.pumpAndSettle();
    expect(find.text('教师列表暂不可用'), findsOneWidget);
    await tester.tap(find.text('重试'));
    await tester.pumpAndSettle();
    expect(find.text('未找到符合条件的教师'), findsOneWidget);
    await tester.tap(find.text('刷新'));
    await tester.pumpAndSettle();
    oldPage.complete(_json({
      'teachers': [
        {'id': 8, 'name': '迟到的旧数据'}
      ]
    }));
    await tester.pumpAndSettle();
    expect(find.text('迟到的旧数据'), findsNothing);
    expect(find.text('新教师'), findsOneWidget);
  });
  testWidgets('别名目标搜索只显示当前查询，失败后可原地重试', (tester) async {
    await setGoldenViewport(tester, GoldenViewports.phone390x844);
    final old = Completer<ResponseBody>();
    var attempts = 0;
    final adapter = _CallbackAdapter((options) async {
      if (options.path == '/version') {
        return _json({
          'capabilities': {'teacher_governance_v1': true}
        });
      }
      if (!options.path.endsWith('/alias-targets')) {
        return _json({'aliases': []});
      }
      if (options.queryParameters['q'] == null) return old.future;
      expect(options.queryParameters['q'], '林');
      if (++attempts == 1) return _json({'error': '检索失败'}, statusCode: 503);
      return _json({
        'items': [
          {'id': 3, 'name': '林老师'}
        ]
      });
    });
    await tester.pumpWidget(
        _app(const AdminTeacherGovernanceScreen(initialTab: 3), adapter));
    await tester.pumpAndSettle();
    await tester.tap(find.text('添加别名'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.enterText(find.widgetWithText(TextField, '目标教师（必选）'), '林');
    old.complete(_json({
      'items': [
        {'id': 2, 'name': '过时教师'}
      ]
    }));
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pump();
    expect(find.textContaining('过时教师'), findsNothing);
    await tester.pump(const Duration(milliseconds: 250));
    await tester.pumpAndSettle();
    expect(find.text('检索失败'), findsOneWidget);
    expect(find.text('没有匹配的目标，请换关键词'), findsNothing);
    await tester.tap(find.text('重试'));
    await tester.pumpAndSettle();
    await tester.tap(find.textContaining('林老师'));
    await tester.pumpAndSettle();
    expect(find.byTooltip('清空选择'), findsOneWidget);
  });

  testWidgets('合并记录区分课程和同名教师，保留合并前后的课程归属', (tester) async {
    await setGoldenViewport(tester, GoldenViewports.phone360x800);
    final adapter = _CallbackAdapter((options) async {
      if (options.path == '/version') {
        return _json({
          'capabilities': {'teacher_governance_v1': true}
        });
      }
      return _json({
        'records': [
          for (final course in [true, false])
            {
              'id': course ? 1 : 2,
              'batch_id': 'batch',
              'action': course ? 'course_merge' : 'course_teacher_merge',
              'keeper_name': course ? '高等数学' : '李四',
              'loser_name': course ? '高数' : '李四',
              'subject_name': '高等数学',
              'loser_course': '高数',
              'course_aliases_added': course ? 1 : 0,
              'admin_name': '教务处课程治理值班管理员',
              'created_at': '2026-12-14T02:12:00Z',
            }
        ]
      });
    });
    await tester.pumpWidget(
        _app(const AdminTeacherGovernanceScreen(initialTab: 2), adapter));
    await tester.pumpAndSettle();
    expect(find.text('李四 (高数)'), findsOneWidget);
    expect(find.text('李四 (高等数学)'), findsOneWidget);
    expect(find.text('高数'), findsOneWidget);
    expect(find.text('高等数学'), findsOneWidget);
    expect(find.text('教师别名: 0'), findsOneWidget);
    expect(find.text('课程别名: 1'), findsOneWidget);
  });

  testWidgets('课程治理加载全部教师，按已确认的同一配对提交', (tester) async {
    await setGoldenViewport(tester, GoldenViewports.tabletPortrait834x1194);
    Map<String, dynamic>? preview, submitted;
    var searches = 0, previews = 0;
    final adapter = _CallbackAdapter((options) async {
      if (options.path == '/version') {
        return _json({
          'capabilities': {'teacher_governance_v1': true}
        });
      }
      final query = options.queryParameters;
      switch (options.path.split('/').last) {
        case 'courses':
          if (query['q'] == null) {
            return _json({
              'items': [
                {'id': 7, 'name': '旧结果'}
              ]
            });
          }
          expect(query['q'], '高等');
          if (++searches == 1) {
            return _json({'error': '课程检索失败'}, statusCode: 503);
          }
          return _json({
            'items': [
              {'id': 2, 'name': '高等数学'}
            ]
          });
        case 'teachers':
          if (query['subject_id'] == 2) {
            return _json({
              'teachers': [
                {'id': 3, 'name': '李四'}
              ]
            });
          }
          if (query['cursor'] == 1) {
            return _json({
              'teachers': [
                {'id': 2, 'name': '李四'}
              ]
            });
          }
          return _json({
            'teachers': [
              {'id': 1, 'name': '张三'}
            ],
            'has_more': true,
            'next_cursor': 1
          });
        case 'course-merge-preview':
          if (++previews == 1) return _json({});
          preview = options.data;
          return _json({
            'snapshot_token': 'confirmed',
            'merge_allowed': true,
            'final_course_name': '高等数学',
            'total_teacher_aliases_to_create': 0,
            'course_aliases_to_create': ['高数'],
            'keeper_subject': {'id': 2, 'name': '高等数学'},
            'loser_subjects': [
              {'id': 1, 'name': '高数'}
            ],
            'migrating_teachers': [
              {
                'teacher_id': 1,
                'teacher_name': '张三',
                'from_subject': '高数',
                'to_subject': '高等数学'
              }
            ],
            'paired_teacher_merges': [
              {
                'loser_teacher_id': 2,
                'loser_teacher_name': '李四',
                'keeper_teacher_id': 3,
                'keeper_teacher_name': '李四',
                'final_teacher_name': '李四'
              }
            ],
          });
        case 'course-merge':
          submitted = options.data;
          return _json({
            'snapshot_token': 'confirmed',
            'merge_allowed': true,
            'keeper_subject': {'id': 2, 'name': '高等数学'},
            'loser_subjects': [
              {'id': 1, 'name': '高数'}
            ],
          });
        default:
          return _json({'items': []});
      }
    });
    await tester.pumpWidget(_app(
        const AdminTeacherGovernanceScreen(
            initialSubjectId: 1, initialSubjectName: '高数'),
        adapter));
    await tester.pumpAndSettle();
    Future<void> tap(String label) async {
      final next = find.text(label).last;
      await tester.ensureVisible(next);
      await tester.tap(next);
      await tester.pumpAndSettle();
    }

    await tap('点击搜索并选择课程');
    tester.view.viewInsets =
        FakeViewPadding(bottom: 320 * tester.view.devicePixelRatio);
    addTearDown(tester.view.resetViewInsets);
    await tester.pumpAndSettle();
    expect(find.text('旧结果'), findsOneWidget);
    await tester.enterText(find.byType(TextField).last, '高等');
    await tester.pump();
    expect(find.text('旧结果'), findsNothing);
    await tester.pump(const Duration(milliseconds: 320));
    await tester.pumpAndSettle();
    expect(find.text('课程检索失败'), findsOneWidget);
    expect(tester.getBottomRight(find.text('重试')).dy,
        lessThan(GoldenViewports.tabletPortrait834x1194.height - 320));
    await tap('重试');
    await tap('高等数学');
    tester.view.resetViewInsets();
    await tester.pumpAndSettle();
    await tap('下一步：确认名称与教师对应关系');
    await tap('下一步：计算影响并预览');
    expect(find.text('预览缺少有效快照'), findsOneWidget);
    expect(submitted, isNull);
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
    await tap('下一步：计算影响并预览');
    expect(find.text('1 位'), findsOneWidget);
    expect(find.text('1 对'), findsOneWidget);
    expect(find.text('0 个'), findsOneWidget);
    expect(find.text('1 个'), findsOneWidget);
    expect(preview?['teacher_pairs'], [
      {
        'loser_teacher_id': 2,
        'keeper_teacher_id': 3,
        'final_teacher_name': '李四'
      }
    ]);
    await tap('确认合并为「高等数学」');
    await tap('确认合并为「高等数学」');
    expect(submitted, {...?preview, 'snapshot_token': 'confirmed'});
    expect(find.text('课程合并成功！'), findsOneWidget);
  });
}
