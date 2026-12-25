import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;
import 'package:flutter/cupertino.dart' show CupertinoPicker;
import 'package:flutter/gestures.dart' show kTouchSlop;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shenliyuan/providers/theme_provider.dart';
import 'package:shenliyuan/widgets/app_card.dart';
import 'package:shenliyuan/models/schedule/course.dart';
import 'package:shenliyuan/models/schedule/course_source.dart';
import 'package:shenliyuan/models/schedule/meeting.dart';
import 'package:shenliyuan/models/schedule/schedule_override.dart';
import 'package:shenliyuan/platform/contracts/preferences_store.dart';
import 'package:shenliyuan/providers/course_schedule_provider.dart';
import 'package:shenliyuan/screens/schedule/reschedule/course_adjustment_sheet.dart';
import 'package:shenliyuan/screens/schedule/reschedule/select_weeks_sheet.dart';
import 'package:shenliyuan/screens/schedule/course_cancellation_sheet.dart';
import '../helpers/golden_test_app.dart';
import '../helpers/golden_viewport.dart';
import '../helpers/load_test_fonts.dart';
import '../helpers/schedule_write_fixture.dart';

const _course = CourseBlock(
    id: 1,
    courseCode: 'C1',
    name: '网络安全技术',
    color: '#147C72',
    weekday: 1,
    startSection: 5,
    endSection: 6,
    weeks: [8, 9, 10],
    courseKey: 'course',
    meetingKey: 'meeting');

Future<void> _capture(WidgetTester tester, String name) async {
  const output = String.fromEnvironment('SCHEDULE_QA_OUTPUT');
  if (output.isEmpty) return;
  final boundary = tester
      .renderObject<RenderRepaintBoundary>(find.byKey(const ValueKey('qa')));
  await tester.runAsync(() async {
    final image = await boundary.toImage(pixelRatio: 1);
    final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
    image.dispose();
    await Directory(output).create(recursive: true);
    await File('$output/$name.png').writeAsBytes(bytes!.buffer.asUint8List());
  });
}

Future<CourseScheduleProvider> _open(WidgetTester tester,
    {ThemeMode mode = ThemeMode.light, double scale = 1, bool deleting = false,
    ControlledScheduleFiles? files}) async {
  await setGoldenViewport(tester, GoldenViewports.phone360x800);
  final provider = files == null
      ? CourseScheduleProvider()
      : await connectedScheduleProvider(files);
  if (files == null) addTearDown(provider.dispose);
  final appearance = ThemeProvider(loadOnStart: false);
  addTearDown(appearance.dispose);
  await appearance.setBackgroundImage('morenbeijing.jpeg');
  await appearance.trySetCustomBackgroundMode();
  await appearance.setComponentOpacity(.75);
  await appearance.setFrostedGlass(false);
  provider.setBaseScheduleForTesting([
    Course(
      courseKey: 'course',
      semesterId: provider.currentTerm.id,
      source: CourseSource.edu,
      name: _course.name,
      meetings: const [
        Meeting(
          meetingKey: 'meeting',
          weekday: 1,
          startSection: 5,
          endSection: 6,
          weeks: {8, 9, 10},
        )
      ],
    )
  ]);
  await tester.pumpWidget(ChangeNotifierProvider.value(
      value: appearance,
      child: RepaintBoundary(
          key: const ValueKey('qa'),
          child: GoldenTestApp(
            themeMode: mode,
            textScaler: TextScaler.linear(scale),
            home: Scaffold(
                body: Builder(
                    builder: (context) => Center(child: Column(
                        mainAxisSize: MainAxisSize.min, children: [FilledButton(
                            onPressed: () => deleting ? CourseCancellationSheet.show(context,
                                course: _course, provider: provider, currentAcademicWeek: 9)
                                : CourseAdjustmentSheet.show(context,
                                course: _course,
                                provider: provider,
                                currentAcademicWeek: 9),
                            child: const Text('调整')),
                          TextButton(onPressed: () => CancelledCoursesSheet.show(context, provider: provider),
                              child: const Text('查看已删除课程')),
                        ])))),
          ))));
  await tester.tap(find.text('调整'));
  await tester.pumpAndSettle();
  _expectOpaqueSheet(tester);
  return provider;
}

void _expectOpaqueSheet(WidgetTester tester) {
  final surface = find
      .descendant(
          of: find.byWidgetPredicate((w) => w is CourseAdjustmentSheet ||
              w is CourseCancellationSheet || w is CancelledCoursesSheet),
          matching: find.byType(AppCardSurface))
      .first;
  final paint = tester
      .widget<DecoratedBox>(find
          .descendant(of: surface, matching: find.byType(DecoratedBox))
          .first)
      .decoration as BoxDecoration;
  expect(paint.color!.a, 1,
      reason: '文字弹层独立于卡片透明度并使用实色底面');
}

