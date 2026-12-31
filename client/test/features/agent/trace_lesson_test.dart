import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shenliyuan/features/agent/agent_surface.dart';
import 'package:shenliyuan/features/agent/trace_lesson.dart';
import 'package:shenliyuan/features/agent/trace_view.dart';

import 'trace_samples_v1.dart';

void main() {
  test('trace v1.2.0 本地源码和样例锁', () {
    String digest(String path) {
      final source = File(path).readAsStringSync().replaceAll('\r\n', '\n');
      return sha256.convert(utf8.encode(source)).toString();
    }

    expect(digest('lib/features/agent/trace_core_v1.dart'),
        'aae0e4d0496369bce6ae1292c3f7ad91925878eafb4f77cec80aedf6b6c6c6db');
    expect(digest('test/features/agent/trace_samples_v1.dart'),
        'cd3c5087ddc0f8c3aa94a0103f3b4297c5a80d47f137be13e1f8714147205c69');
  });

  group('trace v1', () {
    TraceLesson? decode(Object input) => TraceLesson.parse(jsonEncode(input));
    for (final sample in traceAccepted) {
      for (final legacy in [true, false]) {
        final input = {...sample.input, if (!legacy) 'version': 1};
        test('${input['title']} ${legacy ? '旧记录' : '版本 1'}', () {
          final player = TracePlayer(decode(input)!);
          expect(player.revealed, isNull);
          for (final frame in player.current.steps) {
            if (frame.choices.isNotEmpty) {
              player.advance();
              expect(player.next, same(frame));
              player.predict(0);
            }
            player.advance();
          }
          expect(player.done, isTrue);
          expect(player.values, sample.output);
          if (sample.input == traceNetwork) {
            expect(player.revealed!.links, [2, 3, 4]);
            expect(player.current.edges.map((e) => e.label),
                ['等待', '步行', '休息', '返程', '骑行']);
          }
        });
      }
    }

    for (final entry in traceRejected.entries) {
      test('拒绝 ${entry.key}', () => expect(decode(entry.value), isNull));
    }

    test('不支持自环时整段降级，其余历史题不受影响', () {
      TraceLesson? legacy(Object input) =>
          TraceLesson.parse(jsonEncode(input), supportsSelfLoops: false);
      expect(legacy(traceSolo), isNull);
      expect(legacy({...traceNetwork, 'version': 1}), isNull);
      expect(legacy(traceMotion), isNotNull);
      expect(
          legacy({
            ...traceNetwork,
            'edges': List.filled(5, [0, 1]),
          }),
          isNotNull);
    });

    test('解析结果只读，播放进度按实例隔离', () {
      final lesson = decode(traceNetwork)!;
      final c = lesson.cases.single;
      expect(() => lesson.cases.clear(), throwsUnsupportedError);
      expect(() => c.initial.clear(), throwsUnsupportedError);
      expect(() => c.labels.clear(), throwsUnsupportedError);
      expect(() => c.edges.clear(), throwsUnsupportedError);
      expect(() => c.steps.clear(), throwsUnsupportedError);
      expect(() => c.steps.single.links.clear(), throwsUnsupportedError);
      final demo = TracePlayer(lesson)..advance();
      expect(demo.done, isTrue);
      expect(TracePlayer(lesson).revealed, isNull);
    });

    test('资源边界内可读，超过文本上限拒绝', () {
      expect(decode({...traceMotion, ...traceSequence(24, 1)}), isNotNull);
      expect(
          decode({
            ...traceAverage,
            'cols': 8,
            'cases': [traceSequence(64, 1)],
          }),
          isNotNull);
      expect(decode({...traceSolo, ...traceSequence(10, 1)}), isNotNull);
      expect(decode(traceMany([40, 40])), isNotNull);
      expect(decode(traceMany(List.filled(8, 1))), isNotNull);
      expect(
          decode({
            ...traceSolo,
            'edges': List.filled(24, [0, 0])
          }),
          isNotNull);
      final source = jsonEncode(traceMotion);
      expect(TraceLesson.parse(source.padRight(32768)), isNotNull);
      expect(TraceLesson.parse(source.padRight(32769)), isNull);
    });

    test('序列按本帧范围高亮新增和改写的格子，缩短时不保留已移除的下标', () {
      final player = TracePlayer(decode({
        ...traceMotion,
        'steps': [
          {'values': List.generate(24, (i) => i), 'why': '补齐'},
          {
            'values': [0],
            'why': '保留第一项'
          },
          {'values': [], 'why': '清空'},
        ],
      })!);
      player.advance();
      expect(player.revealed!.active, List.generate(23, (i) => i + 1));
      player.advance();
      expect(player.revealed!.active, isEmpty);
      player.advance();
      expect(player.values, isEmpty);
      expect(player.revealed!.active, isEmpty);
    });

    test('连续预测不能空选跳步，错选后继续使用正确状态', () {
      final player = TracePlayer(decode(traceConsecutive)!);
      player.predict(0);
      player.advance();
      expect(player.correct, isFalse);
      expect(player.values, ['3']);
      expect(player.guess, isNull);
      player.advance();
      expect(player.step, 1);
      expect(player.prediction, 0);
      expect(player.values, ['3']);
      player.predict(0);
      player.back();
      player.advance();
      expect(player.step, 0);
      expect(player.guess, isNull);
      player.predict(1);
      player.restart();
      player.advance();
      expect(player.step, 0);
      expect(player.guess, isNull);
      expect(player.revealed, isNull);
    });

    test('预测、回放、回退、重置与换题', () {
      final player = TracePlayer(decode({
        'title': traceMotion['title'],
        'kind': 'array',
        'cases': [
          {
            'name': '运动',
            'initial': traceMotion['initial'],
            'steps': traceMotion['steps'],
          },
          {'name': '静止', ...traceSequence(1, 1)},
        ],
      })!);
      for (final op in tracePlayback) {
        switch (op.action) {
          case 'predict':
            player.predict(op.arg);
          case 'advance':
            player.advance();
          case 'back':
            player.back();
          case 'restart':
            player.restart();
          case 'selectCase':
            player.selectCase(op.arg);
            expect(player.caseIndex, op.arg);
          default:
            fail(op.action);
        }
        expect(player.step, op.step);
        expect(player.guess, op.guess);
        expect(player.correct, op.correct);
        if (op.step == 0) {
          expect(player.revealed, isNull);
          expect(player.prediction, isNull);
          expect(player.values, player.current.initial);
        }
      }
    });
  });

  Future<void> openTrace(WidgetTester t, Map<String, Object> spec) async {
    final lesson = TraceLesson.parse(jsonEncode(spec))!;
    await t.pumpWidget(MaterialApp(
      home: Builder(
          builder: (context) => Theme(
                data: agentTheme(context),
                child: Scaffold(
                    body: SizedBox(
                        width: 320,
                        child: SingleChildScrollView(
                          child: TraceView(lesson: lesson),
                        ))),
              )),
    ));
  }

  Future<void> tapTrace(WidgetTester t, String name) async {
    final target = find.byKey(ValueKey('trace-$name'));
    await t.ensureVisible(target);
    await t.pumpAndSettle();
    await t.tap(target);
    await t.pumpAndSettle();
    expect(t.takeException(), isNull);
  }

  testWidgets('预测须先选，取消、推进、回退和重来均重新锁定揭晓', (t) async {
    await openTrace(t, traceConsecutive);
    Future<void> press(String name) => tapTrace(t, name);
    VoidCallback? action() => t
        .widget<FilledButton>(find.byKey(const ValueKey('trace-next')))
        .onPressed;
    void expectPending() {
      expect(action(), isNull);
      expect(find.text('请先选择'), findsOneWidget);
      expect(find.text('三翻倍得到六。'), findsNothing);
    }

    expectPending();
    await press('choice-0');
    expect(action(), isNotNull);
    expect(find.text('加一得到三。'), findsNothing);
    await press('choice-0');
    expectPending();
    await press('choice-0');
    await press('next');
    expectPending();
    expect(find.text('加一得到三。'), findsOneWidget);
    expect(find.text('再翻倍呢？'), findsOneWidget);
    await press('choice-1');
    await press('back');
    expectPending();
    expect(find.text('加一得到三。'), findsNothing);
    await press('choice-1');
    await press('next');
    await press('choice-0');
    await press('next');
    expect(find.text('三翻倍得到六。'), findsOneWidget);
    await press('restart');
    expectPending();
  });

  testWidgets('窄屏序列从空开始，预测、回退、清空和重新加入按帧显示', (t) async {
    await openTrace(t, traceResized);
    Future<void> press(String name) => tapTrace(t, name);

    expect(find.text('空序列'), findsOneWidget);
    expect(find.text('乙'), findsNothing);
    await press('next');
    expect(find.text('乙'), findsOneWidget);
    await press('choice-1');
    expect(find.text('乙'), findsOneWidget);
    expect(find.text('移走末项后保留首项。'), findsNothing);
    await press('next');
    expect(find.text('乙'), findsNothing);
    expect(find.text('甲'), findsOneWidget);
    expect(find.textContaining('猜对了'), findsOneWidget);
    await press('next');
    expect(find.text('空序列'), findsOneWidget);
    await press('back');
    expect(find.text('甲'), findsOneWidget);
    expect(find.textContaining('猜对了'), findsOneWidget);
    await press('next');
    await press('next');
    expect(find.text('丙'), findsOneWidget);
    await press('restart');
    expect(find.text('空序列'), findsOneWidget);
    expect(find.textContaining('猜对了'), findsNothing);
  });

  const task = {
    'ask': '从首格移一枚到中间，首格还剩多少？',
    'choices': [2, 1, 0],
    'answer': 1,
    'values': [1, 1, 1],
    'why': '首格 2 减去 1，第二格加 1。',
  };
  Map<String, Object> scenario({Object step = task}) => {
        'name': '石子',
        'initial': [2, 0, 1],
        'steps': [
          step,
          {
            'values': [0, 2, 1],
            'why': '重复移动一枚。'
          }
        ],
      };
  TraceLesson? parse(List cases, {String kind = 'array'}) => TraceLesson.parse(
      jsonEncode({'title': '三格搬运', 'kind': kind, 'cases': cases}));

  test('单组推演可省略外层 cases，混用格式、越界和未知字段仍拒绝', () {
    final single = {'title': '比较', 'kind': 'array', ...scenario()};
    TraceLesson? read(Map spec) => TraceLesson.parse(jsonEncode(spec));
    final only = read(single)!.cases.single;
    expect(only.name, '石子');
    expect(only.steps.first.answers, [1]);
    expect(
        read({
          ...single,
          'cases': [scenario()]
        }),
        isNull);
    expect(read({...single, 'cases': null}), isNull);
    expect(read({...single, 'run': 'x'}), isNull);
    expect(read({...single, 'directed': true}), isNull);
    expect(
        read({
          ...single,
          'labels': ['甲'],
          'initial': [1]
        }),
        isNull);
    expect(read({...single, 'steps': List.filled(41, task)}), isNull);
  });

  test('揭晓前只显示本轮输入。回退保留上一轮判定，切换输入清空预测', () {
    final p = TracePlayer(parse([
      scenario(),
      {
        'name': '空格',
        'initial': [0, 1, 0],
        'steps': [
          {
            'values': [0, 0, 1],
            'why': '从第二格开始。',
            'ask': '任选一个空格',
            'choices': ['左', '中', '右'],
            'answer': [0, 2]
          },
        ],
      },
    ])!);
    p.predict(0);
    expect(p.revealed, isNull);
    expect(p.correct, isNull);
    expect(p.values, ['2', '0', '1']);
    p.advance();
    expect(p.correct, isFalse);
    expect(p.revealed!.active, [0, 1]);
    p.advance();
    expect(p.done, isTrue);
    expect(p.next, isNull);
    expect(p.correct, isNull);
    p.back();
    expect(p.correct, isFalse);
    p.back();
    p.predict(1);
    expect(p.correct, isNull);
    p.advance();
    expect(p.correct, isTrue);
    p.selectCase(1);
    expect(p.values, ['0', '1', '0']);
    expect(p.prediction, isNull);
    expect(p.revealed, isNull);
    p.predict(2);
    p.advance();
    p.advance();
    expect(p.correct, isTrue);
    expect(p.step, 1);
    p.restart();
    expect(p.step, 0);
    expect(p.caseIndex, 1);
  });

  test('多组输入可共享表格列数，冲突时拒绝错位显示', () {
    final data = {
      'title': '方案数',
      'kind': 'table',
      'cols': 3,
      'cases': [scenario()],
    };
    expect(TraceLesson.parse(jsonEncode(data))!.cases.single.cols, 3);
    data['cases'] = [
      {...scenario(), 'cols': 1}
    ];
    expect(TraceLesson.parse(jsonEncode(data)), isNull);
  });

  test('表格和图走相同的预测流程，图的边与格子分别高亮', () {
    final grid = parse([
      {...scenario(), 'cols': 3}
    ], kind: 'table')!;
    final graph = parse([
      {
        ...scenario(step: {
          ...task,
          'links': [0]
        }),
        'labels': ['甲', '乙', '丙'],
        'directed': true,
        'edges': [
          [0, 1, '送达'],
          [1, 2]
        ],
      }
    ], kind: 'graph')!;
    for (final lesson in [grid, graph]) {
      final p = TracePlayer(lesson)
        ..predict(1)
        ..advance();
      expect(p.correct, isTrue);
      expect(p.values, ['1', '1', '1']);
      expect(p.revealed!.links, lesson == graph ? [0] : isEmpty);
    }
  });

  test('相同的短帧在无标签序列中有效，在固定标签序列中拒绝', () {
    final shrunk = scenario(step: {
      ...task,
      'values': [1, 2]
    });
    expect(parse([shrunk]), isNotNull);
    expect(
        parse([
          {
            ...shrunk,
            'labels': ['甲', '乙', '丙']
          }
        ]),
        isNull);
  });

  test('拒绝不完整题、错误下标、越界规模和混入操作的模型输出', () {
    for (final bad in [
      {...task, 'answer': 3},
      {...task, 'answer': -1},
      {...task, 'answer': []},
      {
        ...task,
        'choices': ['同', '同']
      },
      {...task, 'choices': null},
      {
        ...task,
        'active': [3]
      },
      {
        ...task,
        'links': [0]
      },
      {...task, 'command': 'doSomething()'},
      {...task, 'why': ''},
      {
        ...task,
        'answer': [1, 1]
      },
      {
        ...task,
        'active': [false]
      },
    ]) {
      expect(parse([scenario(step: bad)]), isNull, reason: '$bad');
    }
    expect(
        parse([
          {...scenario(), 'cols': 2}
        ], kind: 'table'),
        isNull);
    expect(
        parse([
          {
            ...scenario(),
            'edges': [
              [0, 4]
            ]
          }
        ], kind: 'graph'),
        isNull);
    expect(parse([scenario(), scenario()]), isNull);
    expect(parse([scenario()], kind: 'script'), isNull);
    expect(
        parse([
          {...scenario(), 'steps': List.filled(41, task)}
        ]),
        isNull);
    expect(TraceLesson.parse('{"title":"尚在生成"'), isNull);
    expect(TraceLesson.parse(' ' * 32769), isNull);
  });
}
