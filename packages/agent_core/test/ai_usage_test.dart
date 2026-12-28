import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:agent_core/agent_core.dart';

class LoopbackHttp extends HttpOverrides {}

/// 保留接收端原始字节，响应可等到宿主撤权或切换会话之后再放行。
class ModelLoopback implements AiEndpoint {
  ModelLoopback._(this.server);

  final HttpServer server;
  final bytes = <List<int>>[];
  final replies = <FutureOr<void> Function(HttpResponse)>[];
  List<Data> get bodies => [
    for (final b in bytes) jsonDecode(utf8.decode(b)) as Data,
  ];
  Uri get url => Uri.parse('http://127.0.0.1:${server.port}/completions');
  String get model => 'test';
  Map<String, String> get headers => {'X-Agent-Task-Id': 'local'};

  static Future<ModelLoopback> start() async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    final model = ModelLoopback._(server);
    server.listen((request) async {
      model.bytes.add(
        await request.fold<List<int>>([], (a, b) => a..addAll(b)),
      );
      final response = request.response;
      response.headers.contentType = ContentType.json;
      if (model.replies.isEmpty) {
        response.statusCode = 500;
      } else {
        await model.replies.removeAt(0)(response);
      }
      await response.close();
    });
    return model;
  }

  static Data answer(String text, {Data? usage}) => {
    'choices': [
      {
        'message': {'content': text},
      },
    ],
    if (usage != null) 'usage': usage,
  };

  void reply(String text, {Data? usage}) {
    replies.add((res) => res.write(jsonEncode(answer(text, usage: usage))));
  }

  void tool(String name, Data args, {Data? usage}) {
    replies.add(
      (res) => res.write(
        jsonEncode({
          'choices': [
            {
              'message': {
                'tool_calls': [
                  {
                    'id': 'call-1',
                    'type': 'function',
                    'function': {'name': name, 'arguments': jsonEncode(args)},
                  },
                ],
              },
            },
          ],
          if (usage != null) 'usage': usage,
        }),
      ),
    );
  }
}

Future<Completion> runAgent(
  HttpClient client,
  AiEndpoint endpoint,
  List<Data> messages, {
  required AgentBudget budgetOverride,
}) {
  final exchange = ModelExchange(client, budgetOverride);
  final adapter = ModelAdapter();
  return AgentRuntime(
    tools: [
      ReadTool(
        toolSchema('calculate', '计算', {
          'expr': {
            'type': 'object',
            'properties': {
              'op': {'type': 'string'},
              'args': {'type': 'array', 'items': {'type': 'number'}},
            },
            'required': ['op', 'args'],
          },
        }),
        '计算',
        (args) => jsonEncode({
          'value': (args['expr']['args'] as List).reduce((a, b) => a + b),
        }),
      ),
    ],
    budget: budgetOverride,
    maxSteps: 3,
    active: () => true,
    onTool: (_) {},
    onStage: (_) {},
    validate: (_, _) {},
    model: (history, schemas, round) => exchange.complete(
      endpoint,
      adapter,
      history,
      schemas,
      inputTokens: 100,
      update: (_) {},
    ),
  ).execute(messages);
}

Stream<List<int>> _events(List<Data> events) => Stream.value(
  utf8.encode(
    [
      for (final event in events) 'data: ${jsonEncode(event)}\n\n',
      'data: [DONE]\n\n',
    ].join(),
  ),
);

