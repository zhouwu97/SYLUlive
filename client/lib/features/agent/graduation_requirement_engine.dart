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
            }
        ],
      'erke': erke == null
          ? '未同步，请到第二课堂同步'
          : {
              'earned': erke.earnedTotal,
              'required': erke.requiredTotal,
              'gap': erke.graduationGap
            },
    };
  }
}
