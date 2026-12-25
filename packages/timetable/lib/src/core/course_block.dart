import 'course_source.dart';
import 'deterministic_course_id.dart';
import 'resolved_meeting.dart';

/// 单个课程块，用于课表网格展示
class CourseBlock {
  final int id;
  final String courseCode;
  final String name;
  final String? teacher;
  final String? location;
  final String color;
  final int weekday;
  final int startSection;
  final int endSection;
  final List<int> weeks;
  final String? note;

  /// 来源提供的原始排课行序和标签。
  final int? periodOrder;
  final String? periodLabel;

  /// 课程块覆盖的 Provider 原始节次标签。
  ///
  /// 相邻节次归并后仍保留每一行的原标签，供详情展示与数据回溯使用。
  final List<String> periodLabels;

  final bool isOverridden;
  final String? overrideId;
  final Set<int> matchedWeeks;
  final Set<int> conflictWeeks;
  final bool? _legacyHasConflict;

  bool hasConflictAtWeek(int week) => conflictWeeks.contains(week);
  bool get hasConflict => _legacyHasConflict ?? conflictWeeks.isNotEmpty;
  final String? courseKey;
  final String? meetingKey;
  final String? teachingClassId;
  final String? source;

  const CourseBlock({
    required this.id,
    required this.courseCode,
    required this.name,
    this.teacher,
    this.location,
    required this.color,
    required this.weekday,
    required this.startSection,
    required this.endSection,
    required this.weeks,
    this.note,
    this.periodOrder,
    this.periodLabel,
    this.periodLabels = const <String>[],
    this.isOverridden = false,
    this.overrideId,
    this.matchedWeeks = const <int>{},
    this.conflictWeeks = const <int>{},
    bool? hasConflict,
    this.courseKey,
    this.meetingKey,
    this.teachingClassId,
    this.source,
  }) : _legacyHasConflict = hasConflict;

  /// 将已生效的安排投影为界面用课程块。
  factory CourseBlock.fromResolvedMeeting(ResolvedMeeting meeting) {
    final sourceId = meeting.sourceCourseId;
    final int id;
    if (meeting.source == CourseSource.manual) {
      id = -(meeting.courseKey.hashCode.abs() % 100000000 + 1000);
    } else if (sourceId != null && sourceId != 0) {
      id = sourceId;
    } else {
      id = deterministicCourseId(
        courseCode: meeting.courseCode ?? '',
        name: meeting.courseName,
        teacher: meeting.teacher,
        location: meeting.room,
        weekday: meeting.weekday,
        startSection: meeting.startSection,
        endSection: meeting.endSection,
        weeks: meeting.weeks,
      );
    }
    return CourseBlock(
      id: id,
      courseCode: meeting.courseCode ?? '',
      name: meeting.courseName,
      teacher: meeting.teacher,
      location: meeting.room,
      color: meeting.color,
      weekday: meeting.weekday,
      startSection: meeting.startSection,
      endSection: meeting.endSection,
      weeks: meeting.weeks.toList()..sort(),
      note: meeting.note,
      periodOrder: meeting.periodOrder,
      periodLabel: meeting.periodLabel,
      periodLabels: meeting.periodLabels,
      isOverridden: meeting.isOverridden,
      overrideId: meeting.overrideId,
      matchedWeeks: meeting.matchedWeeks,
      conflictWeeks: meeting.conflictWeeks,
      hasConflict: meeting.hasConflict,
      courseKey: meeting.courseKey,
      meetingKey: meeting.meetingKey,
      teachingClassId: meeting.teachingClassId,
      source: meeting.source.name,
    );
  }

  int get span => endSection - startSection + 1;

  bool isActiveInWeek(int academicWeek) =>
      weeks.isEmpty || weeks.contains(academicWeek);

  /// 两端小组件的 v2 课程行。颜色由各壳按当前主题投影。
  Map<String, Object> toWidgetData({required String color}) => {
        'name': name,
        'course_code': courseCode,
        'weekday': weekday,
        'start_section': startSection,
        'end_section': endSection,
        'weeks': weeks,
        'location': location ?? '',
        'teacher': teacher ?? '',
        'color': color,
      };

