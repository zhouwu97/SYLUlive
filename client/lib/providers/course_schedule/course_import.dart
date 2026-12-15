part of '../course_schedule_provider.dart';

/// 默认颜色池（按课程名哈希分配）
const List<String> _colorPool = [
  '#6366F1',
  '#8B5CF6',
  '#EC4899',
  '#06B6D4',
  '#F59E0B',
  '#10B981',
  '#EF4444',
  '#3B82F6',
];

Map<String, dynamic> _rawCourseToFetchedMap(RawCourse course) {
  final hasProviderPeriod = course.periodOrder != null ||
      (course.periodLabel?.trim().isNotEmpty ?? false);
  late final int startSection;
  late final int endSection;
  if (hasProviderPeriod) {
    final periodOrder = course.periodOrder;
    final periodLabel = course.periodLabel?.trim();
    if (periodOrder == null ||
        periodOrder < 0 ||
        periodLabel == null ||
        periodLabel.isEmpty) {
      throw const ProtocolChangedException(message: '本机课表记录缺少研究生节次元数据');
    }
    // 网格只需要稳定行序；研究生原标签不具备本科数字节次语义。
    startSection = periodOrder + 1;
    endSection = startSection;
  } else {
    final sections = _parseSectionRange(
      course.section,
      message: '本机课表记录缺少有效节次',
    );
    startSection = sections.start;
    endSection = sections.end;
  }
  final weekday = int.tryParse(course.weekDay.trim());
  if (weekday == null || weekday < 1 || weekday > 7) {
    throw const ProtocolChangedException(message: '本机课表记录缺少有效星期');
  }
  final canonical = course.toCanonicalJson();
  final mapped = <String, dynamic>{
    'course_code': canonical['courseCode'] ?? canonical['course_code'] ?? '',
    'name': course.name,
    'teacher': course.teacher,
    'location': course.location,
    'weekday': weekday,
    'start_section': startSection,
    'end_section': endSection,
    'weekExpression': canonical['weekExpression'] ?? course.weekExpression,
    'weeks': canonical['weeks'] ?? const <int>[],
  };
  if (hasProviderPeriod) {
    mapped['period_order'] = course.periodOrder;
    mapped['period_label'] = course.periodLabel!.trim();
    mapped['period_labels'] = <String>[course.periodLabel!.trim()];
  }
  return mapped;
}

CourseBlock _courseFromFetchedMap(Map<String, dynamic> map) {
  final name = _firstString(map, [
    'name',
    'course_name',
    'courseName',
    'kcmc',
    'title',
  ]);
  final courseCode = _firstString(map, [
    'course_code',
    'courseCode',
    'course_id',
    'courseId',
    'class_id',
    'classId',
    'jxb_id',
  ]);

  final time = _requiredInt(
    map,
    [
      'time',
      'start_time',
      'startSection',
      'start_section',
      'jc_start',
    ],
    message: '课表记录缺少开始节次',
  );

  final endTime = _requiredInt(
    map,
    [
      'end_time',
      'endSection',
      'end_section',
      'jc_end',
    ],
    message: '课表记录缺少结束节次',
    fallback: time,
  );

  final periodOrder = _optionalInt(map, [
    'period_order',
    'periodOrder',
  ]);
  final periodLabel = _firstString(map, [
    'period_label',
    'periodLabel',
  ]);
  final periodLabels = _stringList(
    map['period_labels'] ?? map['periodLabels'],
    fallback: periodLabel,
  );
  final hasProviderPeriod = periodOrder != null || periodLabel.isNotEmpty;
  if (hasProviderPeriod &&
      (periodOrder == null || periodOrder < 0 || periodLabel.isEmpty)) {
    throw const ProtocolChangedException(message: '课表记录的研究生节次元数据无效');
  }

  final weekday = _requiredInt(
    map,
    [
      'week_day',
      'weekday',
      'dayOfWeek',
      'day_of_week',
      'xqj',
    ],
    message: '课表记录缺少有效星期',
  );
  if (time < 1 || endTime < time || weekday < 1 || weekday > 7) {
    throw const ProtocolChangedException(message: '课表记录的星期或节次无效');
  }

  final teacher = _firstString(map, [
    'teacher',
    'teacher_name',
    'teacherName',
    'jsxm',
  ]);

  final loc = _firstString(map, ['location', 'classroom', 'room', 'jxdd']);

  final weeks = _parseWeeks(map['weeks'] ?? map['week_list'] ?? map['zcd']);

  final id = deterministicCourseId(
    courseCode: courseCode,
    name: name,
    teacher: teacher,
    location: loc,
    weekday: weekday,
    startSection: time,
    endSection: endTime,
    weeks: weeks,
  );

  return CourseBlock(
    id: id,
    courseCode: courseCode,
    name: name,
    teacher: teacher,
    location: loc,
    color: _colorPool[deterministicCourseColorIndex(name, _colorPool.length)],
    weekday: weekday,
    startSection: time,
    endSection: endTime,
    weeks: weeks,
    periodOrder: periodOrder,
    periodLabel: periodLabel.isEmpty ? null : periodLabel,
    periodLabels: periodLabels,
  );
}

