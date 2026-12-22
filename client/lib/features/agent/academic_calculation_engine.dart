import '../../models/edu_academic_situation.dart';
import '../../models/edu_grade.dart';

/// 单科绩点用教务给出的值，总绩点优先用教务官方值。同课程多次成绩只计最高。
class AcademicCalculationEngine {
  static const maxGpa = 5.0;

  Map<String, dynamic> calculate(List<EduGrade> grades,
      {EduAcademicSituation? official,
      double? target,
      double? remainingCredits}) {
    final best = <String, EduGrade>{};
    for (final g in grades) {
      final key =
          [g.courseId, g.courseCode, g.name].firstWhere((v) => v.isNotEmpty);
      final previous = best[key];
      if (previous == null || _rank(g) >= _rank(previous)) best[key] = g;
    }
    final counted = best.values
        .where((g) => g.effectiveGpa != null && g.credits > 0)
        .toList();
    final credits = counted.fold(0.0, (sum, g) => sum + g.credits);
    final gpa = official?.allGpa ?? EduGrade.computeWeightedGpa(counted);
    final degree = official?.degreeGpa ??
        EduGrade.computeWeightedGpa(counted.where((g) => g.isDegree).toList());
    final left = remainingCredits ?? 0;
    return {
      'gpa': _round(gpa),
      'gpa_source': official?.allGpa != null ? '教务官方' : '按单科绩点和学分加权估算',
      'degree_gpa': _round(degree),
      'scale': '百分制单科绩点 =（成绩 − 50）÷ 10，满绩点 5.0，不及格为 0；'
          '优秀 4.5、良好 3.5、中等 2.5、及格 1.5，“通过”不计绩点；补考通过只记 1.0。同一门课多次成绩取最高绩点',
      'included_credits': credits,
      'passed_credits': best.values
          .where(_passed)
          .fold<double>(0, (sum, g) => sum + g.credits),
      'excluded': best.length - counted.length,
      if (official != null) ...{
        'failed_courses': official.failedCourses,
        'in_progress_courses': official.inProgressCourses,
        'not_started_courses': official.notStartedCourses,
      },
      if (gpa != null && left > 0) ...{
        'best_possible_gpa':
            _round((gpa * credits + maxGpa * left) / (credits + left)),
        if (target != null)
          'required_average_gpa':
              _round((target * (credits + left) - gpa * credits) / left),
      }
    };
  }

  double? _round(double? value) =>
      value == null ? null : (value * 100).round() / 100;

  double _rank(EduGrade g) => g.effectiveGpa ?? (_passed(g) ? 0.5 : -1);

  bool _passed(EduGrade g) =>
      g.isPassed == true || g.displayGrade.trim() == '通过';
}
