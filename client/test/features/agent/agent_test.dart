import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shenliyuan/features/agent/academic_calculation_engine.dart';
import 'package:shenliyuan/features/agent/agent_proposal_card.dart';
import 'package:shenliyuan/features/agent/agent_repository.dart';
import 'package:shenliyuan/features/agent/agent_tools.dart';
import 'package:shenliyuan/features/agent/campus_availability_engine.dart';
import 'package:shenliyuan/features/agent/graduation_requirement_engine.dart';
import 'package:shenliyuan/models/campus_timeline.dart';
import 'package:shenliyuan/models/edu_grade.dart';
import 'package:shenliyuan/models/edu_credit_requirement.dart';

void main() {
  for (final (score, expected) in [('优秀', 4.0), ('78', 3.0), ('待出分', null)]) {
    test('重修取最佳成绩，排除待出分 $score', () {
      final result = AcademicCalculationEngine().calculate([
        for (final value in ['59', '90'])
          EduGrade.fromJson({'name': '代数', 'grade': value, 'credits': 2}),
        EduGrade.fromJson({'name': '物理', 'grade': score, 'credits': 2}),
      ], target: 3, remainingCredits: 2);
      expect(result['passed_credits'], expected == null ? 2 : 4);
      expect(result['gpa'], expected == null ? 4 : (4 + expected) / 2);
      expect(
          result['required_average_gpa'], expected == null ? 2 : 5 - expected);
    });
  }
  for (final (required, earned, courseCount, gap, state) in [
    (10, 7, null, 3, 'notCompleted'),
    (10, 11, null, 0, 'completed'),
    (10, 11, 2, 0, 'notCompleted'),
    (null, 2, null, null, 'unknown')
  ]) {
    test('学分要求 $required，已修 $earned，要求门数 $courseCount', () {
      final result = GraduationRequirementEngine().evaluate(
          EduCreditRequirementOverview.fromJson({
            'modules': [
              {
                'name': '基础',
                'required_credits': required,
                'required_course_count': courseCount,
                'earned_credits': earned
              }
            ]
          }),
          null);
      expect(result['modules'].single['gap'], gap);
      expect(result['modules'].single['state'], state);
      expect(result['erke'], contains('未同步'));
    });
  }
  final day = DateTime(2026, 12, 18);
  for (final (minutes, count) in [(60, 2), (61, 1), (121, 0)]) {
    test('重叠课程和考试后的 $minutes 分钟空档', () {
      final slots = freeSlots(
          DateTimeRange(start: day, end: day.add(const Duration(hours: 13))),
          [
            for (final (a, b) in [(9, 11), (10, 11)])
              CampusTimelineItem(
                  type: CampusTimelineType.course,
                  title: '课程',
                  startAt: day.add(Duration(hours: a)),
                  endAt: day.add(Duration(hours: b)),
                  allDay: false,
                  location: '',
                  sourceType: 'schedule',
                  sourceId: '$a',
                  importance: 'normal',
                  editable: false)
          ],
          minutes);
      expect(slots, hasLength(count));
      if (count > 0) expect(slots.last['start'], contains('T11:00'));
    });
  }
  for (final (code, hidden, text) in [
    ('agent_disabled', true, '暂未开放'),
    ('agent_not_allowed', true, '暂未开放'),
    ('agent_edu_required', false, '绑定教务'),
    ('agent_daily_limit', false, '00:00'),
    ('agent_version_required', false, '更新 App')
  ]) {
    test('配置错误 $code', () {
      final problem = AgentProblem(code);
      expect(problem.hidden, hidden);
      expect(problem.message, contains(text));
    });
  }
  for (final action in ['确认', '取消', '过期', '修订变化']) {
    testWidgets('提案卡 $action', (tester) async {
      var calls = 0, revision = 1;
      final proposal =
          AgentProposal('propose_calendar_event', '模拟考试 · 明天上午', 1, () async {
        calls++;
        return '已添加到个人日历';
      }, expiresAt: DateTime.now().add(const Duration(seconds: 5)));
      await tester.pumpWidget(MaterialApp(
          home: Scaffold(
              body: AgentProposalCard(
                  card: proposal,
                  registry: proposalRegistry(() => revision),
                  onResult: (_) {}))));
      expect(calls, 0);
      if (action == '过期') {
        await tester.pump(const Duration(seconds: 6));
      } else {
        if (action == '修订变化') revision++;
        await tester.tap(find.text(action == '取消' ? '取消' : '确认'));
        await tester.pumpAndSettle();
      }
      expect(
          find.text(switch (action) {
            '过期' => '已过期',
            '取消' => '已取消',
            '修订变化' => '提案已失效，请重新生成',
            _ => '已添加到个人日历'
          }),
          findsOneWidget);
      expect(tester.widget<FilledButton>(find.byType(FilledButton)).onPressed,
          isNull);
      expect(calls, action == '确认' ? 1 : 0);
    });
  }
}
