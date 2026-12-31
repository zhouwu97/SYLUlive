import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'agent_budget.dart';
import 'agent_runtime.dart' show queryFromText;
import 'ai_endpoint.dart';
import 'completion.dart';
import 'model_adapter.dart';
import 'session.dart';
import 'token_usage.dart';

/// 结构化保留供应商的窗口反馈，调用方无需解析本地化文案。
class ModelWindowRejection extends AiEndpointException {
  const ModelWindowRejection(this.feedback) : super(ContextRejection.hint);
  final ContextRejection feedback;
}

/// 从发出请求等到首个有效输出，包含等待响应头。推理、摘要、正文和工具增量都算进度。
class ModelExchange {
  ModelExchange(this.client, this.budget, {this.onWait});
  final void Function(String)? onWait;
  static const connectLimit = Duration(seconds: 15);
  static const firstLimit = Duration(seconds: 150);
  static const idleLimit = Duration(seconds: 45);

  final HttpClient client;
  final AgentBudget budget;
  Timer? _timer;
  bool _continuing = false;
  // 给宿主留出复核授权和交付已收到正文的时间，不能延长整轮时限。
  static const _deliveryReserve = Duration(milliseconds: 200);
  static const _backoff = [Duration(seconds: 1), Duration(seconds: 3)];
  int _retries = 0;

  Duration? _retryAfter(HttpClientResponse? response) {
    if (response == null) return null;
    final Duration delay;
    try {
      final value = response.headers
          .value(HttpHeaders.retryAfterHeader)
          ?.trim();
      if (value == null || value.isEmpty) return null;
      if (RegExp(r'^\d+$').hasMatch(value)) {
        final seconds = int.tryParse(value);
        if (seconds == null || seconds > 365 * Duration.secondsPerDay) {
          throw const AiEndpointException(
            '接口要求等待超过一年，请检查服务状态',
            kind: AiErrorKind.interrupted,
          );
        }
        delay = Duration(seconds: seconds);
      } else {
        delay = HttpDate.parse(value).difference(DateTime.now().toUtc());
      }
    } on HttpException {
      return null;
    }
    if (delay <= Duration.zero) return Duration.zero;
    if (delay <= const Duration(seconds: 30) &&
        _retries < _backoff.length &&
        budget.remaining >= delay + connectLimit) {
      return delay;
    }
    final seconds = (delay.inMilliseconds / 1000).ceil();
    throw AiEndpointException(
      '模型服务要求等待，请在约 $seconds 秒后重试',
      kind: AiErrorKind.interrupted,
      statusCode: response.statusCode,
    );
  }

  Future<void> _pause(Duration delay) async {
    final ready = Completer<void>();
    final timer = Timer(delay, ready.complete);
    Timer? countdown;
    try {
      if (onWait != null && delay > Duration.zero) {
        final seconds = (delay.inMilliseconds / 1000).ceil();
        void show(int left) {
          if (left > 0 && budget.active) onWait!('模型服务暂不可用，约 $left 秒后重试');
        }

        show(seconds);
        countdown = Timer.periodic(
          const Duration(seconds: 1),
          (t) => show(seconds - t.tick),
        );
      }
      await budget.wait(ready.future);
    } finally {
      timer.cancel();
      countdown?.cancel();
    }
    budget.check(model: true);
    onWait?.call('正在重新连接');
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
      final HttpClientRequest request;
      try {
        request = await connect(endpoint);
      } on SocketException {
        if (!budget.active ||
            budget.remainingModels == budget.maxRequests ||
            !canRetry() ||
            _retries >= _backoff.length)
          rethrow;
        await _pause(_backoff[_retries++]);
        continue;
      }
      try {
        await write(request, retry);
      } catch (_) {
        request.done.ignore();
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
        if (!budget.active ||
            !canRetry() ||
            budget.remainingModels <= 0 ||
            (error is AiEndpointException &&
                error.kind == AiErrorKind.rejected))
          rethrow;
        final disconnected = error is SocketException || error is HttpException;
        final transient = switch (status) {
          401 || 402 || 403 || 404 => false,
          429 => error is AiEndpointException,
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
        if (!transient) rethrow;
        final requested = _retryAfter(response);
        if (_retries >= _backoff.length || status == 429 && requested == null)
          rethrow;
        final delay = requested ?? _backoff[_retries];
        _retries++;
        await _pause(delay);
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
      if (!_continuing) {
        budget.cancel(reason: '$timeout（${limit.inSeconds} 秒），已停止后续请求');
      }
      client.close(force: true);
    });
  }

