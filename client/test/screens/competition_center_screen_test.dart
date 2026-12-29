import 'dart:async';
import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shenliyuan/features/competition/competition_repository.dart';
import 'package:shenliyuan/models/user.dart';
import 'package:shenliyuan/providers/auth_provider.dart';
import 'package:shenliyuan/providers/theme_provider.dart';
import 'package:shenliyuan/platform/contracts/preferences_store.dart';
import 'package:shenliyuan/screens/competition/competition_center_screen.dart';
import 'package:shenliyuan/widgets/app_card.dart';
import 'package:shenliyuan/widgets/competition/competition_ui_tokens.dart';

import '../helpers/golden_test_app.dart';
import '../helpers/golden_viewport.dart';
import '../helpers/load_test_fonts.dart';

class _CompetitionAdapter implements HttpClientAdapter {
  _CompetitionAdapter(this.handler);

  final FutureOr<ResponseBody> Function(RequestOptions options) handler;
  final List<RequestOptions> requests = [];

  @override
  void close({bool force = false}) {}

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<List<int>>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    requests.add(options);
    return handler(options);
  }
}

class _TestAuthProvider extends AuthProvider {
  _TestAuthProvider(super.dio, {this.loggedIn = false})
      : super(loadStoredAuth: false);

  final bool loggedIn;

  // 公开目录用例保持未登录，候选链路用例显式模拟登录状态。
  @override
  bool get isLoggedIn => loggedIn;
}

class _HubAuth extends _TestAuthProvider {
  _HubAuth(Dio client) : super(client, loggedIn: true) {
    client.interceptors.clear();
  }
  int epoch = 1;
  @override
  int get accountSessionEpoch => epoch;
  @override
  User get user => User(
      id: 7,
      studentId: '',
      nickname: '测试',
      role: 'user',
      createdAt: DateTime(2026));

  void signInAgain() {
    epoch++;
    notifyListeners();
  }
}

ResponseBody _json(Object data, [int status = 200]) {
  return ResponseBody.fromString(
    jsonEncode(data),
    status,
    headers: {
      Headers.contentTypeHeader: ['application/json'],
    },
  );
}

Map<String, dynamic> _event(int id) {
  return {
    'id': id,
    'title': '比赛 $id',
    'summary': '摘要 $id',
    'organizer': '主办方 $id',
    'competition_level': '省级',
    'school_recognition_status': 'recognized',
    'school_recognition_grade': 'A',
    'source_channel': 'school_catalog',
  };
}

Map<String, dynamic> _candidateEvent(int id) {
  return {
    ..._event(id),
    'competition_id': 'COMP-$id',
    'competition_rating': 'A',
    'personalized_score': 98,
    'fit_reasons': ['旧版偏好理由'],
    'group_key': 'major_match',
    'rule_order': 1,
    'core_reason': '参赛资格与专业方向符合公开目录',
    'cautions': ['报名时间仍需确认'],
    'dataset_version': 'catalog-2026-07',
    'match_dimensions': {
      'eligibility': 'matched',
      'major': 'matched',
    },
    'gates': {
      'candidate_pool_allowed': true,
      'personalized_ranking_allowed': false,
      'strong_recommendation_eligible': false,
      'recommendation_permission_level': 'candidate_only',
      'ai_mode': 'candidate_explanation',
    },
  };
}

Dio _dio(_CompetitionAdapter adapter) {
  final dio = Dio(BaseOptions(baseUrl: 'http://competition.test/api'));
  dio.httpClientAdapter = adapter;
  return dio;
}

Future<void> _pump(
  WidgetTester tester,
  Dio dio,
  Widget home, {
  Brightness brightness = Brightness.light,
  bool loggedIn = false,
}) async {
  await tester.pumpWidget(
    ChangeNotifierProvider<AuthProvider>(
      create: (_) => _TestAuthProvider(dio, loggedIn: loggedIn),
      child: MaterialApp(
        theme: ThemeData(brightness: brightness),
        home: home,
      ),
    ),
  );
  await tester.pumpAndSettle();
}

