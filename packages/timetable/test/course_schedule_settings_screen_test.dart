import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:timetable/timetable_settings.dart';

CourseScheduleSettingsSnapshot _snapshot(int courseCount) =>
    CourseScheduleSettingsSnapshot(
      courseCount: courseCount,
      semesterStartText: '未设置',
      reminderEnabled: false,
      reminderAdvanceMinutes: 5,
      reminderBusy: false,
      scheduledReminderCount: 0,
      reminderSummary: '已关闭课程提醒',
      backgroundKeepAliveSubtitle: '当前设备不支持',
      backgroundKeepAliveReady: false,
      backgroundKeepAliveSupported: false,
      backgroundKeepAliveBusy: false,
      scheduleCardOpacity: .55,
      scheduleSlotHeight: 72,
      defaultSlotHeight: 72,
    );

CourseScheduleSettingsCallbacks _callbacks({
  required Future<CourseScheduleSettingsSnapshot> Function() reload,
  bool showHostActions = false,
}) {
  Future<void> action() async {}

  return CourseScheduleSettingsCallbacks(
    reloadSnapshot: reload,
    refreshCourses: showHostActions ? action : null,
    openArchive: action,
    pickSemesterStart: action,
    shareSchedule: action,
    scanToWeb: showHostActions ? action : null,
    toggleReminder: (_) => action(),
    changeReminderAdvanceMinutes: (_) => action(),
    requestBackgroundKeepAlive: showHostActions ? action : null,
    openHomeWidgets: showHostActions ? action : null,
    updateScheduleOpacity: (_) => action(),
    updateScheduleSlotHeight: (_) => action(),
    updateScheduleFontScale: (_) => action(),
    updateScheduleTextColor: (_) => action(),
    updateScheduleCourseColor: (_) => action(),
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
            initialSnapshot: _snapshot(0),
            callbacks: _callbacks(
              reload: () async => _snapshot(0),
              showHostActions: showHostActions,
            ),
          ),
        ),
      );

      for (final label in ['从教务刷新课表', '扫码同步到网页', '后台保活授权', '管理桌面小组件']) {
        expect(
            find.text(label), showHostActions ? findsOneWidget : findsNothing);
      }
      expect(find.text('后台权限 待检查'),
          showHostActions ? findsOneWidget : findsNothing);
      if (showHostActions) {
        final permissionTile = tester.widget<ListTile>(
          find.widgetWithText(ListTile, '后台保活授权'),
        );
        expect(permissionTile.enabled, isFalse);
        expect(permissionTile.onTap, isNull);
      }
      expect(find.text('课表存档'), findsOneWidget);
      expect(find.text('已关闭课程提醒'), findsOneWidget);
    });
  }

  testWidgets('读取期间禁用刷新，失败后保留快照并可重试', (tester) async {
    final firstRead = Completer<CourseScheduleSettingsSnapshot>();
    var reads = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: CourseScheduleSettingsScreen(
          initialSnapshot: _snapshot(2),
          callbacks: _callbacks(reload: () {
            reads++;
            return reads == 1 ? firstRead.future : Future.value(_snapshot(4));
          }),
        ),
      ),
    );

    final refresh = find.byTooltip('刷新状态');
    await tester.tap(refresh);
    await tester.pump();
    final refreshButton = tester.widget<IconButton>(
      find.ancestor(of: refresh, matching: find.byType(IconButton)),
    );
    expect(refreshButton.onPressed, isNull);
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    firstRead.completeError(StateError('测试读取失败'));
    await tester.pumpAndSettle();
    expect(find.textContaining('读取设置状态失败'), findsOneWidget);
    expect(find.text('当前 2 门课程'), findsOneWidget);

    await tester.tap(refresh);
    await tester.pumpAndSettle();
    expect(reads, 2);
    expect(find.text('当前 4 门课程'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
