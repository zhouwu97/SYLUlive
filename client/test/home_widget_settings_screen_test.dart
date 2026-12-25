import 'package:flutter/material.dart';
import 'dart:convert';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:shenliyuan/models/home_widget_config.dart';
import 'package:shenliyuan/platform/contracts/preferences_store.dart';
import 'package:shenliyuan/screens/home_widget_settings_screen.dart';
import 'package:shenliyuan/services/home_widget_service.dart';
import 'package:shenliyuan/theme/app_text_scaler.dart';
import 'helpers/golden_viewport.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('同一帧修改主题和字号不会互相覆盖', (tester) async {
    await setGoldenViewport(tester, GoldenViewports.phone390x844);
    AppPreferencesStore.setMockInitialValues({});
    final writes = <Map<Object?, Object?>>[];
    const channel = MethodChannel('shenliyuan/widget');
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel,
        (call) async {
      if (call.method == 'updateWidget') {
        writes.add(Map<Object?, Object?>.from(call.arguments as Map));
      }
      return null;
    });
    addTearDown(() => tester.binding.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null));
    await tester
        .pumpWidget(const MaterialApp(home: HomeWidgetSettingsScreen()));
    await tester.pumpAndSettle();
    expect(tester.widget<Switch>(find.byType(Switch).first).value, isFalse);
    await tester.tap(find.byType(Switch).first);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey(HomeWidgetTheme.campusBlue)));
    // 不 pump：两个回调来自同一份旧 widget 树，验证第二次修改读取最新选择。
    await tester.tap(find.byKey(const ValueKey(HomeWidgetFontSize.extraLarge)));
    await tester.pumpAndSettle();
    final appearance =
        await HomeWidgetService.getAppearance(HomeWidgetKind.course);
    expect(appearance.theme, HomeWidgetTheme.campusBlue);
    expect(appearance.fontSize, HomeWidgetFontSize.extraLarge);
    expect(appearance.frostedGlass, isTrue);
    expect(
        (await HomeWidgetService.getAppearance(HomeWidgetKind.exam))
            .frostedGlass,
        isFalse);
    expect(writes.last['course_theme'], 'campusBlue');
    expect(writes.last['course_font_size'], 'extraLarge');
    expect(writes.last['course_frosted_glass'], isTrue);
    expect(writes.last['exam_frosted_glass'], isFalse);
    expect(tester.takeException(), isNull);
    await HomeWidgetService.updateAppearance(appearance);
  });

  testWidgets('原生刷新失败后，换色选中项仍与已保存的设置一致', (tester) async {
    await setGoldenViewport(tester, GoldenViewports.phone390x844);
    AppPreferencesStore.setMockInitialValues({});
    const channel = MethodChannel('shenliyuan/widget');
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel,
        (call) async {
      if (call.method == 'updateWidget') {
        throw PlatformException(code: 'WIDGET_UPDATE_FAILED');
      }
      return null;
    });
    addTearDown(() => tester.binding.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null));
    await tester
        .pumpWidget(const MaterialApp(home: HomeWidgetSettingsScreen()));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey(HomeWidgetTheme.campusBlue)));
    await tester.pumpAndSettle();
    final saved = await HomeWidgetService.getAppearance(HomeWidgetKind.course);
    expect(saved.theme, HomeWidgetTheme.campusBlue);
    // 只有选中的配色写出名字。
    expect(find.text('校园蓝'), findsOneWidget);
  });

  for (final appGroupUnavailable in [false, true]) {
    testWidgets('同步全部失败显示原因，按钮恢复后可重试：AppGroup=$appGroupUnavailable',
        (tester) async {
      await setGoldenViewport(tester, GoldenViewports.phone390x844);
      AppPreferencesStore.setMockInitialValues({});
      var failRefresh = true;
      const channel = MethodChannel('shenliyuan/widget');
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel,
          (call) async {
        if (call.method == 'updateWidget' && failRefresh) {
          throw PlatformException(
            code: appGroupUnavailable
                ? 'WIDGET_APP_GROUP_UNAVAILABLE'
                : 'WIDGET_UPDATE_FAILED',
            message: appGroupUnavailable
                ? '小组件共享存储不可用，请使用主 App 与小组件均具有相同 App Group 权限的签名重新安装'
                : null,
          );
        }
        return null;
      });
      addTearDown(() => tester.binding.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null));
      await tester
          .pumpWidget(const MaterialApp(home: HomeWidgetSettingsScreen()));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('立即同步'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('立即同步'));
      await tester.pumpAndSettle();
      expect(find.text('全部桌面小组件已同步'), findsNothing);
      expect(
          find.descendant(
              of: find.byType(SnackBar),
              matching: find.text(appGroupUnavailable
                  ? '小组件共享存储不可用，请使用主 App 与小组件均具有相同 App Group 权限的签名重新安装'
                  : '小组件同步失败，请检查状态后重试')),
          findsOneWidget);
      failRefresh = false;
      // 失败提示条会短暂盖住底部的同步行，等它消失再重试。
      await tester.pump(const Duration(seconds: 6));
      await tester.pumpAndSettle();
      await tester.tap(find.text('立即同步'));
      await tester.pumpAndSettle();
      expect(find.text('全部桌面小组件已同步'), findsOneWidget);
    });
  }

  for (final large in [false, true]) {
    testWidgets('有课预览各主题及字号不溢出，包含超大 2×2／4×2 large=$large', (tester) async {
      await setGoldenViewport(tester, GoldenViewports.phone390x844);
      AppPreferencesStore.setMockInitialValues({
        'widget_course_data': jsonEncode({
          'schema_version': 1,
          'courses': [
            for (var i = 1; i <= 2; i++)
              {
                'name': '课程$i',
                'time': '08:00-09:40',
                'location': 'A-310',
                'teacher': '测试教师',
                'color': '#3B82F6'
              },
          ]
        }),
      });
      const channel = MethodChannel('shenliyuan/widget');
      tester.binding.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (_) async => null);
      addTearDown(() => tester.binding.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null));
      await tester.pumpWidget(MaterialApp(
          theme: ThemeData.dark(),
          builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context).copyWith(
                  textScaler: AppTextScaler(
                      TextScaler.linear(large ? 1.3 : 1), large ? 1.3 : 1)),
              child: child!),
          home: const HomeWidgetSettingsScreen()));
      await tester.pumpAndSettle();
      Future<void> tap(Object key) async {
        final target = find.byWidgetPredicate(
            (w) => w.key is ValueKey && (w.key as ValueKey).value == key);
        await Scrollable.ensureVisible(tester.element(target), alignment: .5);
        await tester.pumpAndSettle();
        await tester.tap(target);
        await tester.pumpAndSettle();
      }

      for (final theme in HomeWidgetTheme.values) {
        await tap(theme);
        expect(find.text(theme.label), findsOneWidget);
        for (final font in HomeWidgetFontSize.values) {
          await tap(font);
          for (final size in HomeWidgetSize.values) {
            await tap(size);
            expect(find.text(size.label), findsOneWidget);
            expect(find.text('课程1'), findsWidgets);
            expect(tester.takeException(), isNull,
                reason: '$theme / $font / $size');
          }
        }
      }
      await tap(HomeWidgetSize.size4x2);
      expect(find.text('课程2'), findsOneWidget);
      await HomeWidgetService.updateAppearance(
          await HomeWidgetService.getAppearance(HomeWidgetKind.course));
    });
  }

  testWidgets('字号设置显示四档、默认标准并可立即保存超大字号', (tester) async {
    AppPreferencesStore.setMockInitialValues({});
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
      const MethodChannel('shenliyuan/widget'),
      (call) async => null,
    );

    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData.light(),
        home: const HomeWidgetSettingsScreen(),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));

    expect(find.text('字号'), findsOneWidget);
    for (final fontSize in HomeWidgetFontSize.values) {
      expect(find.text(fontSize.label), findsOneWidget);
    }
    expect(find.byType(Slider), findsNothing);

    final extraLarge =
        find.byKey(const ValueKey(HomeWidgetFontSize.extraLarge));

    await Scrollable.ensureVisible(tester.element(extraLarge), alignment: 0.5);
    await tester.pumpAndSettle();
    await tester.tap(extraLarge);
    await tester.pumpAndSettle();

    expect(
      (await HomeWidgetService.getAppearance(HomeWidgetKind.course)).fontSize,
      HomeWidgetFontSize.extraLarge,
    );
    expect(
      (await HomeWidgetService.getAppearance(HomeWidgetKind.exam)).fontSize,
      HomeWidgetFontSize.standard,
    );
  });

  testWidgets('小米没给桌面快捷方式权限时说明原因，开启后返回会接着添加', (tester) async {
    await setGoldenViewport(tester, GoldenViewports.phone390x844);
    AppPreferencesStore.setMockInitialValues({});
    var allowed = false;
    var pins = 0;
    const channel = MethodChannel('shenliyuan/widget');
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel,
        (call) async {
      if (call.method != 'requestPinWidget') return null;
      pins++;
      return {'status': allowed ? 'requested' : 'permissionRequired'};
    });
    addTearDown(() => tester.binding.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null));
    await tester
        .pumpWidget(const MaterialApp(home: HomeWidgetSettingsScreen()));
    await tester.pumpAndSettle();
    await tester.tap(find.text('添加到桌面'));
    await tester.pumpAndSettle();
    expect(find.textContaining('其他权限'), findsOneWidget);
    await tester.tap(find.text('去开启'));
    await tester.pumpAndSettle();
    allowed = true;
    for (final state in [
      AppLifecycleState.inactive,
      AppLifecycleState.hidden,
      AppLifecycleState.paused,
      AppLifecycleState.hidden,
      AppLifecycleState.inactive,
      AppLifecycleState.resumed,
    ]) {
      tester.binding.handleAppLifecycleStateChanged(state);
    }
    await tester.pumpAndSettle();
    expect(pins, 2);
    expect(find.textContaining('已向桌面发送添加请求'), findsOneWidget);
  });

  testWidgets('没课时预览依次显示下一次的课、最近考试和几号', (tester) async {
    await setGoldenViewport(tester, GoldenViewports.phone390x844);
    const channel = MethodChannel('shenliyuan/widget');
    tester.binding.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async => null);
    addTearDown(() => tester.binding.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null));
    final now = DateTime.now();
    final monday = DateTime(now.year, now.month, now.day - now.weekday + 1);
    String date(DateTime day) => day.toIso8601String().substring(0, 10);
    String courses(DateTime start, int week) => jsonEncode({
          'schema_version': 2,
          'semester_start': date(start),
          'courses': [
            {
              'name': '高等数学',
              'weekday': now.weekday,
              'start_section': 1,
              'end_section': 2,
              'weeks': [week],
              'location': '综A310',
              'color': '#3A7AED',
            }
          ],
        });
    final exams = jsonEncode({
      'schema_version': 2,
      'exams': [
        {
          'name': '大学英语',
          'date': '2099-12-30',
          'time': '13:30-15:30',
          'location': '综B204',
          'countdown': '3天后',
        }
      ],
    });
    final over =
        courses(DateTime(monday.year, monday.month, monday.day - 70), 1);
    final next = DateTime(now.year, now.month, now.day + 14);
    for (final (course, exam, texts) in [
      (
        courses(monday, 3),
        exams,
        ['今天没课', '${next.month} 月 ${next.day} 日上课', '高等数学', '08:00 综A310']
      ),
      (over, exams, ['课上完了', '3 天后考试', '大学英语', '12 月 30 日 13:30']),
      (over, null, ['${now.day}', '后面没课了', '好好休息']),
    ]) {
      AppPreferencesStore.setMockInitialValues({
        'widget_course_data': course,
        if (exam != null) 'widget_exam_data': exam,
      });
      await tester.pumpWidget(MaterialApp(
          key: UniqueKey(), home: const HomeWidgetSettingsScreen()));
      await tester.pumpAndSettle();
      for (final text in texts) {
        expect(find.text(text), findsWidgets, reason: text);
      }
      expect(tester.takeException(), isNull);
    }
  });
}
