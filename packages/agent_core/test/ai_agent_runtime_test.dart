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
