import '../../models/edu_grade.dart';

/// 沿用 sylu-gpa-v1 估算口径。同课程重修只计最佳有效成绩。
class AcademicCalculationEngine {
  Map<String, dynamic> calculate(List<EduGrade> grades,
      {double? target, double? remainingCredits}) {
    final best = <String, EduGrade>{};
    for (final g in grades) {
      final key =
          [g.courseId, g.courseCode, g.name].firstWhere((v) => v.isNotEmpty);
      final previous = best[key];
      if (previous == null ||
          (_normalizedScore(g) ?? -1) >= (_normalizedScore(previous) ?? -1)) {
        best[key] = g;
      }
    }
    double weighted = 0, credits = 0, passed = 0;
    var excluded = 0;
    for (final course in best.values) {
      final score = _normalizedScore(course);
      if (course.credits <= 0 || score == null) {
        excluded++;
        continue;
      }
      weighted += _gradePoint(score) * course.credits;
      credits += course.credits;
      if (score >= 60) passed += course.credits;
    }
    return {
      'formula': 'sylu-gpa-v1，仅按已同步成绩估算',
      'gpa': credits == 0 ? null : weighted / credits,
      'included_credits': credits,
      'passed_credits': passed,
      'excluded': excluded,
      if (target != null &&
          remainingCredits != null &&
          remainingCredits > 0 &&
          credits > 0)
        'required_average_gpa':
            (target * (credits + remainingCredits) - weighted) /
                remainingCredits
    };
  }

  double? _normalizedScore(EduGrade course) {
    if (!course.hasScore) return null;
    if (course.fraction != null &&
        course.fraction! >= 0 &&
        course.fraction! <= 100) {
      return course.fraction;
    }
    final numeric = double.tryParse(course.displayGrade.trim());
    if (numeric != null && numeric >= 0 && numeric <= 100) return numeric;
    return switch (course.displayGrade.trim()) {
      '优秀' => 95,
      '良好' => 85,
      '中等' => 75,
      '及格' || '合格' || '通过' => 65,
      '不及格' || '不合格' || '未通过' => 0,
      _ => null,
    };
  }

  double _gradePoint(double score) => switch (score) {
        >= 90 => 4.0,
        >= 85 => 3.7,
        >= 82 => 3.3,
        >= 78 => 3.0,
        >= 75 => 2.7,
        >= 72 => 2.3,
        >= 68 => 2.0,
        >= 64 => 1.5,
        >= 60 => 1.0,
        _ => 0.0,
      };
}