/// 列表页固定的三个初始化请求，事件请求交给各用例自己处理。
FutureOr<ResponseBody> _catalogStub(RequestOptions options) {
  switch (options.path) {
    case '/competitions/categories':
      return _json([
        {'id': 1, 'name': '学科竞赛', 'slug': 'academic'},
      ]);
    case '/competitions/overview':
      return _json({'deadline_soon_count': 2});
    default:
      return _json({'error': 'not mocked: ${options.path}'}, 404);
  }
}

void main() {
  for (final route in {
    false: '/competitions/events',
    true: '/user/competitions/candidates',
  }.entries) {
    test('赛事仓库保留筛选和分页参数 ${route.value}', () async {
      final adapter = _CompetitionAdapter((_) => _json({}));
      await CompetitionRepository(_dio(adapter)).events(
        isFit: route.key,
        filters: const {'keyword': '设计', 'category_id': 3},
        page: 2,
        pageSize: 15,
      );
      final request = adapter.requests.single;
      expect(request.path, route.value);
      expect(request.queryParameters, {
        'keyword': '设计',
        'category_id': 3,
        'page': 2,
        'page_size': 15,
      });
    });
  }

  group('分类加载失败提示底面', () {
    setUpAll(loadTestFonts);
    for (final dark in [false, true]) {
      for (final scale in [1.0, 1.3]) {
        testWidgets('可读、原位且仍能重试 dark=$dark scale=$scale', (tester) async {
          await setGoldenViewport(tester, GoldenViewports.phone390x844);
          AppPreferencesStore.setMockInitialValues({});
          final appearance = ThemeProvider(loadOnStart: false);
          addTearDown(appearance.dispose);
          await appearance.setBackgroundImage('morenbeijing.jpeg');
          await appearance.setComponentOpacity(.75);
          var fail = true;
          final adapter = _CompetitionAdapter((o) {
            if (o.path == '/competitions/categories' && fail) {
              return _json({'error': '分类暂不可用'}, 500);
            }
            if (o.path == '/competitions/events') {
              return _json({'items': [], 'total': 0});
            }
            return _catalogStub(o);
          });
          final dio = _dio(adapter);
          addTearDown(() => dio.close(force: true));
          await tester.pumpWidget(MultiProvider(
            providers: [
              ChangeNotifierProvider.value(value: appearance),
              ChangeNotifierProvider<AuthProvider>(
                  create: (_) => _TestAuthProvider(dio)),
            ],
            child: GoldenTestApp(
              themeMode: dark ? ThemeMode.dark : ThemeMode.light,
              textScaler: TextScaler.linear(scale),
              home: const CompetitionCenterScreen(),
            ),
          ));
          await tester.pumpAndSettle();
          final error = find.text('分类暂不可用');
          expect(error, findsOneWidget);
          expect(
              find.ancestor(
                  of: error, matching: find.byType(AppContentSurface)),
              findsOneWidget);
          final rect = tester.getRect(error);
          for (final glass in [true, false]) {
            await appearance.setFrostedGlass(glass);
            await tester.pumpAndSettle();
            expect(tester.getRect(error), rect);
            expect(tester.takeException(), isNull);
          }
          final before = adapter.requests
              .where((r) => r.path == '/competitions/categories')
              .length;
          fail = false;
          await tester.tap(error);
          await tester.pumpAndSettle();
          expect(error, findsNothing);
          expect(
              adapter.requests
                  .where((r) => r.path == '/competitions/categories'),
              hasLength(before + 1));
        });
      }
    }
  });
  testWidgets('Pad 竞赛中心限宽且横竖屏切换保留目录', (tester) async {
    tester.view.devicePixelRatio = 1;
    await setGoldenViewport(tester, GoldenViewports.tabletPortrait834x1194);
    final adapter =
        _CompetitionAdapter((options) => options.path == '/competitions/events'
            ? _json({
                'items': [_event(1)],
                'total': 1
              })
            : _catalogStub(options));
    await _pump(tester, _dio(adapter), const CompetitionCenterScreen(),
        brightness: Brightness.dark);
    await setGoldenViewport(tester, GoldenViewports.tabletLandscape1280x800);
    await tester.pumpAndSettle();
    expect(tester.getSize(find.byType(ListView).first).width,
        lessThanOrEqualTo(1000));
    expect(find.text('比赛 1'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
  testWidgets('已报名计划不会因报名截止而进入已结束分组', (tester) async {
    final now = DateTime.now();
    final adapter = _CompetitionAdapter((options) {
      if (options.path == '/user/competition-calendar') {
        return _json({
          'items': [
            {
              'id': 1,
              'title': '仍在备赛',
              'plan_status': 'registered',
              'time_status': 'confirmed',
              'registration_end':
                  now.subtract(const Duration(days: 2)).toIso8601String(),
              'event_end': now.add(const Duration(days: 7)).toIso8601String(),
            }
          ]
        });
      }
      return _catalogStub(options);
    });
    await _pump(tester, _dio(adapter), const CompetitionCalendarScreen(),
        loggedIn: true);
    expect(find.text('现在该做'), findsOneWidget);
    expect(find.text('已结束'), findsNothing);
    expect(find.text('仍在备赛'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  group('CompetitionDetailScreen', () {
    setUpAll(loadTestFonts);

    for (final mode in [ThemeMode.light, ThemeMode.dark]) {
      testWidgets('$mode 大字号详情展示参赛参考、人数与来源且不溢出', (tester) async {
        await setGoldenViewport(tester, GoldenViewports.phone360x800);
        final adapter = _CompetitionAdapter((options) => _json({
              ..._event(7),
              'competition_level': 'national',
              'eligible_entry_years': ['2024', '2025'],
              'eligible_colleges': ['信息科学与工程学院', '自动化与电气工程学院'],
              'eligible_majors': ['计算机科学与技术', '自动化'],
              'participation_type': 'team',
              'team_size_min': 3,
              'team_size_max': 5,
              'source_note': '学校创新创业学院当届公开通知',
              'evidence_summary_public': '报名范围仍需核对当届赛道',
              'updated_at': '2026-09-08T10:00:00+08:00',
            }));
        await tester.pumpWidget(ChangeNotifierProvider<AuthProvider>(
          create: (_) => _TestAuthProvider(_dio(adapter)),
          child: GoldenTestApp(
            themeMode: mode,
            textScaler: GoldenTextProfile.large.scaler,
            home: const CompetitionDetailScreen(eventId: 7),
          ),
        ));
        await tester.pumpAndSettle();
        for (final text in [
          '报名通知与资料',
          '2024、2025',
          '计算机科学与技术、自动化',
          '3–5 人',
          '国家级',
          '学校创新创业学院当届公开通知',
          '2026-09-08 10:00',
          '加入我的计划',
        ]) {
          await tester.scrollUntilVisible(find.text(text), 150,
              scrollable: find.byType(Scrollable).first);
          expect(find.text(text), findsOneWidget);
          expect(tester.takeException(), isNull);
        }
        expect(find.text('问问 Agent', skipOffstage: false), findsNothing);
        expect(find.text('not_recorded'), findsNothing);
      });
    }

    testWidgets('详情分别展示校内报名范围与比赛起止时刻', (tester) async {
      final adapter = _CompetitionAdapter((options) => _json({
            ..._event(7),
            'registration_end': '2026-08-31T23:59:59+08:00',
            'registration_time_text': '沈理报名截止8月31日；全国系统截止9月7日20:00',
            'event_start': '2026-09-10T18:00:00+08:00',
            'event_end': '2026-09-13T20:00:00+08:00',
          }));
      await _pump(
          tester, _dio(adapter), const CompetitionDetailScreen(eventId: 7));
      expect(find.text('沈理报名截止8月31日；全国系统截止9月7日20:00'), findsOneWidget);
      expect(find.text('2026-09-10 18:00 至 2026-09-13 20:00'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('详情加载失败时展示错误与重试入口，而不是一直转圈', (tester) async {
      var attempts = 0;
      final adapter = _CompetitionAdapter((options) {
        attempts++;
        if (attempts == 1) {
          return _json({'error': 'boom'}, 500);
        }
        return _json(_event(7));
      });

      await _pump(
        tester,
        _dio(adapter),
        const CompetitionDetailScreen(eventId: 7),
      );

      expect(find.byType(CircularProgressIndicator), findsNothing);
      expect(find.text('比赛详情加载失败'), findsOneWidget);
      expect(find.text('重试'), findsOneWidget);

      await tester.tap(find.text('重试'));
      await tester.pumpAndSettle();

      expect(attempts, 2);
      expect(find.text('比赛 7'), findsOneWidget);
      expect(find.text('比赛详情加载失败'), findsNothing);
    });

    testWidgets('详情页深色模式使用竞赛设计令牌配色', (tester) async {
      final adapter = _CompetitionAdapter((options) => _json(_event(3)));

      await _pump(
        tester,
        _dio(adapter),
        const CompetitionDetailScreen(eventId: 3),
        brightness: Brightness.dark,
      );

      final scaffold = tester.widget<Scaffold>(find.byType(Scaffold));
      expect(scaffold.backgroundColor, CompetitionUiTokens.pageBg(true));
      expect(find.text('比赛 3'), findsOneWidget);
    });
  });

  group('CompetitionCenterScreen 分页', () {
    testWidgets('没有截止提醒时显示报名数据缺口', (tester) async {
      final adapter = _CompetitionAdapter((options) {
        if (options.path == '/competitions/overview') {
          return _json(
              {'deadline_soon_count': 0, 'registration_pending_count': 310});
        }
        if (options.path == '/competitions/events') {
          return _json({
            'items': [_event(1)],
            'total': 1
          });
        }
        return _catalogStub(options);
      });
      await _pump(tester, _dio(adapter), const CompetitionCenterScreen());
      expect(find.text('310'), findsOneWidget);
      expect(find.byKey(const Key('competition-registration-coverage')),
          findsOneWidget);
    });

    for (final target in ['竞赛目标', '竞赛经历', '添加竞赛经历', '选择目录赛事']) {
      testWidgets('竞赛子页面重新登录后不再显示旧资料 · $target', (tester) async {
        final adapter = _CompetitionAdapter((options) {
          if (options.path.endsWith('/ai-access')) {
            return _json({'enabled': false});
          }
          if (options.path.startsWith('/user/')) return _json({});
          if (options.path == '/competitions/events') {
            return _json({'items': [], 'total': 0});
          }
          return _catalogStub(options);
        });
        final auth = _HubAuth(_dio(adapter));
        addTearDown(auth.dispose);
        await tester.pumpWidget(ChangeNotifierProvider<AuthProvider>.value(
          value: auth,
          child: const MaterialApp(home: CompetitionCenterScreen()),
        ));
        await tester.pumpAndSettle();
        await tester.tap(find.text('我的竞赛档案'));
        await tester.pumpAndSettle();
        final picking = target == '选择目录赛事';
        final editing = picking || target == '添加竞赛经历';
        await tester.tap(find.text(editing ? '竞赛经历' : target));
        await tester.pumpAndSettle();
        if (editing) {
          await tester.tap(find.text('添加第一段经历'));
          await tester.pumpAndSettle();
        }
        if (picking) {
          await tester.tap(find.text('目录赛事'));
          await tester.pumpAndSettle();
          await tester.tap(find.byKey(const Key('competition-award-event')));
          await tester.pumpAndSettle();
        }
        final heading = find.text(editing ? target : '我的$target');
        expect(heading, findsOneWidget);
        final last = picking
            ? adapter.requests
                .lastWhere((r) => r.path == '/competitions/events')
            : adapter.requests.lastWhere((r) =>
                r.path == '/user/competition-preference' ||
                r.path == '/user/competition-awards');
        auth.signInAgain();
        await tester.pumpAndSettle();
        expect(heading, findsNothing);
        expect(find.text('关闭'), findsOneWidget);
        expect(last.extra['expectedAuthUserId'], 7);
        expect(last.extra['expectedAuthSessionEpoch'], 1);
        expect(adapter.requests.where((r) => r.method != 'GET'), isEmpty);
        expect(tester.takeException(), isNull);
      });
    }

    testWidgets('重新登录后已打开的竞赛档案和画像不再允许操作旧授权', (tester) async {
      final adapter = _CompetitionAdapter((options) {
        if (options.path.endsWith('/ai-access')) {
          return _json({'enabled': true});
        }
        if (options.path.startsWith('/user/')) return _json({});
        if (options.path == '/competitions/events') {
          return _json({'items': [], 'total': 0});
        }
        return _catalogStub(options);
      });
      final auth = _HubAuth(_dio(adapter));
      addTearDown(auth.dispose);
      await tester.pumpWidget(ChangeNotifierProvider<AuthProvider>.value(
        value: auth,
        child: const MaterialApp(home: CompetitionCenterScreen()),
      ));
      await tester.pumpAndSettle();
      await tester.tap(find.text('我的竞赛档案'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('能力画像'));
      await tester.pumpAndSettle();
      expect(find.text('我的能力画像'), findsOneWidget);
      final reads =
          adapter.requests.where((r) => r.path.endsWith('/ai-access'));
      expect(reads.map((r) => r.extra['expectedAuthSessionEpoch']), [1, 1]);
      auth.signInAgain();
      await tester.pumpAndSettle();
      expect(find.text('我的能力画像'), findsNothing);
      await tester.tap(find.text('关闭'));
      await tester.pumpAndSettle();
      expect(find.text('能力画像'), findsNothing);
      await tester.tap(find.text('关闭'));
      await tester.pumpAndSettle();
      expect(find.text('我的竞赛档案'), findsOneWidget);
      expect(reads, hasLength(2));
      expect(adapter.requests.where((r) => r.method == 'PUT'), isEmpty);
    });

    testWidgets('首页只保留一个竞赛档案组件并使用单行筛选', (tester) async {
      final adapter = _CompetitionAdapter((options) {
        if (options.path == '/competitions/events') {
          return _json({
            'items': [_event(1)],
            'total': 1,
          });
        }
        return _catalogStub(options);
      });

      await _pump(tester, _dio(adapter), const CompetitionCenterScreen());

      expect(
        find.byKey(const Key('competition-profile-compact-card')),
        findsOneWidget,
      );
      expect(find.text('我的竞赛目标'), findsNothing);
      expect(find.text('我的竞赛经历'), findsNothing);
      expect(find.text('我的能力画像'), findsNothing);
      final horizontal = tester.widgetList<SingleChildScrollView>(
        find.byType(SingleChildScrollView),
      );
      expect(
        horizontal.any((view) => view.scrollDirection == Axis.horizontal),
        isTrue,
      );
    });

    for (final width in [360.0, 411.0]) {
      testWidgets('${width.toInt()}px 宽度首屏可看到比赛目录或首张比赛卡片', (tester) async {
        tester.view.physicalSize = Size(width, 800);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        final adapter = _CompetitionAdapter((options) {
          if (options.path == '/competitions/events') {
            return _json({
              'items': [_event(1)],
              'total': 1,
            });
          }
          return _catalogStub(options);
        });

        await _pump(tester, _dio(adapter), const CompetitionCenterScreen());

        final directory = find.textContaining('共 1 ');
        expect(directory, findsOneWidget);
        expect(tester.getTopLeft(directory).dy, lessThan(800));
      });
    }

    testWidgets('返回不足一页时滚动到底不再请求下一页', (tester) async {
      final pages = <int>[];
      final adapter = _CompetitionAdapter((options) {
        if (options.path != '/competitions/events') {
          return _catalogStub(options);
        }
        final page = (options.queryParameters['page'] as num).toInt();
        pages.add(page);
        if (page > 1) return _json({'items': [], 'total': 100});
        // 只返回 19 条却谎报 total=100：服务端统计口径不一致或跨页重复时的真实场景。
        return _json({
          'items': [for (var i = 1; i <= 19; i++) _event(i)],
          'total': 100,
        });
      });

      await _pump(tester, _dio(adapter), const CompetitionCenterScreen());

      await tester.drag(find.byType(ListView).first, const Offset(0, -4000));
      await tester.pumpAndSettle();

      // 列表确实渲染到了底部，滚动到底却没有再翻页。
      expect(find.text('比赛 19'), findsOneWidget);
      expect(pages, [1]);
    });

    testWidgets('返回整页时滚动到底继续请求下一页', (tester) async {
      final pages = <int>[];
      final adapter = _CompetitionAdapter((options) {
        if (options.path != '/competitions/events') {
          return _catalogStub(options);
        }
        final page = (options.queryParameters['page'] as num).toInt();
        pages.add(page);
        if (page > 2) return _json({'items': [], 'total': 40});
        final start = (page - 1) * 20 + 1;
        return _json({
          'items': [for (var i = start; i < start + 20; i++) _event(i)],
          'total': 40,
        });
      });

      await _pump(tester, _dio(adapter), const CompetitionCenterScreen());

      await tester.drag(find.byType(ListView).first, const Offset(0, -6000));
      await tester.pumpAndSettle();

      expect(pages, [1, 2]);
    });

    testWidgets('适合我调用统一候选接口并按服务端分组展示', (tester) async {
      final adapter = _CompetitionAdapter((options) {
        switch (options.path) {
          case '/competitions/events':
            return _json({
              'items': [_event(1)],
              'total': 1,
            });
          case '/user/competitions/state':
            return _json({
              'joined_event_ids': const [],
              'calendar_count': 0,
              'profile_ready': true,
            });
          case '/user/competitions/dashboard':
            return _json({
              'preference_configured': true,
              'capability_ready': true,
            });
          case '/user/competitions/candidates':
            return _json({
              'total': 1,
              'profile_ready': true,
              'catalog': {
                'dataset_version': 'catalog-2026-07',
                'mode': 'candidate_explanation',
                'personalized_ranking_allowed': false,
              },
              'groups': [
                {
                  'key': 'major_match',
                  'label': '专业匹配',
                  'count': 1,
                  'items': [_candidateEvent(8)],
                },
              ],
            });
          default:
            return _catalogStub(options);
        }
      });

      await _pump(
        tester,
        _dio(adapter),
        const CompetitionCenterScreen(),
        loggedIn: true,
      );

      await tester.tap(find.text('适合我'));
      await tester.pumpAndSettle();

      expect(
        adapter.requests.any(
          (request) => request.path == '/user/competitions/candidates',
        ),
        isTrue,
      );
      expect(find.text('根据专业、资格和目标筛出 1 项候选'), findsOneWidget);
      expect(find.text('当前为候选解释，不代表获奖概率'), findsOneWidget);
      expect(find.text('专业匹配 · 1项'), findsOneWidget);
      expect(find.text('参赛资格与专业方向符合公开目录'), findsOneWidget);
      expect(find.textContaining('偏好匹配'), findsNothing);
      expect(find.text('旧版偏好理由'), findsNothing);
      expect(find.text('推荐'), findsNothing);
    });

    testWidgets('候选加载失败时不混入旧目录结果并可重试', (tester) async {
      var candidateAttempts = 0;
      final adapter = _CompetitionAdapter((options) {
        switch (options.path) {
          case '/competitions/events':
            return _json({
              'items': [_event(1)],
              'total': 1,
            });
          case '/user/competitions/state':
            return _json({
              'joined_event_ids': const [],
              'calendar_count': 0,
              'profile_ready': true,
            });
          case '/user/competitions/dashboard':
            return _json({
              'preference_configured': true,
              'capability_ready': true,
            });
          case '/user/competitions/candidates':
            candidateAttempts++;
            if (candidateAttempts == 1) {
              return _json({'error': '候选服务暂不可用'}, 500);
            }
            return _json({
              'total': 1,
              'profile_ready': true,
              'catalog': const {'dataset_version': 'catalog-2026-07'},
              'groups': [
                {
                  'key': 'major_match',
                  'label': '专业匹配',
                  'count': 1,
                  'items': [_candidateEvent(9)],
                },
              ],
            });
          default:
            return _catalogStub(options);
        }
      });

      await _pump(
        tester,
        _dio(adapter),
        const CompetitionCenterScreen(),
        loggedIn: true,
      );

      await tester.tap(find.text('适合我'));
      await tester.pumpAndSettle();

      expect(find.text('比赛 1'), findsNothing);
      // 行为变更（本次修复）：候选接口 5xx 时必须说「服务不可用」，
      // 不能复用目录列表的「比赛加载失败」——那会让用户以为是内容为空或者数据有问题，
      // 从而去反复调筛选条件。同时给出「查看全部比赛」这条退路。
      expect(find.text('匹配服务暂不可用'), findsOneWidget);
      expect(find.text('查看全部比赛'), findsOneWidget);
      await tester.ensureVisible(find.text('重试'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('重试'));
      await tester.pumpAndSettle();

      expect(candidateAttempts, 2);
      expect(find.text('比赛 9'), findsOneWidget);
      expect(find.text('专业匹配 · 1项'), findsOneWidget);
    });

    testWidgets('画像未就绪时保持「适合我」选中并说明缺什么', (tester) async {
      final adapter = _CompetitionAdapter((options) {
        switch (options.path) {
          case '/competitions/events':
            return _json({
              'items': [_event(1)],
              'total': 1,
            });
          case '/user/competitions/state':
            return _json({
              'joined_event_ids': const [],
              'calendar_count': 0,
              'profile_ready': false,
            });
          case '/user/competitions/dashboard':
            return _json({
              'preference_configured': false,
              'capability_ready': false,
            });
          case '/user/competitions/candidates':
            return _json({
              'total': 0,
              'profile_ready': false,
              'reason_code': 'profile_incomplete',
              'missing_fields': ['major', 'academic_identity'],
              'catalog': const {'dataset_version': 'catalog-2026-07'},
              'groups': const [],
            });
          default:
            return _catalogStub(options);
        }
      });

      await _pump(
        tester,
        _dio(adapter),
        const CompetitionCenterScreen(),
        loggedIn: true,
      );

      await tester.tap(find.text('适合我'));
      await tester.pumpAndSettle();

      // 行为变更（本次修复）：旧实现会把筛选静默切回「全部」，用户只会看到选中态消失。
      final chip = tester.widget<ChoiceChip>(
        find.widgetWithText(ChoiceChip, '适合我'),
      );
      expect(chip.selected, isTrue);
      expect(find.text('先补齐竞赛匹配条件'), findsOneWidget);
      expect(find.text('还需要：专业、教务配置。'), findsOneWidget);
      expect(find.text('填写匹配画像'), findsOneWidget);
    });

    testWidgets('候选零结果时指向偏好设置而不是导入计划', (tester) async {
      final adapter = _CompetitionAdapter((options) {
        switch (options.path) {
          case '/competitions/events':
            return _json({
              'items': [_event(1)],
              'total': 1,
            });
          case '/user/competitions/state':
            return _json({
              'joined_event_ids': const [],
              'calendar_count': 0,
              'profile_ready': true,
            });
          case '/user/competitions/dashboard':
            return _json({
              'preference_configured': true,
              'capability_ready': true,
            });
          case '/user/competitions/candidates':
            return _json({
              'total': 0,
              'profile_ready': true,
              'reason_code': 'no_candidate',
              'catalog': const {'dataset_version': 'catalog-2026-07'},
              'groups': const [],
            });
          default:
            return _catalogStub(options);
        }
      });

      await _pump(
        tester,
        _dio(adapter),
        const CompetitionCenterScreen(),
        loggedIn: true,
      );

      await tester.tap(find.text('适合我'));
      await tester.pumpAndSettle();

      // 零结果不是「没有比赛」：下一步动作必须是补偏好，而不是导入计划。
      expect(find.text('暂未找到匹配的比赛'), findsOneWidget);
      expect(find.text('去设置偏好'), findsOneWidget);
      expect(find.text('导入计划'), findsNothing);
    });

    testWidgets('候选提示区在 1.3 倍字号与深色模式下不溢出', (tester) async {
      final adapter = _CompetitionAdapter((options) {
        switch (options.path) {
          case '/user/competitions/state':
            return _json({
              'joined_event_ids': const [],
              'calendar_count': 0,
              'profile_ready': true,
            });
          case '/user/competitions/dashboard':
            return _json({
              'preference_configured': true,
              'capability_ready': true,
            });
          case '/user/competitions/candidates':
            return _json({
              'total': 1,
              'has_more': false,
              'profile_ready': true,
              'catalog': const {'dataset_version': 'catalog-2026-07'},
              'groups': [
                {
                  'key': 'major_match',
                  'label': '专业匹配',
                  'count': 1,
                  'items': [_candidateEvent(8)],
                },
              ],
            });
          default:
            return _catalogStub(options);
        }
      });

      await tester.pumpWidget(
        ChangeNotifierProvider<AuthProvider>(
          create: (_) => _TestAuthProvider(_dio(adapter), loggedIn: true),
          child: MaterialApp(
            theme: ThemeData(brightness: Brightness.dark),
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context).copyWith(
                textScaler: const TextScaler.linear(1.3),
              ),
              child: child!,
            ),
            home: const CompetitionCenterScreen(),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('适合我'));
      await tester.pumpAndSettle();

      expect(find.text('根据专业、资格和目标筛出 1 项候选'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('信任服务端 has_more，不在整页返回时继续翻页', (tester) async {
      final pages = <int>[];
      final adapter = _CompetitionAdapter((options) {
        switch (options.path) {
          case '/user/competitions/state':
            return _json({
              'joined_event_ids': const [],
              'calendar_count': 0,
              'profile_ready': true,
            });
          case '/user/competitions/dashboard':
            return _json({
              'preference_configured': true,
              'capability_ready': true,
            });
          case '/user/competitions/candidates':
            final page = (options.queryParameters['page'] as num).toInt();
            pages.add(page);
            // 返回整页但 total 远大于去重后的条数：旧逻辑会据此一直翻页空转。
            return _json({
              'total': 100,
              'has_more': false,
              'profile_ready': true,
              'catalog': const {'dataset_version': 'catalog-2026-07'},
              'groups': [
                {
                  'key': 'major_match',
                  'label': '专业匹配',
                  'count': 20,
                  'items': [
                    for (var i = 1; i <= 20; i++) _candidateEvent(i),
                  ],
                },
              ],
            });
          default:
            return _catalogStub(options);
        }
      });

      await _pump(
        tester,
        _dio(adapter),
        const CompetitionCenterScreen(),
        loggedIn: true,
      );

      await tester.tap(find.text('适合我'));
      await tester.pumpAndSettle();
      await tester.drag(find.byType(ListView).first, const Offset(0, -6000));
      await tester.pumpAndSettle();

      expect(pages, [1]);
    });
  });
}
