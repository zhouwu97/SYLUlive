import 'package:timetable/timetable_core.dart' show CourseTerm;

export 'package:timetable/timetable_core.dart' show CourseTerm;

/// 沈理本科教务的学期编码与默认学期。
class CourseTermCatalog {
  /// 自动推断默认学期
  static CourseTerm inferCurrentTerm() {
    final now = DateTime.now();
    int currentYear = now.year;
    String year;
    int semester;
    String title;

    if (now.month >= 2 && now.month <= 7) {
      year = '${currentYear - 1}';
      semester = 12;
      title = '${currentYear - 1}-$currentYear 第二学期';
    } else if (now.month == 1) {
      year = '${currentYear - 1}';
      semester = 3;
      title = '${currentYear - 1}-$currentYear 第一学期';
    } else {
      year = '$currentYear';
      semester = 3;
      title = '$currentYear-${currentYear + 1} 第一学期';
    }

    return CourseTerm(
      id: '${year}_$semester',
      year: year,
      semester: semester,
      title: title,
      isCurrent: true,
    );
  }

  static String titleFor(String year, int semester) {
    final y = int.tryParse(year) ?? DateTime.now().year;
    return '$y-${y + 1} ${semester == 3 ? "第一学期" : "第二学期"}';
  }

  static List<CourseTerm> generate({
    required int enrollmentYear,
    int? untilYear,
  }) {
    final now = DateTime.now();
    final endYear = untilYear ?? now.year + 1;
    final terms = <CourseTerm>[];

    for (int y = enrollmentYear; y <= endYear; y++) {
      terms.add(CourseTerm(
        id: '${y}_3',
        year: '$y',
        semester: 3,
        title: titleFor('$y', 3),
      ));
      terms.add(CourseTerm(
        id: '${y}_12',
        year: '$y',
        semester: 12,
        title: titleFor('$y', 12),
      ));
    }

    terms.sort((a, b) {
      final yearCompare = b.year.compareTo(a.year);
      if (yearCompare != 0) return yearCompare;
      return b.semester.compareTo(a.semester);
    });

    return terms;
  }
}
