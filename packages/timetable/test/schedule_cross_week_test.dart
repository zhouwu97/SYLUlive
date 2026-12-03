import 'package:flutter_test/flutter_test.dart';
import 'package:timetable/timetable_core.dart';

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
  test('提醒使用选定作息和教学周，学期结束后停止补排', () {
    const course = CourseBlock(
      id: -1,
      name: '课程',
      courseCode: 'C1',
      weekday: 2,
      color: '',
      startSection: 1,
      endSection: 1,
      weeks: [],
    );
    final start = DateTime(2026, 3, 2);
    final entries = courseReminderEntries(
      [course],
      start,
      DateTime(2026, 3, 3, 9),
      10,
      sectionStarts: ['09:00'],
      maxWeek: 2,
    );
    expect(entries.single.time, DateTime(2026, 3, 10, 8, 50));
    expect(entries.single.classStart, DateTime(2026, 3, 10, 9));
    expect(
        courseReminderEntries([course], start, DateTime(2026, 12), 5), isEmpty);
  });

  test('调课预览不把本次移走的原安排算作冲突', () {
    final resolved = const ScheduleResolver().resolve(
      baseSchedule: [
        const Course(
          courseKey: 'course',
          semesterId: 'term',
          source: CourseSource.edu,
          name: '网络安全技术',
          meetings: [
            Meeting(
              meetingKey: 'meeting',
              weekday: 1,
              startSection: 5,
              endSection: 6,
              weeks: {8, 9, 10},
            )
          ],
        ),
      ],
      overrides: [],
    );
    final result = const ScheduleConflictService().check(
      currentResolved: resolved,
      targetCourseKey: 'course',
      targetMeetingKey: 'meeting',
      targetWeekday: 1,
      targetStartSection: 5,
      targetEndSection: 6,
      targetWeeks: {9},
    );
    expect(result.hasConflict, isFalse);
  });

  test('第9周提前到空闲的第8周，保留第10周；恢复后回到原安排', () {
    final base = [
      _course(weeks: {9, 10})
    ];
    final result = const ScheduleResolver()
        .resolve(baseSchedule: base, overrides: [_override()]);
    expect(result.firstWhere((r) => r.isOverridden).weeks, {8});
    expect(result.firstWhere((r) => !r.isOverridden).weeks, {10});
    expect(result.any((r) => r.weeks.contains(9)), isFalse);
    expect(result.any((r) => r.hasConflict), isFalse);
    expect(
        const ScheduleResolver()
            .resolve(baseSchedule: base, overrides: [])
            .single
            .weeks,
        {9, 10});
  });

  test('同课程目标安排仅在明确合并后显示一次；恢复时保留原目标周', () {
    final base = [_course()];
    final duplicate = const ScheduleResolver()
        .resolve(baseSchedule: base, overrides: [_override()]);
    expect(duplicate.where((r) => r.weeks.contains(8)), hasLength(2));
    expect(duplicate.every((r) => r.hasConflictAtWeek(8)), isTrue);
    final merged = const ScheduleResolver()
        .resolve(baseSchedule: base, overrides: [_override(merge: true)]);
    expect(merged.where((r) => r.weeks.contains(8)), hasLength(1));
    expect(merged.any((r) => r.hasConflict), isFalse);
    expect(merged.firstWhere((r) => !r.isOverridden).weeks, {10});
    expect(
        const ScheduleResolver()
            .resolve(baseSchedule: base, overrides: [])
            .single
            .weeks,
        {8, 9, 10});
  });

  test('连续周和单双周整体平移，不补出不存在的周次', () {
    for (final sourceWeeks in [
      {9, 10, 11},
      {9, 11, 13}
    ]) {
      final resolved = const ScheduleResolver().resolve(
        baseSchedule: [_course(weeks: sourceWeeks)],
        overrides: [_override(weeks: sourceWeeks)],
      );
      expect(resolved.single.weeks, sourceWeeks.map((w) => w - 1).toSet());
    }
  });

  test('同名不同课程和已有调课不能被合并；冲突周只标记目标周', () {
    final resolved = const ScheduleResolver().resolve(
      baseSchedule: [
        _course(weeks: {9}),
        _course(key: 'other', weeks: {8, 10})
      ],
      overrides: [_override(merge: true)],
    );
    expect(resolved.where((r) => r.weeks.contains(8)), hasLength(2));
    expect(resolved.every((r) => r.conflictWeeks.contains(8)), isTrue);
    expect(resolved.any((r) => r.conflictWeeks.contains(10)), isFalse);
    final ownOverrides = const ScheduleResolver().resolve(
      baseSchedule: [_course()],
      overrides: [
        _override(merge: true),
        _override(id: 'other', weeks: {10}, offset: -2)
      ],
    );
    expect(ownOverrides.where((r) => r.isOverridden), hasLength(2));
    expect(ownOverrides.every((r) => r.hasConflict), isTrue);
  });

  test('目标冲突检查排除移走的源周，并区分可合并与不同教学安排', () {
    final resolved = const ScheduleResolver().resolve(
        baseSchedule: [_course(), _course(key: 'other')], overrides: []);
    final result = const ScheduleConflictService().check(
      currentResolved: resolved,
      targetCourseKey: 'course',
      targetMeetingKey: 'meeting',
      targetWeekday: 1,
      targetStartSection: 5,
      targetEndSection: 6,
      sourceWeeks: {9},
      targetWeeks: {8},
    );
    expect(result.conflicts, hasLength(2));
    expect(result.conflicts.where((c) => c.canReplaceSameCourse), hasLength(1));
    expect(
        result.conflicts.every((c) => c.conflictingWeeks.single == 8), isTrue);
  });

  test('部分重叠的同课程不提供合并', () {
    final resolved = const ScheduleResolver()
        .resolve(baseSchedule: [_course()], overrides: []);
    final result = const ScheduleConflictService().check(
      currentResolved: resolved,
      targetCourseKey: 'course',
      targetMeetingKey: 'meeting',
      targetWeekday: 1,
      targetStartSection: 6,
      targetEndSection: 7,
      sourceWeeks: {9},
      targetWeeks: {8},
    );
    expect(result.hasConflict, isTrue);
    expect(result.conflicts.single.canReplaceSameCourse, isFalse);
  });

  test('旧调课规则缺少周次平移字段时仍适用于原周次', () {
    final candidate = _override(merge: true);
    final oldJson = candidate.toJson()
      ..remove('week_offset')
      ..remove('replace_same_course');
    final old = ScheduleOverride.fromJson(oldJson);
    expect(old.weekOffset, 0);
    expect(old.replaceSameCourse, isFalse);
    expect(
        const ScheduleResolver()
            .resolve(baseSchedule: [_course()], overrides: [old])
            .firstWhere((r) => r.isOverridden)
            .weeks,
        {9});
  });

  test('重新同步相同源安排时保留跨周调整', () {
    final candidate = _override(merge: true);
    final reconciled = const MeetingReconciler().reconcile(
      oldBaseSchedule: [_course()],
      newEduCourses: [_course()],
      existingOverrides: [candidate],
      semesterId: 'term',
    );
    expect(reconciled.updatedOverrides.single, candidate);
  });
}
