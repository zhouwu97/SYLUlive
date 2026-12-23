part of '../course_schedule_provider.dart';

List<CourseBlock> _courseModelsToBlocks(List<Course> courses) {
  final blocks = <CourseBlock>[];
  for (final course in courses) {
    for (final meeting in course.meetings) {
      blocks.add(CourseBlock(
        id: meeting.sourceCourseId ??
            (course.source == CourseSource.manual
                ? -(course.courseKey.hashCode.abs() + 1)
                : deterministicCourseId(
                    courseCode: course.courseCode ?? '',
                    name: course.name,
                    teacher: meeting.teacher ?? course.teacher ?? '',
                    location: meeting.room ?? '',
                    weekday: meeting.weekday,
                    startSection: meeting.startSection,
                    endSection: meeting.endSection,
                    weeks: meeting.weeks,
                  )),
        courseCode: course.courseCode ?? '',
        name: course.name,
        teacher: meeting.teacher ?? course.teacher,
        location: meeting.room,
        color: course.color,
        weekday: meeting.weekday,
        startSection: meeting.startSection,
        endSection: meeting.endSection,
        weeks: meeting.weeks.toList()..sort(),
        note: meeting.note,
        periodOrder: meeting.periodOrder,
        periodLabel: meeting.periodLabel,
        periodLabels: meeting.periodLabels,
        courseKey: course.courseKey,
        meetingKey: meeting.meetingKey,
        teachingClassId: course.teachingClassId,
        source: course.source.name,
      ));
    }
  }
  return blocks;
}

List<Course> _convertToCourses(Iterable<CourseBlock> blocks, String semesterId,
    {CourseSource source = CourseSource.edu}) {
  final grouped = <String, List<CourseBlock>>{};
  for (final b in blocks) {
    final cKey = b.courseKey ??
        (source == CourseSource.manual
            ? 'manual:$semesterId:${b.name}'
            : 'edu:$semesterId:${b.courseCode.isNotEmpty ? b.courseCode : b.name}');
    grouped.putIfAbsent(cKey, () => []).add(b);
  }

  return grouped.entries.map((entry) {
    final first = entry.value.first;
    final meetings = entry.value.map((b) {
      final sortedWks = b.weeks.toList()..sort();
      final mKey = b.meetingKey ??
          '${entry.key}:m:w${b.weekday}:s${b.startSection}-${b.endSection}:wks[${sortedWks.join(',')}]';
      return Meeting(
        meetingKey: mKey,
        weekday: b.weekday,
        startSection: b.startSection,
        endSection: b.endSection,
        weeks: b.weeks.toSet(),
        room: b.location,
        teacher: b.teacher,
        note: b.note,
        periodOrder: b.periodOrder,
        periodLabel: b.periodLabel,
        periodLabels: b.periodLabels,
        sourceCourseId: b.id,
      );
    }).toList();

    return Course(
      courseKey: entry.key,
      semesterId: semesterId,
      source: source,
      name: first.name,
      courseCode: source == CourseSource.edu ? first.courseCode : null,
      teachingClassId:
          source == CourseSource.edu ? first.teachingClassId : null,
      teacher: first.teacher,
      color: first.color,
      meetings: meetings,
    );
  }).toList();
}

({List<Course> base, List<Course> manual}) _courseSources(
        List<CourseBlock> blocks, String termId) =>
    (
      base: _convertToCourses(blocks.where((block) => block.id > 0), termId),
      manual: _convertToCourses(blocks.where((block) => block.id < 0), termId,
          source: CourseSource.manual),
    );