/// 将研究生课表中同一次上课的相邻原始行归并为一个课程块。
///
/// 学校按单个时段返回数据，但业务侧的课程提醒、冲突判断和各类展示都应
/// 共享同一个跨节课程语义，因此归并必须发生在进入 `_courses` 之前。
List<CourseBlock> _coalesceGraduateCourses(
  Iterable<CourseBlock> courses,
) {
  final source = courses.toList(growable: false);
  final pairs = <int, int>{};
  final pairedSeconds = <int>{};

  for (var firstIndex = 0; firstIndex < source.length; firstIndex++) {
    final first = source[firstIndex];
    if (first.periodOrder == null || first.periodLabels.length != 1) {
      continue;
    }

    for (var secondIndex = 0; secondIndex < source.length; secondIndex++) {
      if (secondIndex == firstIndex || pairedSeconds.contains(secondIndex)) {
        continue;
      }
      final second = source[secondIndex];
      if (_canMergeGraduatePair(first, second)) {
        pairs[firstIndex] = secondIndex;
        pairedSeconds.add(secondIndex);
        break;
      }
    }
  }

  final result = <CourseBlock>[];
  for (var index = 0; index < source.length; index++) {
    if (pairedSeconds.contains(index)) continue;
    final secondIndex = pairs[index];
    if (secondIndex == null) {
      result.add(source[index]);
      continue;
    }
    result.add(_mergeGraduatePair(source[index], source[secondIndex]));
  }
  return result;
}

bool _canMergeGraduatePair(CourseBlock first, CourseBlock second) {
  if (first.periodOrder == null ||
      second.periodOrder == null ||
      first.periodLabels.length != 1 ||
      second.periodLabels.length != 1 ||
      first.span != 1 ||
      second.span != 1 ||
      second.periodOrder != first.periodOrder! + 1 ||
      second.startSection != first.startSection + 1) {
    return false;
  }
  if (first.weekday != second.weekday ||
      first.name.trim() != second.name.trim() ||
      _normalized(first.teacher) != _normalized(second.teacher) ||
      _normalized(first.location) != _normalized(second.location) ||
      !listEquals(first.weeks, second.weeks)) {
    return false;
  }

  final firstPeriod = _parseGraduatePeriodLabel(first.periodLabels.single);
  final secondPeriod = _parseGraduatePeriodLabel(second.periodLabels.single);
  if (firstPeriod == null || secondPeriod == null) return false;
  return firstPeriod.group == secondPeriod.group &&
      firstPeriod.number.isOdd &&
      secondPeriod.number == firstPeriod.number + 1;
}

CourseBlock _mergeGraduatePair(CourseBlock first, CourseBlock second) {
  final firstPeriod = _parseGraduatePeriodLabel(first.periodLabels.single)!;
  final secondPeriod = _parseGraduatePeriodLabel(second.periodLabels.single)!;
  final labels = <String>[
    first.periodLabels.single.trim(),
    second.periodLabels.single.trim(),
  ];
  final id = deterministicCourseId(
    courseCode: first.courseCode,
    name: first.name,
    teacher: first.teacher ?? '',
    location: first.location ?? '',
    weekday: first.weekday,
    startSection: first.startSection,
    endSection: second.endSection,
    weeks: first.weeks,
  );

  return CourseBlock(
    id: id,
    courseCode: first.courseCode,
    name: first.name,
    teacher: first.teacher,
    location: first.location,
    color: first.color,
    weekday: first.weekday,
    startSection: first.startSection,
    endSection: second.endSection,
    weeks: first.weeks,
    note: first.note,
    periodOrder: first.periodOrder,
    periodLabel:
        '${firstPeriod.group}${firstPeriod.number}-${secondPeriod.number}',
    periodLabels: labels,
  );
}

