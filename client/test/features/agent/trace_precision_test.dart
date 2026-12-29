import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shenliyuan/features/agent/agent_answer.dart';
import 'package:shenliyuan/features/agent/agent_figures.dart';
import 'package:shenliyuan/features/agent/agent_surface.dart';
import 'package:shenliyuan/features/agent/figure/blocks.dart';
import 'package:shenliyuan/features/agent/trace_lesson.dart';
import 'package:shenliyuan/features/agent/trace_view.dart';

// 保留原始 JSON 数字，避免测试数据在进入解析器之前就已舍入。
String _trace(String before, String after) =>
    '{"title":"逐位进一","kind":"array","initial":[$before],'
    '"steps":[{"values":[$after],"why":"隐藏解析"}]}';

String _present(String source) => summarizeTraces('~~~trace\n$source\n~~~');

void main() {
  const a = '9223372036854775808', b = '9223372036854775809';

  test('相邻大整数不能被静默合并为同一帧', () {
    expect(TraceLesson.parse(_trace(a, b)), isNull);
  });

  testWidgets('超限数字仅影响当前推演，原位重试和复制不泄露帧数据', (tester) async {
    final block = '~~~trace\n${_trace(a, b)}\n~~~';
    final valid = '~~~trace\n${_trace('"$a"', '"$b"')}\n~~~';
    Future<void> show(String text, {bool streaming = false}) async {
      final shown = AgentFigures(true).present(text, streaming: streaming);
      await tester.pumpWidget(MaterialApp(
          home: Builder(
              builder: (context) => Theme(
                  data: agentTheme(context),
                  child: Scaffold(
                      body: SizedBox(
                          width: 320,
                          child: SingleChildScrollView(
                              child: AgentAnswer(shown,
                                  streaming: streaming))))))));
      await tester.pumpAndSettle();
    }

    await show(block.substring(0, block.length - 3), streaming: true);
    expect(find.byType(TraceView), findsNothing);
    expect(find.textContaining('精度'), findsNothing);
    await show('前言\n$block\n后记\n$valid');
    expect(find.byType(TraceView), findsOneWidget);
    expect(find.textContaining('精度'), findsOneWidget);
    expect(find.textContaining('字符串'), findsOneWidget);
    expect(find.textContaining('隐藏解析'), findsNothing);
    final copied = copyAgentAnswer('前言\n$block\n后记\n$valid');
    expect(copied, startsWith('前言\n'));
    expect(copied, contains('精度'));
    expect(copied, contains('后记\n〔互动推演'));
    expect(copied, isNot(contains('隐藏解析')));
    expect(copied, isNot(contains(a)));
    await show('前言\n$valid');
    expect(find.textContaining('精度'), findsNothing);
    expect(find.byType(TraceView), findsOneWidget);
    await show('前言\n$block');
    expect(find.textContaining('精度'), findsOneWidget);
    expect(find.byType(TraceView), findsNothing);
  });

  test('负数、科学记数、下溢和精度不足的小数也不能改变题面', () {
    for (final token in [
      '-9223372036854775809',
      '9.007199254740993e15',
      '-9007199254740993.0',
      '1.234567890123456789E+2',
      '1e-999',
      '1e999',
    ]) {
      final source = _trace('0', token);
      expect(TraceLesson.parse(source), isNull, reason: token);
      expect(_present(source), contains('字符串'), reason: token);
    }
  });

  test('残缺结构或非法下标无法通过改写数字字符串修复，仍提示数据不完整', () {
    final source = _trace(a, b);
    for (final invalid in [
      source.substring(0, source.length - 1),
      source.replaceFirst('"why"', '"active":[$a],"why"'),
      _trace('01', '0'),
      source.replaceFirst('{', '{'.padRight(32769)),
    ]) {
      expect(TraceLesson.parse(invalid), isNull);
      expect(_present(invalid), traceError);
    }
  });

  test('后续组别的边权或选项中有超限数字时整段降级', () {
    for (final (edges, quiz) in [
      ('[[0,0,$b]]', ''),
      ('[]', '"ask":"猜一猜","choices":[0,$b],"answer":1,'),
    ]) {
      final source = '{"kind":"graph","title":"计数","cases":['
          '{"name":"甲","initial":[1],"edges":[],'
          '"steps":[{"values":[2],"why":"加一"}]},'
          '{"name":"乙","initial":[1],"edges":$edges,'
          '"steps":[{$quiz"values":[3],"why":"加二"}]}]}';
      expect(TraceLesson.parse(source), isNull, reason: source);
      expect(TraceLesson.parse(source.replaceAll(b, '"$b"')), isNotNull);
    }
  });

  test('带引号的大数保留每一位，揭晓、变化高亮与回退一致', () {
    final source = _trace(
      '"$a"',
      '"$b"',
    ).replaceFirst('隐藏解析', r'引号 \"9223372036854775809\" 和反斜线 \\1e999');
    final player = TracePlayer(TraceLesson.parse(source)!);
    expect(player.values, [a]);
    player.advance();
    expect(player.values, [b]);
    expect(player.revealed!.active, [0]);
    expect(player.revealed!.why, r'引号 "9223372036854775809" 和反斜线 \1e999');
    player.back();
    expect(player.values, [a]);
  });

  test('保留当前平台的整数精度和普通小数、指数写法', () {
    final pair = TraceLesson.parse(
      _trace('-9223372036854775808', '9223372036854775807'),
    );
    if (identical(1, 1.0)) {
      expect(pair, isNull);
    } else {
      final player = TracePlayer(pair!);
      expect(player.values, ['-9223372036854775808']);
      player.advance();
      expect(player.values, ['9223372036854775807']);
    }
    for (final token in [
      '9007199254740991',
      '-9007199254740991',
      '0.1',
      '-12.500',
      '1.25e+3',
      '-1.200E+003',
      '1e20',
      '2E-8',
      '0e-999',
    ]) {
      final lesson = TraceLesson.parse(_trace(token, '0'))!;
      expect(lesson.cases.single.initial.single, num.parse(token).toString());
    }
  });
}
