import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shenliyuan/features/agent/agent_answer.dart';
import 'package:shenliyuan/features/agent/agent_surface.dart';
import 'package:shenliyuan/features/agent/figure/language.dart';

Widget _page(String source,
        {double scale = 1, bool dark = false, ValueChanged<String>? onAsk}) =>
    MaterialApp(
      theme: dark ? ThemeData.dark() : ThemeData.light(),
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context).copyWith(
            textScaler: TextScaler.linear(scale), disableAnimations: true),
        child: child!,
      ),
      home: Builder(
        builder: (context) => Theme(
          data: agentTheme(context),
          child: Scaffold(
            body: SingleChildScrollView(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: AgentAnswer('~~~figure\n$source\n~~~',
                  streaming: false, onAsk: onAsk),
            ),
          ),
        ),
      ),
    );

void main() {
  final fields = find.byType(TextField);
  final edits = find.byType(EditableText);
  setUp(() {
    final view =
        TestWidgetsFlutterBinding.instance.platformDispatcher.views.first;
    view.devicePixelRatio = 1;
    view.physicalSize = const Size(320, 640);
    addTearDown(view.resetPhysicalSize);
    addTearDown(view.resetDevicePixelRatio);
    addTearDown(view.resetViewInsets);
  });

  for (final (size, scale, keyboard, stacked) in [
    (const Size(386, 754), 1.0, 285.0, false),
    (const Size(320, 640), 1.6, 255.0, false),
    (const Size(386, 754), 1.0, 285.0, true),
  ]) {
    testWidgets('改数时保留键盘上方的联动读数 $size ×$scale ${stacked ? '双输入' : '单输入'}',
        (t) async {
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = size;
      addTearDown(t.view.resetPhysicalSize);
      addTearDown(t.view.resetDevicePixelRatio);
      addTearDown(t.view.resetViewInsets);
      final source = '''
{@state v=34,w=4}
<card title="测量">
<input type="number" label="边长" bind:value={v}/>
${stacked ? '<input type="number" label="数量" bind:value={w}/>' : ''}
<metric label="总长度" value={v*w} unit="cm"/>
</card>''';
      const viewport = ValueKey('reading');
      await t.pumpWidget(MaterialApp(
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: TextScaler.linear(scale)),
          child: child!,
        ),
        home: Scaffold(
          body: Column(children: [
            const SizedBox(height: 80),
            Expanded(
                child: SingleChildScrollView(
              key: viewport,
              padding: const EdgeInsets.all(16),
              child: Column(children: [
                const SizedBox(height: 238),
                AgentAnswer('~~~figure\n$source\n~~~', streaming: false),
                const SizedBox(height: 480),
              ]),
            )),
            const SizedBox(height: 92),
          ]),
        ),
      ));
      await t.pumpAndSettle();
      final input = find.byType(TextField).first;
      await t.tap(input);
      await t.pumpAndSettle();
      t.view.viewInsets = FakeViewPadding(bottom: keyboard);
      await t.pumpAndSettle();
      await t.enterText(input, '78');
      await t.pumpAndSettle();
      final clip = t.getRect(find.byKey(viewport));
      final value = find.textContaining('312', findRichText: true);
      expect(value, findsOneWidget);
      expect(t.getTopLeft(find.text('边长')).dy, greaterThanOrEqualTo(clip.top));
      expect(t.getTopLeft(input).dy, greaterThanOrEqualTo(clip.top));
      expect(t.getBottomLeft(input).dy, lessThanOrEqualTo(clip.bottom));
      expect(t.getBottomLeft(value).dy, lessThanOrEqualTo(clip.bottom));
      expect(
          t
              .widget<EditableText>(find.byType(EditableText).first)
              .focusNode
              .hasFocus,
          isTrue);
      expect(t.takeException(), isNull);
    });
  }

  testWidgets('首次点按预填数字可直接替换，之后能单独定位光标', (t) async {
    const source = '''
{@state a=137,b=8.25}
<input type="number" label="长度" bind:value={a}/>
<input type="number" label="宽度" bind:value={b}/>
<text>合计 {a+b}</text>
''';
    await t.pumpWidget(_page(source));
    final inputs = find.byType(TextField);
    expect(inputs, findsNWidgets(2));
    Future<TextEditingController> focus(int i) async {
      await t.tap(inputs.at(i));
      await t.pumpAndSettle();
      return t.widget<TextField>(inputs.at(i)).controller!;
    }

    final a = await focus(0);
    expect(a.selection.textInside(a.text), '137');
    t.testTextInput.updateEditingValue(
      a.value.replaced(a.selection, '2').copyWith(
            selection: const TextSelection.collapsed(offset: 1),
          ),
    );
    await t.pump();
    expect(a.text, '2');
    expect(find.textContaining('合计 10.25', findRichText: true), findsOneWidget);
    final b = await focus(1);
    expect(b.selection.textInside(b.text), '8.25');
    await t.pump(const Duration(milliseconds: 600));
    await focus(1);
    expect(b.selection.isCollapsed, isTrue);
    await t.pump(const Duration(milliseconds: 650));
    await focus(0);
    await t.pump(const Duration(milliseconds: 650));
    final editable = t
        .state<EditableTextState>(find.byType(EditableText).last)
        .renderEditable;
    final second =
        editable.getLocalRectForCaret(const TextPosition(offset: 2)).center;
    await t.tapAt(editable.localToGlobal(second));
    await t.pumpAndSettle();
    expect(b.selection.isCollapsed, isTrue);
    expect(b.selection.extentOffset, 2);
    t.testTextInput.updateEditingValue(b.value
        .replaced(b.selection, '6')
        .copyWith(selection: const TextSelection.collapsed(offset: 3)));
    await t.pump();
    expect(b.text, '8.625');
    expect(
        find.textContaining('合计 10.625', findRichText: true), findsOneWidget);
    expect(a.text, '2');
    expect(t.takeException(), isNull);
  });

  testWidgets('图解开头的整行声明沿用受限求值，试算仍能更新', (t) async {
    const source = r'''
@state weight=3,rate=4
@const valid=weight!=null && weight>0
@const total=valid?weight*rate:0
<card title="用量估算">
<input label="用量" type="number" bind:value={weight}/>
{#if valid}<text>应付 {total}</text>{:else}<text>重新输入</text>{/if}
</card>''';
    await t.pumpWidget(_page(source));
    expect(find.text('应付 12'), findsOneWidget);
    expect(find.textContaining('@state'), findsNothing);
    await t.enterText(fields.first, '6');
    await t.pump();
    expect(find.text('应付 24'), findsOneWidget);
    await t.enterText(fields.first, '');
    await t.pump();
    expect(find.text('重新输入'), findsOneWidget);
    expect(t.takeException(), isNull);
  });

  test('整行声明不更改普通标签文字，也不放宽语法或重复命名检查', () {
    final parser = FigureParser();
    const plain = '<text>@state p=3</text>';
    expect(parser.parse(plain).evaluate().nodes.single.text, '@state p=3');
    const sample =
        '  @state rate=3  \r\n @const low=rate<4\r\n<text>{low?"小":"大"}</text>';
    expect(parser.parse(sample).evaluate().nodes.single.text, '小');
    expect(parser.unresolvedNames(sample), isEmpty);
    for (final input in [
      '@state x=3',
      '@const x=3\n@state x=4\n<text>{x}</text>',
      '@state z=4; junk\n<text>{z}</text>',
      '@const y=4\n<slider bind:value={y}/>',
      '@const a=3 b=5\n<text>{a}</text>',
      '@state v=4\n@const f=missing+3\n<text>{f}</text>',
    ]) {
      expect(() => parser.parse(input).evaluate(),
          throwsA(isA<FigureLangException>()),
          reason: input);
    }
  });

  testWidgets('两个数值连续试算，清空、越界后能恢复，编辑不自动发送', (t) async {
    const source = r'''
{@state d=21000}{@state f=6}
<row>
<input type="number" label="距离" unit="km" bind:value={d}/>
<input type="number" label="频率" unit="GHz" bind:value={f}/>
</row>
{#if (d??0)>0 && (f??0)>0}
<metric label="试算值" value={92.44+20*Math.log10(d*f)} digits={3}/>
{:else}<text>请填写两个正数</text>{/if}
''';
    final sent = <String>[];
    await t.pumpWidget(_page(source, onAsk: sent.add));
    expect(find.text('194.447'), findsOneWidget);
    for (final (index, raw, expected) in [
      (0, '21000.', '194.447'),
      (0, '21000.5', '194.448'),
      (1, '', '请填写两个正数'),
      (1, '-2', '请填写两个正数'),
      (1, '6.25', '194.802'),
    ]) {
      await t.enterText(fields.at(index), raw);
      await t.pump();
      expect(t.widget<EditableText>(edits.at(index)).controller.text, raw);
      expect(find.text(expected), findsOneWidget);
    }
    expect(sent, isEmpty);
    expect(t.takeException(), isNull);
  });

  testWidgets('极小值可回读，负号、末尾小数点和空值不中断输入', (t) async {
    await t.pumpWidget(_page(r'''
{@state v=0.000000125}
<input type="number" label="偏移量" bind:value={v}/>
<text>{v==null?"待填写":v*2}</text>
'''));
    final edit = t.widget<EditableText>(edits);
    expect(num.parse(edit.controller.text), 0.000000125);
    expect(edit.keyboardType,
        const TextInputType.numberWithOptions(signed: true, decimal: true));
    await t.tap(fields);
    await t.pumpAndSettle();
    for (final (raw, expected) in [
      ('-', '待填写'),
      ('-2.', '-4'),
      ('-2.5', '-5'),
      ('', '待填写'),
      ('.75', '1.5')
    ]) {
      t.testTextInput.enterText(raw);
      await t.pump();
      expect(find.text(expected), findsOneWidget);
      expect(edit.controller.text, raw);
      expect(edit.focusNode.hasFocus, isTrue);
    }
    await t.tap(find.text('1.5'));
    await t.pumpAndSettle();
    expect(edit.focusNode.hasFocus, isFalse);
  });

  for (final tag in ['row', 'grid']) {
    testWidgets('$tag 窄屏大字换行，键盘打开和改字号仍可续输小数', (t) async {
      final source = '''
{@state a=1}{@state b=2}
<$tag>
<input type="number" label="上期用量" unit="千瓦时" bind:value={a}/>
<input type="number" label="本期用量" unit="千瓦时" bind:value={b}/>
</$tag>
<text>增量 {(b??0)-(a??0)}</text>
''';
      await t.pumpWidget(_page(source, scale: 1.8, dark: tag == 'grid'));
      await t.pumpAndSettle();
      expect(t.getSize(edits.first).width, greaterThan(120));
      expect(t.getTopLeft(fields.last).dy,
          greaterThan(t.getBottomLeft(fields.first).dy));
      await t.tap(fields.last);
      await t.pumpAndSettle();
      t.view.viewInsets = const FakeViewPadding(bottom: 280);
      await t.pumpAndSettle();
      expect(fields.last.hitTestable(), findsOneWidget);
      t.testTextInput.enterText('15.');
      await t.pump();
      await t.pumpWidget(_page(source, scale: .9, dark: tag == 'grid'));
      await t.pumpAndSettle();
      expect(t.getTopLeft(fields.first).dy, t.getTopLeft(fields.last).dy);
      final edit = t.widget<EditableText>(edits.last);
      expect(edit.focusNode.hasFocus, isTrue);
      expect(edit.controller.text, '15.');
      expect(
          edit.controller.selection, const TextSelection.collapsed(offset: 3));
      t.testTextInput.enterText('15.5');
      await t.pump();
      expect(find.text('增量 14.5'), findsOneWidget);
      expect(t.takeException(), isNull);
    });
  }
}
