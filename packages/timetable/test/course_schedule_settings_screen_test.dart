import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:timetable/timetable_settings.dart';

CourseScheduleSettingsSnapshot _snapshot(int courseCount,
        {bool reminderEnabled = false,
        ScheduleColorOption courseColor = ScheduleColorOption.theme}) =>
    CourseScheduleSettingsSnapshot(
      courseCount: courseCount,
      semesterStartText: '未设置',
      reminderEnabled: reminderEnabled,
      reminderAdvanceMinutes: 5,
      reminderBusy: false,
      scheduledReminderCount: 0,
      backgroundKeepAliveSubtitle: '需允许后台运行',
      backgroundKeepAliveReady: false,
      backgroundKeepAliveSupported: true,
      backgroundKeepAliveBusy: false,
      scheduleCardOpacity: .55,
      scheduleSlotHeight: 72,
      defaultSlotHeight: 72,
      scheduleCourseColor: courseColor,
    );

CourseScheduleSettingsCallbacks _callbacks({
  required Future<CourseScheduleSettingsSnapshot> Function() reload,
  bool showHostActions = false,
  Future<void> Function(bool)? toggleReminder,
  Future<void> Function(double)? updateFontScale,
  Future<void> Function(ScheduleColorOption)? updateCourseColor,
}) {
  Future<void> action() async {}

  return CourseScheduleSettingsCallbacks(
    reloadSnapshot: reload,
    refreshCourses: showHostActions ? action : null,
    openArchive: action,
    pickSemesterStart: action,
    shareSchedule: action,
    scanToWeb: showHostActions ? action : null,
    toggleReminder: toggleReminder ?? (_) => action(),
    changeReminderAdvanceMinutes: (_) => action(),
    requestBackgroundKeepAlive: showHostActions ? action : null,
    openHomeWidgets: showHostActions ? action : null,
    updateScheduleOpacity: (_) => action(),
    updateScheduleSlotHeight: (_) => action(),
    updateScheduleFontScale: updateFontScale ?? (_) => action(),
    updateScheduleTextColor: (_) => action(),
    updateScheduleCourseColor: updateCourseColor ?? (_) => action(),
    resetScheduleDisplay: action,
  );
}