({String group, int number})? _parseGraduatePeriodLabel(
  String label,
) {
  final match =
      RegExp(r'^\s*(上午|下午|晚上)\s*(?:第\s*)?(\d+)\s*节?\s*$').firstMatch(label);
  final number = int.tryParse(match?.group(2) ?? '');
  if (match == null || number == null || number < 1) return null;
  return (group: match.group(1)!, number: number);
}

String _normalized(String? value) => value?.trim() ?? '';

List<String> _stringList(Object? raw, {String fallback = ''}) {
  final values = raw is List
      ? raw
          .map((value) => value.toString().trim())
          .where((value) => value.isNotEmpty)
          .toList(growable: false)
      : const <String>[];
  return values.isNotEmpty
      ? values
      : fallback.isEmpty
          ? const <String>[]
          : <String>[fallback];
}

int _legacyCourseId(CourseBlock course) {
  final raw =
      '${course.name}-${course.weekday}-${course.startSection}-${course.endSection}-${course.teacher ?? ''}-${course.location ?? ''}';
  var id = raw.hashCode.abs();
  if (id == 0) id = 1;
  return id;
}

/// 兼容旧版用 String.hashCode 生成的隐藏课程 ID，并在命中时迁移到新 ID。
bool _isCourseHidden(CourseBlock course, Set<int> hidden) {
  if (hidden.contains(course.id)) return true;
  final legacyId = _legacyCourseId(course);
  if (legacyId == course.id || !hidden.remove(legacyId)) {
    return false;
  }
  hidden.add(course.id);
  return true;
}

String _firstString(Map<String, dynamic> map, List<String> keys) {
  for (final key in keys) {
    final value = map[key];
    if (value != null && value.toString().trim().isNotEmpty) {
      return value.toString().trim();
    }
  }
  return '';
}

int _requiredInt(
  Map<String, dynamic> map,
  List<String> keys, {
  required String message,
  int? fallback,
}) {
  for (final key in keys) {
    final value = map[key];
    if (value is int) return value;
    if (value is num) return value.toInt();
    if (value is String) {
      final text = value.trim();
      final direct = int.tryParse(text);
      if (direct != null) return direct;

      final match = RegExp(r'\d+').firstMatch(text);
      if (match != null) {
        final parsed = int.tryParse(match.group(0)!);
        if (parsed != null) return parsed;
      }
    }
  }
  if (fallback != null) return fallback;
  throw ProtocolChangedException(message: message);
}

int? _optionalInt(Map<String, dynamic> map, List<String> keys) {
  for (final key in keys) {
    final value = map[key];
    if (value is int) return value;
    if (value is num) return value.toInt();
    if (value is String) {
      final parsed = int.tryParse(value.trim());
      if (parsed != null) return parsed;
    }
  }
  return null;
}

({int start, int end}) _parseSectionRange(
  String raw, {
  required String message,
}) {
  final match = RegExp(
    r'^\s*(\d+)\s*(?:[-~至到—–]\s*(\d+)\s*)?节?\s*$',
  ).firstMatch(raw);
  if (match == null) {
    throw ProtocolChangedException(message: message);
  }
  final start = int.tryParse(match.group(1)!);
  final end = int.tryParse(match.group(2) ?? match.group(1)!);
  if (start == null || end == null || start < 1 || end < start) {
    throw ProtocolChangedException(message: message);
  }
  return (start: start, end: end);
}

List<int> _parseWeeks(Object? raw) {
  if (raw is List) {
    return raw
        .map((e) => _asInt(e, fallback: 0))
        .where((e) => e > 0)
        .toSet()
        .toList()
      ..sort();
  }

  if (raw is String) {
    final weeks = WeekParser.parse(raw).weeks.toList()..sort();
    if (raw.trim().isNotEmpty && weeks.isEmpty) {
      throw const ProtocolChangedException(message: '课表记录周次格式无法识别');
    }
    return weeks;
  }

  return <int>[];
}

int _asInt(Object? value, {required int fallback}) {
  if (value is int) return value;
  if (value is num) return value.toInt();
  if (value is String) return int.tryParse(value.trim()) ?? fallback;
  return fallback;
}

List<CourseBlock> _visibleImportedCourses(
    Iterable<CourseBlock> courses, Set<int> hidden) {
  return _coalesceGraduateCourses(courses)
      .where((c) => !_isCourseHidden(c, hidden))
      .toList();
}