void main() {
  Future<(ModelLoopback, HttpClient)> setupModel() async {
    final model = await ModelLoopback.start();
    final client = HttpOverrides.runWithHttpOverrides(
      HttpClient.new,
      LoopbackHttp(),
    );
    addTearDown(() => client.close(force: true));
    return (model, client);
  }

  void reject(ModelLoopback model, String key, {int status = 400}) {
    model.replies.add((res) {
      res.statusCode = status;
      res.write(
        jsonEncode({
          'error': {'param': key, 'message': 'unsupported echo_PRIVATE'},
        }),
      );
    });
  }

  Future<Completion> chat(
    ModelLoopback model,
    HttpClient client,
    AgentBudget budget, {
    void Function()? check,
    void Function(Completion)? update,
    int? maxTokens,
  }) => ModelExchange(client, budget).chat(
    model,
    ModelAdapter(),
    [
      {'role': 'user', 'content': '提问'},
    ],
    [toolSchema('probe', '查询', {})],
    update: update ?? (_) {},
    checkAccess: check,
    maxTokens: maxTokens,
  );

  for (final scenario in [
    '断流',
    '正文停滞',
    '长度截断',
    '空答',
    '补写失败',
    '补写超时',
    '补写索要工具',
    '服务繁忙',
  ]) {
    test('只允许在安全断点继续正文 · $scenario', () async {
      final (model, client) = await setupModel();
      final hold = Completer<void>();
      model.replies.add((res) async {
        final empty = scenario == '空答';
        res.bufferOutput = false;
        final delta = {
          'delta': {'content': empty ? '' : '前文'},
          if (empty || scenario == '长度截断')
            'finish_reason': empty ? 'stop' : 'length',
        };
        res.write(
          'data: ${jsonEncode({
            'choices': [delta],
          })}\n\n',
        );
        if (scenario == '正文停滞') {
          await res.flush();
          await hold.future;
        }
        if (scenario == '服务繁忙')
          res.write('data: {"error":{"message":"busy"}}\n\n');
      });
      if (scenario == '补写失败') {
        reject(model, 'unknown', status: 503);
      } else if (scenario == '补写超时') {
        model.replies.add((_) => hold.future);
      } else if (scenario == '补写索要工具') {
        model.tool('probe', {});
      } else {
        model.replies.add(
          (res) => res.write(
            'data: {"choices":[{"delta":{"content":"前"}}]}\n\n'
            'data: {"choices":[{"delta":{"content":"文后文"}}]}\n\ndata: [DONE]\n\n',
          ),
        );
      }
      final updates = <String>[];
      final budget = AgentBudget(deadline: const Duration(seconds: 3));
      final result = await chat(
        model,
        client,
        budget,
        update: (c) => updates.add(c.text),
      ).whenComplete(hold.complete);
      expect(result.calls, isEmpty);
      expect(model.bodies, hasLength(scenario == '服务繁忙' ? 1 : 2));
      if (scenario != '服务繁忙') {
        expect(model.bodies.last, isNot(contains('tools')));
        if (scenario != '空答') {
          expect(
            model.bodies.last['messages'][1],
            containsPair('content', '前文'),
          );
        }
      }
      if (['补写失败', '补写超时', '补写索要工具', '服务繁忙'].contains(scenario)) {
        expect(result.text, startsWith('前文'));
        expect(result.text, contains('回答中断'));
      } else {
        expect(result.text, '前文后文');
        expect(updates, isNot(contains('前文前')));
      }
    });
  }

  for (final reason in ['length', 'content_filter', 'refusal']) {
    test('截断、过滤或拒答都不交付残缺工具 · $reason', () async {
      final (model, client) = await setupModel();
      model.replies.add((res) {
        res.write(
          jsonEncode({
            'choices': [
              {
                'finish_reason': reason,
                'message': {
                  if (reason == 'refusal')
                    'refusal': '不能回答'
                  else
                    'content': '开头',
                  'tool_calls': [
                    {
                      'function': {'name': 'probe', 'arguments': '{'},
                    },
                  ],
                },
              },
            ],
          }),
        );
      });
      final result = chat(model, client, AgentBudget());
      if (reason == 'length') {
        await expectLater(result, throwsA(isA<AiEndpointException>()));
      } else {
        final value = await result;
        expect(value.calls, isEmpty);
        expect(value.text, reason == 'refusal' ? '不能回答' : '开头');
      }
      expect(model.bodies, hasLength(1));
    });
  }

  for (final (code, after, error, mayRetry) in [
    (429, '0', 'rate_limit_exceeded', true),
    (429, '1', 'rate_limit_exceeded', true),
    (429, '0', 'insufficient_quota', false),
    (503, '31', 'overloaded', false),
    (503, '999999999999999999999', 'overloaded', false),
    (503, '0', 'overloaded', true),
    (200, '0', 'permission_error', false),
    (200, '0', 'invalid_request_error', false),
    (200, '0', 'insufficient_quota', false),
    (200, '0', 'overloaded', true),
  ]) {
    test('区分临时繁忙和明确拒绝，最后一包撤下工具 · $code $error $after', () async {
      final (model, client) = await setupModel();
      final budget = AgentBudget(maxRequests: 2);
      var checked = 0;
      model.replies.add((res) {
        res.statusCode = code;
        res.headers.set(HttpHeaders.retryAfterHeader, after);
        res.write(
          jsonEncode({
            'error': {'code': error, 'message': 'busy echo_PRIVATE'},
          }),
        );
      });
      model.reply('已恢复');
      final answer = chat(model, client, budget, check: () => checked++);
      if (mayRetry) {
        expect((await answer).text, '已恢复');
        if (after == '1') {
          expect(
            budget.elapsed,
            greaterThanOrEqualTo(const Duration(seconds: 1)),
          );
        }
        expect(model.bodies.first, contains('tools'));
        expect(model.bodies.last, isNot(contains('tools')));
        expect(checked, greaterThanOrEqualTo(2));
      } else {
        await expectLater(
          answer,
          throwsA(
            isA<AiEndpointException>()
                .having(
                  (e) => e.kind,
                  '类别',
                  code == 503 ? AiErrorKind.interrupted : AiErrorKind.rejected,
                )
                .having(
                  (e) => e.message,
                  '提示',
                  isNot(contains('echo_PRIVATE')),
                ),
          ),
        );
      }
      expect(model.bodies, hasLength(mayRetry ? 2 : 1));
    });
  }

  test('最大输出兼容回退保留硬限，二次拒绝不再发包', () async {
    final (model, client) = await setupModel();
    reject(model, 'max_tokens');
    reject(model, 'max_completion_tokens');
    await expectLater(
      chat(model, client, AgentBudget(), maxTokens: 4096),
      throwsA(isA<AiEndpointException>()),
    );
    expect(model.bodies, hasLength(2));
    expect(model.bodies.first, containsPair('max_tokens', 4096));
    expect(model.bodies.last, containsPair('max_completion_tokens', 4096));
  });

  test('续写前授权失效，拦下补写和首稿', () async {
    final (model, client) = await setupModel();
    var checks = 0;
    model.replies.add(
      (res) => res.write('data: {"choices":[{"delta":{"content":"前文"}}]}\n\n'),
    );
    await expectLater(
      chat(
        model,
        client,
        AgentBudget(),
        check: () {
          if (++checks >= 3) throw const AiEndpointException('已撤权');
        },
      ),
      throwsA(isA<AiEndpointException>().having((e) => e.message, '提示', '已撤权')),
    );
    expect(model.bodies, hasLength(1));
  });

  test('重定向到另一来源仍停止，不追随转发', () async {
    final (model, client) = await setupModel();
    final other = await ModelLoopback.start();
    model.replies.add((res) {
      res.statusCode = HttpStatus.seeOther;
      res.headers.set(HttpHeaders.locationHeader, other.url.toString());
    });
    await expectLater(
      chat(model, client, AgentBudget()),
      throwsA(isA<AiEndpointException>()),
    );
    expect(other.bytes, isEmpty);
  });

  test('服务不支持工具时用 JSON 查询，查询后返回回答', () async {
    final (model, client) = await setupModel();
    reject(model, 'tools');
    model.reply('{"tool":"get_exams"}');
    model.reply('暂无考试');
    final log = <String>[];
    var text = '';
    final budget = AgentBudget();
    final adapter = ModelAdapter();
    final exchange = ModelExchange(client, budget);
    await AgentRuntime(
      tools: [
        ReadTool(
          toolSchema('get_exams', '查询考试', {}),
          '查询考试',
          (_) => '[]',
          textFallback: true,
        ),
      ],
      budget: budget,
      maxSteps: 3,
      active: () => true,
      onStage: (_) {},
      onTool: log.add,
      validate: (_, _) {},
      model: (history, schemas, round) => exchange.complete(
        model,
        adapter,
        history,
        schemas,
        inputTokens: 100,
        update: (v) => text = v.text,
      ),
    ).execute([
      {'role': 'user', 'content': '查考试'},
    ]);
    final requests = model.bodies;
    expect(requests.first['tools'], isNotEmpty);
    expect(requests.last['tools'], isNull);
    expect(log, ['查询考试']);
    expect(text, '暂无考试');
  });

  test('拒绝 effort、stream_options、max_tokens 和工具逐次记账', () async {
    final (model, client) = await setupModel();
    final budget = AgentBudget();
    final stages = <String>[];
    final adapter = ModelAdapter(
      effort: {'reasoning_effort': 'low'},
      activity: stages.add,
    );
    for (final key in [
      'reasoning_effort',
      'stream_options',
      'max_tokens',
      'tools',
    ]) {
      reject(model, key);
    }
    model.reply('完成');
    await ModelExchange(client, budget).complete(
      model,
      adapter,
      [],
      [toolSchema('get_exams', '查询考试', {})],
      inputTokens: 100,
      outputTokens: 2048,
      update: (_) {},
    );
    final requests = model.bodies;
    expect(requests, hasLength(5));
    final log = stages.join('\n');
    expect(log, isNot(contains('echo_PRIVATE')));
    for (final (i, name, metric) in [
      (0, 'reasoning_effort', 'effortFallbacks'),
      (1, 'stream_options', 'streamFallbacks'),
      (2, 'max_tokens', 'outputFallbacks'),
      (3, 'tools', 'toolFallbacks'),
    ]) {
      expect(requests[i], contains(name));
      expect(requests[i + 1], isNot(contains(name)));
      expect(log, contains('接口拒绝 $name'));
      expect(adapter.metrics[metric], 1);
    }
    expect(budget.counts['modelRequests'], 5);
    expect(budget.counts['compatibilityRetries'], 4);
    expect(budget.snapshot['output'], 5 * 2048);
  });
  test('thinking 独立降级，鉴权与限流不重试、不写能力', () async {
    final (model, client) = await setupModel();
    final budget = AgentBudget();
    final exchange = ModelExchange(client, budget);
    final stages = <String>[];
    const effort = {
      'reasoning_effort': 'low',
      'thinking': {'type': 'enabled'},
    };
    final adapter = ModelAdapter(effort: effort, activity: stages.add);
    reject(model, 'thinking');
    model.reply('完成');
    Future<Completion> send(ModelAdapter a) =>
        exchange.complete(model, a, [], [], inputTokens: 100, update: (_) {});
    expect((await send(adapter)).text, '完成');
    expect(model.bodies.first['thinking'], {'type': 'enabled'});
    expect(model.bodies.last.containsKey('thinking'), isFalse);
    expect(model.bodies.last['reasoning_effort'], 'low');
    expect(adapter.snapshot['thinking'], isFalse);
    expect(adapter.snapshot['reasoning_effort'], isTrue);
    expect(stages.join(), contains('thinking.type=enabled'));
    expect(budget.counts['compatibilityRetries'], 1);
    for (final code in [401, 429, 502]) {
      final before = model.bytes.length;
      reject(model, 'reasoning_effort', status: code);
      final fresh = ModelAdapter(effort: effort);
      await expectLater(send(fresh), throwsA(isA<AiEndpointException>()));
      expect(model.bytes.length, before + 1);
      expect(fresh.snapshot, isEmpty);
    }
  });
  test('M2A S3 费用硬上限不因兼容重试释放，不能撤掉硬输出限制', () async {
    const policy = TaskLimits(
      inputPrice: 1,
      outputPrice: 1,
      cost: 1,
      output: 3000,
    );

    final (model, client) = await setupModel();
    final budget = AgentBudget(policy: policy);
    final adapter = ModelAdapter(effort: {'reasoning_effort': 'low'});
    reject(model, 'reasoning_effort');
    reject(model, 'max_tokens');
    model.reply('完成');
    await expectLater(
      ModelExchange(client, budget).complete(
        model,
        adapter,
        [],
        [],
        inputTokens: 100,
        outputTokens: 2000,
        update: (_) {},
      ),
      throwsA(isA<AiEndpointException>()),
    );
    expect(model.bodies.map((r) => r['max_tokens']), [2000, 1000]);
    expect(budget.counts['estimatedMicros'], greaterThan(3000));
    expect(adapter.metrics['effortFallbacks'], 1);
    expect(adapter.metrics['outputFallbacks'], isNull);
    expect(budget.counts['compatibilityRetries'], 1);
  });

  test('SSE 跨 UTF8 字节解析思考、工具增量、用量和断流', () async {
    final bytes = utf8.encode(
      'data: {"choices":[{"delta":{"reasoning_content":"想","tool_calls":[{"index":0,"id":"1","function":{"name":"get_exams","arguments":"{"}}]}}]}\n\ndata: {"choices":[{"delta":{"tool_calls":[{"index":0,"function":{"arguments":"}"}}]}}]}\ndata: {"choices":[],"usage":{"total_tokens":98}}\ndata: [DONE]\n',
    );
    final c = await readCompletion(
      Stream.fromIterable(bytes.map((v) => [v])),
      (_) {},
    );
    expect(c.calls[0]!['function']['arguments'], '{}');
    expect(c.usage, 98);
    expect(c.reasoning, '想');
    await expectLater(
      readCompletion(
        Stream.value(
          utf8.encode('data: {"choices":[{"delta":{"content":"中"}}]}\n'),
        ),
        (_) {},
      ),
      throwsA(isA<AiEndpointException>()),
    );
  });
  test('兼容一次性分段正文', () async {
    final bytes = utf8.encode(
      jsonEncode({
        'choices': [
          {
            'message': {
              'content': [
                {'type': 'text', 'text': '第'},
                {'type': 'text', 'text': '三级'},
              ],
            },
          },
        ],
      }),
    );
    final answer = await readCompletion(
      Stream.fromIterable(bytes.map((b) => [b])),
      (_) {},
    );
    expect(answer.text, '第三级');
  });
  test('流式伪工具协议不展示、不执行、不计正常回答，代码中的协议示例保留', () async {
    for (final body in [
      '<｜｜DSML｜｜ calls><｜｜DSML｜｜ invoke name="a">secret</｜｜DSML｜｜ invoke>',
      '<|DSML|function_calls>private',
      '<tool_call>{"name":"a","arguments":{}}</tool_call>',
      '<function_calls>\n<invoke name="b">',
    ]) {
      final frames = [
        for (final char in body.split(''))
          'data: ${jsonEncode({
            'choices': [
              {
                'delta': {'content': char},
              },
            ],
          })}\n',
        'data: [DONE]\n',
      ];
      final shown = <String>[];
      await expectLater(
        readCompletion(Stream.fromIterable(frames.map(utf8.encode)), (c) {
          shown.add(beforeToolProtocol(c.text));
        }),
        throwsA(isA<AiEndpointException>()),
      );
      expect(shown.every((s) => s.isEmpty), isTrue);
      final sample = '协议示例\n```xml\n$body\n```\n普通比较 a < b。';
      final json = jsonEncode({
        'choices': [
          {
            'message': {'content': sample},
          },
        ],
      });
      expect(
        (await readCompletion(Stream.value(utf8.encode(json)), (_) {})).text,
        sample,
      );
    }
  });

  test('重试前的错误响应与截断末帧上报分别记账，不释放预算', () async {
    final model = await ModelLoopback.start();
    model.replies.add((res) {
      res.statusCode = 400;
      res.write(
        jsonEncode({
          'error': {'message': 'stream_options unsupported'},
          'usage': {'prompt_tokens': 3, 'completion_tokens': 0},
        }),
      );
    });
    model.replies.add((res) {
      res.write(
        jsonEncode({
          'choices': [
            {
              'message': {'content': 'part'},
              'finish_reason': 'length',
            },
          ],
          'usage': {
            'prompt_tokens': 20,
            'completion_tokens': 4,
            'prompt_tokens_details': {'cached_tokens': 6},
          },
        }),
      );
    });
    final client = HttpOverrides.runWithHttpOverrides(
      HttpClient.new,
      LoopbackHttp(),
    );
    addTearDown(() => client.close(force: true));
    final budget = AgentBudget();
    await expectLater(
      runAgent(client, model, [
        {'role': 'user', 'content': '你好'},
      ], budgetOverride: budget),
      throwsA(
        isA<AiEndpointException>().having(
          (e) => e.message,
          '原因',
          contains('输出达到限制'),
        ),
      ),
    );
    expect(model.bytes, hasLength(2));
    expect(budget.usageCounts['reportedRequests'], 2);
    expect(budget.usageCounts['reportedInputTokens'], 23);
    expect(budget.usageCounts['reportedOutputTokens'], 4);
    expect(budget.usageCounts['cacheComparableInputTokens'], 20);
    expect(budget.usageCounts['cacheComparableReadTokens'], 6);
    expect(
      budget.snapshot['input'],
      budget.usageCounts['estimatedInputTokens'],
    );
    expect(budget.counts['inputTokens'], isNull);
  });

  for (final scenario in ['简单问答', '计算工具', '兼容重试']) {
    test('开关观测请求逐字节、工具及预算相同：$scenario', () async {
      final model = await ModelLoopback.start();
      final client = HttpOverrides.runWithHttpOverrides(
        HttpClient.new,
        LoopbackHttp(),
      );
      addTearDown(() => client.close(force: true));
      final multi = scenario == '计算工具', retry = scenario == '兼容重试';
      final n = multi || retry ? 2 : 1;
      Future<AgentBudget> send(bool enabled) async {
        final budget = AgentBudget(
          observeUsage: enabled,
          policy: const TaskLimits(input: 50000, output: 7500),
        );
        if (retry) {
          model.replies.add((res) {
            res.statusCode = 400;
            res.write('stream_options unsupported');
          });
        }
        if (multi) {
          model.tool(
            'calculate',
            {
              'expr': {
                'op': 'add',
                'args': [1, 2],
              },
            },
            usage: {
              'input_tokens': 12,
              'cache_read_input_tokens': 5,
              'cache_creation_input_tokens': 4,
              'output_tokens': 6,
            },
          );
        }
        model.replies.add((res) {
          res.headers.contentType = ContentType(
            'text',
            'event-stream',
            charset: 'utf-8',
          );
          const last = {
            'usage': {
              'prompt_tokens': 60,
              'completion_tokens': 7,
              'prompt_tokens_details': {'cached_tokens': 0},
            },
          };
          res.write(
            'data: ${jsonEncode(ModelLoopback.answer("ok"))}\n\n'
            'data: ${jsonEncode(last)}\n\ndata: ${jsonEncode(last)}\n\ndata: [DONE]\n\n',
          );
        });
        final answer = await runAgent(client, model, [
          {'role': 'user', 'content': multi ? '计算 1+2' : '你好'},
        ], budgetOverride: budget);
        expect(answer.text, 'ok');
        expect(answer.cacheReadTokens, enabled ? 0 : isNull);
        expect(model.replies, isEmpty);
        return budget;
      }

      final off = await send(false);
      expect(off.usageCounts, isEmpty);
      expect(off.requestUsage, isEmpty);
      final on = await send(true);
      expect(model.bytes, hasLength(2 * n));
      expect(model.bytes.skip(n), equals(model.bytes.take(n)));
      final bodies = model.bodies;
      for (var i = 0; i < n; i++) {
        expect(bodies[i]['tools'], bodies[i + n]['tools']);
        expect(bodies[i]['max_tokens'], bodies[i + n]['max_tokens']);
      }
      expect(on.snapshot..remove('spentMs'), off.snapshot..remove('spentMs'));
      expect(on.allocation(1, 7500), off.allocation(1, 7500));
      expect(on.usageCounts['usageRequests'], n);
      expect(on.usageCounts['reportedRequests'], multi ? 2 : 1);
      expect(on.usageCounts['reportedInputTokens'], multi ? 81 : 60);
      expect(on.usageCounts['reportedOutputTokens'], multi ? 13 : 7);
      expect(on.usageCounts['cacheReadTokens'], multi ? 5 : 0);
      expect(on.usageCounts['cacheWriteTokens'], multi ? 4 : isNull);
      if (multi) {
        expect(bodies[1]['messages'].last['role'], 'tool');
        expect(jsonDecode(bodies[1]['messages'].last['content'])['value'], 3);
        expect(on.counts['toolAttempts'], 1);
        expect(bodies[1]['max_tokens'], 3404);
      }
      if (retry) {
        expect(bodies.first, contains('stream_options'));
        expect(bodies[1], isNot(contains('stream_options')));
        expect(on.counts['compatibilityRetries'], 1);
        expect(on.requestUsage.first['reportedInputTokens'], isNull);
      }
    });
  }

  test('辅助请求单独上报输入，保留原预留和显式零', () async {
    final model = await ModelLoopback.start();
    model.reply(
      'ok',
      usage: {
        'prompt_tokens': 0,
        'prompt_tokens_details': {'cached_tokens': 0},
      },
    );
    final client = HttpOverrides.runWithHttpOverrides(
      HttpClient.new,
      LoopbackHttp(),
    );
    addTearDown(() => client.close(force: true));
    final budget = AgentBudget();
    await ModelExchange(client, budget).complete(
      model,
      ModelAdapter(),
      [
        {'role': 'user', 'content': 'test'},
      ],
      [],
      inputTokens: 50,
      update: (_) {},
    );
    expect(budget.usageCounts['reportedInputTokens'], 0);
    expect(budget.usageCounts['reportedOutputTokens'], isNull);
    expect(budget.usageCounts['cacheReadTokens'], 0);
    expect(budget.snapshot['input'], 50);
  });

  test('请求分母、部分上报与缓存同批分母彼此独立，异常不截断，恢复不依赖观测', () {
    final budget = AgentBudget()
      ..model(input: 80, output: 20)
      ..observe(const TokenUsage(input: 10, read: 15, output: 3))
      ..usage(10, 3)
      ..usage(10, 3)
      ..model(input: 70, output: 20)
      ..observe(const TokenUsage(input: 21))
      ..model(input: 60, output: 20)
      ..totalUsage(0)
      ..model(input: 50, output: 20)
      ..cancel()
      ..usage(123, 123);
    expect(budget.usageCounts, {
      'usageRequests': 4,
      'reportedRequests': 3,
      'estimatedInputTokens': 260,
      'reportedInputTokens': 31,
      'reportedOutputTokens': 3,
      'cacheReadTokens': 15,
      'cacheComparableRequests': 1,
      'cacheComparableInputTokens': 10,
      'cacheComparableReadTokens': 15,
      'cacheAnomalies': 1,
    });
    expect(budget.snapshot['input'], 190);
    expect(budget.snapshot['output'], 63);
    expect(
      budget.snapshot.keys.toSet().intersection(
        budget.usageCounts.keys.toSet(),
      ),
      isEmpty,
    );
    expect(
      budget.counts.keys.toSet().intersection(budget.usageCounts.keys.toSet()),
      isEmpty,
    );
    final restored = AgentBudget.restore({
      ...budget.snapshot,
      for (final key in budget.usageCounts.keys) key: 'invalid',
    }, const TaskLimits());
    expect(restored.counts, budget.counts);
    expect(restored.usageCounts['usageRequests'], 0);
    expect(restored.usageCounts['cacheReadTokens'], isNull);
  });

  test('未收到用量即取消，迟到的拆分、总量和缓存均不计入', () {
    final budget = AgentBudget()
      ..model()
      ..cancel()
      ..observe(const TokenUsage(input: 10, read: 3, write: 0))
      ..usage(10, 1)
      ..totalUsage(11);
    expect(budget.usageCounts['usageRequests'], 1);
    expect(budget.usageCounts['reportedRequests'], 0);
    expect(budget.usageCounts['reportedInputTokens'], isNull);
    expect(budget.usageCounts['cacheReadTokens'], isNull);
    expect(budget.usageCounts['cacheWriteTokens'], isNull);
  });

  test('非流式 Chat、Responses、Anthropic 的总输入和读写按各自包含关系计算', () async {
    for (final (usage, input, read, write) in [
      (
        {
          'prompt_tokens': 30,
          'completion_tokens': 4,
          'prompt_tokens_details': {'cached_tokens': 11},
        },
        30,
        11,
        null,
      ),
      (
        {
          'input_tokens': 30,
          'output_tokens': 4,
          'input_tokens_details': {'cached_tokens': 0},
        },
        30,
        0,
        null,
      ),
      (
        {
          'input_tokens': 30,
          'output_tokens': 4,
          'cache_read_input_tokens': 11,
          'cache_creation_input_tokens': 9,
        },
        50,
        11,
        9,
      ),
    ]) {
      final result = await readCompletion(
        Stream.value(
          utf8.encode(
            jsonEncode({
              'choices': [
                {
                  'message': {'content': 'ok'},
                },
              ],
              'usage': usage,
            }),
          ),
        ),
        (_) {},
      );
      expect(result.inputTokens, input);
      expect(result.outputTokens, 4);
      expect(result.cacheReadTokens, read);
      expect(result.cacheWriteTokens, write);
    }
  });

  test('缺失、负值和错误类型保持未知，单独上报的输入可用', () {
    for (final value in [null, -1, 0.5, '0', true]) {
      final result = Completion()
        ..add({
          'usage': {
            'prompt_tokens': 9,
            'completion_tokens': value,
            'prompt_tokens_details': {'cached_tokens': value},
            'total_tokens': value,
          },
        });
      expect(result.inputTokens, 9);
      expect(result.outputTokens, isNull);
      expect(result.cacheReadTokens, isNull);
      expect(result.cacheWriteTokens, isNull);
      expect(result.usage, isNull);
    }
    final empty = Completion()..add(<String, dynamic>{});
    expect(empty.inputTokens, isNull);
    expect(empty.cacheReadTokens, isNull);
  });
  test('流式中间累计值由最后完整上报替换，重复末块和不完整尾块不改变结果', () async {
    const last = {
      'choices': [],
      'usage': {'prompt_tokens': 40, 'completion_tokens': 7},
    };
    final result = await readCompletion(
      _events([
        {
          'choices': [
            {
              'delta': {'content': 'ok'},
            },
          ],
          'usage': {'prompt_tokens': 40, 'completion_tokens': 1},
        },
        last,
        last,
        {
          'usage': {'prompt_tokens': 99},
        },
      ]),
      (_) {},
    );
    expect(result.usage, 47);
    expect(result.inputTokens, 40);
    expect(result.outputTokens, 7);
  });
}
