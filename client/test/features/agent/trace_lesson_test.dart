import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shenliyuan/features/agent/trace_lesson.dart';

import 'trace_samples_v1.dart';

void main() {
  test('trace v1.0.0 本地源码和样例锁', () {
    String digest(String path) {
      final source = File(path).readAsStringSync().replaceAll('\r\n', '\n');
      return sha256.convert(utf8.encode(source)).toString();
    }

    expect(digest('lib/features/agent/trace_core_v1.dart'),
        'feb9cd86deea974592e7f23f6552062417a1726a72f3d8fc022041f3cc34883b');
    expect(digest('test/features/agent/trace_samples_v1.dart'),
        '779071f599445c806f675623f85d5738897e1b3e120da7a01769c8c0a935edae');
  });

  group('trace v1', () {
    TraceLesson? decode(Object input) => TraceLesson.parse(jsonEncode(input));
    for (final sample in traceAccepted) {
      for (final legacy in [true, false]) {
        final input = {...sample.input, if (!legacy) 'version': 1};
        test('${input['title']} ${legacy ? '旧记录' : '版本 1'}', () {
          final player = TracePlayer(decode(input)!);
          expect(player.revealed, isNull);
          for (final _ in player.current.steps) {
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
