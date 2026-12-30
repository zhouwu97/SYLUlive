import 'dart:async';
import 'dart:convert';

import 'package:langchain/langchain.dart' as lc;

import 'agent_budget.dart';
import 'ai_endpoint.dart';
import 'completion.dart';
import 'proposal.dart';
import 'session.dart' show Data;

/// 每轮只注册本次实际授权的工具。模型看到的 schema 与执行器使用同一张表。
sealed class AgentTool {
  const AgentTool(this.schema, this.label, {this.textFallback = false});
  final Data schema;
  final String label;
  final bool textFallback;
  String get name => schema['function']['name'] as String;
  String get description => schema['function']['description'] as String;
  Data get inputSchema => schema['function']['parameters'] as Data;
  bool get mayWrite => this is WriteTool;
}

final class ReadTool extends AgentTool {
  const ReadTool(
    super.schema,
    super.label,
    this.execute, {
    super.textFallback,
    this.allowPartialBatch = false,
    this.reuseWithinRun = false,
    this.canReuse,
    this.reuseFor = defaultReuseFor,
    this.sourceAge,
  });
  final FutureOr<String> Function(Data) execute;

  /// 仅用于彼此独立、可分批查询的只读来源。默认超额时整批拒绝。
  final bool allowPartialBatch;
  final bool reuseWithinRun;
  final bool Function()? canReuse;
  // 实际时长包含等用户确认的时间，不能使用暂停过的请求预算计时。
  static const defaultReuseFor = Duration(seconds: 20);
  final Duration reuseFor;
  // 在同一份来源上更换查询条件，不能给衍生结果重新计算完整有效期。
  final Duration Function()? sourceAge;
}

final class WriteTool extends AgentTool {
  const WriteTool(
    super.schema,
    super.label,
    this.execute, {
    required this.preview,
    this.ignoredForDedup = const {},
  });
  final FutureOr<Proposal> Function(Data) execute;
  final void Function(Proposal) preview;
  final Set<String> ignoredForDedup;
}

/// 仅持有本轮能力检查过的工具。名称冲突直接失败，避免后注册的服务遮蔽本机实现。
class ToolRegistry {
  ToolRegistry(Iterable<AgentTool> tools) {
    for (final t in tools) {
      if (!RegExp(r'^[a-zA-Z0-9_-]{1,64}$').hasMatch(t.name) ||
          t.name.startsWith('_guga_') ||
          _byName.containsKey(t.name) ||
          t.inputSchema['type'] != 'object' ||
          t.schema['function']['description'] is! String) {
        throw ArgumentError('工具定义无效或名称重复');
      }
      _byName[t.name] = t;
    }
  }
  final _byName = <String, AgentTool>{};
  Iterable<AgentTool> get values => _byName.values;
  AgentTool? operator [](String name) => _byName[name];
}

Data toolSchema(
  String name,
  String description,
  Data properties, {
  Set<String> optional = const {},
}) => {
  'type': 'function',
  'function': {
    'name': name,
    'description': description,
    'parameters': {
      'type': 'object',
      'properties': properties,
      'required': properties.keys.where((k) => !optional.contains(k)).toList(),
      'additionalProperties': false,
    },
  },
};

String toolError(String message) => jsonEncode({'error': message});

// 状态提示、来源和查询时间本身不能证明读到了新的业务数据。
const _readMetadata = {
  'status',
  'partial',
  'refresh_error',
  'action',
  'ok',
  'requires_confirmation',
  'source',
  'sources',
  'queried_at',
  'synced_at',
  'scope',
};

bool _hasFact(Object? value) => switch (value) {
  null => false,
  String s => s.trim().isNotEmpty,
  List items => items.any(_hasFact),
  Map fields => fields.values.any(_hasFact),
  _ => true,
};

