import 'package:flutter/material.dart';
import 'package:flutter_math_fork/flutter_math.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shenliyuan/features/agent/agent_answer.dart';

void main() {
  testWidgets('多行对齐等式中的点乘单位和结果框保留排版', (t) async {
    await t.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: AgentAnswer(
            r'''\[
\begin{aligned}
\left[\frac{w}{t_0}\right]
&=3+4-2\\
&=\boxed{5\ \text{N·m}}\\
&=5\ \text{kg\cdot m}^2/\text{s}^2
\end{aligned}
\]''',
            streaming: false,
          ),
        ),
      ),
    );
    await t.pumpAndSettle();
    final math = t.widget<Math>(find.byType(Math));
    expect(math.parseError?.message, isNull);
    expect(find.textContaining(r'\begin{aligned}', findRichText: true),
        findsNothing);
    expect(t.takeException(), isNull);
  });

  testWidgets('聊天正文在生成中和完成后均保留原来的单换行', (t) async {
    const text = '田野调查\n天文摄影\nAlpha 37';
    for (final streaming in [true, false]) {
      await t.pumpWidget(MaterialApp(
        home: Scaffold(body: AgentAnswer(text, streaming: streaming)),
      ));
      await t.pump();
      expect(find.text(text, findRichText: true), findsOneWidget);
      expect(find.text('田野调查 天文摄影 Alpha 37', findRichText: true), findsNothing);
    }
  });

  testWidgets('窄屏含根号的声压表按完整公式分列，在公式上拖动也只移动整表', (t) async {
    const text = r'''| 样本 | 有效声压 | 换算 |
| --- | ---: | ---: |
| 甲 | $\sqrt{18^2+24^2+40^2}=50$ Pa | $\frac{50}{1000}=0.05$ kPa |
| 乙 | $\sqrt{32^2+60^2}=68$ Pa | $\frac{\sqrt{32^2+60^2}}{1000}$，即 $0.068$ kPa |''';
    for (final scale in [1.0, 1.5]) {
      await t.pumpWidget(MaterialApp(
          home: Scaffold(
              body: MediaQuery(
                  data: MediaQueryData(textScaler: TextScaler.linear(scale)),
                  child: SizedBox(
                      width: 320,
                      child: AgentAnswer(text,
                          key: ValueKey(scale), streaming: false))))));
      await t.pumpAndSettle();
      final table = find.byType(Table);
      final formulas = find.descendant(of: table, matching: find.byType(Math));
      expect(formulas, findsNWidgets(5));
      final heading = find.text('换算', findRichText: true);
      final before = t.getTopLeft(heading).dx;
      final origin = t.getTopLeft(formulas.first) + const Offset(12, 6);
      expect(origin.dx, inInclusiveRange(0, 320));
      await t.dragFrom(origin, const Offset(-1100, 0));
      await t.pumpAndSettle();
      expect(t.getTopLeft(heading).dx, lessThan(before));
      expect(t.getTopRight(heading).dx, lessThanOrEqualTo(320));
      expect(find.descendant(of: table, matching: find.byType(Scrollable)),
          findsNothing);
      for (var i = 0; i < formulas.evaluate().length; i++) {
        final formula = formulas.at(i);
        final cell =
            find.ancestor(of: formula, matching: find.byType(TableCell));
        final bounds = t.getRect(cell);
        final width = t.getTopRight(formula).dx - t.getTopLeft(formula).dx;
        expect(width, closeTo(t.getSize(formula).width * scale, .1));
        expect(t.getTopLeft(formula).dx, greaterThanOrEqualTo(bounds.left));
        expect(t.getTopRight(formula).dx, lessThanOrEqualTo(bounds.right));
      }
      expect(t.takeException(), isNull);
    }
  });

  testWidgets('独立公式按实际宽度轻微缩小，超宽时保留字号并提示可横滑', (t) async {
    Future<void> render(double width, {double scale = 1}) async {
      await t.pumpWidget(MaterialApp(
          home: Scaffold(
              body: MediaQuery(
                  data: MediaQueryData(textScaler: TextScaler.linear(scale)),
                  child: SizedBox(
                      width: width,
                      child: const AgentAnswer(
                          r'$$a=b+c^2=\boxed{75\,\text{km}}$$',
                          streaming: false))))));
      await t.pumpAndSettle();
    }

    final formula = find.byType(Math);
    final hint = find.text('左右滑动查看完整公式');
    ScrollPosition position() =>
        t.state<ScrollableState>(find.byType(Scrollable)).position;
    double paintedWidth() =>
        t.getTopRight(formula).dx - t.getTopLeft(formula).dx;
    await render(700);
    final natural = t.getSize(formula).width;
    expect(t.getCenter(formula).dx, closeTo(350, .1));
    expect(paintedWidth(), closeTo(natural, .1));
    expect(hint, findsNothing);
    await render(natural * .92);
    expect(position().maxScrollExtent, 0);
    expect(paintedWidth(), closeTo(natural * .92, .1));
    expect(hint, findsNothing);
    await render(natural * .52, scale: 1.4);
    expect(paintedWidth(), greaterThan(natural * 1.2));
    expect(hint, findsOneWidget);
    await t.drag(find.byType(SingleChildScrollView), const Offset(-800, 0));
    await t.pumpAndSettle();
    expect(position().pixels, closeTo(position().maxScrollExtent, .1));
    await render(700);
    expect(hint, findsNothing);
    expect(position().maxScrollExtent, 0);
  });
}
