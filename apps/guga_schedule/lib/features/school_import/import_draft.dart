import 'dart:convert';
import 'package:timetable/timetable.dart';
import '../workspaces/workspace.dart';

class ImportDraft {
  ImportDraft(
    this.courses, {
    required this.source,
    this.school,
    this.sourceTerm,
    this.start,
    this.weeks,
    this.starts,
    this.ends,
    this.datedPeriods = const [],
    this.periodPlanName = '',
    this.schoolConfig = const {},
    this.issues = const [],
    this.restored,
  });
  final List<Course> courses;
  final String source;
  final String? school;
  final String? sourceTerm;
  final DateTime? start;
  final int? weeks;
  final List<String>? starts;
  final List<String>? ends;
  final List<DatedPeriods> datedPeriods;
  final String periodPlanName;
  final Json schoolConfig;
  final List<String> issues;
  final LocalTerm? restored;
  int get meetingCount => courses.fold(0, (n, c) => n + c.meetings.length);

  factory ImportDraft.capture(
    Json raw,
    LocalTerm target,
    String source, {
    String? school,
  }) {
    if (raw['error'] != null) throw FormatException(raw['error'].toString());
    final rows = raw['rows'];
    if (rows is! List || rows.length > 10000) {
      throw const FormatException('教务页面未返回有效的课表');
    }
    final groups = <String, Course>{};
    final issues = <String>[];
    var maxWeek = 0;
    int? integer(Object? n) => int.tryParse(n?.toString() ?? '');
    String? optional(Object? s) =>
        s is String && s.trim().isNotEmpty ? s.trim() : null;
    final slots = raw['slots'] as List? ?? [];
    List<String>? starts, ends;
    if (slots.isNotEmpty) {
      final ordered = slots.whereType<Json>().toList()
        ..sort(
          (a, b) =>
              (integer(a['number']) ?? 0).compareTo(integer(b['number']) ?? 0),
        );
      final ss = ordered.map((s) => s['startTime'].toString()).toList(),
          es = ordered.map((s) => s['endTime'].toString()).toList();
      if (ordered.length == slots.length &&
          List.generate(
            ordered.length,
            (i) => integer(ordered[i]['number']) == i + 1,
          ).every((v) => v) &&
          validPeriods(ss, es)) {
        starts = ss;
        ends = es;
      } else {
        issues.add('作息数据不连续或时间无效，保留目标表作息');
      }
    }
    final combo = raw['combo'] as Json?;
    final templates = ((combo?['publicSchedules'] as List?) ?? [])
        .cast<Json>()
        .map(DatedPeriods.read)
        .toList();
    if (templates.any((t) => t.periods.starts.length != starts?.length)) {
      throw const FormatException('组合作息与基础节次数不一致');
    }
    for (var i = 0; i < rows.length; i++) {
      final row = rows[i];
      if (row is! Json) {
        issues.add('第 ${i + 1} 行缺少课程字段');
        continue;
      }
      final name = optional(row['name']);
      final day = integer(row['day'] ?? row['week_time']);
      var first = integer(row['startSection'] ?? row['start_time']);
      var last =
          integer(row['endSection']) ??
          ((first ?? 0) + (integer(row['time_count']) ?? 0));
      String? customTime;
      if (row['isCustomTime'] == true) {
        final from = optional(row['customStartTime']),
            to = optional(row['customEndTime']);
        if (from == null || to == null || !validPeriods([from], [to])) {
          issues.add('第 ${i + 1} 行的自定义起止钟点无效');
          continue;
        }
        final ss = starts ?? target.starts, es = ends ?? target.ends;
        final overlapping = [
          for (var j = 0; j < ss.length; j++)
            if (ss[j].compareTo(to) < 0 && es[j].compareTo(from) > 0) j + 1,
        ];
        final following = ss.indexWhere((s) => s.compareTo(from) >= 0);
        first = overlapping.isEmpty
            ? (following < 0 ? ss.length : following + 1)
            : overlapping.first;
        last = overlapping.isEmpty ? first : overlapping.last;
        customTime = '$from–$to';
      }
      final weekList = row['weeks'];
      final weeks = weekList is List
          ? weekList.map(integer).whereType<int>().toSet()
          : <int>{};
      if (name == null ||
          day == null ||
          day < 1 ||
          day > 7 ||
          first == null ||
          first < 1 ||
          last < first ||
          last > 48 ||
          weekList is! List ||
          school != null && weeks.isEmpty ||
          weeks.any((w) => w < 1 || w > 60) ||
          weekList.any((w) => integer(w) == null)) {
        issues.add('第 ${i + 1} 行「${name ?? "未命名"}」缺少有效的星期、周次或节次');
        continue;
      }
      for (final w in weeks) {
        if (w > maxWeek) maxWeek = w;
      }
      final teacher = optional(row['teacher']);
      final room = optional(row['position'] ?? row['classroom']);
      final code = optional(row['courseCode'] ?? row['class_number']);
      final teachingClass = optional(row['teachingClassId']);
      // 无教学班标识的来源保留每个原始安排，避免按名称合并同名班。
      final identity = jsonEncode([
        school ?? source,
        teachingClass,
        code,
        name,
        teacher,
        if (teachingClass == null) ...[day, first, last, room],
      ]);
      final key = 'edu:$identity';
      final current = groups[key];
      final meetingKey = jsonEncode([
        key,
        day,
        first,
        last,
        room,
        if (customTime != null) customTime,
        (weeks.toList()..sort()),
      ]);
      final prior = current?.meetings ?? [];
      if (prior.any((m) => m.meetingKey == meetingKey)) continue;
      final m = Meeting(
        meetingKey: meetingKey,
        periodLabel: customTime,
        weekday: day,
        startSection: first,
        endSection: last,
        weeks: weeks,
        room: room,
        teacher: teacher,
      );
      groups[key] = Course(
        courseKey: key,
        semesterId: target.id,
        source: CourseSource.edu,
        name: name,
        courseCode: code,
        teachingClassId: teachingClass ?? identity,
        teacher: teacher,
        meetings: [...prior, m],
      );
    }
    if (rows.isNotEmpty && groups.isEmpty) {
      throw FormatException('没有可导入的排课。${issues.first}');
    }
    final cfg = raw['config'] as Json? ?? {};
    final skipped = integer(cfg['skippedRows']) ?? 0;
    final named = (cfg['skippedCourses'] as List? ?? []).whereType<String>();
    if (named.isNotEmpty) {
      issues.addAll(named.take(20));
    } else if (skipped > 0) {
      issues.add('教务有 $skipped 条排课没能识别，未导入，可在课表里手动补上');
    }
    final supplied = integer(cfg['semesterTotalWeeks']);
    if (supplied != null &&
        supplied >= maxWeek &&
        supplied > 0 &&
        supplied <= 60) {
      maxWeek = supplied;
    } else if (maxWeek < target.weeks) {
      maxWeek = target.weeks;
    }
    for (final course in target.courses.where(
      (c) => c.source == CourseSource.manual,
    )) {
      for (final w in course.meetings.expand((m) => m.weeks)) {
        if (w > maxWeek) maxWeek = w;
      }
    }
    final date = optional(cfg['semesterStartDate']);
    final parsedDate = date == null ? null : DateTime.tryParse(date);
    final dateOk =
        parsedDate != null &&
        parsedDate.year >= 2000 &&
        parsedDate.year <= 2100;
    if (date != null && !dateOk) issues.add('来源开学日期无效，请在预览中核对日期');
    if (cfg['confirmSemesterStart'] == true) {
      issues.add('教务未提供开学日期，请点「开学日期」确认或修改后再导入');
    }
    return ImportDraft(
      groups.values.toList(),
      source: source,
      school: school,
      sourceTerm: optional(raw['term']),
      start: dateOk ? parsedDate : null,
      weeks: maxWeek == 0 ? null : maxWeek,
      starts: starts,
      ends: ends,
      datedPeriods: templates,
      periodPlanName: combo?['name']?.toString() ?? '',
      schoolConfig: {
        for (final key in [
          'defaultClassDuration',
          'defaultBreakDuration',
          'firstDayOfWeek',
        ])
          if (cfg[key] is num) key: cfg[key],
      },
      issues: issues,
    );
  }