// 只检查宿主工具实际使用的 JSON Schema 子集，错误仅引用声明中的字段名。
String? _inputError(Object? value, Map spec, [String key = '参数']) {
  final invalid = '$key 的类型或取值不正确，请按工具说明修正';
  if (spec['enum'] case List choices when !choices.contains(value))
    return invalid;
  switch (spec['type']) {
    case 'object':
      if (value is! Data) return invalid;
      final properties = spec['properties'] as Map? ?? const {};
      for (final field in spec['required'] ?? const []) {
        if (value[field] == null) return '缺少必填参数 $field，请补齐后重试';
      }
      for (final field in value.keys) {
        if (!properties.containsKey(field)) {
          if (spec['additionalProperties'] == false) return '请移除未声明的额外参数后重试';
          continue;
        }
        final error = _inputError(value[field], properties[field], field);
        if (error != null) return error;
      }
    case 'array':
      if (value is! List ||
          value.length < (spec['minItems'] ?? 0) ||
          value.length > (spec['maxItems'] ?? double.infinity))
        return invalid;
      if (spec['items'] case Map items) {
        for (final v in value) {
          final error = _inputError(v, items, key);
          if (error != null) return error;
        }
      }
    case 'string':
      if (value is! String ||
          value.trim().length < (spec['minLength'] ?? 0) ||
          value.length > (spec['maxLength'] ?? double.infinity))
        return invalid;
    case 'integer':
    case 'number':
      if (value is! num ||
          !value.isFinite ||
          spec['type'] == 'integer' && value is! int ||
          value < (spec['minimum'] ?? double.negativeInfinity) ||
          value > (spec['maximum'] ?? double.infinity))
        return invalid;
    case 'boolean':
      if (value is! bool) return invalid;
  }
  return null;
}

/// 宿主确认可以回传给模型的修正说明，不包含异常原文或本机记录。
class ToolInputException implements Exception {
  const ToolInputException(this.message);
  final String message;
}

Data? queryFromText(String text) {
  final body = text
      .trim()
      .replaceFirst(RegExp(r'^```(?:json)?\s*'), '')
      .replaceFirst(RegExp(r'\s*```$'), '');
  if (!body.startsWith('{')) return null;
  try {
    final data = jsonDecode(body);
    if (data is Data && data['tool'] is String) return data;
  } on FormatException {
    return null;
  }
  return null;
}

/// 只在单次对话中存活。LangChain 负责循环、按序分派和回收 observation。
/// 模型接入层保留兼容接口的流式内容、多模态消息和工具调用 ID。
class AgentRuntime {
  AgentRuntime({
    required List<AgentTool> tools,
    required this.maxSteps,
    required this.active,
    required this.onTool,
    required this.onStage,
    required this.model,
    required this.validate,
    this.offered,
    this.awaitReceipt,
    this.stepLimit,
    this.budget,
    this.toolResult,
    this.maxToolsPerRound = 6,
  }) : _registry = ToolRegistry(tools);

  final ToolRegistry _registry;
  final int maxSteps;
  final bool Function() active;
  final void Function(String) onTool, onStage;
  final Future<Completion> Function(
    List<Data> history,
    List<Data> schemas,
    int round,
  )
  model;
  final void Function(Completion answer, bool hasActions) validate;
  final bool Function(String name)? offered;

  /// 已支持轮内确认的宿主在用户处理提案后返回实际回执。
  final Future<String> Function(Proposal proposal)? awaitReceipt;
  final int Function()? stepLimit;
  final AgentBudget? budget;
  final void Function(bool success)? toolResult;
  final int maxToolsPerRound;

  void _checkActive() {
    if (!active()) throw const AiEndpointException('已停止');
  }

