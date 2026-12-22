import 'dart:math';
import '../../models/edu_credit_requirement.dart';
import '../campus_data/erke/erke_models.dart';

enum RequirementState { completed, notCompleted, unknown }

RequirementState _state(EduCreditRequirementModule module) {
  final credits = module.requiredCredits;
  final count = module.requiredCourseCount;
  if (credits == null && count == null) return RequirementState.unknown;
  if ((credits != null && module.earnedCredits < credits) ||
      (count != null && module.completedCourseCount < count)) {
    return RequirementState.notCompleted;
  }
  return RequirementState.completed;
}

/// 二课各类别的要求、已得和缺口。
List<Map<String, dynamic>> erkeCategories(ErkeGraduationSummary summary) => [
      for (final c in summary.categories)
        {
          'name': c.name,
          'earned': c.earned,
          'required': c.required,
          'gap': c.gap
        }
    ];

/// 列出在读和未通过的课程，重修通过的不再算未通过。学分已修够的模块只列未通过。
Map<String, dynamic> _courses(EduCreditRequirementModule module) {
  final passed = {
    for (final c in module.courses)
      if (c.completed == true) c.courseName
  };
  final open = module.courses.where((c) => !passed.contains(c.courseName));
  List<EduRequirementCourse> pick(String status) => {
        for (final c in open)
          if (c.rawStatus == status) c.courseName: c
      }.values.toList();
  List<String> names(List<EduRequirementCourse> courses) =>
      [for (final c in courses) '${c.courseName}（${c.creditsText} 学分）'];
  final taking = pick('已选');
  final failed = pick('不及格');
  if (_state(module) != RequirementState.notCompleted) {
    return {if (failed.isNotEmpty) 'failed': names(failed)};
  }
  final credits = taking.fold(0.0, (sum, c) => sum + c.credits);
  return {
    if (taking.isNotEmpty) 'in_progress': names(taking),
    if (failed.isNotEmpty) 'failed': names(failed),
    if (module.requiredCredits != null)
      'gap_after_in_progress':
          max(0, module.requiredCredits! - module.earnedCredits - credits),
  };
}

/// 仅对照教务已同步的官方模块和二课要求，不把局部结果解释为最终毕业结论。
class GraduationRequirementEngine {
  Map<String, dynamic> evaluate(
      EduCreditRequirementOverview? rules, ErkeGraduationSummary? erke) {
    return {
      'scope': '不能形成最终毕业结论',
      if (rules == null || rules.modules.isEmpty)
        'credits': '未同步，请到教务的学分要求页面同步'
      else
        'modules': [
          for (final m in rules.modules.take(30))
            {
              'name': m.name,
              'earned': m.earnedCredits,
              'required': m.requiredCredits,
              'optional': m.isOptional,
              'state': _state(m).name,
              if (m.requiredCredits != null)
                'gap': max(0, m.requiredCredits! - m.earnedCredits),
              if (m.requiredCourseCount != null)
                'course_gap':
                    max(0, m.requiredCourseCount! - m.completedCourseCount),
              ..._courses(m),
            }
        ],
      'erke': erke == null
          ? '未同步，请到第二课堂同步'
          : {
              'earned': erke.earnedTotal,
              'required': erke.requiredTotal,
              'gap': erke.graduationGap,
              'categories': erkeCategories(erke)
            },
    };
  }
}
