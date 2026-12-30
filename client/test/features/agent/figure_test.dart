import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderRepaintBoundary;
import 'package:flutter/services.dart';
import 'package:flutter_math_fork/flutter_math.dart' show Math;
import 'package:flutter_test/flutter_test.dart';
import 'package:shenliyuan/features/agent/agent_answer.dart';
import 'package:shenliyuan/features/agent/agent_code_block.dart';
import 'package:shenliyuan/features/agent/agent_context.dart';
import 'package:shenliyuan/features/agent/agent_csv.dart';
import 'package:shenliyuan/features/agent/agent_figures.dart';
import 'package:shenliyuan/features/agent/agent_memory.dart';
import 'package:shenliyuan/features/agent/agent_messages.dart';
import 'package:shenliyuan/features/agent/agent_surface.dart';
import 'package:shenliyuan/features/agent/agent_tools.dart';
import 'package:shenliyuan/features/agent/agent_turn.dart';
import 'package:shenliyuan/features/agent/figure/blocks.dart';
import 'package:shenliyuan/features/agent/figure/figure_view.dart';
import 'package:shenliyuan/features/agent/figure/language.dart';
import 'package:shenliyuan/features/agent/figure/lesson_lab.dart';
import 'package:shenliyuan/features/agent/lesson.dart';
import 'package:shenliyuan/features/agent/trace_diagram.dart';
import 'package:shenliyuan/features/agent/trace_view.dart';

import 'trace_samples_v1.dart';

Widget _page(Widget answer, {double scale = 1, bool dark = false}) =>
    MaterialApp(
        theme: dark ? ThemeData.dark() : ThemeData.light(),
        builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context).copyWith(
                textScaler: TextScaler.linear(scale), disableAnimations: true),
            child: child!),
        home: Builder(
            builder: (context) => Theme(
                data: agentTheme(context),
                child: Scaffold(
                    body: SizedBox(
                        width: 320,
                        child: SingleChildScrollView(child: answer))))));

Future<void> _activate(WidgetTester tester, Finder button) async {
  await tester.ensureVisible(button);
  await tester.pumpAndSettle();
  await tester.tap(button);
  await tester.pumpAndSettle();
}

