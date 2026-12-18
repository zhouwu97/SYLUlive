import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'agent_budget.dart';
import 'ai_endpoint.dart';
import 'completion.dart';
import 'model_adapter.dart';
import 'session.dart';
import 'token_usage.dart';

/// 从发出请求等到首个有效输出，包含等待响应头。推理、摘要、正文和工具增量都算进度。
class ModelExchange {
  ModelExchange(this.client, this.budget);
  static const connectLimit = Duration(seconds: 15);
  static const firstLimit = Duration(seconds: 150);
  static const idleLimit = Duration(seconds: 45);

  final HttpClient client;
  final AgentBudget budget;
  Timer? _timer;

  void _arm(Duration limit, String timeout) {
    _timer?.cancel();
    _timer = Timer(limit, () {
      if (!budget.active) return;
      budget.cancel(reason: '$timeout（${limit.inSeconds} 秒），已停止后续请求');
      client.close(force: true);
    });
  }

  Future<HttpClientRequest> connect(AiEndpoint e) async {
    budget.check(model: true);
    _arm(connectLimit, '模型连接超时');
    try {
      final req = await budget.wait(client.postUrl(e.url));
      budget.check();
      return req;
    } on SocketException catch (error) {
      if (error.message.toLowerCase().contains('timed out')) {
        budget.cancel(reason: '模型连接超时，已停止后续请求');
        throw AiEndpointException(budget.stopReason!);
      }
      rethrow;
    } finally {
      _timer?.cancel();
    }
  }

  Future<T> receive<T>(
    HttpClientRequest request,
    Future<T> Function(HttpClientResponse) read,
  ) async {
    budget.check();
    _arm(firstLimit, '未收到任何输出，模型首字超时');
    try {
      final response = await budget.wait(request.close());
      budget.check();
      return await budget.wait(read(response));
    } finally {
      _timer?.cancel();
    }
  }

  void progress() {
    budget.check();
    _arm(idleLimit, '输出中途停滞，模型流式空闲超时');
  }

  Future<Completion> complete(
    AiEndpoint endpoint,
    ModelAdapter adapter,
    List<Data> messages,
    List<Data> schemas, {
    required int inputTokens,
    int outputTokens = 4096,
    required void Function(Completion) update,
  }) => budget.withinDeadline(() async {
    var retry = false;
    while (true) {
      final available = budget.allocation(inputTokens, outputTokens);
      final req = await connect(endpoint);
      budget.model(
        input: inputTokens,
        output: available,
        compatibility: retry,
        deferObservation: true,
      );
      final sendMax = adapter.sendOutputLimit(
        capped: budget.policy.capped,
        requested: outputTokens != 4096,
      );
      final fields = <String, dynamic>{
        'messages': messages,
        if (sendMax) 'max_tokens': available,
        if (adapter.offers('stream_options'))
          'stream_options': {'include_usage': true},
        if (schemas.isNotEmpty && adapter.offers('tools')) 'tools': schemas,
        ...adapter.effort,
      };
      writeStreamingRequest(req, endpoint, fields);
      budget.sent();
      adapter.sent(fields);
      final result = await receive<Completion?>(req, (response) async {
        if (response.statusCode != 200) {
          final body = await response.transform(utf8.decoder).join();
          if (budget.observeUsage) {
            budget.observe(TokenUsage.fromErrorBody(body));
          }
          final error = body.toLowerCase();
          if ([400, 422].contains(response.statusCode)) {
            if (adapter.rejectEffort(response.statusCode, error)) return null;
            final detail = ModelAdapter.rejectionDetail(error);
            if (fields.containsKey('stream_options') &&
                detail.contains('stream_options')) {
              adapter.fallback('stream_options', '取消用量选项后重试');
              return null;
            }
            if (sendMax && detail.contains('max_tokens')) {
              if (budget.policy.capped) {
                throw const AiEndpointException(
                  '接口拒绝 max_tokens，无法保证输出或费用上限，已停止',
                );
              }
              adapter.fallback('max_tokens', '取消可选输出上限后重试');
              return null;
            }
            if (fields.containsKey('tools') &&
                !messages.any((m) => m['role'] == 'tool') &&
                (detail.contains('tool') || detail.contains('function'))) {
              adapter.fallback('tools', '改用文本协议重试');
              return null;
            }
          }
          throw completionProblem(response.statusCode, error);
        }
        final answer = await readCompletion(
          response,
          update,
          progress: progress,
          active: () => budget.active,
          observeUsage: budget.observeUsage,
          onReport: budget.observe,
        );
        adapter.accepted(fields);
        _meter(budget, answer);
        return answer;
      });
      if (result != null) return result;
      retry = true;
    }
  });
}

void _meter(AgentBudget budget, Completion result) {
  if (result.chatInputTokens case final int i
      when result.chatOutputTokens != null) {
    budget.usage(i, result.chatOutputTokens!);
  } else {
    budget.totalUsage(result.contextUsage);
  }
}
