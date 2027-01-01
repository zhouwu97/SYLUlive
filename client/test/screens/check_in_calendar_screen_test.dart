import 'dart:convert';
import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shenliyuan/widgets/stat_band.dart';
import 'package:shenliyuan/providers/auth_provider.dart';
import 'package:shenliyuan/screens/check_in_calendar_screen.dart';
import 'package:shenliyuan/providers/theme_provider.dart';
import 'package:shenliyuan/platform/contracts/preferences_store.dart';
import 'package:shenliyuan/theme/app_radius.dart';
import 'package:shenliyuan/widgets/app_card.dart';
import 'package:shenliyuan/widgets/check_in/check_in_award.dart';

import '../helpers/active_backdrop_filters.dart';
import '../helpers/golden_test_app.dart';
import '../helpers/golden_viewport.dart';
import '../helpers/load_test_fonts.dart';
import 'package:shenliyuan/theme/app_icons.dart';

class _CheckInAdapter implements HttpClientAdapter {
  _CheckInAdapter({this.checkedIn = true, this.makeupTotalExp = 30});

  String? makeupDate;
  String? compensationDate;
  bool checkedIn;
  final int makeupTotalExp;
  int checkInRequestCount = 0;
  final Map<String, int> calendarRequestCounts = {};
  bool failCalendar = false;
  bool failStatus = false;
  Completer<void>? calendarGate;

  @override
  void close({bool force = false}) {}

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<List<int>>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    if (options.path == '/user/checkin/status' && failStatus) {
      return _jsonResponse({'error': '本地签到状态读取失败'}, statusCode: 500);
    }
    if (options.method == 'POST' && options.path == '/user/checkin') {
      checkInRequestCount++;
      checkedIn = true;
      return _jsonResponse({
        'already': false,
        'check_in_date': '2026-07-17',
        'streak_days': 18,
        'exp_earned': 18,
        'total_exp': 1005,
        'makeup_cards': 1,
        'makeup_cards_awarded': 1,
      });
    }
    if (options.method == 'POST' && options.path == '/user/checkin/makeup') {
      makeupDate = (options.data as Map)['check_in_date'] as String;
      return _jsonResponse({
        'success': true,
        'already': false,
        'check_in_date': makeupDate,
        'streak_days': 17,
        'check_in_exp': 30,
        'exp_earned': makeupTotalExp,
        'total_exp': 100,
        'makeup_cards': 0,
        'makeup_cards_awarded': 0,
      });
    }
    final requestedMonth =
        options.queryParameters['month']?.toString() ?? '2026-07';
    if (options.path == '/user/checkin/calendar') {
      calendarRequestCounts.update(
        requestedMonth,
        (count) => count + 1,
        ifAbsent: () => 1,
      );
      await calendarGate?.future;
      if (failCalendar && requestedMonth == '2026-07') {
        return _jsonResponse({'error': '本地签到记录读取失败'}, statusCode: 500);
      }
    }
    final body = switch (options.path) {
      '/user/checkin/status' => {
          'checked_in': checkedIn,
          'check_in_date': '2026-07-17',
          'streak_days': 17,
          'next_exp': 18,
          'makeup_cards': checkedIn && makeupDate == null ? 1 : 0,
        },
      '/user/checkin/calendar' => {
          'month': requestedMonth,
          'longest_streak': 17,
          'records': [
            if (requestedMonth == '2026-07' && compensationDate != null)
              {
                'check_in_date': compensationDate,
                'streak_days': 16,
                'exp_earned': 0,
                'is_compensation': true,
              },
            if (requestedMonth == '2026-06')
              {
                'check_in_date': '2026-06-30',
                'streak_days': 16,
                'exp_earned': 16,
                'is_makeup': false,
              }
            else if (makeupDate != null)
              {
                'check_in_date': makeupDate,
                'streak_days': 16,
                'exp_earned': 30,
                'is_makeup': true,
              },
            if (requestedMonth == '2026-07' && checkedIn)
              {
                'check_in_date': '2026-07-17',
                'streak_days': 17,
                'exp_earned': 17,
                'is_makeup': false,
              },
          ],
        },
      _ => {'error': 'not mocked: ${options.path}'},
    };
    final statusCode = options.path.startsWith('/user/checkin/') ? 200 : 500;
    return _jsonResponse(body, statusCode: statusCode);
  }

  ResponseBody _jsonResponse(
    Object body, {
    int statusCode = 200,
  }) {
    return ResponseBody.fromString(jsonEncode(body), statusCode, headers: {
      Headers.contentTypeHeader: [Headers.jsonContentType],
    });
  }
}