void main() {
  group('工具图历史边界', () {
    String plot(String name) =>
        '~~~figure\n<chart data={$name.rows} $chartFields/>\n~~~';
    String bind(AgentFigures host, String tool) {
      final row = tool == 'file_table' ? visibleRow : syntheticRow;
      final response = host.observe(
          tool,
          jsonEncode({
            'rows': [row]
          }));
      return jsonDecode(response)['figure_ref'] as String;
    }

    final patch = '~~~figure-patch\n${jsonEncode({
          'find': '<chart ',
          'replace': '<chart type="line" ',
        })}\n~~~';
    for (final tool in [
      'get_erke',
      'get_laundry_status',
      'get_water_status',
      'get_dryer_status',
    ]) {
      test('$tool 当轮可看，历史、旧存档与下一轮改图不继承原件', () {
        final live = AgentFigures(true);
        final name = bind(live, tool);
        final answer = live.present('前文\n${plot(name)}\n后文');
        final turn = AgentTurn('看图')
          ..answer = answer
          ..personal = true
          ..deviceData = tool != 'get_erke'
          ..finish();
        expect(answer, contains(hiddenValue));
        expect(copyAgentAnswer(answer), contains('实践'));
        final saved = jsonDecode(jsonEncode(turn.toJson())) as Map;
        final restored = AgentTurn.fromJson({...saved, 'answer': answer});
        for (final text in [
          jsonEncode(saved),
          restored.answer,
          jsonEncode(restored.toJson()),
          jsonEncode(turn.history()),
          jsonEncode(turn.history(historyAnswer: answer)),
        ]) {
          expect(text, contains('前文'));
          expect(text, contains('后文'));
          expect(text, isNot(contains(hiddenValue)));
          expect(text, isNot(contains(name)));
        }
        expect(turn.answer, answer);

        for (final previous in [turn, restored]) {
          final next = AgentTurn('改图');
          final figures = AgentFigures(true);
          final context = AgentContext(
            turn: next,
            previous: [previous],
            window: 8192,
            personalAllowed: true,
            deviceAllowed: true,
            availableMemories: {},
            prompt: '助手',
            readable: {tool},
            figures: figures,
          );
          final packet = jsonEncode(context.messages([next.userMessage], []));
          expect(packet, isNot(contains(name)));
          expect(packet, isNot(contains(hiddenValue)));
          expect(figures.present(patch), figureError);
          expect(figures.present(plot(name)), isNot(contains(hiddenValue)));
        }
      });
    }

    test('同一回答只移除受限图，普通图、代码与选区文件仍能重开改图', () {
      final live = AgentFigures(true);
      final sensitive = bind(live, 'get_erke');
      final ordinary = bind(live, 'file_table');
      const code = '~~~dart\n// data_1_get_erke\n~~~';
      const other = '~~~figure\n<text>普通图</text>\n~~~';
      final mixed = live.present(
          '$code\n$other\n~~~figure\n<text>{$ordinary.rows.length} {$sensitive.rows.length}</text>\n~~~\n${plot(ordinary)}');
      final saved = (AgentTurn('列表')..answer = mixed).toJson();
      final restored = AgentTurn.fromJson(saved).answer;
      expect(restored, contains(code));
      expect(copyAgentAnswer(restored), contains('普通图'));
      expect(copyAgentAnswer(restored), contains('实践'));
      expect(restored, isNot(contains('{@const $sensitive=')));
      expect(restored, isNot(contains(hiddenValue)));
      final prior = AgentFigures(true)..originalInWindow = true;
      final source =
          prior.history(restored, answerFences(restored).last, {'file_table'});
      expect(source, contains(ordinary));
      expect(source, isNot(contains(hiddenValue)));
      final changed = prior.present(patch);
      expect(changed, contains('{@const $ordinary='));
      expect(changed, contains('<chart type="line"'));
      expect(copyAgentAnswer(changed), contains('实践'));
    });

    test('受限查询的回答不能通过图中文字回放，改图也不套用更早的图', () {
      final first = AgentTurn('画一张图')
        ..answer = '~~~figure\n<text>早期图</text>\n~~~'
        ..finish();
      final recent = AgentTurn('把活动画出来')
        ..steps.add(AgentStep('查活动', name: 'get_erke')..finish(true))
        ..answer = '~~~figure\n<text>星空活动明细</text>\n~~~'
        ..finish();
      final next = AgentTurn('调整这张图');
      final context = AgentContext(
          turn: next,
          previous: [first, recent],
          window: 8192,
          personalAllowed: true,
          availableMemories: {},
          prompt: '助手');
      final packet = jsonEncode(context.messages([next.userMessage], []));
      expect(packet, isNot(contains('星空活动明细')));
      expect(packet, isNot(contains('早期图')));
      expect(context.figures.originalInWindow, isFalse);
      expect(
          context.figures
              .present('~~~figure-patch\n{"find":"星空","replace":"露营"}\n~~~'),
          figureError);
    });

    test('重开后最近的图已过期，改图不能套到更早的文件图', () {
      final live = AgentFigures(true);
      final first = bind(live, 'file_table');
      final last = bind(live, 'get_erke');
      final old = AgentTurn('两张图')
        ..answer = live.present('${plot(first)}\n${plot(last)}')
        ..finish();
      for (final prior in [old, AgentTurn.fromJson(old.toJson())]) {
        final next = AgentTurn('改成折线图');
        final context = AgentContext(
            turn: next,
            previous: [prior],
            window: 8192,
            personalAllowed: true,
            availableMemories: {},
            prompt: '助手',
            readable: {'file_table', 'get_erke'});
        final packet = context.messages([next.userMessage], []);
        expect(jsonEncode(packet), isNot(contains(first)));
        expect(context.figures.present(patch), figureError);
      }
    });

    test('旧记录中的截断声明和未闭合受限图不带回正文', () {
      for (final body in [
        '{@const data_1_get_erke={"note":"$hiddenValue"',
        '{@const data_1_get_water_status={"note":"$hiddenValue"}}\n<text>未结束',
      ]) {
        final saved = AgentTurn('历史').toJson();
        final old =
            AgentTurn.fromJson({...saved, 'answer': '说明\n~~~figure\n$body'});
        expect(old.answer, contains('说明'));
        expect(old.answer, isNot(contains(hiddenValue)));
      }
    });
  });

  testWidgets('旧记录增加一列隐藏标记不改变可见图表、读屏或导出像素', (t) async {
    Future<List<int>> render(Map<String, Object> row) async {
      final source = '<chart data={[${jsonEncode(row)}]} $chartFields/>';
      final edge = GlobalKey();
      final area = RepaintBoundary(
        key: edge,
        child: Semantics(
          container: true,
          child: SizedBox(width: 288, child: FigureView(source)),
        ),
      );
      await t.pumpWidget(_page(area, scale: 1.3, dark: true));
      await t.pumpAndSettle();
      expect(t.takeException(), isNull);
      expect(find.text(figureError), findsNothing);
      final boundary =
          edge.currentContext!.findRenderObject()! as RenderRepaintBoundary;
      expect(boundary.size.height, greaterThan(100));
      final spoken = t.getSemantics(find.byKey(edge)).toStringDeep();
      expect(spoken, isNot(contains(hiddenColumn)));
      expect(spoken, isNot(contains(hiddenValue)));
      return (await t.runAsync(() async {
        final image = await boundary.toImage();
        try {
          final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
          return bytes!.buffer.asUint8List();
        } finally {
          image.dispose();
        }
      }))!;
    }

    final plain = await render(visibleRow);
    expect(await render(syntheticRow), orderedEquals(plain));
  });

  test('图解语言 v1 的空值、数值和错误边界', () {
    final parser = FigureParser();
    for (final e in expressionOutputs.entries) {
      final node =
          parser.parse('<text>{${e.key}}</text>').evaluate().nodes.single;
      expect(node.text, e.value, reason: e.key);
    }
    expect(
        () => parser.parse(textDivision).evaluate(),
        throwsA(isA<FigureLangException>()
            .having((e) => e.message, '除零', contains('除数为零'))));
    for (final e in expressionErrors.entries) {
      expect(
        () => parser.parse(e.value).evaluate(),
        throwsA(isA<FigureLangException>().having((err) => err.line, '行号', 1)),
        reason: e.key,
      );
    }
  });

  test('旧图重放只向图表节点交付选定列，错误也不回显隐藏列名', () {
    final parser = FigureParser();
    final input = '<chart data={[${jsonEncode(syntheticRow)}]} $chartFields/>';
    final props = parser.parse(input).evaluate().nodes.single.props;
    expect(props.toString(), isNot(contains(hiddenValue)));
    expect(props.toString(), isNot(contains(hiddenColumn)));
    final chart = props['chart'] as FigureChartData;
    expect(chart.labels, ['实践']);
    expect(chart.series.single.values, [2]);
    expect(chart.series.single.label, '已修');
    for (final field in ['类别', '已修']) {
      expect(
        () => parser
            .parse(input.replaceFirst(
                chartFields, chartFields.replaceFirst(field, '不存在')))
            .evaluate(),
        throwsA(isA<FigureLangException>().having(
            (err) => err.message, '错误反馈', isNot(contains(hiddenColumn)))),
      );
    }
  });

  test('宿主选列先于工具、求值与历史绑定，撤权后旧图不可引用', () async {
    final csv = AgentCsv.parse(syntheticCsv).select({0, 1});
    final tool = csv.tools({'file_table': '取表'}, true).single;
    final result = await tool.execute({
      'columns': [1, 2]
    });
    final host = AgentFigures(true);
    final observed = host.observe(tool.name, result);
    const chart = '<chart data={data_1_file_table.rows} $chartFields/>';
    final source = host.present('~~~figure\n$chart\n~~~');
    for (final text in [
      csv.directory,
      result,
      observed,
      source,
      copyAgentAnswer(source)
    ]) {
      expect(text, isNot(contains(hiddenColumn)));
      expect(text, isNot(contains(hiddenValue)));
    }
    expect(jsonDecode(observed)['rows'], [visibleRow]);
    expect(copyAgentAnswer(source), contains('实践'));
    final denied = AgentFigures(true);
    final history = denied.history(source, answerFences(source).single, {});
    expect(history, isNot(contains('实践')));
    denied.originalInWindow = true;
    expect(denied.present('~~~figure\n$chart\n~~~'), isNot(contains('实践')));
    expect(
        host.present('~~~figure\n{@const data_1_file_table=[]}\n$chart\n~~~'),
        contains(figureError));
  });

  for (final graph in [traceSolo, traceNetwork]) {
    testWidgets('${graph['title']} 的曲线、端点和高亮保持原始边序', (t) async {
      final source = '```trace\n${jsonEncode(graph)}\n```';
      await t.pumpWidget(_page(
        AgentAnswer(AgentFigures(true).present(source), streaming: false),
        scale: 1.6,
        dark: true,
      ));
      await t.pumpAndSettle();
      final edges = graph['edges'] as List;
      Semantics edge(int i) =>
          t.widget<Semantics>(find.byKey(ValueKey('trace-edge-$i')));
      for (var i = 0; i < edges.length; i++) {
        expect(edge(i).properties.selected, isFalse);
      }
      final paints = find.descendant(
        of: find.byType(TraceDiagram),
        matching: find.byType(CustomPaint),
      );
      final canvas = TestRecordingCanvas();
      for (final element in paints.evaluate()) {
        final widget = element.widget as CustomPaint;
        widget.painter?.paint(canvas, t.getSize(find.byWidget(widget)));
      }
      final heights = <double>{};
      final lines = <(Offset, Offset)>{};
      for (final call in canvas.invocations) {
        final args = call.invocation.positionalArguments;
        if (call.invocation.memberName == #drawPath) {
          final box = (args.first as Path).getBounds();
          expect(box.isFinite, isTrue);
          if (box.height > 20) heights.add(box.height.roundToDouble());
        }
        if (call.invocation.memberName == #drawLine) {
          final a = args[0] as Offset, b = args[1] as Offset;
          expect(a.isFinite && b.isFinite, isTrue);
          lines.add((a, b));
        }
      }
      expect(heights, hasLength(graph == traceSolo ? 1 : 2));
      expect(lines, hasLength(graph == traceSolo ? 0 : 3));
      await _activate(t, find.byKey(const ValueKey('trace-next')));
      final selected = graph == traceSolo ? [0] : [2, 3, 4];
      for (var i = 0; i < edges.length; i++) {
        expect(edge(i).properties.selected, selected.contains(i));
      }
      if (graph == traceNetwork) {
        expect(edge(0).properties.label, contains('甲 → 甲'));
        expect(edge(2).properties.label, contains('休息'));
        expect(edge(3).properties.label, contains('乙 → 甲'));
        expect(edge(4).properties.label, contains('骑行'));
      }
      expect(t.takeException(), isNull);
    });
  }

  const trace = '```trace\n'
      '{"title":"纸桥推演","kind":"table","cols":2,"parameter":"纸张数","cases":['
      '{"name":"单张","initial":["左","右"],"steps":['
      '{"ask":"哪边会折起？","choices":["左边","右边"],"answer":0,"values":["折起","右"],"why":"纸桥首步依据"}]},'
      '{"name":"双张","initial":["下","上"],"steps":['
      '{"values":["保持","保持"],"why":"纸桥第二组依据"}]}]}\n```';

  testWidgets('推演只在闭合后显示，换输入、回退和同位置换主题各自隔离', (tester) async {
    Future<void> show(String input, {bool streaming = false}) async {
      await tester.pumpWidget(_page(
          AgentAnswer(AgentFigures(true).present(input, streaming: streaming),
              streaming: streaming),
          scale: 1.6,
          dark: true));
      await tester.pumpAndSettle();
    }

    Future<void> tap(String id) =>
        _activate(tester, find.byKey(ValueKey('trace-$id')));
    await show(trace.substring(0, trace.length - 3), streaming: true);
    expect(find.byType(TraceView), findsNothing);
    expect(find.textContaining('纸桥首步依据'), findsNothing);
    await show(trace);
    expect(find.byType(TraceView), findsOneWidget);
    expect(find.text('折起'), findsNothing);
    await tap('choice-1');
    expect(find.text('纸桥首步依据'), findsNothing);
    await tap('next');
    expect(find.textContaining('猜错了'), findsOneWidget);
    expect(find.text('折起'), findsOneWidget);
    await show('$trace\n说明');
    expect(find.text('纸桥首步依据'), findsOneWidget);
    await tap('back');
    expect(find.text('纸桥首步依据'), findsNothing);
    await tap('choice-0');
    await tap('case-1');
    expect(find.text('下一步'), findsOneWidget);
    await tap('next');
    expect(find.text('纸桥第二组依据'), findsOneWidget);
    expect(find.textContaining('猜对了'), findsNothing);
    await show(trace.replaceFirst('纸桥推演', '新主题'));
    expect(find.text('新主题'), findsOneWidget);
    expect(find.text('哪边会折起？'), findsOneWidget);
    for (final bad in [
      trace.substring(0, trace.length - 3),
      trace.replaceFirst('"answer":0', '"answer":8'),
      trace.replaceFirst('{"title"', '{"version":2,"title"')
    ]) {
      await show(bad);
      expect(find.byType(TraceView), findsNothing);
      expect(find.text(traceError), findsOneWidget);
      expect(find.textContaining('纸桥首步依据'), findsNothing);
    }
  });

  testWidgets('双向边在图例和读屏里只报一次端点，保留额外的权值', (tester) async {
    const graph = '```trace\n'
        '{"title":"双向连接","kind":"graph","cases":[{"directed":true,'
        '"labels":["甲","乙"],"initial":["a","b"],'
        '"edges":[[0,1,"甲→乙"],[1,0,"3"],[1,1,"停留"]],'
        '"steps":[{"values":["a","b"],"why":"比较往返。"}]}]}\n```';
    await tester.pumpWidget(_page(
        AgentAnswer(AgentFigures(true).present(graph), streaming: false)));
    await tester.pumpAndSettle();
    expect(find.text('甲 → 乙'), findsOneWidget);
    expect(find.text('乙 → 甲  3'), findsOneWidget);
    expect(find.text('乙 → 乙  停留'), findsOneWidget);
    final edge =
        tester.widget<Semantics>(find.byKey(const ValueKey('trace-edge-0')));
    expect(edge.properties.label, '边 甲 → 乙');
  });

  test('推演不回传步骤和答案，保留前后正文与普通代码，关闭后只留文字', () {
    const response = '先说明\n$trace\n再讨论\n```dart\nprint(3);\n```';
    final turn = AgentTurn('演示我的规则')
      ..answer = response
      ..finish();
    for (final summary in [
      copyAgentAnswer(response),
      turn.toJson()['answer'],
      turn.history().last['content']
    ]) {
      expect(summary, contains('纸桥推演'));
      expect(summary, contains('print(3)'));
      for (final hidden in ['"answer"', '纸桥首步依据', '折起', '纸桥第二组依据']) {
        expect(summary, isNot(contains(hidden)));
      }
    }
    final disabled = AgentFigures(false);
    expect(disabled.present(trace), noVisualAnswer);
    expect(disabled.present(response), contains('再讨论'));
    expect(disabled.present(response), isNot(contains('纸桥推演')));
    expect(
        disabled.present(trace.substring(0, trace.length - 3), streaming: true),
        isEmpty);
  });

  const exampleBlock = r'''```figure
{@state i=4}
{@const a=[1,1,2,3,5,8]}
<card title="爬楼梯">
  <tiles values={[a]} index arcs from={[i-1,i-2]} result={i} pending={a.map((v,j)=>j).slice(i+1)}/>
  <text>第 {i} 阶有 {a[i-2]} + {a[i-1]} = {a[i]} 种走法。</text>
  <slider label="台阶" min={2} max={5} step={1} bind:value={i}/>
</card>
```''';
  final example = answerFences(exampleBlock).single;
  test('测试图解的递推来源、结果与待算格随滑杆一起变化', () {
    final initial = FigureParser().parse(example.body).evaluate();
    final slider = initial.allNodes.singleWhere((n) => n.type == 'slider');
    final next = slider.events['onChange']!(3);
    final tiles = next.allNodes.firstWhere((n) => n.type == 'tiles').props;
    expect(tiles['from'], [2, 1]);
    expect(tiles['result'], 3);
    expect(tiles['pending'], [4, 5]);
    expect(initial.state['i'], 4);
  });

  testWidgets('拖动后继续流式追加、回答结束和滚出再返回保留读数与代码块', (tester) async {
    final turn = AgentTurn('讲讲递推');
    const prefix = '先看下面的图。\n';
    const block = exampleBlock;
    final registry = proposalRegistry(() => 1);
    Future<void> show(String text, {bool finish = false}) async {
      turn.answer = splitMemory(text, streaming: !finish).$1;
      if (finish) turn.finish();
      await tester.pumpWidget(_page(AgentMessages(turn,
          retry: null,
          edit: null,
          ask: null,
          registry: registry,
          undo: (_) {},
          onResult: (_) {})));
      await tester.pump(const Duration(milliseconds: 300));
    }

    await show('$prefix```figure\n<card');
    expect(find.text('正在绘图'), findsOneWidget);
    final pos = tester.getTopLeft(find.text('先看下面的图。'));
    await show('$prefix$block');
    expect(tester.getTopLeft(find.text('先看下面的图。')), pos);
    expect(find.text('正在绘图'), findsNothing);
    final slider = find.byType(Slider);
    expect(SelectionContainer.maybeOf(tester.element(slider)), isNull);
    await tester.drag(slider, const Offset(170, 0));
    await tester.pumpAndSettle();
    const reading = '第 5 阶有 3 + 5 = 8 种走法。';
    expect(find.text(reading), findsOneWidget);
    const more = '$prefix$block\n```js\nconst x = 3;\n```\n继续';
    await show(more);
    expect(find.text('JavaScript'), findsOneWidget);
    final code = tester.widget<AgentCodeBlock>(find.byType(AgentCodeBlock));
    final view = tester.widget<FigureView>(find.byType(FigureView));
    await show('$more。');
    final end = '$more。${'\n\n下一段。' * 32}';
    await show(end, finish: true);
    expect(tester.widget(find.byType(AgentCodeBlock)), same(code));
    expect(tester.widget(find.byType(FigureView)), same(view));
    expect(find.text(reading), findsOneWidget);
    final scroll = find.byType(SingleChildScrollView).first;
    await tester.drag(scroll, const Offset(0, -800));
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(slider).dy, lessThan(0));
    await tester.drag(scroll, const Offset(0, 1000));
    await tester.pumpAndSettle();
    expect(find.text(reading), findsOneWidget);
    expect(turn.answer, end);
  });

  testWidgets('混合围栏隔离图解中的金额、反引号和星号，外部公式与未知语言正常', (tester) async {
    const raw = r'$x$ `a` **变量。**后';
    const answer = '```figure\n<text>$raw</text>\n```\n'
        r'公式 $x^2$'
        '\n~~~cpp\nint x;\n~~~\n'
        '```FooLang\n$raw\n```';
    expect(prepareAgentAnswer(answer, streaming: true), answer);
    await tester.pumpWidget(_page(const AgentAnswer(answer, streaming: false)));
    expect(find.text(raw), findsNWidgets(2));
    expect(find.text('C++'), findsOneWidget);
    expect(find.text('FooLang'), findsOneWidget);
    expect(find.byType(Math), findsOneWidget);
  });

  testWidgets('行内公式和代码里的竖线不拆散表格与末列', (tester) async {
    const answer = r'''运算 | 表达式 | 结论
--- | --- | ---
距离 | $|p-q|+|u-v|$ | 判定保留
概率 | \(P(X|Y)\) | 条件保留
代码 | `left|right` | 末列保留
转义 | `a\|b` | 仍在原列''';
    for (final streaming in [true, false]) {
      expect(prepareAgentAnswer(answer, streaming: streaming), answer);
      await tester.pumpWidget(
          _page(AgentAnswer(answer, streaming: streaming), scale: 1.4));
      expect(find.byType(Table), findsOneWidget);
      for (final label in [
        '判定保留',
        '条件保留',
        '末列保留',
        '仍在原列',
        'left|right',
        'a|b'
      ]) {
        expect(find.text(label, findRichText: true), findsOneWidget);
      }
      expect(find.byType(Math), findsNWidgets(2));
      for (final widget in tester.widgetList<Math>(find.byType(Math))) {
        expect(widget.parseError, isNull);
      }
      expect(copyAgentAnswer(answer), answer);
      expect(tester.takeException(), isNull);
    }
  });

  testWidgets('窄屏长公式只需拖动整张表，正文仍可在列内换行', (tester) async {
    const answer = r'''| 组别 | 计算过程 | 判断 |
| --- | --- | --- |
| 甲 | $|39-11|+|68-42|+|77-19|=28+26+58=112$ | 已复核 |
| 乙 | $|37-12|+|61-35|+|84-22|=25+26+62=113$ | 应保留 |''';
    await tester.pumpWidget(_page(const AgentAnswer(answer, streaming: false)));
    final table = find.byType(Table);
    final equations = find.descendant(of: table, matching: find.byType(Math));
    expect(equations, findsNWidgets(2));
    final inside =
        find.descendant(of: table, matching: find.byType(Scrollable));
    for (final s in tester.stateList<ScrollableState>(inside)) {
      expect(s.position.maxScrollExtent, lessThanOrEqualTo(.5));
    }
    expect(tester.getSize(table).width, greaterThan(320));
    final end = find.text('应保留', findRichText: true);
    await tester.dragFrom(
        tester.getTopLeft(equations.first) + const Offset(30, 6),
        const Offset(-950, 0));
    await tester.pumpAndSettle();
    expect(tester.getTopRight(end).dx, lessThanOrEqualTo(320));
    expect(tester.getTopLeft(end).dx, greaterThan(0));
    expect(tester.takeException(), isNull);

    const paragraph = '''| 备注 | 说明 |
| --- | --- |
| 甲 | 这段说明允许自然换行，避免阅读一行普通文字时需要不停地左右滑动。 |''';
    await tester
        .pumpWidget(_page(const AgentAnswer(paragraph, streaming: false)));
    expect(tester.getSize(table).width, lessThan(360));
    expect(tester.takeException(), isNull);
  });

  testWidgets('表头公式完整，表外代码不多出反斜杠', (tester) async {
    const answer = r'''| $|x|$ | $$|y|$$ |
| --- | --- |
| 比较 | 结束 |

表外 `off|stage`''';
    await tester.pumpWidget(_page(const AgentAnswer(answer, streaming: false)));
    expect(find.byType(Table), findsOneWidget);
    expect(find.byType(Math), findsNWidgets(2));
    expect(find.text('结束', findRichText: true), findsOneWidget);
    expect(
        find.textContaining('off|stage', findRichText: true), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('不配对的符号和价格不吞列，畸形表头后继续排版', (tester) async {
    const answer = r'''左 | 右 | 多一列
--- | ---
没有匹配的表头

左 | 中 | 右
--- | --- | ---
$8 | $11 | 独立金额
甲\|乙 | `x | 未闭合代码
\$x | $y | 未闭合公式

**其后正文**''';
    await tester.pumpWidget(_page(const AgentAnswer(answer, streaming: false)));
    expect(find.byType(Table), findsOneWidget);
    expect(find.byType(Math), findsNothing);
    for (final label in ['没有匹配的表头', '独立金额', '甲|乙', '未闭合代码', '未闭合公式', '其后正文']) {
      expect(find.textContaining(label, findRichText: true), findsOneWidget);
    }
    expect(tester.takeException(), isNull);
  });

  testWidgets('闭合前隐藏源码，失败和截断只显示说明，保留前后正文', (tester) async {
    for (final tail in ['\n```\n后文', '']) {
      final text = '前文\n```figure\n<unknown>隐藏</unknown>$tail';
      await tester.pumpWidget(_page(AgentAnswer(text, streaming: false)));
      expect(find.text('前文'), findsOneWidget);
      expect(find.text(figureError), findsOneWidget);
      expect(find.textContaining('隐藏'), findsNothing);
      if (tail.isNotEmpty) expect(find.text('后文'), findsOneWidget);
      expect(copyAgentAnswer(text), isNot(contains('隐藏')));
    }
  });

  testWidgets('步进、事件赋值、条件与循环、勾选和分段切换只更新图内状态', (tester) async {
    const text = r'''```figure
{@state i=2, done=false, mode="简"}
<stepper label="阶数" min={2} max={5} bind:value={i}/>
<button onClick={()=>i=2}>重置</button>
<checkbox label="完成" bind:value={done}/>
<segmented options={["简","详"]} bind:value={mode}/>
{#if done && mode=="详"}
  {#each [1,2] as x,j}<text>第{j}项共{x*i}</text>{/each}
{:else}
  <text>准备中</text>
{/if}
```''';
    await tester.pumpWidget(_page(const AgentAnswer(text, streaming: true)));
    await tester.tap(find.byTooltip('下一步'));
    await tester.pumpAndSettle();
    expect(find.text('阶数 3'), findsOneWidget);
    await tester.tap(find.text('完成'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('详'));
    await tester.pumpAndSettle();
    expect(find.text('第1项共6'), findsOneWidget);
    await tester.pumpWidget(_page(const AgentAnswer(text, streaming: false)));
    expect(find.text('阶数 3'), findsOneWidget);
    await tester.tap(find.text('重置'));
    await tester.pumpAndSettle();
    expect(find.text('第1项共4'), findsOneWidget);
  });

  testWidgets('大字号下布局、数据图、数学和基础 SVG 能在手机宽度绘制', (tester) async {
    const text = r'''```figure
<card title="演示">
  <row wrap><title>表格</title><caption>说明</caption></row>
  <table columns={["步骤","定义"]} rows={[[1,"确定目标"]]}/>
  <box><divider/><grid columns={2}><metric label="走法" value={8}/><progress value={3} max={4}/></grid></box>
  <list marker="number"><list-item title="检查">边界</list-item></list>
  <matrix values={[[1,2],[3,4]]} focus={0} pointer={2}/>
  <tree nodes={["A","B","C"]} edges={[[0,1],[0,2]]}/>
  <plot curves={[x=>x*x]}/>
  <math tex="x^2"/>
  <sequence actors={["发送方","接收方"]} messages={[[0,1,"SYN"]]}/>
  <bar_chart labels={["周一","周二"]} series={[{label:"用时",values:[1,2]}]}/>
  <bar_chart series={[{label:"甲",value:4}]}/>
  <donut_chart series={[{label:"甲",value:4},{label:"乙",value:6}]}/>
  <svg viewBox="0 0 200 80"><circle cx={40} cy={40} r={12} fill="blue"/><path d="M60 40 L150 40" stroke="green"/></svg>
  <callout title="小结">结束</callout>
</card>
```''';
    await tester.pumpWidget(
        _page(const AgentAnswer(text, streaming: false), scale: 1.6));
    await tester.pumpAndSettle();
    expect(find.text(figureError), findsNothing);
    expect(find.text('小结'), findsOneWidget);
    expect(find.byType(Math), findsOneWidget);
  });

  test('点选清单任务按目标继续，不把任务或成绩自动改成出题请求', () {
    const plan = '~~~figure\n<plan tasks={["说明材料差异","比较假设"]}/>\n~~~';
    final selected = AgentTurn('列出步骤')
      ..answer = plan
      ..finish();
    final next = selected.study!.follow(StudyIntent.next);
    for (final visual in [true, false]) {
      final guide = next.guide(visual: visual, attached: false);
      expect(guide, contains('选中的任务'));
      expect(guide, contains('错题'));
      expect(guide, isNot(contains('同类练习')));
      expect(guide, isNot(contains('quiz')));
      expect(guide, isNot(contains('出题后等用户作答')));
    }
  });

  test('同条回复中图解后有小测，追问保留最近原图，提示和关闭图解不回传图源', () {
    const chart = '~~~figure\n'
        '{@state u=4}<slider label="剂量" min={1} max={6} bind:value={u}/>'
        '<metric label="比例" value={u/6}/>\n~~~';
    const quiz = '~~~figure\n'
        '<quiz items={[["先做哪一步",["甲","乙"],1,"解析不可回放"]]}/>\n~~~';
    final source = AgentTurn('用图解释')
      ..answer = '~~~figure\n<text>更早的图</text>\n~~~\n$chart\n$quiz'
      ..finish();
    String request(StudyIntent intent, {bool enabled = true}) {
      final turn = AgentTurn('换一种画法')..study = source.study!.follow(intent);
      final context = AgentContext(
          turn: turn,
          previous: [source],
          window: 8192,
          personalAllowed: false,
          availableMemories: {},
          figures: AgentFigures(enabled),
          prompt: '助手');
      final wire = context
          .messages([turn.userMessage], [])
          .map((m) => m['content'])
          .join('\n');
      expect(wire, isNot(contains('解析不可回放')));
      expect(wire, isNot(contains('<quiz')));
      expect(wire, isNot(contains('更早的图')));
      expect(context.figures.originalInWindow, wire.contains(chart));
      expect(wire.contains('上轮有一张可继续调整的图解'), wire.contains(chart));
      return wire;
    }

    final follow = request(StudyIntent.follow);
    expect(chart.allMatches(follow), hasLength(1));
    expect(follow.indexOf(chart), greaterThan(follow.indexOf('先做哪一步')));
    expect(follow, contains('先做哪一步'));
    expect(request(StudyIntent.hint), isNot(contains('剂量')));
    expect(request(StudyIntent.follow, enabled: false),
        isNot(contains('<slider')));
    source.answer = '$chart\n$expiredAgentFigure\n$quiz';
    expect(request(StudyIntent.follow), isNot(contains('剂量')));
    source.answer = '$chart\n$quiz';
    source.steps.add(AgentStep('查活动', name: 'get_erke')..finish(true));
    expect(request(StudyIntent.follow), isNot(contains('剂量')));
  });

  testWidgets('同侧相邻标注外置时不把引线拉到另一端', (t) async {
    const source = '<plot x={[0,1]} y={[-1.2,1.2]} '
        'curves={[x=>Math.cos(20*Math.PI*x)]} '
        'marks={[[0,1,"波峰"],[0.1,1,"下一波峰"]]}/>';
    await t.pumpWidget(
        _page(const AgentAnswer('~~~figure\n$source\n~~~', streaming: false)));
    await t.pumpAndSettle();
    final d = t
        .widgetList<CustomPaint>(find.byType(CustomPaint))
        .map((w) => w.painter)
        .whereType<FigurePainter>()
        .single;
    expect(d.circles, hasLength(2));
    final first = d.labels.singleWhere((e) => e.text == '波峰').bounds;
    final next = d.labels.singleWhere((e) => e.text == '下一波峰').bounds;
    expect(first.overlaps(next), isFalse);
    expect(next.center.dx, lessThan(d.plotArea!.center.dx));
  });

  testWidgets('小于一的图解读数保留有效小数，显式精度优先', (tester) async {
    const text = '~~~figure\n'
        '<metric label="初始比例" value={0.357}/>'
        '<metric label="较小比例" value={0.00357}/>'
        '<metric label="保留两位" value={0.357} digits={2}/>\n~~~';
    await tester.pumpWidget(_page(const AgentAnswer(text, streaming: false)));
    await tester.pumpAndSettle();
    for (final value in ['0.357', '0.00357', '0.36']) {
      expect(find.text(value), findsOneWidget);
    }
  });

  test('复制保留文字和普通围栏；历史在权限过滤后只留最后一张，工具回放也精简', () {
    const literal = '````md\n```figure\n示例\n```\n````';
    const old = '```figure\n<text>原图</text>\n```';
    const latest =
        '~~~figure\r\n<card title="结论"><text>共八种</text></card>\r\n~~~';
    final before = AgentTurn('第一轮')
      ..answer = '保留正文\n$old'
      ..finish();
    final recent = AgentTurn('第二轮')
      ..answer = '$literal\n$old\n$latest'
      ..finish();
    recent.queries.add({
      'name': 'get_schedule',
      'arguments': '{}',
      'data': {'id': 1}
    });
    final hidden = AgentTurn('没有权限')
      ..answer = old
      ..sourcesKnown = false
      ..finish();
    final now = AgentTurn('继续');
    final context = AgentContext(
        turn: now,
        previous: [before, recent, hidden],
        window: 32768,
        personalAllowed: false,
        availableMemories: {},
        prompt: '提示',
        readable: {'get_schedule'});
    final messages = context.messages([now.userMessage], []);
    final wire = jsonEncode(messages);
    expect(wire, contains('tool_calls'));
    expect(wire, isNot(contains('原图')));
    expect(wire, isNot(contains('没有权限')));
    expect(messages.map((m) => m['content']),
        contains('$literal\n〔图解已省略〕\n$latest'));
    expect(before.answer, contains(old));
    expect(copyAgentAnswer(recent.answer), '$literal\n原图\n结论\n共八种');
  });

  test('工具引用只取表达式中的外部名字，含嵌套声明与流式截断', () {
    final parser = FigureParser();
    final names = <String>{};
    const source = r'''{@const copy={data_3:"data_4"}}
      <text>data_5{copy.data_3}</text>
      {#each data_1.rows as data_2}
        <text>{data_2.name} {data_1.rows.map(data_6=>data_6.score).length}</text>
      {/each}
      <text>{data_7.total}''';
    expect(parser.unresolvedNames(source, declarations: names),
        {'data_1', 'data_7'});
    expect(names, {'copy', 'data_2', 'data_6'});
    expect(() => parser.parse(source), throwsA(isA<FigureLangException>()));
  });

  testWidgets('流式图解先展示完整组件，围栏闭合后解锁，失败的更改可恢复', (tester) async {
    const prefix =
        '~~~figure\n{@state n=1}<card title="预算"><text>第 {n} 项</text>'
        '<button onClick={()=>n=n+1}>切换</button>';
    await tester.pumpWidget(
        _page(const AgentAnswer('$prefix<metric', streaming: true)));
    expect(find.text('第 1 项'), findsOneWidget);
    expect(find.text('正在绘图'), findsOneWidget);
    expect(find.text('切换').hitTestable(), findsNothing);
    expect(find.byTooltip('分享图解'), findsNothing);
    const closed = '$prefix<progress value={n} max={1}/></card>\n~~~';
    await tester.pumpWidget(_page(const AgentAnswer(closed, streaming: false)));
    await tester.tap(find.byTooltip('全屏查看图解'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('切换'));
    await tester.pumpAndSettle();
    expect(find.text('第 1 项'), findsOneWidget);
    await tester.tap(find.text('重置图解'));
    await tester.pumpAndSettle();
    expect(find.text('重置图解'), findsNothing);
    expect(find.text('第 1 项'), findsOneWidget);
    expect(find.byTooltip('退出全屏'), findsOneWidget);
  });

  testWidgets('窄列步进和横向表格在大字下保留完整按钮和末列', (tester) async {
    const source = r'''{@state i=1}
<grid columns={3} gap={24}>
  <stepper min={1} max={5} bind:value={i}/>
  <text>第 {i} 项</text>
  <text>分配时间</text>
</grid>
<table columns={["项目","已修","目标","待补"]} rows={[["活动",1,3,2]]}/>''';
    await tester.pumpWidget(_page(const FigureView(source), scale: 1.6));
    await tester.tap(find.byTooltip('下一步'));
    await tester.pumpAndSettle();
    expect(find.text('第 2 项'), findsOneWidget);
    expect(find.text('共 4 列，左右滑动查看'), findsOneWidget);
    final end = find.text('待补');
    final first = tester.getTopLeft(find.text('活动'));
    final before = tester.getTopLeft(end).dx;
    await tester.dragFrom(
        tester.getTopLeft(find.byType(Table)) + const Offset(235, 30),
        const Offset(-185, 0));
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(end).dx, lessThan(before - 60));
    expect(tester.getTopLeft(find.text('活动')), first);
  });

  testWidgets('深色窄屏大字下查看图表，首列、缺值和零值分开，翻页跟随全屏', (tester) async {
    tester.view.physicalSize =
        const Size(320, 680) * tester.view.devicePixelRatio;
    addTearDown(tester.view.resetPhysicalSize);
    tester.view.padding = FakeViewPadding(
        top: 32 * tester.view.devicePixelRatio,
        bottom: 22 * tester.view.devicePixelRatio);
    addTearDown(tester.view.resetPadding);
    final rows = [
      for (var i = 0; i < 12; i++)
        {'日期': '第$i天', '分钟': i == 1 ? null : i, '备注': '隐私'}
    ];
    final text = '~~~figure\n{@const data_1=${jsonEncode(rows)}}\n'
        '<chart type="line" title="自习变化" data={data_1} x="日期" series={["分钟"]} unit="分钟"/>\n~~~';
    await tester.pumpWidget(_page(
        SafeArea(child: AgentAnswer(text, streaming: false)),
        scale: 1.5,
        dark: true));
    await tester.pumpAndSettle();
    expect(copyAgentAnswer(text), isNot(contains('隐私')));
    await tester.tap(find.byTooltip('看表格'));
    await tester.pumpAndSettle();
    expect(find.text('日期'), findsOneWidget);
    expect(find.text('0'), findsOneWidget);
    expect(find.text('—'), findsOneWidget);
    expect(find.text('第11天'), findsNothing);
    await tester.ensureVisible(find.byTooltip('下一页'));
    await tester.tap(find.byTooltip('下一页'));
    await tester.pumpAndSettle();
    expect(find.text('第11天'), findsOneWidget);
    await tester.ensureVisible(find.byTooltip('全屏查看图解'));
    await tester.tap(find.byTooltip('全屏查看图解'));
    await tester.pumpAndSettle();
    expect(find.text('第11天'), findsOneWidget);
    expect(find.byTooltip('退出全屏'), findsOneWidget);
    expect(
        tester.getTopLeft(find.byTooltip('退出全屏')).dy, greaterThanOrEqualTo(32));
    final title = tester.getRect(find.text('图解'));
    expect(
        title.left, greaterThan(tester.getTopRight(find.byTooltip('退出全屏')).dx));
    expect(title.right, lessThan(tester.getTopLeft(find.byTooltip('横着看')).dx));
    await tester.tap(find.byTooltip('横着看'));
    await tester.pumpAndSettle();
    expect(find.text('第11天'), findsOneWidget);
    await tester.tap(find.byTooltip('竖着看'));
    await tester.pumpAndSettle();
    tester.view.physicalSize =
        const Size(680, 320) * tester.view.devicePixelRatio;
    tester.view.padding = FakeViewPadding(
        left: 44 * tester.view.devicePixelRatio,
        right: 32 * tester.view.devicePixelRatio);
    await tester.pumpAndSettle();
    expect(
        tester.getTopLeft(find.byTooltip('退出全屏')).dx, greaterThanOrEqualTo(44));
    expect(
        tester.getTopRight(find.byTooltip('分享图解')).dx, lessThanOrEqualTo(648));
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.byTooltip('退出全屏'), findsNothing);
    expect(find.text('第11天'), findsOneWidget);
    await tester.ensureVisible(find.byTooltip('看图表'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('看图表'));
    await tester.pumpAndSettle();
    expect(find.byTooltip('看表格'), findsOneWidget);
  });

  testWidgets('负值堆叠、分组、饼环合并、雷达、几何和单个极值可读', (tester) async {
    for (final (name, props) in [
      (
        '柱状图',
        'type="bar" stacked labels={["甲","乙"]} series={[{values:[1,-2]},{values:[-3,4]}]}'
      ),
      ('折线图', 'type="line" data={{项目:1e308}}'),
      (
        '面积图',
        'type="area" stacked labels={["周一","周二","周三"]} series={[{values:[1,0,-1]},{values:[2,null,5]}]}'
      ),
      ('雷达图', 'type="radar" data={{数学:90,英语:85,物理:70}}'),
      ('饼图', 'type="pie" data={{一:1,二:2,三:3,四:4,五:5,六:6,七:7,八:8}}'),
      ('环形图', 'type="donut" data={{餐饮:200,交通:120}}'),
    ]) {
      await tester.pumpWidget(_page(FigureView('<chart title="模拟数据" $props/>'),
          scale: 1.6, dark: true));
      await tester.pumpAndSettle();
      expect(find.bySemanticsLabel(RegExp('$name 模拟数据')), findsOneWidget);
      if (name == '饼图') expect(find.text('其他 3 项'), findsOneWidget);
      expect(tester.takeException(), isNull);
    }
    await tester.pumpWidget(_page(const FigureView(
        '<plane points={{A:[0,0],B:[3,0],C:[0,4]}} polygons={[["A","B","C"]]} lengths={[["B","C"]]} angles={[["B","A","C"]]}/>')));
    expect(find.text(figureError), findsNothing);
    expect(find.bySemanticsLabel(RegExp('90°')), findsOneWidget);
  });

  testWidgets('本地输入和计时联动，追问仅在用户确认后带出完整问句', (tester) async {
    final sent = <String>[];
    const source = r'''~~~figure
{@state m=80}
<input label="可用分钟" type="number" bind:value={m}/>
<text>可专注 {Math.floor((m??0)/25)} 轮</text>
<timer label="专注" minutes={25}/>
<button ask>怎么安排 {m} 分钟？</button>
~~~''';
    await tester.pumpWidget(
        _page(AgentAnswer(source, streaming: false, onAsk: sent.add)));
    await tester.enterText(find.byType(TextField), '50');
    await tester.pump();
    expect(find.text('可专注 2 轮'), findsOneWidget);
    expect(copyAgentAnswer(source), isNot(contains('50')));
    await tester.tap(find.text('开始'));
    await tester.pump(const Duration(seconds: 3));
    await tester.tap(find.text('暂停'));
    await tester.pump(const Duration(seconds: 2));
    expect(find.text('24:57'), findsOneWidget);
    await tester.tap(find.byTooltip('全屏查看图解'));
    await tester.pumpAndSettle();
    expect(find.text('24:57'), findsOneWidget);
    await tester.tap(find.text('怎么安排 50 分钟？'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(sent, isEmpty);
    await tester.tap(find.text('怎么安排 50 分钟？'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('发送追问'));
    await tester.pumpAndSettle();
    expect(sent, ['怎么安排 50 分钟？']);
    expect(find.byTooltip('退出全屏'), findsNothing);
    await tester.pumpWidget(_page(const AgentAnswer(source, streaming: false)));
    await tester.tap(find.text('怎么安排 50 分钟？'));
    await tester.pumpAndSettle();
    expect(find.text('发送追问'), findsNothing);
  });

  testWidgets('模型测验仅就当前题确认追问，提示不带解析，回练沿用原题号', (tester) async {
    const answer = '''~~~figure
{@const data_1_get_erke=[{secret:"隐藏资料"}]}
<quiz items={[["首题内容",["赤","橙"],0,"首题解析"],["第二题内容",["蓝","绿"],1,"第二题解析"]]}/>
~~~
~~~figure
<plan tasks={["复习颜色对比","辨认相邻色"]}/>
~~~''';
    final progress = <String, List<int>>{};
    final sent = <String>[];
    Widget page(bool streaming) => _page(
        StudyProgress(progress, () {},
            child: AgentAnswer(answer, streaming: streaming, onAsk: sent.add)),
        scale: 1.6,
        dark: true);
    Future<void> press(String name) => _activate(tester, find.text(name));
    Future<void> choose(int index) =>
        _activate(tester, find.byKey(ValueKey('lesson-option-$index')));
    await tester.pumpWidget(page(true));
    expect(find.text('给我提示'), findsNothing);
    await tester.pumpWidget(page(false));
    await choose(0);
    await press('下一题');
    await press('给我提示');
    expect(sent, isEmpty);
    await press('取消');
    expect(sent, isEmpty);
    await press('给我提示');
    await press('发送追问');
    final hint = sent.single;
    expect(hint, contains('第 2 题'));
    expect(hint, contains('第二题内容'));
    expect(hint, contains('蓝'));
    expect(hint, contains('绿'));
    expect(hint, isNot(contains('我的选择')));
    await choose(0);
    expect(find.text('第二题解析'), findsOneWidget);
    await press('追问本题');
    await press('发送追问');
    expect(sent.last, contains('第二题内容'));
    expect(sent.last, contains('我的选择是 A'));
    await press('查看成绩');
    await press('回练错题');
    await press('给我提示');
    await press('发送追问');
    expect(sent.last, hint);
    await choose(1);
    await press('查看成绩');
    expect(find.text('本轮回练答对 1 / 1 题'), findsOneWidget);
    expect(find.textContaining('题需要复习'), findsNothing);
    expect(find.textContaining('首轮答错了第'), findsOneWidget);
    await press('带成绩继续下一课');
    await press('发送追问');
    expect(sent.last, contains('首轮答对 1/2'));
    expect(sent.last, contains('第二题内容'));
    expect(progress.values.single, [1]);
    await _activate(tester, find.byTooltip('学习第 2 项'));
    await press('发送追问');
    expect(sent.last, contains('辨认相邻色'));
    expect(find.text('冲刺清单 · 已完成 0/2'), findsOneWidget);
    for (final hidden in ['首题内容', '解析', '隐藏资料', '复习颜色对比']) {
      expect(sent.join(), isNot(contains(hidden)));
    }
    expect(tester.takeException(), isNull);
  });

  testWidgets('同轮重复题组各自记分，图解参数更新后按内容恢复对应测验与清单', (tester) async {
    const quiz = '<quiz items={[["方向",["左","右"],s,"结合参照位置判断"]]}/>';
    const answer = '''~~~figure
{@state s=0}{@state t=0}
<button onClick={()=>s=1-s}>换组</button>
<button onClick={()=>t=t+1}>调图</button>
<text>已调 {t} 次</text>
$quiz
$quiz
<plan tasks={[s==0?"阅读甲":"阅读乙"]}/>
~~~''';
    final progress = <String, List<int>>{};
    final saves = <int>[];
    Widget page() =>
        _page(StudyProgress(progress, () => saves.add(progress.length),
            child: const AgentAnswer(answer, streaming: false)));
    Future<void> press(String label) => _activate(tester, find.text(label));
    await tester.pumpWidget(page());
    await _activate(
        tester, find.byKey(const ValueKey('lesson-option-0')).first);
    await press('调图');
    expect(find.text('回答正确'), findsOneWidget);
    expect(find.text('已答 0 / 1 题'), findsOneWidget);
    await _activate(tester, find.byKey(const ValueKey('lesson-option-1')).last);
    await press('阅读甲');
    expect(saves, [1, 2, 3]);
    await press('换组');
    expect(find.text('已答 0 / 1 题'), findsNWidgets(2));
    expect(find.text('阅读乙'), findsOneWidget);
    expect(find.text('冲刺清单 · 已完成 0/1'), findsOneWidget);
    await _activate(tester, find.byKey(const ValueKey('lesson-option-1')).last);
    expect(find.text('回答正确'), findsOneWidget);
    await press('换组');
    expect(find.text('首次答对 1 / 1 题'), findsOneWidget);
    expect(find.text('首次答对 0 / 1 题'), findsOneWidget);
    expect(find.text('冲刺清单 · 已完成 1/1'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    await tester.pumpWidget(page());
    expect(find.text('首次答对 0 / 1 题'), findsOneWidget);
    expect(saves, [1, 2, 3, 4]);
    expect(progress.keys.join(), isNot(contains('方向')));
    expect(find.text('首次答对 1 / 1 题'), findsOneWidget);
  });

  testWidgets('旧位置进度只在原轮次静态题组认领一次，换题和异常记录不串分', (tester) async {
    final old = <String, List<int>>{
      '0//0': [0],
      '0//1': [0],
      '0//2': [9]
    };
    Widget page(String subject) =>
        _page(StudyProgress(old, () {}, child: AgentAnswer('''~~~figure
<quiz items={[["$subject的题目",["甲","乙"],1,"理由"]]}/>
<plan tasks={["学习$subject"]}/>
<plan tasks={["检查错误记录"]}/>
~~~''', streaming: false)));
    await tester.pumpWidget(page('写作'));
    expect(find.text('首次答对 0 / 1 题'), findsOneWidget);
    expect(find.text('冲刺清单 · 已完成 1/1'), findsOneWidget);
    expect(find.text('冲刺清单 · 已完成 0/1'), findsOneWidget);
    await tester.pumpWidget(page('阅读'));
    expect(find.text('已答 0 / 1 题'), findsOneWidget);
    expect(find.text('冲刺清单 · 已完成 0/1'), findsNWidgets(2));
    expect(find.text('给我提示'), findsNothing);
    expect(find.text('回练错题'), findsNothing);
    await _activate(tester, find.byKey(const ValueKey('lesson-option-1')));
    await _activate(tester, find.text('查看成绩'));
    expect(find.text('首次答对 1 / 1 题'), findsOneWidget);
    expect(find.text('回练错题'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('日期按闰年计算，未附照片只给占位，空表不生成虚假行', (tester) async {
    const source = r'''{@state d="2024-02-28"}
<date label="开课" bind:value={d} min="2024-02-28" max="2024-03-01"/>
<text>还剩 {(Date.parse("2024-03-01")-Date.parse(d))/86400000} 天</text>
<carousel><image index={1} alt="附件"/><image index={2}/></carousel>
<table columns={["项目"]} rows={[]}/>''';
    await tester.pumpWidget(_page(const FigureView(source), scale: 1.4));
    expect(find.text('还剩 2 天'), findsOneWidget);
    expect(find.text('本轮没有第 1 张照片'), findsOneWidget);
    expect(find.text('暂无记录'), findsOneWidget);
    await tester.tap(find.text('开课  2024-02-28'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('29'));
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();
    expect(find.text('还剩 1 天'), findsOneWidget);
  });

  testWidgets('工具图只复制选列，分享需确认且仅传 PNG，追问只发问句，换会话关全屏', (tester) async {
    const head =
        '~~~figure\n{@const data_1_get_erke={"rows":[{"类别":"实践","已修":2,"备注":"HIDDEN_COLUMN"}]}}\n';
    const chart = '<chart data={data_1_get_erke.rows} x="类别" series={["已修"]}/>';
    const source = '$head$chart\n<button ask>还差多少学分？</button>\n~~~';
    final sent = <String>[];
    final shared = <MethodCall>[];
    final directory = Directory('build').createTempSync('agent-share-test-');
    const paths = MethodChannel('plugins.flutter.io/path_provider');
    const share = MethodChannel('dev.fluttercommunity.plus/share');
    final messenger = tester.binding.defaultBinaryMessenger;
    addTearDown(() {
      messenger.setMockMethodCallHandler(share, null);
      messenger.setMockMethodCallHandler(paths, null);
      directory.deleteSync(recursive: true);
    });
    messenger.setMockMethodCallHandler(
        paths, (_) async => directory.absolute.path);
    List<int>? png;
    messenger.setMockMethodCallHandler(share, (call) async {
      shared.add(call);
      final path = (call.arguments['paths'] as List).single as String;
      png = File(path).readAsBytesSync();
      return '';
    });
    Future<void> waitUntil(bool Function() done) async {
      for (var i = 0; i < 100 && !done(); i++) {
        await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 10)));
        await tester.pump(const Duration(milliseconds: 30));
      }
      await tester.pumpAndSettle();
    }

    for (final broken in ['$head<unknown/>\n~~~', '$head<chart']) {
      await tester.pumpWidget(_page(AgentAnswer(broken, streaming: false)));
      expect(find.text(figureError), findsOneWidget);
      expect(copyAgentAnswer(broken), figureError);
      expect(find.byTooltip('分享图解'), findsNothing);
    }

    await tester.pumpWidget(
        _page(AgentAnswer(source, streaming: false, onAsk: sent.add)));
    expect(copyAgentAnswer(source), contains('实践'));
    expect(copyAgentAnswer(source), isNot(contains('HIDDEN_COLUMN')));
    expect(
        copyAgentAnswer(
            '$head<card title={data_1_get_erke.rows}><text>说明</text></card>\n~~~'),
        '说明');
    await tester.tap(find.byTooltip('全屏查看图解'));
    await tester.pumpAndSettle();
    expect(find.textContaining('HIDDEN_COLUMN'), findsNothing);
    await tester.tap(find.byTooltip('分享图解'));
    await tester.tap(find.byTooltip('分享图解'));
    await tester.pump();
    await waitUntil(() => find.text('继续分享').evaluate().isNotEmpty);
    expect(shared, isEmpty);
    expect(find.text('继续分享'), findsOneWidget);
    final preview = tester.widget<Image>(find.byType(Image));
    final displayed = (preview.image as MemoryImage).bytes;
    expect(displayed.take(8), [137, 80, 78, 71, 13, 10, 26, 10]);
    await tester.tap(find.text('继续分享'));
    await tester.pump();
    await waitUntil(() =>
        shared.isNotEmpty &&
        directory.listSync().isEmpty &&
        find.text('还差多少学分？').hitTestable().evaluate().isNotEmpty);
    expect(shared.single.method, 'shareFiles');
    expect(shared.single.arguments['mimeTypes'], ['image/png']);
    expect(
        shared.single.arguments.toString(), isNot(contains('HIDDEN_COLUMN')));
    expect(png, displayed);
    expect(directory.listSync(), isEmpty);
    await tester.tap(find.text('还差多少学分？'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('发送追问'));
    await tester.pumpAndSettle();
    expect(sent, ['还差多少学分？']);
    await tester.tap(find.byTooltip('全屏查看图解'));
    await tester.pumpAndSettle();
    await tester.pumpWidget(_page(const SizedBox()));
    await tester.pumpAndSettle();
    expect(find.byTooltip('退出全屏'), findsNothing);
    expect(find.text('还差多少学分？'), findsNothing);

    // 用本次渲染的 PNG 作本轮照片，核对同一图解回放时不能沿用上一轮图像。
    const photo = '~~~figure\n<image index={1} alt="示意"/>\n~~~';
    await tester.pumpWidget(
        _page(AgentAnswer(photo, streaming: false, images: [displayed])));
    await waitUntil(() => find.byType(RawImage).evaluate().isNotEmpty);
    expect(tester.widget<RawImage>(find.byType(RawImage)).image, isNotNull);
    await tester.pumpWidget(_page(const AgentAnswer(photo, streaming: false)));
    expect(find.text('本轮没有第 1 张照片'), findsOneWidget);
    expect(find.byType(RawImage), findsNothing);
    await tester.pumpWidget(
        _page(AgentAnswer(photo, streaming: false, images: [Uint8List(4)])));
    await waitUntil(() => find.text('照片无法显示').evaluate().isNotEmpty);
    expect(find.text('照片无法显示'), findsOneWidget);
  });

  testWidgets('功放滑到零输出及恢复默认，输入功率等于输出和损耗之和', (tester) async {
    await tester.pumpWidget(_page(const LessonLab('power')));
    expect(find.text('80%'), findsOneWidget);
    expect(find.text('2 W'), findsOneWidget);
    final slider = find.byKey(const ValueKey('power-out'));
    await tester.drag(slider, const Offset(-190, 0));
    await tester.pumpAndSettle();
    expect(find.text('0%'), findsOneWidget);
    expect(find.text('10 W'), findsOneWidget);
    await tester.tap(find.text('恢复默认'));
    await tester.pumpAndSettle();
    expect(find.text('80%'), findsOneWidget);
  });

  testWidgets('教学实验在深色窄屏大字下按输入重算，保留有效结果并拒绝越界值', (tester) async {
    Future<void> edit(String name, String value) async {
      final input = find.byKey(ValueKey('$name-input'));
      await tester.ensureVisible(input);
      await tester.pumpAndSettle();
      await tester.enterText(input, value);
      await tester.pump();
    }

    for (final (kind, initial, changes, results) in [
      (
        'am',
        ['50%', '15 V', '5 V'],
        {'am-m': '0.625'},
        ['62.5%', '16.25 V', '3.75 V']
      ),
      ('fm', ['5', '180 kHz'], {'fm-df': '60', 'fm-f': '10'}, ['6', '140 kHz']),
      (
        'lc',
        ['35.59 MHz', '22.36 kΩ', '355.9 kHz'],
        {'lc-l': '4', 'lc-c': '80', 'lc-q': '50'},
        ['8.9 MHz', '11.18 kΩ', '177.9 kHz']
      ),
    ]) {
      await tester.pumpWidget(_page(LessonLab(kind), dark: true, scale: 1.6));
      for (final value in initial) {
        expect(find.text(value), findsOneWidget);
      }
      for (final change in changes.entries) {
        await edit(change.key, change.value);
      }
      for (final value in results) {
        expect(find.text(value), findsOneWidget);
      }
      if (kind == 'am') {
        expect(find.textContaining('两个边频各 3.125 V'), findsOneWidget);
        await edit('am-m', '1.2');
        expect(find.textContaining('发生过调制'), findsOneWidget);
        expect(find.text('0 V'), findsOneWidget);
      }
      if (kind == 'lc') {
        await edit('lc-q', '0');
        expect(find.textContaining('仍按 50 计算'), findsOneWidget);
        expect(find.text('177.9 kHz'), findsOneWidget);
        await edit('lc-q', '100');
        expect(find.textContaining('仍按'), findsNothing);
        expect(find.text('89 kHz'), findsOneWidget);
      }
      expect(tester.takeException(), isNull);
    }
  });

  testWidgets('大字实验的分享图保留当前参数与单位，隐藏操作控件，返回后可重置', (tester) async {
    Widget page({bool export = false}) =>
        _page(TickerMode(enabled: !export, child: const LessonLab('lc')),
            scale: 1.8);
    await tester.pumpWidget(page());
    final input = find.byKey(const ValueKey('lc-l-input'));
    await tester.ensureVisible(input);
    await tester.enterText(input, '4');
    await tester.pumpAndSettle();
    await tester.pumpWidget(page(export: true));
    expect(find.text('电感 L = 4 μH'), findsOneWidget);
    expect(find.text('品质因数 Q = 100'), findsOneWidget);
    expect(find.byType(TextField), findsNothing);
    expect(find.byType(Slider), findsNothing);
    expect(find.byTooltip('恢复默认'), findsNothing);
    await tester.pumpWidget(page());
    final reset = find.byTooltip('恢复默认');
    await tester.ensureVisible(reset);
    await tester.pumpAndSettle();
    await tester.tap(reset);
    await tester.pumpAndSettle();
    expect(find.text('35.59 MHz'), findsOneWidget);
    expect(tester.widget<TextField>(input).controller!.text, '1');
    expect(tester.takeException(), isNull);
  });

  for (final (reason, source) in [
    ('错误闰日', '<text>{Date.parse("2025-02-29")}</text>'),
    ('访问系统时间', '<text>{Date.now()}</text>'),
    ('半角控制符', '<button ask>为什么\n操作？</button>'),
    ('外链图片', '<image src="https://example.invalid/a.png"/>'),
    ('文件图片', '<image src="file:///private"/>'),
    ('非正计时', '<timer seconds={0}/>'),
    ('表格意外绑定整条记录', '<table columns={["课程"]} rows={[[{名称:"数学",备注:"私密"}]]}/>'),
    ('滑杆刻度意外绑定整条记录', '<slider value={1} marks={[{label:{备注:"私密"}}]}/>'),
    ('意外把整条记录作为文本', '<text value={{名称:"数学",备注:"私密"}}/>'),
    ('缺值雷达图', '<chart type="radar" data={{甲:1,乙:2,丙:null}}/>'),
    ('空饼图', '<chart type="pie" data={{甲:0}}/>'),
    ('错列', '<chart data={[{天:"周一",分数:32}]} x="天" series={["未知"]}/>'),
    ('超量柱图', '<chart data={Array.from({length:61},(_,i)=>({x:i,y:1}))}/>'),
    ('节点数', '<divider/>' * 601),
    ('求值步数', '<text>{Array.from({length:100001}).length}</text>'),
    ('嵌套深度', '${'<box>' * 65}内容${'</box>' * 65}'),
    ('宿主对象', '<text>{window.location}</text>'),
    ('无效下标', '<tiles values={[[1]]} pointer={2}/>'),
    ('无效图元', '<svg><button>提交</button></svg>'),
    ('非法数值', '<slider value={1/0}/>'),
    ('追问未说明问题', '<button ask>操作</button>'),
    ('未知属性', '<button submit>操作</button>'),
  ]) {
    test('拒绝$reason', () {
      expect(() => FigureParser().parse(source).evaluate(),
          throwsA(isA<FigureLangException>()));
    });
  }
}