  bool get hasUnexpectedEmptySchedule => courses.isEmpty && issues.isNotEmpty;

  List<ScheduleOverride> reconcileInto(
    LocalTerm target, {
    List<String>? notices,
  }) {
    if (hasUnexpectedEmptySchedule) return [];
    final sourceCourses = courses
        .map((c) => c.copyWith(semesterId: target.id))
        .toList();
    final local = target.courses
        .where((c) => c.source == CourseSource.manual)
        .toList();
    final localKeys = local.map((c) => c.courseKey).toSet();
    final existing = {for (final c in target.courses) c.courseKey: c};
    final incomingKeys = sourceCourses.map((c) => c.courseKey).toSet();
    final sourcePrefix = 'edu:[${jsonEncode(school ?? source)},';
    final missing = target.courses
        .where(
          (c) =>
              c.source == CourseSource.edu &&
              !incomingKeys.contains(c.courseKey),
        )
        .toList();
    final candidates = missing
        .where((c) => c.courseKey.startsWith(sourcePrefix))
        .toList();
    String? teachingClass(Course c) =>
        'edu:${c.teachingClassId}' == c.courseKey ? null : c.teachingClassId;
    final matches = <String, Course>{};
    final claims = <String, int>{};
    for (final course in sourceCourses.where(
      (c) => !existing.containsKey(c.courseKey),
    )) {
      final classId = teachingClass(course);
      final old = MeetingReconciler.findMatchingOldCourse(course, [
        for (final candidate in candidates)
          if (classId == null ||
              teachingClass(candidate) == null ||
              classId == teachingClass(candidate))
            candidate,
      ]);
      if (old == null) continue;
      matches[course.courseKey] = old;
      claims.update(old.courseKey, (count) => count + 1, ifAbsent: () => 1);
    }
    final prior = <String, List<ScheduleOverride>>{};
    for (final rule in target.overrides) {
      (prior[rule.courseKey] ??= []).add(rule);
    }
    final changes = <ScheduleOverride>[];
    final fresh = <Course>[];
    final retained = <ScheduleOverride>[];
    final names = <String, ({String name, String from})>{};
    for (final MapEntry(:key, :value) in target.courseNames.entries) {
      if (!existing.containsKey(key) && !incomingKeys.contains(key)) {
        names[key] = value;
      }
    }
    final matched = <String>{};
    for (final course in sourceCourses) {
      final candidate = matches[course.courseKey];
      final old =
          existing[course.courseKey] ??
          (candidate != null && claims[candidate.courseKey] == 1
              ? candidate
              : null);
      final key = old?.courseKey ?? course.courseKey;
      if (old != null) matched.add(key);
      if (target.courseNames[key] case final rename?) {
        names[course.courseKey] = rename;
        if (course.name != rename.from && course.name != rename.name) {
          notices?.add('教务的课程名已改为 ${course.name}，你设置的是 ${rename.name}');
        }
      }
      final oldRules = prior.remove(key) ?? [];
      final imported = <String, ScheduleOverride>{
        for (final rule in oldRules) rule.id: rule,
      };
      final result = const MeetingReconciler().reconcile(
        oldBaseSchedule: old == null ? [] : [old],
        newEduCourses: [course],
        existingOverrides: [
          for (final rule in oldRules)
            rule.copyWith(courseKey: course.courseKey),
        ],
        semesterId: target.id,
      );
      fresh.addAll(result.reconciledCourses);
      final oldMeetings = {
        for (final m in old?.meetings ?? <Meeting>[]) m.meetingKey: m,
      };
      final newMeetings = {
        for (final m in result.reconciledCourses.single.meetings)
          m.meetingKey: m,
      };
      for (var rule in result.updatedOverrides) {
        final before = oldMeetings[rule.meetingKey],
            after = newMeetings[rule.meetingKey];
        final original = imported[rule.id]!;
        if (after != null && before != null) {
          if (rule.status == ScheduleOverrideStatus.needsReview &&
              original.isActive &&
              original.sourceSnapshotHash == before.computeSnapshotHash() &&
              before.weekday == after.weekday &&
              before.startSection == after.startSection &&
              before.endSection == after.endSection &&
              before.weeks.length == after.weeks.length &&
              before.weeks.containsAll(after.weeks)) {
            // 教室变化不影响已对齐排课的时间调整和信息修改。
            rule = rule.copyWith(
              status: original.status,
              sourceSnapshotHash: after.computeSnapshotHash(),
            );
          }
          if (rule.isActive &&
              rule.toRoom != null &&
              (after.room ?? '') != (rule.fromRoom ?? '') &&
              after.room != rule.toRoom) {
            notices?.add(
              '「${course.name}」教务的教室已改为 ${after.room ?? '未填写'}，你设置的是 ${rule.toRoom}',
            );
          }
          final teacher = after.teacher ?? course.teacher;
          if (rule.isActive &&
              rule.toTeacher != null &&
              (teacher ?? '') != (rule.fromTeacher ?? '') &&
              teacher != rule.toTeacher) {
            notices?.add(
              '「${course.name}」教务的教师已改为 ${teacher ?? '未填写'}，你设置的是 ${rule.toTeacher}',
            );
          }
        }
        retained.add(rule);
        if (rule.status == ScheduleOverrideStatus.orphaned ||
            rule.status == ScheduleOverrideStatus.needsReview) {
          changes.add(rule);
        }
      }
    }
    final removedNames = <String>[];
    for (final old in missing.where((c) => !matched.contains(c.courseKey))) {
      final key = old.courseKey;
      final name = target.courseNames[key]?.name ?? old.name;
      if ((claims[key] ?? 0) > 1) {
        notices?.add('「$name」匹配到多门新课，原修改需要核对。');
        if (target.courseNames[key] case final rename?) names[key] = rename;
      } else {
        removedNames.add(name);
      }
    }
    if (removedNames.isNotEmpty) {
      notices?.add('来源已移除课程：${removedNames.join('、')}');
    }
    for (final rules in prior.entries) {
      if (localKeys.contains(rules.key)) {
        retained.addAll(rules.value);
        continue;
      }
      final ambiguous = (claims[rules.key] ?? 0) > 1;
      final status = ambiguous
          ? ScheduleOverrideStatus.needsReview
          : ScheduleOverrideStatus.orphaned;
      for (final rule in rules.value) {
        final changed = rule.copyWith(status: status);
        if (ambiguous ||
            (!existing.containsKey(rules.key) &&
                rule.status == ScheduleOverrideStatus.needsReview)) {
          retained.add(
            rule.copyWith(status: ScheduleOverrideStatus.needsReview),
          );
        }
        changes.add(changed);
      }
    }
    target.overrides = retained;
    target.courseNames = names;
    target.courses = [...local, ...fresh];
    target.sourceTerm = sourceTerm;
    target.school = school ?? target.school;
    target.start = start ?? target.start;
    target.weeks = weeks ?? target.weeks;
    target.starts = starts ?? target.starts;
    target.ends = ends ?? target.ends;
    if (starts != null) {
      target.datedPeriods = datedPeriods;
      target.periodPlanName = periodPlanName;
    }
    if (school != null) target.schoolConfig.addAll(schoolConfig);
    return changes;
  }

