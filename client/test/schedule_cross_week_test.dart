import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:shenliyuan/models/schedule/course.dart';
import 'package:shenliyuan/models/schedule/course_source.dart';
import 'package:shenliyuan/models/schedule/meeting.dart';
import 'package:shenliyuan/models/schedule/schedule_override.dart';
import 'package:shenliyuan/providers/course_schedule_provider.dart';
import 'package:shenliyuan/platform/contracts/preferences_store.dart';
import 'package:shenliyuan/repositories/schedule_override_repository.dart';

import 'helpers/schedule_write_fixture.dart';

Course _course(
        {String key = 'course',
        Set<int> weeks = const {8, 9, 10},
        int weekday = 1}) =>
    Course(
      courseKey: key,
      semesterId: 'term',
      source: CourseSource.edu,
      name: '网络安全技术',
      meetings: [
        Meeting(
          meetingKey: 'meeting',
          weekday: weekday,
          startSection: 5,
          endSection: 6,
          weeks: weeks,
        )
      ],
    );

ScheduleOverride _override(
        {Set<int> weeks = const {9},
        int offset = -1,
        bool merge = false,
        String id = 'ov',
        int weekday = 1}) =>
    ScheduleOverride(
      id: id,
      semesterId: 'term',
      courseKey: 'course',
      meetingKey: 'meeting',
      type: ScheduleOverrideType.reschedule,
      affectedWeeks: weeks,
      weekOffset: offset,
      replaceSameCourse: merge,
      toWeekday: weekday,
      toStartSection: 5,
      toEndSection: 6,
      sourceSnapshotHash: _course().meetings.single.computeSnapshotHash(),
      createdAt: DateTime(2026),
      updatedAt: DateTime(2026),
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => AppPreferencesStore.setCustomInstance(MemoryPreferencesStore()));
  tearDown(() => AppPreferencesStore.setCustomInstance(null));
  for (final (name, start, week, count, conflict) in [
    ('实验', 3, 6, 1, false),
    ('数学', 3, 6, 2, true),
    ('数学', 4, 6, 2, true),
    ('数学', 3, 9, 2, false),
    ('数学', 5, 6, 2, false)
  ]) {
    test('教务连续更新保留自定义课 $name 第$week周 第$start节', () async {
      final p = await connectedScheduleProvider(ControlledScheduleFiles());
      await p.addCustomCourse(
          name: '实验',
          weekday: 3,
          startSection: 3,
          endSection: 4,
          startWeek: 1,
          endWeek: 8,
          location: 'A');
      for (int i = 0; i < 2; i++) {
        expect(
            await p.applyFetchedCourses([
              {
                'name': name,
                'weekday': 3,
                'start_section': start,
                'end_section': start + 1,
                'weeks': [week],
                'location': 'A',
                'course_code': 'C01'
              }
            ]),
            1);
        expect(p.courses, hasLength(count));
        expect(p.courses.singleWhere((c) => c.source == 'manual').matchedWeeks,
            count == 1 ? {6} : <int>{});
        expect(p.manualCourses.single.meetings.single.weeks,
            {1, 2, 3, 4, 5, 6, 7, 8});
        expect(p.baseSchedule, hasLength(1));
        for (final c in p.courses) {
          expect(c.conflictWeeks, conflict ? {6} : <int>{});
        }
      }
      await p.removeManualWeek(
          p.courses.firstWhere((c) => c.source == 'manual'), 6);
      expect(
          p.manualCourses.single.meetings.single.weeks, {1, 2, 3, 4, 5, 7, 8});
      expect(p.courses, hasLength(2));
      expect(p.courses.every((c) => !c.hasConflict), isTrue);
    });
  }
  test('新规则往返持久化，保留周次平移和同课程合并', () async {
    final repository = ScheduleOverrideRepository();
    final candidate = _override(merge: true);
    expect(await repository.upsertOverride(override: candidate), isTrue);
    final saved = await repository.loadOverrides(semesterId: 'term');
    expect(saved.single, candidate);
    expect(saved.single.weekOffset, -1);
    expect(saved.single.replaceSameCourse, isTrue);
  });

  test('目标越界不能落盘，保存失败后可重试，编辑时恢复旧规则的源周', () async {
    final files = ControlledScheduleFiles();
    final provider = await connectedScheduleProvider(files);
    final base = _course().copyWith(semesterId: provider.currentTerm.id);
    provider.setBaseScheduleForTesting([base]);
    Future<ScheduleOverride> save(
            {int offset = -1, bool merge = true, String? id}) =>
        provider.createRescheduleOverride(
          courseKey: 'course',
          meetingKey: 'meeting',
          affectedWeeks: {9},
          weekOffset: offset,
          replaceSameCourse: merge,
          toWeekday: 1,
          toStartSection: 5,
          toEndSection: 6,
          sourceSnapshotHash: base.meetings.single.computeSnapshotHash(),
          overrideId: id,
        );
    await expectLater(save(offset: -9), throwsStateError);
    expect(provider.overrides, isEmpty);
    files.failWrites = true;
    await expectLater(save(), throwsStateError);
    expect(provider.overrides, isEmpty);
    files.failWrites = false;
    final saved = await save();
    expect(provider.courses.where((c) => c.weeks.contains(8)), hasLength(1));
    final preview = provider.previewReschedule(
      courseKey: 'course',
      meetingKey: 'meeting',
      affectedWeeks: {10},
      weekOffset: -1,
      toWeekday: 1,
      toStartSection: 5,
      toEndSection: 6,
      overrideId: saved.id,
    );
    expect(preview.conflicts.single.conflictingWeeks, {9});
    await provider.restoreBaseMeeting(saved.id);
    expect(provider.courses.single.weeks, [8, 9, 10]);
  });

  test('其他课程冲突仍需确认，单独设置合并不能绕过冲突', () async {
    final provider = CourseScheduleProvider();
    addTearDown(provider.dispose);
    provider.setBaseScheduleForTesting([
      _course(weeks: {9}).copyWith(semesterId: provider.currentTerm.id),
      _course(key: 'other').copyWith(semesterId: provider.currentTerm.id),
    ]);
    Future<ScheduleOverride> save(bool allow) =>
        provider.createRescheduleOverride(
          courseKey: 'course',
          meetingKey: 'meeting',
          affectedWeeks: {9},
          weekOffset: -1,
          replaceSameCourse: true,
          allowConflict: allow,
          toWeekday: 1,
          toStartSection: 5,
          toEndSection: 6,
          sourceSnapshotHash: '',
        );
    await expectLater(save(false), throwsStateError);
    expect(provider.overrides, isEmpty);
    expect((await save(true)).status, ScheduleOverrideStatus.conflicted);
    expect(provider.courses.where((c) => c.weeks.contains(8)), hasLength(2));
  });

  test('异步保存前切换账号，拒绝旧操作', () async {
    final provider = CourseScheduleProvider();
    addTearDown(provider.dispose);
    provider.setBaseScheduleForTesting(
        [_course().copyWith(semesterId: provider.currentTerm.id)]);
    final pending = provider.createRescheduleOverride(
      courseKey: 'course',
      meetingKey: 'meeting',
      affectedWeeks: {9},
      weekOffset: -1,
      replaceSameCourse: true,
      toWeekday: 1,
      toStartSection: 5,
      toEndSection: 6,
      sourceSnapshotHash: '',
    );
    provider.clearAllUserState();
    await expectLater(pending, throwsStateError);
    expect(provider.courses, isEmpty);
    expect(provider.overrides, isEmpty);
  });

  test('手动课程校验周次边界，合法课程立即进入课表，源快照变更拒绝旧调课', () async {
    final provider = CourseScheduleProvider();
    addTearDown(provider.dispose);
    provider.setBaseScheduleForTesting(
        [_course().copyWith(semesterId: provider.currentTerm.id)]);
    await expectLater(
        provider.addCustomCourse(
            name: '补课',
            weekday: 1,
            startSection: 5,
            endSection: 6,
            startWeek: 0,
            endWeek: 8),
        throwsStateError);
    expect(provider.manualCourses, isEmpty);
    await provider.addCustomCourse(
        name: '补课',
        weekday: 1,
        startSection: 5,
        endSection: 6,
        startWeek: 8,
        endWeek: 8);
    expect(provider.courses.where((c) => c.name == '补课'), hasLength(1));
    expect(
        provider.courses.firstWhere((c) => c.name == '补课').conflictWeeks, {8});
    await expectLater(
        provider.createRescheduleOverride(
            courseKey: 'course',
            meetingKey: 'meeting',
            affectedWeeks: {9},
            weekOffset: -1,
            toWeekday: 1,
            toStartSection: 5,
            toEndSection: 6,
            sourceSnapshotHash: 'stale-source-hash'),
        throwsStateError);
    expect(provider.overrides, isEmpty);
  });

  for (final adjusted in [false, true]) {
    test('按周删除${adjusted ? '已调课' : '原始'}安排，保留其他周次与课程并可恢复', () async {
      final provider = CourseScheduleProvider();
      addTearDown(provider.dispose);
      final term = provider.currentTerm.id;
      provider.setBaseScheduleForTesting([
        _course().copyWith(semesterId: term),
        _course(key: 'other').copyWith(semesterId: term),
      ]);
      ScheduleOverride? existing;
      if (adjusted) {
        existing = await provider.createRescheduleOverride(
            courseKey: 'course',
            meetingKey: 'meeting',
            affectedWeeks: {9, 10},
            weekOffset: -1,
            toWeekday: 2,
            toStartSection: 5,
            toEndSection: 6,
            sourceSnapshotHash:
                _course().meetings.single.computeSnapshotHash());
      }
      final cancelled = await provider.createCancelOverride(
          courseKey: 'course',
          meetingKey: 'meeting',
          affectedWeeks: {9},
          overrideId: existing?.id,
          sourceSnapshotHash: _course().meetings.single.computeSnapshotHash());
      expect(provider.courses.where((c) => c.courseKey == 'other').single.weeks,
          [8, 9, 10]);
      expect(
          provider.courses
              .where((c) => c.courseKey == 'course' && !c.isOverridden)
              .single
              .weeks,
          adjusted ? [8] : [8, 10]);
      if (adjusted) {
        expect(
            provider.overrides
                .firstWhere((o) => o.id == existing!.id)
                .affectedWeeks,
            {10});
        expect(
            provider.courses
                .where((c) => c.courseKey == 'course' && c.isOverridden)
                .single
                .weeks,
            [9]);
      }
      await provider.restoreBaseMeeting(cancelled.id);
      expect(
          provider.courses
              .where((c) => c.courseKey == 'course' && !c.isOverridden)
              .single
              .weeks,
          adjusted ? [8, 9] : [8, 9, 10]);
    });
  }

  test('删除拒绝空周次、非上课周、过期快照和未选中的其他调整', () async {
    final provider = CourseScheduleProvider();
    addTearDown(provider.dispose);
    provider.setBaseScheduleForTesting(
        [_course().copyWith(semesterId: provider.currentTerm.id)]);
    final hash = _course().meetings.single.computeSnapshotHash();
    for (final input in [
      (<int>{}, hash),
      ({7}, hash),
      ({9}, 'stale')
    ]) {
      await expectLater(
          provider.createCancelOverride(
              courseKey: 'course',
              meetingKey: 'meeting',
              affectedWeeks: input.$1,
              sourceSnapshotHash: input.$2),
          throwsStateError);
    }
    await provider.createRescheduleOverride(
        courseKey: 'course',
        meetingKey: 'meeting',
        affectedWeeks: {9},
        toWeekday: 2,
        toStartSection: 5,
        toEndSection: 6,
        sourceSnapshotHash: hash);
    await expectLater(
        provider.createCancelOverride(
            courseKey: 'course',
            meetingKey: 'meeting',
            affectedWeeks: {9},
            sourceSnapshotHash: hash),
        throwsStateError);
    expect(provider.overrides.single.type, ScheduleOverrideType.reschedule);
  });

  test('删除合并显示的课程时，同时移除被合并的教务原安排', () async {
    final provider = CourseScheduleProvider();
    addTearDown(provider.dispose);
    provider.setBaseScheduleForTesting(
        [_course().copyWith(semesterId: provider.currentTerm.id)]);
    final hash = _course().meetings.single.computeSnapshotHash();
    final merged = await provider.createRescheduleOverride(
        courseKey: 'course',
        meetingKey: 'meeting',
        affectedWeeks: {9},
        weekOffset: -1,
        replaceSameCourse: true,
        toWeekday: 1,
        toStartSection: 5,
        toEndSection: 6,
        sourceSnapshotHash: hash);
    await provider.createCancelOverride(
        courseKey: 'course',
        meetingKey: 'meeting',
        affectedWeeks: {9},
        sourceSnapshotHash: hash,
        overrideId: merged.id);
    expect(provider.courses.single.weeks, [10]);
    for (final id in provider.overrides.map((o) => o.id).toList()) {
      await provider.restoreBaseMeeting(id);
    }
    expect(provider.courses.single.weeks, [8, 9, 10]);
  });

  test('删除保存失败不拆散原调整，重试成功后只删除所选周', () async {
    final files = ControlledScheduleFiles();
    final provider = await connectedScheduleProvider(files);
    provider.setBaseScheduleForTesting(
        [_course().copyWith(semesterId: provider.currentTerm.id)]);
    final old = await provider.createRescheduleOverride(
        courseKey: 'course',
        meetingKey: 'meeting',
        affectedWeeks: {9, 10},
        toWeekday: 2,
        toStartSection: 5,
        toEndSection: 6,
        sourceSnapshotHash: _course().meetings.single.computeSnapshotHash());
    final persisted = Map.of(files.values);
    files.failWrites = true;
    Future<ScheduleOverride> remove() => provider.createCancelOverride(
        courseKey: 'course',
        meetingKey: 'meeting',
        affectedWeeks: {9},
        sourceSnapshotHash: old.sourceSnapshotHash,
        overrideId: old.id);
    await expectLater(remove(), throwsStateError);
    expect(provider.overrides.single.affectedWeeks, {9, 10});
    expect(files.values, persisted);
    files.failWrites = false;
    await remove();
    expect(provider.overrides.firstWhere((o) => o.id == old.id).affectedWeeks,
        {10});
  });

  for (final restoring in [false, true]) {
    test('${restoring ? '恢复' : '删除'}保存期间切换会话，不回填旧课表', () async {
      final files = ControlledScheduleFiles();
      final provider = await connectedScheduleProvider(files);
      provider.setBaseScheduleForTesting(
          [_course().copyWith(semesterId: provider.currentTerm.id)]);
      Future<ScheduleOverride> remove() => provider.createCancelOverride(
          courseKey: 'course',
          meetingKey: 'meeting',
          affectedWeeks: {9},
          sourceSnapshotHash: _course().meetings.single.computeSnapshotHash());
      String? id;
      if (restoring) id = (await remove()).id;
      files.pending = Completer<bool>();
      final pending = restoring ? provider.restoreBaseMeeting(id!) : remove();
      final rejected = expectLater(pending, throwsStateError);
      await files.started.future;
      provider.clearAllUserState();
      files.pending!.complete(true);
      await rejected;
      expect(provider.courses, isEmpty);
      expect(provider.overrides, isEmpty);
    });
  }
}
