import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shenliyuan/features/agent/agent_surface.dart';
import 'package:shenliyuan/features/agent/lesson.dart';
import 'package:shenliyuan/features/agent/lesson_quiz.dart';

List<LessonQuestion> _quiz([int count = 8]) => List.generate(
    count,
    (i) => LessonQuestion('${i + 1} 的两倍是多少？', ['${2 * i + 2}', '${2 * i + 1}'],
        0, '${i + 1} 乘以 2 等于 ${2 * i + 2}。'));

Widget _page(Widget quiz, {bool large = false}) => MaterialApp(
    theme: large ? ThemeData.dark() : ThemeData.light(),
    builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context).copyWith(
            textScaler: TextScaler.linear(large ? 2 : 1),
            disableAnimations: true),
        child: child!),
    home: Builder(
        builder: (context) => Theme(
            data: agentTheme(context),
            child: Scaffold(
                body: SizedBox(
                    width: 288, child: SingleChildScrollView(child: quiz))))));

Future<void> _tap(WidgetTester tester, Finder target) async {
  await tester.ensureVisible(target);
  await tester.pumpAndSettle();
  await tester.tap(target);
  await tester.pumpAndSettle();
}

Future<void> _press(WidgetTester tester, String label) =>
    _tap(tester, find.text(label));

Future<void> _choose(WidgetTester tester, int i) =>
    _tap(tester, find.byKey(ValueKey('lesson-option-$i')));

void main() {
  testWidgets('屏幕放得下整题时，作答后直接看见解析和下一题', (tester) async {
    await tester.pumpWidget(_page(Column(children: [
      const SizedBox(height: 300),
      LessonQuiz(questions: _quiz()),
    ])));
    await tester.tap(find.byKey(const ValueKey('lesson-option-0')));
    await tester.pumpAndSettle();
    expect(find.text('下一题').hitTestable(), findsOneWidget);
    await tester.tap(find.text('收起解析'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('展开解析'));
    await tester.pumpAndSettle();
    final next = find.ancestor(
        of: find.text('下一题'), matching: find.byType(FilledButton));
    expect(
        tester.getRect(next).bottom,
        lessThanOrEqualTo(
            tester.getRect(find.byType(SingleChildScrollView)).bottom + 0.1));
    expect(tester.getTopLeft(find.text('1. 1 的两倍是多少？')).dy,
        greaterThanOrEqualTo(0));
  });

  testWidgets('跳题后回到漏答题，首次答题锁定，保存进度重建时保留末题解析', (tester) async {
    final saved = <List<int>>[];
    Widget page() => _page(LessonQuiz(
        questions: _quiz(),
        initialMistakes: saved.lastOrNull,
        onComplete: saved.add));
    await tester.pumpWidget(page());
    await _tap(tester, find.byTooltip('选择题目'));
    await _press(tester, '第 2 题 · 待作答');
    final first = find.byKey(const ValueKey('lesson-option-0'));
    final second = find.byKey(const ValueKey('lesson-option-1'));
    expect(tester.getSize(first).height, greaterThanOrEqualTo(48));
    await _choose(tester, 1);
    expect(find.text('回答有误，正确答案是 A'), findsOneWidget);
    expect(tester.getRect(second).top - tester.getRect(first).bottom,
        greaterThanOrEqualTo(8));
    expect(tester.getRect(find.text('4')).left,
        tester.getRect(find.text('3')).left);
    expect(
        tester.getRect(find.text('下一题')).top -
            tester.getRect(find.text('2 乘以 2 等于 4。')).bottom,
        greaterThanOrEqualTo(20));
    await _choose(tester, 0);
    expect(find.text('答对 0 题'), findsOneWidget);
    await _press(tester, '收起解析');
    expect(find.text('2 乘以 2 等于 4。'), findsNothing);
    await tester.pumpWidget(page());
    await _press(tester, '展开解析');
    expect(find.text('2 乘以 2 等于 4。'), findsOneWidget);
    for (var i = 3; i <= 8; i++) {
      await _press(tester, '下一题');
      expect(find.text('$i. $i 的两倍是多少？'), findsOneWidget);
      await _choose(tester, 0);
    }
    expect(saved, isEmpty);
    await _press(tester, '下一题');
    expect(find.text('1. 1 的两倍是多少？'), findsOneWidget);
    await _choose(tester, 1);
    expect(saved, [
      [0, 1]
    ]);
    await tester.pumpWidget(page());
    await _press(tester, '查看成绩');
    expect(find.text('首次答对 6 / 8 题'), findsOneWidget);
    expect(find.text('带成绩继续下一课'), findsNothing);
  });

  testWidgets('从历史进入复习、回练与重测，续课传递首轮成绩和错题', (tester) async {
    final completed = <List<int>>[];
    final continued = <Object>[];
    await tester.pumpWidget(_page(
        LessonQuiz(
          questions: _quiz(),
          initialMistakes: const [2],
          onComplete: completed.add,
          onContinue: (score, total, mistakes) =>
              continued.addAll([score, total, mistakes]),
        ),
        large: true));
    await _press(tester, '复习解析');
    await _tap(tester, find.byTooltip('选择题目'));
    await _press(tester, '第 3 题 · 答错');
    final feedback = find.text('首次答错\n正确答案是 A');
    expect(feedback, findsOneWidget);
    expect(find.text('3 乘以 2 等于 6。'), findsOneWidget);
    final toggle = tester.getRect(find.text('收起解析'));
    expect(
        toggle.top - tester.getRect(feedback).bottom, greaterThanOrEqualTo(6));
    expect(tester.getRect(find.text('3 乘以 2 等于 6。')).top - toggle.bottom,
        greaterThanOrEqualTo(10));
    await _press(tester, '返回成绩');
    await _press(tester, '回练错题');
    expect(find.text('3. 3 的两倍是多少？'), findsOneWidget);
    expect(find.text('3 乘以 2 等于 6。'), findsNothing);
    await _choose(tester, 0);
    await _press(tester, '查看成绩');
    expect(find.text('本轮回练答对 1 / 1 题'), findsOneWidget);
    expect(completed, isEmpty);
    await _press(tester, '重新测试');
    for (var i = 1; i <= 8; i++) {
      await _choose(tester, 0);
      expect(find.text('回答正确'), findsOneWidget);
      await _press(tester, i == 8 ? '查看成绩' : '下一题');
    }
    expect(find.text('本次重测答对 8 / 8 题'), findsOneWidget);
    expect(completed, [
      [2]
    ]);
    await _press(tester, '带成绩继续下一课');
    expect(continued, [
      7,
      8,
      [2]
    ]);
    expect(tester.takeException(), isNull);
  });

  testWidgets('满分无错题入口，切换到另一课不沿用旧成绩', (tester) async {
    var next = 0;
    await tester.pumpWidget(_page(LessonQuiz(
        questions: _quiz(),
        initialMistakes: const [],
        nextLabel: '查看复盘',
        onContinue: (_, __, ___) => next++)));
    expect(find.text('回练错题'), findsNothing);
    await _press(tester, '查看复盘');
    expect(next, 1);
    await tester.pumpWidget(_page(LessonQuiz(questions: _quiz(10))));
    expect(find.text('已答 0 / 10 题'), findsOneWidget);
    expect(find.text('复习解析'), findsNothing);
  });
}
