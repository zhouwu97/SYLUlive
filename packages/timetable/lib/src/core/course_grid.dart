import 'course_block.dart';

/// 将课程安排按星期和节次编入索引。
Map<int, Map<int, List<CourseBlock>>> buildCourseGrid(
  Iterable<CourseBlock> courses,
) {
  final grid = <int, Map<int, List<CourseBlock>>>{};
  for (final course in courses) {
    final day = grid.putIfAbsent(course.weekday, () => {});
    for (var section = course.startSection;
        section <= course.endSection;
        section++) {
      day.putIfAbsent(section, () => []).add(course);
    }
  }
  return grid;
}
