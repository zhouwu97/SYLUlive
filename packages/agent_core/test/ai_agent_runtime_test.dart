import 'dart:async';
import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:agent_core/agent_core.dart';

Data _call(String name, Data args, {String? id}) => {
  'id': id ?? name,
  'type': 'function',
  'function': {'name': name, 'arguments': jsonEncode(args)},
};

void main() {
  group('只读分批', () {
    for (final variant in [
      'calculate',
      'duplicate',
      'closed',
      'over',
      'read_file',
      'unknown',
    ]) {
      test('八项验算只回传已执行项，越界项 $variant', () async {
        final budget = AgentBudget();
        final before = budget.remainingTools;
        Data call(int n) =>
            _call('calculate', {'expression': '$n*2'}, id: 'n$n');
        final request = AgentRuntime(
          tools: [
            ReadTool(
              toolSchema('calculate', '本机验算', {
                'expression': {'type': 'string'},
              }),
              '本机验算',
              (a) => jsonEncode({
                'value':
                    int.parse((a['expression'] as String).split('*').first) * 2,
              }),
              allowPartialBatch: true,
            ),
            ReadTool(
              toolSchema('read_file', '读取', {}),
              '读取',
              (_) => fail('混合批次不得执行'),
              allowPartialBatch: true,
            ),
          ],
          budget: budget,
          onTool: (_) {},
          onStage: (_) {},
          active: () => true,
          offered: (name) => variant != 'closed',
          validate: (_, _) {},
          maxSteps: 3,
          model: (history, _, round) async {
            if (round == 0) {
              final answer = Completion()
                ..text = '本批不应回放'
                ..reasoning = '本批不应回放'
                ..calls.addAll({
                  for (var n = 1; n <= (variant == 'over' ? 13 : 8); n++)
                    n - 1: call(n),
                });
              if (variant == 'duplicate') {
                answer.calls[7]!['id'] = 'n1';
              } else if (!const [
                'calculate',
                'closed',
                'over',
              ].contains(variant)) {
                answer.calls[7] = _call(variant, {}, id: 'n8');
              }
              return answer;
            }
            final results = history.where((m) => m['role'] == 'tool');
            if (round == 1) {
              expect(history.first['tool_calls'], hasLength(6));
              expect(jsonEncode(history), isNot(contains('本批不应回放')));
              expect(jsonEncode(history), isNot(contains('"n7"')));
              expect(history.last['content'], contains('末尾 2 项未执行'));
              expect(history.last['content'], contains('补算'));
              expect(history.last['role'], isNot('tool'));
              expect(budget.remainingTools, before - 6);
              return Completion()..calls.addAll({0: call(7), 1: call(8)});
            }
            expect(results.map((e) => e['tool_call_id']), [
              for (var n = 1; n <= 8; n++) 'n$n',
            ]);
            expect(results.map((e) => jsonDecode(e['content'])['value']), [
              for (var n = 1; n <= 8; n++) n * 2,
            ]);
            return Completion()..text = '完成';
          },
        ).execute([]);
        if (variant == 'calculate') {
          expect((await request).text, '完成');
          expect(budget.remainingTools, before - 8);
        } else {
          await expectLater(request, throwsA(isA<AiEndpointException>()));
          expect(budget.remainingTools, before);
        }
      });
    }
    for (final extra in ['read_file', 'probe', 'unavailable', 'duplicate']) {
      test('附件请求过多时保留成对回执，越界项 $extra', () async {
        final reads = <int>[];
        final tool = ReadTool(
          toolSchema('read_file', '按页读取', {
            'part': {'type': 'integer'},
          }),
          '读取文件',
          (a) {
            reads.add(a['part'] as int);
            return jsonEncode({'part': a['part']});
          },
          allowPartialBatch: true,
        );
        final request = AgentRuntime(
          tools: [
            tool,
            ReadTool(
              toolSchema('probe', '其他工具', {}),
              '其他工具',
              (_) => fail('混合超额不得执行'),
            ),
          ],
          onTool: (_) {},
          onStage: (_) {},
          active: () => true,
          validate: (_, _) {},
          maxSteps: 3,
          model: (history, _, round) async {
            if (round == 0) {
              return Completion()
                ..calls.addAll({
                  for (var i = 0; i < 6; i++)
                    i: _call('read_file', {'part': i + 1}, id: 'r$i'),
                  6: _call(
                    extra == 'duplicate' ? 'read_file' : extra,
                    {'part': 7, 'note': '不要回传原参数'},
                    id: extra == 'duplicate' ? 'r0' : 'r6',
                  ),
                });
            }
            final sent = jsonEncode(history);
            expect(sent, isNot(contains('不要回传原参数')));
            final tools = history.where((e) => e['role'] == 'tool');
            if (round == 1) {
              expect(history.first['tool_calls'], hasLength(6));
              expect(tools.map((e) => e['tool_call_id']), [
                for (var i = 0; i < 6; i++) 'r$i',
              ]);
              expect(history.last['content'], contains('未执行'));
              expect(history.last['role'], isNot('tool'));
              return Completion()
                ..calls[0] = _call('read_file', {'part': 7}, id: 'later');
            }
            expect(tools.last['tool_call_id'], 'later');
            return Completion()..text = '完成';
          },
        ).execute([]);
        if (extra == 'read_file') {
          expect((await request).text, '完成');
          expect(reads, [1, 2, 3, 4, 5, 6, 7]);
        } else {
          await expectLater(request, throwsA(isA<AiEndpointException>()));
          expect(reads, isEmpty);
        }
      });
    }
  });

  test('读取前按声明拦截越界和多余字段，纠错包脱敏，同任务成功结果只查一次', () async {
    var attempts = 0;
    final calls = [
      _call('query', {'floor': 2, 'secret': 'private'}),
      _call('query', {'floor': 0}),
      _call('private', {}),
      _call('query', {'floor': 2, 'view': 'status'}),
      _call('query', {'view': 'status', 'floor': 2}),
    ];
    await AgentRuntime(
      tools: [
        ReadTool(
          toolSchema(
            'query',
            '查询',
            {
              'floor': {'type': 'integer', 'minimum': 1},
              'view': {
                'type': 'string',
                'enum': ['status'],
              },
            },
            optional: {'view'},
          ),
          '查询',
          (_) {
            attempts++;
            return '{"count":3}';
          },
          reuseWithinRun: true,
        ),
      ],
      maxSteps: 3,
      active: () => true,
      onTool: (_) {},
      onStage: (_) {},
      validate: (_, _) {},
      model: (history, schemas, round) async {
        if (round == 0) {
          return Completion()
            ..reasoning = 'private'
            ..text = 'private'
            ..calls.addEntries(
              calls.indexed.map(
                (e) => MapEntry(e.$1, {...e.$2, 'id': 'q${e.$1}'}),
              ),
            );
        }
        expect(jsonEncode(history), isNot(contains('private')));
        expect(history.first['tool_calls'][0]['function'], {
          'name': '_guga_invalid',
          'arguments': '{}',
        });
        expect(history[2]['content'], contains('floor'));
        expect(history[4]['content'], contains('count'));
        expect(history[5]['content'], contains('已查过'));
        expect(jsonDecode(history[5]['content']), containsPair('count', 3));
        expect(jsonDecode(history[5]['content']), containsPair('reused', true));
        expect(jsonDecode(history[5]['content']), isNot(contains('error')));
        return Completion()..text = '完成';
      },
    ).execute([]);
    expect(attempts, 1);
  });

  test('失败、未授权和旧数据不占用缓存，再查可恢复且新一轮不复用', () async {
    var reads = 0;
    final results = [
      '{"error":"失败"}',
      '{"status":"未授权"}',
      '{"refresh_error":"刷新失败","count":99}',
      '{"count":4}',
      '{"count":5}',
    ];
    final tool = ReadTool(
      toolSchema('query', '查询', {}),
      '查询',
      (_) => results[reads++],
      reuseWithinRun: true,
    );
    for (final n in [5, 1]) {
      await AgentRuntime(
        tools: [tool],
        maxSteps: 3,
        active: () => true,
        onTool: (_) {},
        onStage: (_) {},
        validate: (_, _) {},
        model: (history, schemas, round) async {
          if (round == 0) {
            return Completion()
              ..calls.addEntries([
                for (var i = 0; i < n; i++)
                  MapEntry(i, _call('query', {}, id: 'q$i')),
              ]);
          }
          final last = jsonDecode(history.last['content']);
          expect(last['count'], n == 5 ? 4 : 5);
          expect(last['reused'], n == 5 ? true : null);
          return Completion()..text = '完成';
        },
      ).execute([]);
    }
    expect(reads, 5);
  });

  for (final mode in [
    '写入成功',
    '回执丢失',
    '授权变化',
    '初次仅单次授权',
    '过期',
    '来源已到期',
    '大结果',
  ]) {
    test('本轮复用边界 · $mode', () async {
      var reads = 0;
      var canReuse = mode != '初次仅单次授权';
      final stages = <String>[];
      final write = mode == '写入成功' || mode == '回执丢失';
      await AgentRuntime(
        tools: [
          ReadTool(
            toolSchema('query', '查询', {}),
            '查询',
            (_) => jsonEncode({
              'value': ++reads,
              if (mode == '大结果') 'data': '字' * 1024,
            }),
            reuseWithinRun: true,
            canReuse: () => canReuse,
            sourceAge: () =>
                mode == '来源已到期' ? const Duration(minutes: 1) : Duration.zero,
            reuseFor: mode == '过期' ? Duration.zero : const Duration(minutes: 1),
          ),
          if (write)
            WriteTool(
              toolSchema('edit', '调整', {}),
              '调整',
              (_) => Proposal(
                type: 'edit',
                display: {},
                revision: 1,
                expiresAt: DateTime.now().add(const Duration(minutes: 2)),
              ),
              preview: (_) {},
            ),
        ],
        maxSteps: 6,
        active: () => true,
        onTool: (_) {},
        onStage: stages.add,
        validate: (_, _) {},
        awaitReceipt: (_) async {
          if (mode == '回执丢失') throw TimeoutException('回执丢失');
          return '已完成';
        },
        model: (history, schemas, round) async {
          if (round == 0) {
            return Completion()..calls[0] = _call('query', {}, id: 'a');
          }
          if (round == 1 && write) {
            return Completion()..calls[0] = _call('edit', {}, id: 'b');
          }
          if (round == (write ? 2 : 1)) {
            if (mode == '授权变化') canReuse = false;
            if (mode == '初次仅单次授权') canReuse = true;
            return Completion()..calls[0] = _call('query', {}, id: 'c');
          }
          final last = jsonDecode(history.last['content']);
          if (mode == '大结果') {
            expect(last['already_queried'], true);
            expect(last, isNot(contains('data')));
            expect(last, isNot(contains('error')));
            expect(stages, contains('已查询相同条件'));
          } else {
            expect(last['value'], 2);
            expect(last, isNot(contains('reused')));
          }
          return Completion()..text = '完成';
        },
      ).execute([]);
      expect(reads, mode == '大结果' ? 1 : 2);
    });
  }

  test('参数错误可以修正，已提交或被拒绝的提案不能换来源重复申请', () async {
    var attempts = 0, previews = 0;
    final results = <String>[];
    final answer = await AgentRuntime(
      tools: [
        WriteTool(
          toolSchema(
            'event',
            '添加事件',
            {
              'when': {'type': 'integer'},
              'source': {'type': 'string'},
            },
            optional: {'source'},
          ),
          '事件',
          (args) {
            attempts++;
            if (attempts == 1) throw const ToolInputException('请先读取日历');
            return Proposal(
              type: 'event',
              display: {},
              revision: 1,
              expiresAt: DateTime.now().add(const Duration(minutes: 5)),
            );
          },
          preview: (_) => previews++,
          ignoredForDedup: {'source'},
        ),
      ],
      maxSteps: 6,
      active: () => true,
      onTool: (_) {},
      onStage: (_) {},
      awaitReceipt: (p) async {
        if (previews == 1) return '已添加';
        p.blockFurtherWrites = true;
        return '已取消';
      },
      model: (history, schemas, round) async {
        if (round == 1) results.add(history[1]['content']);
        if (round > 0) results.add(history.last['content']);
        final args = <Data>[
          {'when': 1},
          {'when': 1},
          {'when': 1, 'source': '其他'},
          {'when': 2},
        ];
        if (round == args.length) {
          expect(schemas, isEmpty);
          return Completion()..text = '仅添加了一项';
        }
        final answer = Completion()..calls[0] = _call('event', args[round]);
        if (round == 0) {
          answer.calls[1] = answer.calls[0]!;
          answer.calls[0] = _call('event', {}, id: 'missing');
        }
        if (round == 3)
          answer.calls[1] = _call('event', {'when': 3}, id: 'another');
        return answer;
      },
      validate: (_, _) {},
    ).execute([]);
    expect(answer.text, '仅添加了一项');
    expect(attempts, 3);
    expect(previews, 2);
    expect(results[0], contains('缺少必填参数 when'));
    expect(results[1], contains('请先读取日历'));
    expect(results[2], contains('已添加'));
    expect(results[3], contains('不能自动重复'));
    expect(results[4], contains('不能自动重复'));
  });

  test('同批失败不泄露异常或打断其他查询，工具配额耗尽后只整理答案', () async {
    final budget = AgentBudget();
    for (var i = 0; i < AgentBudget.maxTools - 2; i++) {
      budget.tool('previous', AgentBudget.maxTools);
    }
    final answer = await AgentRuntime(
      budget: budget,
      tools: [
        ReadTool(
          toolSchema('bad', '失败', {}),
          '失败',
          (_) => throw StateError('private'),
        ),
        ReadTool(toolSchema('ok', '查询', {}), '查询', (_) => '{"ok":true}'),
      ],
      maxSteps: 6,
      active: () => true,
      onTool: (_) {},
      onStage: (_) {},
      model: (history, schemas, round) async {
        if (round == 0)
          return Completion()
            ..calls[0] = _call('bad', {})
            ..calls[1] = _call('ok', {})
            ..calls[2] = _call('ok', {}, id: 'extra');
        expect(schemas, isEmpty);
        expect(history[1]['content'], isNot(contains('private')));
        expect(history[2]['content'], '{"ok":true}');
        expect(history[3]['content'], contains('次数已用完'));
        return Completion()..text = '已查到';
      },
      validate: (_, _) {},
    ).execute([]);
    expect(answer.text, '已查到');
    expect(budget.remainingTools, 0);
  });

  for (final (scenario, seconds, after, reason) in [
    ('允许后正常返回', 20, 2, null),
    ('等待时立即取消', 20, 0, '已取消'),
    ('恢复整轮剩余时限', 20, 15, '任务超时'),
    ('恢复工具剩余时限', 40, 25, '工具等待超时'),
  ]) {
    testWidgets('授权等待不计时 · $scenario', (tester) async {
      final budget = AgentBudget(
        deadline: Duration(seconds: seconds),
        stopwatch: tester.binding.clock.stopwatch(),
      );
      final choice = Completer<bool>();
      var waiting = false;
      final result = AgentRuntime(
        budget: budget,
        tools: [
          ReadTool(toolSchema('probe', '查询', {}), '查询', (_) async {
            await Future<void>.delayed(const Duration(seconds: 5));
            waiting = true;
            await budget
                .userWait(choice.future)
                .whenComplete(() => waiting = false);
            await Future<void>.delayed(const Duration(seconds: 2));
            if (reason != null) await budget.whenCancelled;
            return '[]';
          }),
        ],
        maxSteps: 2,
        active: () => budget.active,
        onTool: (_) {},
        onStage: (_) {},
        validate: (_, __) {},
        model: (_, _, round) async => round == 0
            ? (Completion()..calls[0] = _call('probe', {}))
            : (Completion()..text = '完成'),
      ).execute([]);
      final checked = expectLater(
        result,
        reason == null
            ? completion(isA<Completion>().having((c) => c.text, '回答', '完成'))
            : throwsA(isA<AiEndpointException>()),
      );
      await tester.pump();
      await tester.pump(const Duration(seconds: 65));
      expect(waiting, isTrue);
      expect(budget.elapsed, const Duration(seconds: 5));
      expect(budget.active, isTrue);
      if (after == 0) {
        budget.cancel(reason: reason);
      } else {
        choice.complete(true);
      }
      await tester.pump(Duration(seconds: after));
      expect(waiting, isFalse);
      if (reason != null) expect(budget.stopReason, startsWith(reason));
      await checked;
    });
  }

  for (final (scenario, rounds, response)
      in <(String, int, Data Function(int))>[
        ('仅状态', 2, (_) => {'status': '未同步'}),
        ('仅部分标记', 2, (_) => {'partial': true}),
        (
          '空列表和变化的查询时间',
          2,
          (i) => {
            'status': 'pending',
            'action': 'sync',
            'queried_at': i,
            'items': [],
          },
        ),
        (
          '刷新失败但有零值',
          3,
          (i) => {'refresh_error': 'offline', 'count': 0, 'queried_at': i},
        ),
        (
          '部分结果有新事实',
          4,
          (i) => {
            'partial': true,
            'items': [if (i > 0) 2, 1],
          },
        ),
      ]) {
    test('连续两轮无新事实收起工具 · $scenario', () async {
      var reads = 0;
      final offered = <bool>[];
      await AgentRuntime(
        tools: [
          ReadTool(
            toolSchema('query', '查询', {}),
            '查询',
            (_) => jsonEncode(response(reads++)),
            reuseWithinRun: true,
          ),
        ],
        maxSteps: 7,
        active: () => true,
        onTool: (_) {},
        onStage: (_) {},
        validate: (_, _) {},
        model: (history, schemas, round) async {
          offered.add(schemas.isNotEmpty);
          if (round > 0) {
            expect(jsonDecode(history.last['content']), response(round - 1));
          }
          if (schemas.isEmpty || round == 5) return Completion()..text = '完成';
          return Completion()..calls[0] = _call('query', {}, id: 'q$round');
        },
      ).execute([]);
      expect(offered, [...List.filled(rounds, true), false]);
      expect(reads, rounds);
    });
  }

  test('允许后可重查，换条件的相同事实和同批空状态按轮判断进展', () async {
    var allowed = false;
    final reads = <int>[];
    await AgentRuntime(
      tools: [
        ReadTool(
          toolSchema('query', '查询', {
            'page': {'type': 'integer'},
          }),
          '查询',
          (args) {
            reads.add(args['page']);
            if (!allowed) return '{"status":"denied"}';
            if (args['page'] == 3) return '{"partial":true}';
            return '{"status":"limited","items":[1]}';
          },
          reuseWithinRun: true,
          canReuse: () => allowed,
        ),
      ],
      maxSteps: 7,
      active: () => true,
      onTool: (_) {},
      onStage: (_) {},
      validate: (_, _) {},
      model: (history, schemas, round) async {
        if (round == 5) {
          expect(schemas, isEmpty);
          return Completion()..text = '完成';
        }
        expect(schemas, isNotEmpty);
        if (round == 1) allowed = true;
        final answer = Completion()
          ..calls[0] = _call('query', {
            'page': round < 2 ? 1 : 2,
          }, id: 'q$round');
        if (round == 2) {
          answer.calls[1] = _call('query', {'page': 3}, id: 'empty');
        }
        return answer;
      },
    ).execute([]);
    expect(reads, [1, 1, 2, 3, 2, 2]);
  });

  test('连续失败后只允许根据已有结果收尾', () async {
    var attempts = 0;
    final answer = await AgentRuntime(
      tools: [
        ReadTool(
          toolSchema('query', '查询', {}),
          '查询',
          (_) => ++attempts == 1 ? '{"found":3}' : toolError('不可用'),
        ),
      ],
      maxSteps: 8,
      active: () => true,
      onTool: (_) {},
      onStage: (_) {},
      validate: (_, _) {},
      model: (history, schemas, round) async {
        if (round < 3) {
          expect(schemas, isNotEmpty);
          return Completion()..calls[0] = _call('query', {}, id: 'q$round');
        }
        expect(schemas, isEmpty);
        expect(history[1]['content'], '{"found":3}');
        return Completion()..text = '只查到三条';
      },
    ).execute([]);
    expect(answer.text, '只查到三条');
    expect(attempts, 3);
  });

  test('同轮等待用户处理后回传真实结果，最后一次请求不再提出操作', () async {
    final decision = Completer<String>();
    final shown = Completer<void>();
    final budget = AgentBudget(maxRequests: 2);
    final run = AgentRuntime(
      tools: [
        WriteTool(
          toolSchema('plan', '计划', {}),
          '计划',
          (_) => Proposal(
            type: 'plan',
            display: {},
            revision: 1,
            expiresAt: DateTime.now().add(const Duration(minutes: 5)),
          ),
          preview: (_) => shown.complete(),
        ),
      ],
      maxSteps: 8,
      active: () => true,
      onTool: (_) {},
      onStage: (_) {},
      validate: (_, _) {},
      awaitReceipt: (_) => decision.future,
      budget: budget,
      model: (history, schemas, round) async {
        budget.model();
        if (round == 0) return Completion()..calls[0] = _call('plan', {});
        expect(schemas, isEmpty);
        expect(jsonDecode(history.last['content'])['receipt'], '已取消');
        return Completion()..text = '未添加';
      },
    ).execute([]);
    await shown.future;
    expect(budget.remainingModels, 1);
    decision.complete('已取消');
    expect((await run).text, '未添加');
  });

  test('工具名称不允许静默覆盖，错误结果不会被记录为成功', () async {
    final t = ReadTool(
      toolSchema('calculate', '运算', {}),
      '计算',
      (_) => toolError('无结果'),
    );
    expect(() => ToolRegistry([t, t]), throwsArgumentError);
    final budget = AgentBudget();
    await AgentRuntime(
      tools: [t],
      maxSteps: 2,
      active: () => true,
      onTool: (_) => fail('无结果不能成功'),
      onStage: (_) {},
      budget: budget,
      model: (history, schemas, i) async {
        if (i == 0) {
          return Completion()
            ..calls[0] = {
              'id': 'a',
              'function': {'name': 'calculate', 'arguments': '{}'},
            };
        }
        expect(jsonDecode(history.last['content']), contains('error'));
        return Completion()..text = '无法核算';
      },
      validate: (_, __) {},
    ).execute([]);
    expect(budget.counts['toolAttempts'], 1);
  });
  test('额度在发包之前累计，兼容重试不重置，供应商计量与估算分开', () async {
    final budget = AgentBudget(
      policy: const TaskLimits(
        input: 5000,
        output: 2000,
        inputPrice: 1,
        outputPrice: 3,
        cost: 0.007,
      ),
    );
    budget.model(input: 1000, output: 1000);
    budget.usage(1100, 800);
    expect(budget.counts['inputTokens'], 1100);
    expect(budget.counts['outputTokens'], 800);
    expect(
      () => budget.model(input: 1010, output: 1000),
      throwsA(isA<AiEndpointException>()),
    );
    expect(budget.counts['modelRequests'], 1);
    budget.cancel();
    await budget.whenCancelled;
    expect(budget.model, throwsA(isA<AiEndpointException>()));
  });
  test('对话、兼容重试、修复共用一次任务的请求上限，过期和取消不扣额', () {
    final b = AgentBudget();
    for (var i = 0; i < 9; i++) {
      b.model(compatibility: i == 1, repair: i == 2);
    }
    expect(b.model, throwsA(isA<AiEndpointException>()));
    expect(b.counts['modelRequests'], 9);
    final expired = AgentBudget(deadline: Duration.zero);
    expect(expired.model, throwsA(isA<AiEndpointException>()));
    expect(expired.counts['modelRequests'], 0);
    final cancelled = AgentBudget()..cancel();
    expect(cancelled.model, throwsA(isA<AiEndpointException>()));
    expect(cancelled.counts['modelRequests'], 0);
  });
  test('待确认连续两轮仍可进入总结，不能报告为失败或已经写入', () async {
    final stages = <String>[];
    final answer = await AgentRuntime(
      tools: [
        ReadTool(
          toolSchema('review', '核对', {}),
          '核对',
          (args) => jsonEncode({'ok': false, 'requires_confirmation': true}),
        ),
      ],
      maxSteps: 3,
      active: () => true,
      onTool: (_) => fail('待确认不能计入成功调用'),
      onStage: stages.add,
      model: (_, _, i) async => i < 2
          ? (Completion()..calls[0] = _call('review', {}, id: 'item$i'))
          : (Completion()..text = '等待确认'),
      validate: (_, _) {},
    ).execute([]);
    expect(answer.text, '等待确认');
    expect(stages.where((s) => s == '核对等待确认'), hasLength(2));
    expect(stages.join(), isNot(contains('未完成')));
  });

  test('执行器到达上限时不再调用工具，取消后不执行同批剩余工具', () async {
    var calls = 0;
    var active = true;
    final tools = <String>[];
    Future<Completion> execute(bool cancel) => AgentRuntime(
      tools: [
        ReadTool(toolSchema('probe', '探测', {}), '探测', (args) {
          calls++;
          if (cancel) active = false;
          return '{}';
        }),
      ],
      maxSteps: 3,
      active: () => active,
      onTool: tools.add,
      onStage: (_) {},
      model: (_, _, round) async => Completion()
        ..calls.addAll({
          0: _call('probe', {}),
          if (cancel) 1: _call('probe', {}, id: 'two'),
        }),
      validate: (_, _) {},
    ).execute([]);
    await expectLater(execute(false), throwsA(isA<AiEndpointException>()));
    expect(calls, 2);
    await expectLater(execute(true), throwsA(isA<AiEndpointException>()));
    expect(calls, 3);
    expect(tools, hasLength(2));
  });

  for (final scenario in ['确认一次', '已过期', '修订变化', '未注册']) {
    test('写入只产出提案，$scenario', () async {
      var writes = 0, revision = 1;
      late Proposal card;
      final registry = ProposalRegistry();
      if (scenario != '未注册') {
        registry.register(
          'event',
          currentRevision: () => revision,
          execute: (p) {
            writes++;
          },
        );
      }
      await AgentRuntime(
        tools: [
          WriteTool(
            toolSchema('add_event', '预览', {}),
            '日历',
            (_) => Proposal(
              type: 'event',
              display: {'title': '预览'},
              revision: revision,
              expiresAt: DateTime.now().add(
                Duration(minutes: scenario == '已过期' ? -1 : 1),
              ),
            ),
            preview: (p) => card = p,
          ),
        ],
        maxSteps: 2,
        active: () => true,
        onStage: (_) {},
        onTool: (_) => fail('不能报告为已写入'),
        validate: (_, _) {},
        model: (history, _, i) async {
          if (i == 0) return Completion()..calls[0] = _call('add_event', {});
          expect(jsonDecode(history.last['content']), {
            'requires_confirmation': true,
            'type': 'event',
          });
          return Completion()..text = '等待确认';
        },
      ).execute([]);
      expect(writes, 0);
      if (scenario == '修订变化') revision++;
      if (scenario == '确认一次') await registry.confirm(card);
      await expectLater(registry.confirm(card), throwsStateError);
      expect(writes, scenario == '确认一次' ? 1 : 0);
    });
  }
}