void main() {
  for (final showHostActions in [false, true]) {
    testWidgets('宿主可选入口（已接入：$showHostActions）', (tester) async {
      tester.view.physicalSize = const Size(500, 1900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(
          home: CourseScheduleSettingsScreen(
            initialSnapshot: _snapshot(0, reminderEnabled: true),
            callbacks: _callbacks(
              reload: () async => _snapshot(0),
              showHostActions: showHostActions,
            ),
          ),
        ),
      );

      for (final label in ['从教务刷新课表', '扫码同步到网页', '准时提醒权限', '桌面小组件']) {
        expect(
            find.text(label), showHostActions ? findsOneWidget : findsNothing);
      }
      expect(find.text('课表存档'), findsOneWidget);
    });
  }

  testWidgets('提醒开关点下立即变化，取消后回到实际状态；关闭时不显示权限', (tester) async {
    final toggle = Completer<void>();
    await tester.pumpWidget(
      MaterialApp(
        home: CourseScheduleSettingsScreen(
          initialSnapshot: _snapshot(2),
          callbacks: _callbacks(
            reload: () async => _snapshot(2),
            showHostActions: true,
            toggleReminder: (_) => toggle.future,
          ),
        ),
      ),
    );
    expect(find.text('准时提醒权限'), findsNothing);
    await tester.tap(find.byType(Switch));
    await tester.pump();
    expect(tester.widget<Switch>(find.byType(Switch)).value, isTrue);
    toggle.complete();
    await tester.pumpAndSettle();
    expect(tester.widget<Switch>(find.byType(Switch)).value, isFalse);
  });

  testWidgets('读取失败后保留快照并可重试，回到前台自动更新', (tester) async {
    var reads = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: CourseScheduleSettingsScreen(
          initialSnapshot: _snapshot(2),
          callbacks: _callbacks(reload: () async {
            reads++;
            if (reads == 1) throw StateError('测试读取失败');
            return _snapshot(reads);
          }),
        ),
      ),
    );

    await tester.tap(find.text('课表存档'));
    await tester.pumpAndSettle();
    expect(find.text('没能读取最新设置，请重试'), findsOneWidget);
    expect(find.text('当前 2 门课'), findsOneWidget);

    await tester.tap(find.text('课表存档'));
    await tester.pumpAndSettle();
    expect(reads, 2);

    for (final state in [
      AppLifecycleState.inactive,
      AppLifecycleState.hidden,
      AppLifecycleState.inactive,
      AppLifecycleState.resumed,
    ]) {
      tester.binding.handleAppLifecycleStateChanged(state);
    }
    await tester.pumpAndSettle();
    expect(find.text('当前 3 门课'), findsOneWidget);
  });

  testWidgets('滑条拖动中只更新预览，松手才保存；失败恢复原值', (tester) async {
    tester.view.physicalSize = const Size(400, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final saved = <double>[];
    await tester.pumpWidget(
      MaterialApp(
        home: CourseScheduleSettingsScreen(
          initialSnapshot: _snapshot(2),
          callbacks: _callbacks(
            reload: () async => _snapshot(2),
            updateFontScale: (value) async {
              saved.add(value);
              throw StateError('测试保存失败');
            },
          ),
        ),
      ),
    );
    await tester.tap(find.text('课表外观'));
    await tester.pumpAndSettle();
    double previewSize() =>
        tester.widget<Text>(find.text('高等数学')).style!.fontSize!;
    final before = previewSize();
    final slider = find.byType(Slider).last;
    final drag = await tester.startGesture(tester.getCenter(slider));
    await drag.moveBy(const Offset(60, 0));
    await tester.pump();
    expect(previewSize(), greaterThan(before));
    expect(saved, isEmpty);
    await drag.up();
    await tester.pumpAndSettle();
    expect(saved, hasLength(1));
    expect(find.text('没有保存成功，请重试'), findsOneWidget);
    expect(previewSize(), before);
  });

  testWidgets('颜色在原地展开选择；自定义拖动中只更新预览，松手才保存', (tester) async {
    tester.view.physicalSize = const Size(400, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    var saved = ScheduleColorOption.theme;
    var writes = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: CourseScheduleSettingsScreen(
          initialSnapshot: _snapshot(2),
          callbacks: _callbacks(
            reload: () async => _snapshot(2, courseColor: saved),
            updateCourseColor: (value) async {
              writes++;
              saved = value;
            },
          ),
        ),
      ),
    );
    await tester.tap(find.text('课表外观'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('schedule-swatch-white')), findsNothing);
    await tester.tap(find.text('课程块颜色'));
    await tester.pumpAndSettle();
    await tester.longPress(find.byKey(const ValueKey('schedule-swatch-white')));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('白色'), findsOneWidget);
    expect(saved, ScheduleColorOption.theme);
    await tester.pumpAndSettle(const Duration(seconds: 2));
    await tester.tap(find.byKey(const ValueKey('schedule-swatch-white')));
    await tester.pumpAndSettle();
    expect(saved, ScheduleColorOption.white);
    // 白底上默认的白字要自动换成看得清的颜色。
    expect(tester.widget<Text>(find.text('高等数学')).style!.color,
        isNot(Colors.white));

    await tester.tap(find.byKey(const ValueKey('schedule-swatch-custom')));
    await tester.pumpAndSettle();
    final before = writes;
    final strip = find.byKey(const ValueKey('schedule-custom-hue'));
    final drag = await tester.startGesture(tester.getCenter(strip));
    await drag.moveBy(const Offset(30, 0));
    await drag.moveBy(const Offset(40, 0));
    await tester.pump();
    expect(writes, before);
    await drag.up();
    await tester.pumpAndSettle();
    expect(writes, before + 1);
    expect(saved.name, startsWith('#'));
    expect(ScheduleColorOption.fromStorage(saved.name), saved);
    expect(tester.takeException(), isNull);
  });
}
