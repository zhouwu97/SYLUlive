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
  static const _backoff = [Duration(seconds: 1), Duration(seconds: 3)];
  int _retries = 0;

  static Duration? _retryAfter(HttpClientResponse? response) {
    try {
      final value = response?.headers
          .value(HttpHeaders.retryAfterHeader)
          ?.trim();
      if (value == null) return null;
      final seconds = int.tryParse(value);
      if (seconds != null) {
        return seconds >= 0 && seconds <= 5 ? Duration(seconds: seconds) : null;
      }
      final delay = HttpDate.parse(value).difference(DateTime.now().toUtc());
      if (delay.isNegative) return Duration.zero;
      return delay <= const Duration(seconds: 5) ? delay : null;
    } on HttpException {
      return null;
    }
  }

  /// 兼容降级可重建信封，但共享这次模型调用的两次传输重试额度。
  /// 接收阶段允许服务错误、首字节前断连及工具增量中断。本地检查和写入失败直接上抛。
  Future<T?> send<T>(
    AiEndpoint endpoint, {
    required FutureOr<void> Function(HttpClientRequest, bool retry) write,
    required Future<T> Function(int status, Stream<List<int>> bytes) read,
    required bool Function() canRetry,
    bool Function()? hasPendingToolCall,
    bool Function()? replanRetry,
  }) async {
    var retry = false;
    while (true) {
      final request = await connect(endpoint);
      try {
        await write(request, retry);
      } catch (_) {
        request.abort();
        rethrow;
      }
      HttpClientResponse? response;
      var received = false;
      try {
        return await receive(request, (res) {
          response = res;
          return read(
            res.statusCode,
            res.map((chunk) {
              if (chunk.isNotEmpty) received = true;
              return chunk;
            }),
          );
        });
      } on Exception catch (error) {
        final status = response?.statusCode;
        final disconnected = error is SocketException || error is HttpException;
        final transient = switch (status) {
          401 || 402 || 403 || 404 || 429 => false,
          500 || 502 || 503 || 504 || 529 => true,
          200
              when hasPendingToolCall?.call() == true &&
                  (disconnected || error is IncompleteCompletion) =>
            true,
          // 部分网关直接结束空响应，客户端不会抛出连接异常。
          200 when !received && error is AiEndpointException => true,
          _ when error is AiEndpointException => error.busy,
          null || 200 => !received && disconnected,
          _ => false,
        };
        if (!transient ||
            _retries >= _backoff.length ||
            !budget.active ||
            !canRetry()) {
          rethrow;
        }
        budget.check(model: true);
        final delay = _retryAfter(response) ?? _backoff[_retries];
        _retries++;
        final ready = Completer<void>();
        final timer = Timer(delay, ready.complete);
        try {
          await budget.wait(ready.future);
        } finally {
          timer.cancel();
        }
        budget.check(model: true);
        if (!canRetry()) throw const AiEndpointException('已停止');
        // 剩最后一次请求时，调用方可在同一重试额度内重建只交付答案的信封。
        if (replanRetry?.call() == true) return null;
        retry = true;
      }
    }
  }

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