  Future<HttpClientRequest> connect(AiEndpoint e) async {
    budget.check(model: true);
    _arm(connectLimit, '模型连接超时');
    try {
      final req = await budget.wait(client.postUrl(e.url));
      budget.check();
      req.followRedirects = false;
      return req;
    } on SocketException catch (error) {
      if (!_continuing && error.message.toLowerCase().contains('timed out')) {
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

  /// 正文开始后按原始字节检测空闲，半行事件和心跳也能续期。为交付保留一半余时。
  MultiStreamController<List<int>>? _stream;
  void _resetIdle() {
    _timer?.cancel();
    final half = budget.remaining ~/ 2;
    const idle = Duration(seconds: 60);
    _timer = Timer(
      half < _deliveryReserve
          ? Duration.zero
          : half < idle
          ? half
          : idle,
      () {
        if (_stream case final sink? when !sink.isClosed) {
          sink.addError(const IncompleteCompletion());
        }
      },
    );
  }

  Stream<List<int>> _watchBody(
    Stream<List<int>> bytes,
    bool Function() started,
  ) => Stream.multi((sink) {
    _stream = sink;
    final source = bytes.listen(
      (chunk) {
        if (chunk.isNotEmpty && started()) _resetIdle();
        sink.addSync(chunk);
      },
      onError: sink.addErrorSync,
      onDone: sink.closeSync,
    );
    sink
      ..onPause = source.pause
      ..onResume = source.resume
      ..onCancel = () {
        _stream = null;
        return source.cancel();
      };
  });

  /// 聊天工具轮共用适配器和预算。断点仅允许接续纯正文，续包永远不派发工具。
  Future<Completion> chat(
    AiEndpoint endpoint,
    ModelAdapter adapter,
    List<Data> messages,
    List<Data> schemas, {
    required void Function(Completion) update,
    void Function()? checkAccess,
    void Function(int status, String body)? checkError,
    bool Function(String)? safeDraft,
    int? maxTokens,
    int? maxBytes,
    int? maxAttempts,
  }) => budget.withinDeadline(() async {
    _retries = 0;
    // 分批调用可为后续批次和正式作答留出次数。重发和兼容重建共用此上限。
    final initial = budget.remainingModels;
    bool mayRepeat() =>
        maxAttempts == null ||
        (initial > budget.remainingModels &&
            initial - budget.remainingModels < maxAttempts);
    var compatibility = false, continuable = true;
    Completion? draft;

    bool safe(String text) =>
        beforeToolProtocol(text) == text &&
        queryFromText(text) == null &&
        safeDraft?.call(text) != false;

    String join(String value, {bool streaming = false}) {
      final prefix = draft?.text ?? '';
      if (streaming && prefix.startsWith(value)) return prefix;
      if (value.startsWith(prefix)) return value;
      return prefix + value;
    }

    Future<Completion> request() async {
      final last = draft != null || budget.remainingModels == 1;
      final fields = <String, dynamic>{
        'messages': [
          ...messages,
          if (draft != null) ...[
            if (draft.text.isNotEmpty)
              {'role': 'assistant', 'content': draft.text},
            {
              'role': 'system',
              'content': draft.text.isEmpty
                  ? '上次未收到正文，请直接回答，不调用工具。'
                  : '回答被截断。请从断点接着写，只给后续正文，不重复前文，不调用工具。',
            },
          ] else if (last && schemas.isNotEmpty)
            {'role': 'system', 'content': '本次仅整理已有结果。未查到或未执行的部分如实说明，不再调用工具。'},
        ],
        if (!last && schemas.isNotEmpty) 'tools': schemas,
        ...adapter.effort,
      };
      final outputField = adapter.offers('max_tokens')
          ? 'max_tokens'
          : 'max_completion_tokens';
      if (maxTokens != null || budget.policy.capped) {
        fields[outputField] = maxTokens ?? 4096;
      }
      Completion? partial;
      var started = false;
      final bytes = utf8.encode(serializeStreamingRequest(endpoint, fields));
      if (maxBytes != null && bytes.length > maxBytes) {
        throw const AiEndpointException('消息过长，请减少附件或缩短内容');
      }
      final result = await send<Completion?>(
        endpoint,
        canRetry: () => draft == null && !started && mayRepeat(),
        hasPendingToolCall: () =>
            partial?.calls.isNotEmpty == true && !partial!.finished,
        replanRetry: () => !last && budget.remainingModels == 1,
        write: (req, _) {
          checkAccess?.call();
          partial = null;
          budget.model(
            input: bytes.length,
            output: maxTokens ?? 4096,
            compatibility: compatibility,
          );
          writeStreamingBytes(req, endpoint, bytes);
          adapter.sent(fields);
        },
        read: (status, response) async {
          if (status != 200) {
            final body = await response
                .transform(const Utf8Decoder(allowMalformed: true))
                .join();
            if (budget.observeUsage) {
              budget.observe(TokenUsage.fromErrorBody(body));
            }
            // 窗口错误也会列出 max_tokens，不因此原样重发整份输入。
            final rejection = ContextRejection.parse(status, body);
            if (rejection == null &&
                (status == 400 || status == 422) &&
                budget.remainingModels > 0 &&
                mayRepeat() &&
                draft == null) {
              if (adapter.rejectEffort(status, body)) {
                compatibility = true;
                return null;
              }
              if (fields.containsKey('max_tokens') &&
                  ModelAdapter.rejectionDetail(body).contains('max_tokens')) {
                adapter.fallback(
                  'max_tokens',
                  '改用 max_completion_tokens 保留输出上限',
                );
                compatibility = true;
                return null;
              }
            }
            checkError?.call(status, body);
            if (rejection != null) {
              throw ModelWindowRejection(rejection);
            }
            if ((status == 400 || status == 422) &&
                fields.containsKey(outputField) &&
                ModelAdapter.rejectionDetail(body).contains(outputField)) {
              throw const AiEndpointException('接口拒绝最大输出参数，无法保证输出上限，已停止');
            }
            throw completionProblem(status, body);
          }
          try {
            return await readCompletion(
              _watchBody(response, () => started),
              (value) {
                partial = null;
                if (!started && value.text.isNotEmpty) {
                  started = true;
                  _resetIdle();
                }
                if (draft == null) {
                  update(value);
                } else if (value.calls.isEmpty && safe(join(value.text))) {
                  update(
                    Completion()..text = join(value.text, streaming: true),
                  );
                }
                partial = value;
              },
              allowEmpty: true,
              progress: () {
                if (!started) progress();
              },
              active: () => budget.active,
              observeUsage: budget.observeUsage,
              onReport: budget.observe,
            );
          } on Exception catch (error) {
            final value = partial;
            if (value == null ||
                value.calls.isNotEmpty ||
                value.refused ||
                !safe(value.text) ||
                !budget.active)
              rethrow;
            if (error is AiEndpointException &&
                error.busy &&
                value.text.trim().isNotEmpty) {
              continuable = false;
              return value;
            }
            final limited = value.finishReason == 'length';
            final disconnected =
                !value.finished &&
                (error is IncompleteCompletion || error is IOException);
            if (!limited && !disconnected ||
                value.text.trim().isEmpty && !limited)
              rethrow;
            return value;
          }
        },
      );
      if (result == null) return request();
      adapter.accepted(fields);
      _meter(budget, result);
      checkAccess?.call();
      return result;
    }

    final first = await request();
    if (first.refused ||
        first.calls.isNotEmpty ||
        !first.interrupted && first.text.trim().isNotEmpty)
      return first;
    draft = first;
    if (continuable &&
        mayRepeat() &&
        budget.remainingModels > 0 &&
        budget.remaining > _deliveryReserve * 2 &&
        safe(first.text)) {
      try {
        _continuing = true;
        final next = await request().timeout(
          budget.remaining - _deliveryReserve,
          onTimeout: () {
            client.close(force: true);
            throw const IncompleteCompletion();
          },
        );
        if (!next.refused &&
            next.calls.isEmpty &&
            next.text.trim().isNotEmpty &&
            safe(next.text) &&
            safe(join(next.text))) {
          next.text = join(next.text);
          if (!next.interrupted) return next;
          draft = next;
        }
      } on Exception {
        budget.check();
        checkAccess?.call();
        if (first.text.trim().isEmpty) rethrow;
      } finally {
        _continuing = false;
      }
    }
    if (draft!.text.trim().isEmpty) throw const IncompleteCompletion();
    return draft..text += '\n\n〔回答中断，以上为已收到的部分。〕';
  });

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
