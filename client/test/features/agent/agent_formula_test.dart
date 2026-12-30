import 'package:flutter/material.dart';
import 'package:flutter_math_fork/flutter_math.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shenliyuan/features/agent/agent_answer.dart';

void main() {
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