Future<void> _toConfirmation(WidgetTester tester, {String? captureName}) async {
  await tester.tap(find.text('仅本周 (第9周)'));
  await tester.pumpAndSettle();
  await tester.ensureVisible(find.text('下一步：选择目标时间'));
  await tester.tap(find.text('下一步：选择目标时间'));
  await tester.pumpAndSettle();
  _expectOpaqueSheet(tester);
  await tester.tap(find.byKey(const ValueKey('reschedule-target-week')));
  await tester.pumpAndSettle();
  await tester.drag(
      find.byType(CupertinoPicker), const Offset(0, 42 + kTouchSlop));
  await tester.pumpAndSettle();
  await tester.tap(find.text('完成'));
  await tester.pumpAndSettle();
  await tester.ensureVisible(find.text('下一步：冲突检查与确认'));
  await tester.pumpAndSettle();
  if (captureName != null) await _capture(tester, '$captureName-target');
  await tester.tap(find.text('下一步：冲突检查与确认'));
  await tester.pumpAndSettle();
  _expectOpaqueSheet(tester);
}

void main() {
  setUpAll(() async {
    await loadTestFonts();
    final icons = FontLoader('MaterialIcons')
      ..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf'));
    await icons.load();
  });
  setUp(() => AppPreferencesStore.setCustomInstance(MemoryPreferencesStore()));
  tearDown(() => AppPreferencesStore.setCustomInstance(null));

  for (final profile in [
    ('light', ThemeMode.light, 1.0),
    ('dark', ThemeMode.dark, 1.0),
    ('large', ThemeMode.light, 1.3),
    ('stress', ThemeMode.dark, 1.5)
  ]) {
    testWidgets('跨周调课选择、合并与保存 ${profile.$1}', (tester) async {
      final provider = await _open(tester, mode: profile.$2, scale: profile.$3);
      await _capture(tester, '${profile.$1}-source');
      await _toConfirmation(tester, captureName: profile.$1);
      expect(find.text('第9周'), findsOneWidget);
      expect(find.text('第8周'), findsOneWidget);
      expect(find.text('目标时间已有同一课程'), findsOneWidget);
      await tester.ensureVisible(find.byType(CheckboxListTile));
      await tester.tap(find.byType(CheckboxListTile));
      await tester.pumpAndSettle();
      expect(find.text('未发现课程冲突'), findsOneWidget);
      await tester.ensureVisible(find.text('合并并保存'));
      await _capture(tester, '${profile.$1}-confirm');
      await tester.tap(find.text('合并并保存'));
      await tester.pumpAndSettle();
      expect(find.byType(CourseAdjustmentSheet), findsNothing);
      expect(provider.overrides.single.weekOffset, -1);
      expect(provider.overrides.single.affectedWeeks, {9});
      expect(provider.courses.where((c) => c.weeks.contains(8)), hasLength(1));
      expect(provider.courses.any((c) => c.weeks.contains(9)), isFalse);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('保存中禁止重复提交，失败保持草稿并可重试', (tester) async {
    final files = ControlledScheduleFiles()..pending = Completer<bool>();
    final provider = await _open(tester, files: files);
    await _toConfirmation(tester);
    await tester.tap(find.byType(CheckboxListTile));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('合并并保存'));
    await tester.tap(find.text('合并并保存'));
    await tester.pump();
    expect(find.text('正在保存…'), findsOneWidget);
    expect(
        tester
            .widget<FilledButton>(find.widgetWithText(FilledButton, '正在保存…'))
            .onPressed,
        isNull);
    await _capture(tester, 'saving');
    expect(files.writes, 1);
    files.pending!.complete(false);
    await tester.pumpAndSettle();
    expect(find.text('保存调整失败，请重试：设备未能写入课表快照'), findsOneWidget);
    expect(find.byType(CourseAdjustmentSheet), findsOneWidget);
    expect(provider.overrides, isEmpty);
    await tester.ensureVisible(find.text('合并并保存'));
    await _capture(tester, 'save-error');
    files.pending = null;
    await tester.tap(find.text('合并并保存'));
    await tester.pumpAndSettle();
    expect(provider.overrides, hasLength(1));
    expect(find.byType(CourseAdjustmentSheet), findsNothing);
  });

  testWidgets('返回上一步保留原周次和目标周次草稿', (tester) async {
    await _open(tester);
    await _toConfirmation(tester);
    await tester.tap(find.text('上一步'));
    await tester.pumpAndSettle();
    expect(find.text('第8周'), findsOneWidget);
    await tester.tap(find.text('上一步'));
    await tester.pumpAndSettle();
    expect(find.text('实际影响周次'), findsOneWidget);
    expect(find.text('第9周（共 1 周）'), findsOneWidget);
    await tester.tap(find.text('下一步：选择目标时间'));
    await tester.pumpAndSettle();
    expect(find.text('第8周'), findsOneWidget);
  });

  testWidgets('保存期间切换账号，旧操作不覆盖新会话内存', (tester) async {
    final files = ControlledScheduleFiles()..pending = Completer<bool>();
    final provider = await _open(tester, files: files);
    await _toConfirmation(tester);
    await tester.tap(find.byType(CheckboxListTile));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('合并并保存'));
    await tester.tap(find.text('合并并保存'));
    await tester.pump();
    provider.clearAllUserState();
    files.pending!.complete(true);
    await tester.pumpAndSettle();
    expect(provider.overrides, isEmpty);
    expect(provider.courses, isEmpty);
    expect(find.textContaining('账号或学期已切换'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('缺少原始快照时给出恢复提示', (tester) async {
    final provider = CourseScheduleProvider();
    addTearDown(provider.dispose);
    await tester.pumpWidget(GoldenTestApp(
        home: Scaffold(
            body: CourseAdjustmentSheet(
      course: _course,
      provider: provider,
      currentAcademicWeek: 9,
    ))));
    expect(find.textContaining('无法定位该课程的教务原始安排'), findsOneWidget);
    expect(find.text('关闭'), findsOneWidget);
    expect(find.text('下一步：选择目标时间'), findsNothing);
  });

  testWidgets('原周次没有课程时禁用下一步', (tester) async {
    await setGoldenViewport(tester, GoldenViewports.phone360x800);
    await tester.pumpWidget(GoldenTestApp(
        home: Scaffold(
            body: SelectWeeksSheet(
      course: _course,
      currentAcademicWeek: 7,
      totalTeachingWeeks: 20,
      onNext: (_) => fail('空周次不能进入下一步'),
    ))));
    await tester.tap(find.text('仅本周 (第7周)'));
    await tester.pumpAndSettle();
    expect(find.textContaining('没有选中上课的周'), findsOneWidget);
    expect(
        tester
            .widget<FilledButton>(
                find.widgetWithText(FilledButton, '下一步：选择目标时间'))
            .onPressed,
        isNull);
  });

  testWidgets('继续调整保留离散周次，返回后不扩大范围', (tester) async {
    Set<int>? selected;
    await tester.pumpWidget(GoldenTestApp(
        home: Scaffold(body: SelectWeeksSheet(
      course: _course,
      currentAcademicWeek: 10,
      totalTeachingWeeks: 20,
      sourceWeeks: const {8, 9, 10},
      initialAffectedWeeks: const {8, 10},
      onNext: (weeks) => selected = weeks,
    ))));
    await tester.tap(find.text('下一步：选择目标时间'));
    expect(selected, {8, 10});
  });

  testWidgets('格子只能选有课的周，可以只留更早的一周', (tester) async {
    Set<int>? selected;
    await tester.pumpWidget(GoldenTestApp(
        home: Scaffold(body: SelectWeeksSheet(
      course: _course,
      currentAcademicWeek: 9,
      totalTeachingWeeks: 20,
      onNext: (weeks) => selected = weeks,
    ))));
    // 默认从本周改起：第 9、10 周；第 7 周没课，点了不变。
    for (final week in [9, 10, 8, 7]) {
      await tester.tap(find.byKey(ValueKey('week-grid-$week')));
      await tester.pumpAndSettle();
    }
    await tester.ensureVisible(find.text('下一步：选择目标时间'));
    await tester.tap(find.text('下一步：选择目标时间'));
    expect(selected, {8});
    expect(tester.takeException(), isNull);
  });

  for (final profile in [
    ('light', ThemeMode.light, 1.0),
    ('dark', ThemeMode.dark, 1.0),
    ('large', ThemeMode.dark, 1.5),
  ]) {
    testWidgets('本地删除单周、查看记录并恢复 ${profile.$1}', (tester) async {
      final provider = await _open(tester, deleting: true, mode: profile.$2, scale: profile.$3);
      expect(find.text('第9周（共 1 周）'), findsOneWidget);
      await _capture(tester, 'cancel-${profile.$1}');
      await tester.ensureVisible(find.text('删除所选周次'));
      await tester.tap(find.text('删除所选周次'));
      await tester.pumpAndSettle();
      expect(provider.courses.single.weeks, [8, 10]);
      await tester.tap(find.text('查看已删除课程'));
      await tester.pumpAndSettle();
      _expectOpaqueSheet(tester);
      await _capture(tester, 'cancelled-list-${profile.$1}');
      await tester.ensureVisible(find.text('恢复教务原安排'));
      await tester.tap(find.text('恢复教务原安排'));
      await tester.pumpAndSettle();
      expect(find.text('暂无本地删除记录'), findsOneWidget);
      expect(provider.courses.single.weeks, [8, 9, 10]);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('删除中禁止重复操作，失败保留周次并可重试', (tester) async {
    final files = ControlledScheduleFiles()..pending = Completer<bool>();
    final provider = await _open(tester, files: files, deleting: true);
    await tester.tap(find.text('删除所选周次'));
    await tester.pump();
    expect(find.text('正在删除…'), findsOneWidget);
    expect(tester.widget<FilledButton>(find.widgetWithText(FilledButton, '正在删除…')).onPressed, isNull);
    expect(files.writes, 1);
    files.pending!.complete(false);
    await tester.pumpAndSettle();
    expect(find.textContaining('删除失败，请重试'), findsOneWidget);
    expect(find.text('第9周（共 1 周）'), findsOneWidget);
    await _capture(tester, 'cancel-save-error');
    files.pending = null;
    await tester.tap(find.text('删除所选周次'));
    await tester.pumpAndSettle();
    expect(provider.courses.single.weeks, [8, 10]);
  });

  testWidgets('删除弹窗打开后切换会话，拒绝旧草稿', (tester) async {
    final provider = await _open(tester, deleting: true);
    provider.clearAllUserState();
    await tester.tap(find.text('删除所选周次'));
    await tester.pumpAndSettle();
    expect(find.textContaining('账号或学期已切换'), findsOneWidget);
    expect(provider.overrides, isEmpty);
  });

  testWidgets('学校安排变化后的删除记录必须重新确认', (tester) async {
    final provider = await _open(tester, deleting: true);
    await tester.tap(find.text('删除所选周次'));
    await tester.pumpAndSettle();
    await provider.updateExistingOverride(updated: provider.overrides.single.copyWith(
        status: ScheduleOverrideStatus.needsReview));
    await tester.tap(find.text('查看已删除课程'));
    await tester.pumpAndSettle();
    expect(find.textContaining('此删除暂未生效'), findsOneWidget);
    await tester.tap(find.text('重新确认删除'));
    await tester.pumpAndSettle();
    expect(find.text('重新确认删除'), findsNothing);
    expect(provider.overrides.single.isActive, isTrue);
  });

  testWidgets('删除跨周调课按屏幕周次选择，恢复失败后记录仍可重试', (tester) async {
    final files = ControlledScheduleFiles();
    final provider = await connectedScheduleProvider(files);
    const meeting = Meeting(meetingKey: 'meeting', weekday: 1,
        startSection: 5, endSection: 6, weeks: {8, 9, 10});
    provider.setBaseScheduleForTesting([Course(courseKey: 'course',
        semesterId: provider.currentTerm.id, source: CourseSource.edu,
        name: _course.name, meetings: const [meeting])]);
    final original = await provider.createRescheduleOverride(courseKey: 'course',
        meetingKey: 'meeting', affectedWeeks: {8, 9, 10}, weekOffset: 4,
        toWeekday: 4, toStartSection: 5, toEndSection: 6,
        sourceSnapshotHash: meeting.computeSnapshotHash());
    await tester.pumpWidget(GoldenTestApp(
      home: Scaffold(body: Builder(builder: (context) => TextButton(
        onPressed: () => CourseCancellationSheet.show(context,
            course: provider.courses.single, provider: provider,
            currentAcademicWeek: 13, existingOverride: original),
        child: const Text('打开删除'),
      ))),
    ));
    await tester.tap(find.text('打开删除'));
    await tester.pumpAndSettle();
    expect(find.text('第13周（共 1 周）'), findsOneWidget);
    await tester.tap(find.text('删除所选周次'));
    await tester.pumpAndSettle();
    expect(provider.courses.single.weeks, [12, 14]);
    await tester.pumpWidget(ChangeNotifierProvider.value(value: provider,
        child: const GoldenTestApp(home: Scaffold(body: CancelledCoursesSheet()))));
    await tester.pumpAndSettle();
    expect(find.text('已删除：第13周'), findsOneWidget);
    files.pending = Completer<bool>();
    await tester.tap(find.text('恢复教务原安排'));
    await tester.pump();
    files.pending!.complete(false);
    await tester.pumpAndSettle();
    expect(find.textContaining('操作失败，请重试'), findsOneWidget);
    files.pending = null;
    await tester.tap(find.text('恢复教务原安排'));
    await tester.pumpAndSettle();
    expect(provider.courses.where((c) => !c.isOverridden).single.weeks, [9]);
    expect(provider.courses.where((c) => c.isOverridden).single.weeks, [12, 14]);
  });
}