void main() {
  setUpAll(loadTestFonts);
  for (final dark in [false, true]) {
    for (final scale in [1.0, 1.3]) {
      testWidgets('日历面板统一圆角且材质切换不移位 dark=$dark scale=$scale',
          (tester) async {
        await setGoldenViewport(tester, GoldenViewports.phone390x844);
        AppPreferencesStore.setMockInitialValues({});
        final appearance = ThemeProvider(loadOnStart: false);
        addTearDown(appearance.dispose);
        await appearance.setBackgroundImage('morenbeijing.jpeg');
        await appearance.setComponentOpacity(.75);
        final adapter = _CheckInAdapter();
        final auth = AuthProvider(Dio()..httpClientAdapter = adapter,
            loadStoredAuth: false);
        addTearDown(auth.dispose);
        await tester.pumpWidget(MultiProvider(
          providers: [
            ChangeNotifierProvider.value(value: appearance),
            ChangeNotifierProvider.value(value: auth),
          ],
          child: GoldenTestApp(
            themeMode: dark ? ThemeMode.dark : ThemeMode.light,
            textScaler: TextScaler.linear(scale),
            home: CheckInCalendarScreen(now: () => DateTime(2026, 7, 17)),
          ),
        ));
        await tester.pumpAndSettle();
        final month = find.descendant(
            of: find.byKey(const ValueKey('check-in-month-swipe-area')),
            matching: find.byType(AppCardSurface));
        final summary = find.ancestor(
            of: find.text('今天已完成签到'), matching: find.byType(AppCardSurface));
        final stats = find.descendant(
            of: find.byType(StatBand), matching: find.byType(AppCardSurface));
        final regions = [month, summary, stats];
        final rects = regions.map(tester.getRect).toList();
        for (final glass in [false, true, false]) {
          await appearance.setFrostedGlass(glass);
          await tester.pumpAndSettle();
          for (var i = 0; i < regions.length; i++) {
            expect(tester.getRect(regions[i]), rects[i]);
            final decoration = tester
                .widget<AppCardSurface>(regions[i])
                .decoration! as BoxDecoration;
            expect(decoration.borderRadius, BorderRadius.circular(AppRadius.lg));
          }
          expect(activeBackdropFilters(), glass ? findsNWidgets(3) : findsNothing);
          expect(adapter.calendarRequestCounts['2026-07'], 1);
          expect(adapter.checkInRequestCount, 0);
          expect(tester.takeException(), isNull);
        }
      });
    }
  }

  testWidgets('日历加载失败后可在同一圆角面板重试且不触发签到',
      (tester) async {
    final gate = Completer<void>();
    final adapter = _CheckInAdapter()
      ..failCalendar = true
      ..calendarGate = gate;
    final auth = AuthProvider(Dio()..httpClientAdapter = adapter,
        loadStoredAuth: false);
    addTearDown(auth.dispose);
    await tester.pumpWidget(ChangeNotifierProvider.value(
      value: auth,
      child: MaterialApp(
          home: CheckInCalendarScreen(now: () => DateTime(2026, 7, 17))),
    ));
    await tester.pump();
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    gate.complete();
    await tester.pumpAndSettle();
    expect(find.text('重新加载'), findsOneWidget);
    final surface = tester.widget<AppCardSurface>(find
        .ancestor(of: find.text('重新加载'), matching: find.byType(AppCardSurface))
        .first);
    expect((surface.decoration! as BoxDecoration).borderRadius,
        BorderRadius.circular(AppRadius.lg));
    adapter.failCalendar = false;
    await tester.ensureVisible(find.text('重新加载'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('重新加载'));
    await tester.pumpAndSettle();
    expect(find.byType(CheckInMonthCalendar), findsOneWidget);
    expect(adapter.calendarRequestCounts['2026-07'], 2);
    expect(adapter.checkInRequestCount, 0);
    expect(tester.takeException(), isNull);
  });

  testWidgets('签到状态与月历同时失败不会产生未处理异常，重试恢复', (tester) async {
    final adapter = _CheckInAdapter()
      ..failStatus = true
      ..failCalendar = true;
    final auth = AuthProvider(Dio()..httpClientAdapter = adapter,
        loadStoredAuth: false);
    addTearDown(auth.dispose);
    await tester.pumpWidget(ChangeNotifierProvider.value(
      value: auth,
      child: MaterialApp(
          home: CheckInCalendarScreen(now: () => DateTime(2026, 7, 17))),
    ));
    await tester.pumpAndSettle();
    expect(find.text('重新加载'), findsOneWidget);
    expect(tester.takeException(), isNull);
    adapter.failStatus = false;
    adapter.failCalendar = false;
    await tester.ensureVisible(find.text('重新加载'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('重新加载'));
    await tester.pumpAndSettle();
    expect(find.byType(CheckInMonthCalendar), findsOneWidget);
    expect(adapter.checkInRequestCount, 0);
    expect(tester.takeException(), isNull);
  });

  testWidgets('签到月历固定展示六周并标记签到日期', (tester) async {
    final semantics = tester.ensureSemantics();
    final records = {
      DateTime(2026, 7, 1): CheckInDayRecord(
        date: DateTime(2026, 7, 1),
        streakDays: 1,
        expEarned: 1,
      ),
      DateTime(2026, 7, 15): CheckInDayRecord(
        date: DateTime(2026, 7, 15),
        streakDays: 2,
        expEarned: 1,
      ),
      DateTime(2026, 7, 17): CheckInDayRecord(
        date: DateTime(2026, 7, 17),
        streakDays: 3,
        expEarned: 1,
      ),
    };

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 420,
            child: CheckInMonthCalendar(
              month: DateTime(2026, 7),
              today: DateTime(2026, 7, 17),
              records: records,
            ),
          ),
        ),
      ),
    );

    expect(find.text('31'), findsOneWidget);
    expect(find.bySemanticsLabel('7月4日，未签到'), findsOneWidget);
    expect(find.bySemanticsLabel('7月17日，今天，已签到'), findsOneWidget);
    expect(
      tester.getCenter(find.text('日')).dx,
      lessThan(tester.getCenter(find.text('一')).dx),
    );
    expect(find.byType(GridView), findsOneWidget);
    expect(
        tester.getSize(find.byKey(const ValueKey('check-in-fill-2026-07-17'))).width,
        greaterThan(34));
    expect(tester.takeException(), isNull);
    semantics.dispose();
  });

  testWidgets('设备日期落后时使用服务器日期标记今天', (tester) async {
    final semantics = tester.ensureSemantics();
    final dio = Dio()..httpClientAdapter = _CheckInAdapter();
    final auth = AuthProvider(dio, loadStoredAuth: false);

    await tester.pumpWidget(
      ChangeNotifierProvider<AuthProvider>.value(
        value: auth,
        child: MaterialApp(
          home: CheckInCalendarScreen(
            now: () => DateTime(2026, 7, 16),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.bySemanticsLabel('7月17日，今天，已签到'), findsOneWidget);
    expect(find.bySemanticsLabel('7月16日，未签到'), findsOneWidget);
    expect(tester.takeException(), isNull);
    auth.dispose();
    semantics.dispose();
  });

  testWidgets('签到成功后状态刷新失败，补签卡从零更新为签到回执余额', (tester) async {
    final adapter = _CheckInAdapter(checkedIn: false);
    final auth = AuthProvider(Dio()..httpClientAdapter = adapter,
        loadStoredAuth: false);
    addTearDown(auth.dispose);
    await tester.pumpWidget(ChangeNotifierProvider<AuthProvider>.value(
      value: auth,
      child: MaterialApp(
        home: CheckInCalendarScreen(now: () => DateTime(2026, 7, 17)),
      ),
    ));
    await tester.pumpAndSettle();
    String cards() => tester.widget<StatBand>(find.byType(StatBand)).items.last.$2;
    expect(cards(), '0');

    adapter.failStatus = true;
    final button = find.text('签到领取 18 经验');
    await tester.ensureVisible(button);
    await tester.tap(button);
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(adapter.checkInRequestCount, 1);
    expect(cards(), '0');
    await tester.pumpAndSettle();
    expect(cards(), '1');
  });

  for (final still in [false, true]) {
    testWidgets('从未签到入口进入后只签到一次，经验进等级条并升级 减少动画=$still',
        (tester) async {
      final semantics = tester.ensureSemantics();
      final adapter = _CheckInAdapter(checkedIn: false);
      final auth = AuthProvider(Dio()..httpClientAdapter = adapter,
          loadStoredAuth: false);
      addTearDown(auth.dispose);
      await tester.pumpWidget(ChangeNotifierProvider<AuthProvider>.value(
        value: auth,
        child: MaterialApp(
          builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context).copyWith(disableAnimations: still),
              child: child!),
          home: CheckInCalendarScreen(
              autoCheckIn: true, now: () => DateTime(2026, 7, 17)),
        ),
      ));
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      Finder cards(String count) => find.descendant(
          of: find.byType(StatBand), matching: find.text(count));
      expect(adapter.checkInRequestCount, 1);
      expect(find.bySemanticsLabel(RegExp('签到成功，经验 \\+18，升到 Lv.5，补签卡 \\+1')),
          findsOneWidget);
      expect(find.text('Lv.4'), findsOneWidget);
      expect(cards('0'), findsOneWidget);
      expect(find.byType(CheckInAwardOverlay),
          still ? findsNothing : findsOneWidget);

      await tester.pumpAndSettle();
      expect(find.text('Lv.5'), findsOneWidget);
      expect(find.text('1005/2500'), findsOneWidget);
      expect(cards('0'), findsNothing);
      expect(find.text('今天已完成签到'), findsOneWidget);
      expect(find.text('签到成功'), findsNothing);
      expect(find.bySemanticsLabel('7月17日，今天，已签到'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 5));
      semantics.dispose();
    });
  }

  testWidgets('已签到时进入日历不会重复提交签到', (tester) async {
    final adapter = _CheckInAdapter();
    final dio = Dio()..httpClientAdapter = adapter;
    final auth = AuthProvider(dio, loadStoredAuth: false);

    await tester.pumpWidget(
      ChangeNotifierProvider<AuthProvider>.value(
        value: auth,
        child: MaterialApp(
          home: CheckInCalendarScreen(
            autoCheckIn: true,
            now: () => DateTime(2026, 7, 17),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(adapter.checkInRequestCount, 0);
    expect(find.text('今天已签到'), findsOneWidget);
    expect(tester.takeException(), isNull);
    auth.dispose();
  });

  testWidgets('签到日历支持左右滑动切换月份', (tester) async {
    final adapter = _CheckInAdapter();
    final dio = Dio()..httpClientAdapter = adapter;
    final auth = AuthProvider(dio, loadStoredAuth: false);

    await tester.pumpWidget(
      ChangeNotifierProvider<AuthProvider>.value(
        value: auth,
        child: MaterialApp(
          home: CheckInCalendarScreen(
            now: () => DateTime(2026, 7, 17),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(adapter.calendarRequestCounts['2026-07'], 1);
    expect(adapter.calendarRequestCounts['2026-06'], 1);

    await tester.fling(
      find.text('2026年7月'),
      const Offset(320, 0),
      900,
    );
    await tester.pumpAndSettle();
    expect(find.text('2026年6月'), findsOneWidget);
    expect(find.byType(CircularProgressIndicator), findsNothing);

    await tester.fling(
      find.text('2026年6月'),
      const Offset(-320, 0),
      900,
    );
    await tester.pumpAndSettle();
    expect(find.text('2026年7月'), findsOneWidget);
    expect(find.byType(CircularProgressIndicator), findsNothing);
    expect(adapter.calendarRequestCounts['2026-07'], 1);
    expect(adapter.calendarRequestCounts['2026-06'], 1);
    expect(tester.takeException(), isNull);
    auth.dispose();
  });

  testWidgets('点击已签到日期后圈选并在底栏显示状态', (tester) async {
    final semantics = tester.ensureSemantics();
    final dio = Dio()..httpClientAdapter = _CheckInAdapter();
    final auth = AuthProvider(dio, loadStoredAuth: false);

    await tester.pumpWidget(
      ChangeNotifierProvider<AuthProvider>.value(
        value: auth,
        child: MaterialApp(
          home: CheckInCalendarScreen(
            now: () => DateTime(2026, 7, 17),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final signedDay = find.bySemanticsLabel('7月17日，今天，已签到');
    await tester.ensureVisible(signedDay);
    await tester.pumpAndSettle();
    await tester.tap(signedDay);
    await tester.pump();
    expect(find.text('7 月 17 日已签到'), findsOneWidget);
    expect(
      find.bySemanticsLabel('7月17日，今天，已签到，已选择'),
      findsOneWidget,
    );
    final signedDayContainer = tester.widget<Container>(
      find.byKey(const ValueKey('check-in-day-2026-07-17')),
    );
    final signedDayDecoration = signedDayContainer.decoration! as BoxDecoration;
    expect(signedDayDecoration.border, isNotNull);
    expect(find.byType(SnackBar), findsNothing);
    expect(tester.takeException(), isNull);
    auth.dispose();
    semantics.dispose();
  });

  testWidgets('补偿日显示标记并且不能再使用补签卡', (tester) async {
    final semantics = tester.ensureSemantics();
    final adapter = _CheckInAdapter()..compensationDate = '2026-07-16';
    final auth =
        AuthProvider(Dio()..httpClientAdapter = adapter, loadStoredAuth: false);
    addTearDown(auth.dispose);
    await tester.pumpWidget(
      ChangeNotifierProvider<AuthProvider>.value(
        value: auth,
        child: MaterialApp(
          home: CheckInCalendarScreen(now: () => DateTime(2026, 7, 17)),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('补偿'), findsOneWidget);
    final compensatedDay = find.bySemanticsLabel('7月16日，已补偿');
    await tester.ensureVisible(compensatedDay);
    await tester.pumpAndSettle();
    await tester.tap(compensatedDay);
    await tester.pumpAndSettle();
    expect(find.text('7 月 16 日已补偿'), findsOneWidget);
    expect(find.textContaining('使用补签卡补签'), findsNothing);
    expect(tester.takeException(), isNull);
    semantics.dispose();
  });

  testWidgets('历史月份日期按签到状态显示反馈', (tester) async {
    final semantics = tester.ensureSemantics();
    final dio = Dio()..httpClientAdapter = _CheckInAdapter();
    final auth = AuthProvider(dio, loadStoredAuth: false);

    await tester.pumpWidget(
      ChangeNotifierProvider<AuthProvider>.value(
        value: auth,
        child: MaterialApp(
          home: CheckInCalendarScreen(
            now: () => DateTime(2026, 7, 17),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byIcon(AppIcons.back));
    await tester.pumpAndSettle();

    final historicalSignedDay = find.bySemanticsLabel('6月30日，已签到');
    await tester.ensureVisible(historicalSignedDay);
    await tester.pumpAndSettle();
    await tester.tap(historicalSignedDay);
    await tester.pump();
    expect(find.text('6 月 30 日已签到'), findsOneWidget);
    expect(
      find.bySemanticsLabel('6月30日，已签到，已选择'),
      findsOneWidget,
    );
    expect(find.byType(SnackBar), findsNothing);

    final historicalMissedDay = find.bySemanticsLabel('6月29日，未签到');
    await tester.ensureVisible(historicalMissedDay);
    await tester.pumpAndSettle();
    await tester.tap(historicalMissedDay);
    await tester.pump();
    expect(find.text('非本月日期不可补签'), findsOneWidget);
    expect(
      find.bySemanticsLabel('6月29日，未签到，已选择'),
      findsOneWidget,
    );
    expect(find.byType(SnackBar), findsNothing);
    expect(tester.takeException(), isNull);
    auth.dispose();
    semantics.dispose();
  });

  for (final (totalExp, message) in [
    (30, '补签成功，补签日 +30'),
    (59, '补签成功，补签日 +30，连续签到补差 +29'),
  ]) {
    testWidgets('选择漏签日期后确认使用补签卡，显示 $totalExp 经验的明细', (tester) async {
      await setGoldenViewport(tester, GoldenViewports.phone360x800);
      final adapter = _CheckInAdapter(makeupTotalExp: totalExp);
      final dio = Dio()..httpClientAdapter = adapter;
      final auth = AuthProvider(dio, loadStoredAuth: false);
      addTearDown(auth.dispose);

      await tester.pumpWidget(
        ChangeNotifierProvider<AuthProvider>.value(
          value: auth,
          child: GoldenTestApp(
            textScaler: const TextScaler.linear(1.3),
            home: CheckInCalendarScreen(
              now: () => DateTime(2026, 7, 16),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      Finder cards(String count) => find.descendant(
          of: find.byType(StatBand), matching: find.text(count));
      expect(cards('1'), findsWidgets);
      final missedDay = find.bySemanticsLabel('7月16日，未签到');
      await tester.ensureVisible(missedDay);
      await tester.pumpAndSettle();
      await tester.tap(missedDay);
      await tester.pump();
      expect(find.text('使用补签卡补签 7 月 16 日'), findsOneWidget);

      await tester.tap(find.text('使用补签卡补签 7 月 16 日'));
      await tester.pumpAndSettle();
      expect(find.text('使用补签卡'), findsOneWidget);
      expect(find.textContaining('补签卡永久有效'), findsOneWidget);
      await tester.tap(find.text('确认补签'));
      await tester.pumpAndSettle();

      expect(adapter.makeupDate, '2026-07-16');
      expect(find.bySemanticsLabel('7月16日，已补签'), findsOneWidget);
      expect(cards('0'), findsOneWidget);
      final feedback = find.text(message);
      expect(feedback, findsOneWidget);
      expect(tester.renderObject<RenderParagraph>(feedback).didExceedMaxLines,
          isFalse);
      expect(tester.takeException(), isNull);
    });
  }
}
