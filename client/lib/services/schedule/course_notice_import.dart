import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:timetable/timetable_core.dart'
    show scheduleSectionEnds, scheduleSectionStarts;

import '../../providers/course_schedule_provider.dart';
import 'notice_import.dart';

export 'notice_import.dart' show scheduleImportImageLimit;

typedef CourseNoticeImportException = NoticeImportException;

Uint8List prepareCourseNoticeImage(Uint8List source) =>
    prepareNoticeImportImage(source);

class CourseNoticeImportService {
  const CourseNoticeImportService(this._dio);
  final Dio _dio;

  Future<CourseNoticeRecognition> recognize({
    required String text,
    required Uint8List? imageBytes,
    required String? classLabel,
    required String referenceDate,
    required int authEpoch,
    required int userId,
    required CancelToken cancelToken,
  }) async {
    final data = await requestNoticeImport(_dio, '/ai/schedule-import', (
      text: text,
      imageBytes: imageBytes,
      classLabel: classLabel,
      referenceDate: referenceDate,
      authEpoch: authEpoch,
      userId: userId,
      cancelToken: cancelToken,
    ));
    return CourseNoticeRecognition(
      classes: (data['classes'] as List).cast<String>(),
      courses: (data['courses'] as List).cast<Map<String, dynamic>>(),
    );
  }
}

class CourseNoticeRecognition {
  const CourseNoticeRecognition({required this.classes, required this.courses});

  final List<String> classes;
  final List<Map<String, dynamic>> courses;

  List<CustomCourseDraft> resolve({
    required DateTime semesterStart,
    required int maxWeek,
    required int maxSection,
    required bool useStandardPeriodTimes,
  }) {
    final firstDay = DateTime.utc(
        semesterStart.year, semesterStart.month, semesterStart.day);
    return [
      for (final (index, course) in courses.indexed)
        _resolveCourse(course, index + 1, firstDay, maxWeek, maxSection,
            useStandardPeriodTimes),
    ];
  }

  CustomCourseDraft _resolveCourse(
    Map<String, dynamic> course,
    int number,
    DateTime firstDay,
    int maxWeek,
    int maxSection,
    bool useStandardPeriodTimes,
  ) {
    final name = course['name'] as String;
    final dateText = course['date'] as String;
    var start = course['start_section'] as int;
    var end = course['end_section'] as int;
    final startTime = course['start_time'] as String? ?? '';
    final endTime = course['end_time'] as String? ?? '';
    final label = name.isEmpty ? '第 $number 条课程' : '「$name」';
    if (name.isEmpty) {
      throw CourseNoticeImportException('请在文字中补充$label的名称后重试');
    }
    if (useStandardPeriodTimes) {
      // 只补齐已明确对应节次的端点。非整节时间交给用户确认。
      if (start == 0) start = scheduleSectionStarts.indexOf(startTime) + 1;
      if (end == 0) end = scheduleSectionEnds.indexOf(endTime) + 1;
    }
    if (start < 1 || end < start || end > maxSection) {
      final clockText =
          [startTime, endTime].where((time) => time.isNotEmpty).join('–');
      if (clockText.isNotEmpty) {
        throw CourseNoticeImportException(
          '$label的钟点 $clockText 无法对应完整课表节次，请补充准确节次后重试',
        );
      }
      throw CourseNoticeImportException(
        '请在文字中补充$label的节次（1–$maxSection 节）后重试',
      );
    }

    var weekday = course['weekday'] as int;
    var weeks = (course['weeks'] as List).cast<int>();
    if (dateText.isNotEmpty) {
      final date = DateTime.parse('${dateText}T00:00:00Z');
      final dayOffset = date.difference(firstDay).inDays;
      weekday = date.weekday;
      weeks = [dayOffset < 0 ? 0 : dayOffset ~/ 7 + 1];
    }
    if (weekday < 1 || weekday > 7 || weeks.isEmpty) {
      throw CourseNoticeImportException(
        '请在文字中补充$label的日期，或星期和教学周后重试',
      );
    }
    if (weeks.any((week) => week < 1 || week > maxWeek)) {
      throw CourseNoticeImportException(
        '$label的时间超出当前学期。请修改日期或教学周，也可以切换学期后再导入',
      );
    }

    String? optional(String key) {
      final value = course[key] as String;
      return value.isEmpty ? null : value;
    }

    return (
      name: name,
      weekday: weekday,
      startSection: start,
      endSection: end,
      weeks: weeks.toSet().toList()..sort(),
      teacher: optional('teacher'),
      location: optional('location'),
      note: optional('note'),
    );
  }
}