  Map<String, dynamic> toJson() {
    final json = <String, dynamic>{
      'id': id,
      'course_code': courseCode,
      'name': name,
      'teacher': teacher,
      'location': location,
      'color': color,
      'weekday': weekday,
      'start_section': startSection,
      'end_section': endSection,
      'weeks': weeks,
      'note': note,
    };
    if (periodOrder != null) json['period_order'] = periodOrder;
    final label = periodLabel?.trim();
    if (label != null && label.isNotEmpty) json['period_label'] = label;
    if (periodLabels.isNotEmpty) {
      json['period_labels'] = periodLabels;
    }
    if (isOverridden) json['is_overridden'] = true;
    if (overrideId != null) json['override_id'] = overrideId;
    if (hasConflict) json['has_conflict'] = true;
    if (conflictWeeks.isNotEmpty) {
      json['conflict_weeks'] = conflictWeeks.toList()..sort();
    }
    if (courseKey != null) json['course_key'] = courseKey;
    if (meetingKey != null) json['meeting_key'] = meetingKey;
    if (teachingClassId != null) json['teaching_class_id'] = teachingClassId;
    if (source != null) json['source'] = source;
    return json;
  }

  factory CourseBlock.fromJson(Map<String, dynamic> json) {
    final rawPeriodOrder = json['period_order'] ?? json['periodOrder'];
    final periodOrder = switch (rawPeriodOrder) {
      num value => value.toInt(),
      _ => int.tryParse(rawPeriodOrder?.toString().trim() ?? ''),
    };
    final rawPeriodLabel =
        (json['period_label'] ?? json['periodLabel'])?.toString().trim();
    final parsedPeriodLabels =
        switch (json['period_labels'] ?? json['periodLabels']) {
      final List<dynamic> values => values
          .map((value) => value.toString().trim())
          .where((value) => value.isNotEmpty)
          .toList(growable: false),
      _ => <String>[],
    };
    final periodLabels = parsedPeriodLabels.isNotEmpty
        ? parsedPeriodLabels
        : rawPeriodLabel != null && rawPeriodLabel.isNotEmpty
            ? <String>[rawPeriodLabel]
            : const <String>[];
    final isOverridden = json['is_overridden'] == true;
    final overrideId = json['override_id']?.toString();
    final rawConflictWeeks = (json['conflict_weeks'] as List<dynamic>?)
            ?.map((e) => int.tryParse(e.toString()) ?? 0)
            .where((e) => e > 0)
            .toSet() ??
        const <int>{};
    final hasConflict = json['has_conflict'] == true;
    final courseKey = json['course_key']?.toString();
    final meetingKey = json['meeting_key']?.toString();
    final teachingClassId = json['teaching_class_id']?.toString();
    final source = json['source']?.toString();

    return CourseBlock(
      id: (json['id'] as num?)?.toInt() ?? 0,
      courseCode: json['course_code']?.toString() ?? '',
      name: (json['custom_name']?.toString() ??
          json['original_name']?.toString() ??
          json['name']?.toString() ??
          ''),
      teacher: json['teacher']?.toString(),
      location: json['location']?.toString(),
      color: json['color']?.toString() ?? '#6366F1',
      weekday: (json['weekday'] as num?)?.toInt() ?? 1,
      startSection: (json['start_section'] as num?)?.toInt() ?? 1,
      endSection: (json['end_section'] as num?)?.toInt() ?? 1,
      weeks: (json['weeks'] as List<dynamic>?)
              ?.map((e) => int.tryParse(e.toString()) ?? 0)
              .where((e) => e > 0)
              .toList() ??
          [],
      note: json['note']?.toString(),
      periodOrder: periodOrder,
      periodLabel: rawPeriodLabel == null || rawPeriodLabel.isEmpty
          ? null
          : rawPeriodLabel,
      periodLabels: periodLabels,
      isOverridden: isOverridden,
      overrideId: overrideId,
      conflictWeeks: rawConflictWeeks,
      hasConflict: hasConflict,
      courseKey: courseKey,
      meetingKey: meetingKey,
      teachingClassId: teachingClassId,
      source: source,
    );
  }
}