  Future<void> commit(
    WorkspaceStore store,
    int revision, {
    required bool newTable,
    required DateTime startDate,
  }) => store.change((book) {
    if (restored != null) {
      final id = localId();
      final data = restored!.toJson()
        ..['id'] = id
        ..['workspace'] = localId()
        ..['school'] = null
        ..['reminders'] = false;
      for (final c in data['courses'] as List) {
        c['semester_id'] = id;
      }
      for (final o in data['overrides'] as List) {
        o['semester_id'] = id;
      }
      final t = LocalTerm.read(data)..start = startDate;
      book.tables.add(t);
      book.activeId = t.id;
    } else {
      final current = book.active;
      final target = newTable
          ? (LocalTerm.create(source, term: sourceTerm ?? current.term)
              ..starts = [...current.starts]
              ..ends = [...current.ends]
              ..datedPeriods = [...current.datedPeriods]
              ..periodPlanName = current.periodPlanName
              ..weeks = current.weeks)
          : current;
      if (!newTable && hasUnexpectedEmptySchedule) {
        throw const FormatException('来源的空表存在解析问题，原课表已保留');
      }
      reconcileInto(target);
      target.start = startDate;
      if (newTable) {
        book.tables.add(target);
        book.activeId = target.id;
      }
    }
  }, expected: revision);
}
