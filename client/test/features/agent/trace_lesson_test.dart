import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:shenliyuan/features/agent/trace_lesson.dart';

void main() {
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
        'values': [1, 2]
      },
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