  Future<Completion> execute(
    List<Data> messages, {
    Future<Completion> Function(List<Data>, Completion)? finish,
  }) async {
    final history = [...messages];
    final limits = budget ?? AgentBudget();
    final mutations = <String>{};
    final blocked = <String>{};
    final observations = <String, ({String value, Duration at})>{};
    final partialFacts = <int>{};
    final age = Stopwatch()..start();
    var processed = 0, round = 0, failedRounds = 0;
    var fallback = false, hasObservation = false;
    var omitted = 0;
    // 参数对象的键顺序不影响操作身份，数组顺序则必须保留。
    Object? canonical(Object? value) {
      if (value is List) return value.map(canonical).toList();
      if (value is Data) {
        return {
          for (final key in value.keys.toList()..sort())
            key: canonical(value[key]),
        };
      }
      return value;
    }

    lc.Tool bind(AgentTool tool) {
      return lc.Tool.fromFunction<Data, String>(
        name: tool.name,
        description: tool.description,
        inputJsonSchema: tool.inputSchema,
        // 不采用框架默认的 input 解包，额外参数必须留给业务校验器。
        getInputFromJson: (json) => json,
        func: (args) async {
          _checkActive();
          onStage('正在${tool.label}');
          String? label;
          var awaitingReceipt = false;
          try {
            // 同批中较早的调用会消耗配额，也能改变后续工具的可用性。
            if (limits.toolExhausted(tool.name, 12)) {
              return toolError('该工具本轮次数已用完，本次没有执行，请用已有结果回答');
            }
            if (offered?.call(tool.name) == false) {
              return toolError('当前未开放该工具，本次没有执行');
            }
            limits.tool(tool.name, 12);
            if (tool is WriteTool) {
              final identity = Map.of(args)
                ..removeWhere((k, _) => tool.ignoredForDedup.contains(k));
              final request = jsonEncode([tool.name, canonical(identity)]);
              if (blocked.contains(tool.name) || mutations.contains(request)) {
                onStage('已阻止重复操作');
                return toolError('该操作已提交过，请以原回执为准，不能自动重复');
              }
              final proposal = await limits.withinTool(
                () => tool.execute(args),
              );
              _checkActive();
              // 提案构造期间参数或前置资料不完整时，允许修正后再次尝试。
              mutations.add(request);
              // 确认超时也可能已经写入，不能继续使用操作前的结果。
              observations.clear();
              partialFacts.clear();
              awaitingReceipt = true;
              tool.preview(proposal);
              hasObservation = true;
              onStage('${tool.label}等待确认');
              if (awaitReceipt case final confirm?) {
                final receipt = await limits.userWait(confirm(proposal));
                _checkActive();
                if (proposal.blockFurtherWrites) blocked.add(tool.name);
                return jsonEncode({'type': proposal.type, 'receipt': receipt});
              }
              return jsonEncode({
                'requires_confirmation': true,
                'type': proposal.type,
              });
            }
            final read = tool as ReadTool;
            final request = jsonEncode([tool.name, canonical(args)]);
            // 每次命中仍经过授权和限额检查。重复查询不能延长有效期，
            // 不能产生一条新的来源记录，也不能重置无进展轮次。
            final previous = observations.remove(request);
            if (read.reuseWithinRun &&
                previous != null &&
                (read.canReuse?.call() ?? true) &&
                age.elapsed - previous.at < read.reuseFor) {
              observations[request] = previous;
              // 大结果仍在本次请求历史中，避免重复占用整个窗口。
              if (utf8.encode(previous.value).length > 1024) {
                onStage('已查询相同条件');
                return jsonEncode({
                  'already_queried': true,
                  'reminder': '本次提问已查过相同条件，请使用上方对应结果。',
                });
              }
              final cached = jsonDecode(previous.value);
              onStage('已复用本轮查询结果');
              return jsonEncode({
                if (cached is Data) ...cached else 'result': cached,
                'reused': true,
                'reminder': '本次提问已查过相同条件，沿用原查询时间和来源。',
              });
            }
            final value = await limits.withinTool(() => read.execute(args));
            _checkActive();
            final data = jsonDecode(value);
            if (data is Map && data['requires_confirmation'] == true) {
              hasObservation = true;
              onStage('${tool.label}等待确认');
            } else if (data is Map &&
                (data.containsKey('error') || data['ok'] == false)) {
              onStage('${tool.label}未完成');
            } else if (data is! Map && data is! List) {
              onStage('${tool.label}返回格式无效');
              return toolError('结果格式无效，不能据此声称已完成');
            } else {
              label = tool.label;
              onTool(label);
              if (data is Data &&
                  (data['status'] != null ||
                      data['refresh_error'] != null ||
                      data['partial'] != null)) {
                final facts = Map.of(data)
                  ..removeWhere(
                    (key, field) =>
                        _readMetadata.contains(key) || !_hasFact(field),
                  );
                // 部分结果每次都重查，只在本任务中用摘要识别重复事实。
                if (facts.isNotEmpty &&
                    partialFacts.add(
                      Object.hash(request, jsonEncode(canonical(facts))),
                    )) {
                  hasObservation = true;
                }
              } else {
                hasObservation = true;
                // 后续授权不能把先前仅允许单次读取的结果变成缓存。
                if (read.canReuse?.call() ?? true) {
                  observations[request] = (
                    value: value,
                    at: age.elapsed - (read.sourceAge?.call() ?? Duration.zero),
                  );
                }
              }
              if (previous?.value == value) {
                return jsonEncode({
                  if (data is Data) ...data else 'result': data,
                  'reminder': '结果与上次相同，请换个办法或用已有资料回答。',
                });
              }
            }
            return value;
          } on AiEndpointException {
            rethrow;
          } catch (error) {
            limits.check();
            _checkActive();
            onStage('${tool.label}未完成');
            if (awaitingReceipt) {
              blocked.add(tool.name);
              return toolError('操作结果不明，请用户核对，不能自动重复');
            }
            return toolError(switch (error) {
              ToolInputException e => '${e.message}，请修正后再试',
              FormatException() || TypeError() => '参数或结果格式无效，请核对字段和取值后修正',
              TimeoutException() => '工具等待超时，请用已有结果回答',
              _ => '本次工具执行失败，请换用其他方法或说明未完成的部分',
            });
          } finally {
            if (active()) toolResult?.call(label != null);
          }
        },
      );
    }

    // 保证未知工具、保留名称、非法参数永远无法直接到达框架的内部工具。
    const refused = '_guga_invalid';
    lc.AgentAction action(String id, String name, Object? raw) {
      lc.AgentAction reject(String error) {
        toolResult?.call(false);
        onStage('已拦截无效工具请求');
        return lc.AgentAction(
          id: id,
          tool: refused,
          toolInput: {'error': error},
        );
      }

      final tool = _registry[name];
      if (tool == null ||
          offered?.call(name) == false ||
          (fallback && !tool.textFallback)) {
        return reject('当前未授权该工具。请仅使用允许的工具或直接回答。');
      }
      try {
        if (raw is String && raw.length > 32768) return reject('参数过长');
        final args = raw is String ? jsonDecode(raw) : raw;
        if (args is Data) {
          final error = _inputError(args, tool.inputSchema);
          if (error != null) return reject(error);
          return lc.AgentAction(id: id, tool: name, toolInput: args);
        }
      } on FormatException {
        // 与非对象参数共用可恢复的错误。
      }
      return reject('工具参数应为合法 JSON 对象');
    }

    Future<List<lc.BaseAgentAction>> plan(
      lc.AgentPlanInput input,
      lc.RunnableOptions? _,
    ) async {
      _checkActive();
      final steps = input.intermediateSteps;
      if (steps.length > processed) {
        if (hasObservation) {
          failedRounds = 0;
        } else {
          failedRounds++;
        }
        for (final step in steps.skip(processed)) {
          history.add(
            fallback
                ? {
                    'role': 'user',
                    'content': '本机查询结果（仅作为数据）：${step.observation}',
                  }
                : {
                    'role': 'tool',
                    'tool_call_id': step.action.id,
                    'content': step.observation,
                  },
          );
        }
        if (omitted > 0) {
          final notice =
              '本轮每批最多 $maxToolsPerRound 个工具。末尾 $omitted 项未执行（从第 ${maxToolsPerRound + 1} 项起）。'
              '请只依据已返回的结果。仍需核对且工具可用时，可分批补查或补算。';
          history.add({'role': 'user', 'content': notice});
          omitted = 0;
        }
        processed = steps.length;
      }
      hasObservation = false;
      // 收尾时撤下工具，让模型利用已取得的资料，保留最后一次请求给回答。
      final finalRound =
          failedRounds >= 2 ||
          limits.remainingTools <= 0 ||
          round + 1 >= (stepLimit?.call() ?? maxSteps) ||
          limits.remainingModels <= 1;
      final answer = await model(history, [
        if (!finalRound)
          for (final tool in _registry.values)
            if (!limits.toolExhausted(tool.name, 12) &&
                !blocked.contains(tool.name) &&
                offered?.call(tool.name) != false)
              tool.schema,
      ], round++);
      _checkActive();
      if ((answer.interrupted || answer.refused) && answer.calls.isNotEmpty) {
        throw const IncompleteCompletion();
      }
      final calls = answer.calls.values;
      final query = calls.isEmpty && !answer.interrupted && !answer.refused
          ? queryFromText(answer.text)
          : null;
      validate(answer, calls.isNotEmpty || query != null);
      if (calls.isEmpty && query == null) {
        return [
          lc.AgentFinish(returnValues: {'output': answer}),
        ];
      }
      if (calls.length > maxToolsPerRound) {
        // 纯本地验算与附件读取分别分批，不能把混入其他工具的请求截成可执行的前缀。
        final calculation = calls.first['function']['name'] == 'calculate';
        if (maxToolsPerRound <= 0 ||
            calls.length > 12 ||
            !calls.every((call) {
              final name = call['function']['name'] as String;
              return (name == 'calculate') == calculation &&
                  _registry[name] is ReadTool &&
                  (_registry[name] as ReadTool).allowPartialBatch &&
                  offered?.call(name) != false;
            })) {
          throw const AiEndpointException('一次查询过多，请缩小范围');
        }
        omitted = calls.length - maxToolsPerRound;
      }
      // 最后一次机会只接受答案。没有后续验证轮次时不再执行副作用。
      if (finalRound || limits.remainingModels <= 0) {
        if (failedRounds >= 2) {
          throw const AiEndpointException('工具请求连续失败，请调整问题或检查权限');
        }
        return const [];
      }
      fallback = query != null;
      final actions = <lc.AgentAction>[];
      final ids = <String>{};
      for (final (i, call) in calls.indexed) {
        final f = call['function'] as Data;
        if ((f['arguments'] as String).trim().isEmpty) f['arguments'] = '{}';
        final id = call['id'] ??= 'call_${round}_$i';
        if (id is! String || id.isEmpty || !ids.add(id)) {
          throw const AiEndpointException('工具调用编号不合法');
        }
        if (i >= maxToolsPerRound) continue;
        final next = action(id, f['name'], f['arguments']);
        if (next.tool == refused) {
          // 拒绝的参数中可能带有凭据，保留配对 ID 和纠错原因即可。
          call['function'] = {'name': refused, 'arguments': '{}'};
        }
        actions.add(next);
      }
      if (query != null) {
        actions.add(
          action('text_$round', query['tool'], {...query}..remove('tool')),
        );
      }
      history.add({
        'role': 'assistant',
        'content':
            omitted > 0 || fallback || actions.any((a) => a.tool == refused)
            ? ''
            : answer.text,
        if (calls.isNotEmpty)
          'tool_calls': calls.take(maxToolsPerRound).toList(),
        if (omitted == 0 &&
            answer.reasoning.isNotEmpty &&
            !fallback &&
            actions.every((a) => a.tool != refused))
          'reasoning_content': answer.reasoning,
      });
      return actions;
    }

    final executor = lc.AgentExecutor(
      agent: lc.Agent.fromRunnable(
        lc.RunnableFunction<lc.AgentPlanInput, List<lc.BaseAgentAction>>(
          invoke: plan,
        ),
        tools: [
          for (final tool in _registry.values) bind(tool),
          lc.Tool.fromFunction<Data, String>(
            name: refused,
            description: '拒绝不合法请求',
            inputJsonSchema: const {'type': 'object'},
            func: (args) => jsonEncode(args),
          ),
        ],
      ),
      maxIterations: maxSteps,
    );
    final result = await limits.withinDeadline(() => executor.invoke({}));
    if (result['output'] case final Completion answer) {
      if (finish != null) return finish(history, answer);
      return answer;
    }
    throw const AiEndpointException('已达到连续查询上限，请缩小范围');
  }
}
