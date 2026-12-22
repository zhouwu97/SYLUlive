import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'ai_endpoint.dart';

import 'session.dart' show Data;
import 'token_usage.dart';

void writeStreamingRequest(
  HttpClientRequest req,
  AiEndpoint endpoint,
  Data fields,
) => writeSerializedRequest(
  req,
  endpoint,
  serializeStreamingRequest(endpoint, fields),
);

String serializeStreamingRequest(AiEndpoint endpoint, Data fields) =>
    jsonEncode({'model': endpoint.model, 'stream': true, ...fields});

void writeSerializedRequest(
  HttpClientRequest req,
  AiEndpoint endpoint,
  String serialized,
) => writeStreamingBytes(req, endpoint, utf8.encode(serialized));

void writeStreamingBytes(
  HttpClientRequest req,
  AiEndpoint endpoint,
  List<int> bytes,
) {
  req.followRedirects = false;
  req.headers.contentType = ContentType.json;
  req.headers.set(
    HttpHeaders.acceptHeader,
    'text/event-stream, application/json',
  );
  req.headers.set(HttpHeaders.acceptEncodingHeader, 'identity');
  endpoint.headers.forEach(req.headers.set);
  req.add(bytes);
}

/// 只采信明确的窗口拒绝及其正整数上限。不能用报错中回显的输入长度来扩大窗口。
class ContextRejection {
  const ContextRejection(this.limit);
  final int? limit;
  static const hint = '模型拒绝了过长的上下文，请缩短输入、压缩会话或降低设置中的上下文上限';

  static ContextRejection? parse(int status, String body) {
    if (!const {400, 413, 422}.contains(status)) return null;
    Object? error;
    try {
      final json = jsonDecode(body);
      error = json is Map ? json['error'] ?? json : json;
    } on FormatException {
      error = body;
    }
    final detail = error is Map
        ? [error['code'], error['type'], error['message']].join(' ')
        : error.toString();
    final explicitLimit = RegExp(
      r'(?:maximum context (?:length|size)|available context size|context (?:window|length) limit)\s*(?:is|of|[:=(])?\s*(\d{3,8})\s*tokens\b',
      caseSensitive: false,
    ).firstMatch(detail);
    if (explicitLimit == null &&
        !RegExp(
          r'context_length_exceeded|exceed_context_size|context[_ ](?:length|window|size).{0,32}(?:exceed|too (?:large|long))|exceeds? (?:the )?(?:available |maximum )?context (?:length|size|window)|上下文.{0,12}(?:过长|超出|超过)',
          caseSensitive: false,
        ).hasMatch(detail)) {
      return null;
    }
    final numeric = error is Map ? error['n_ctx'] : null;
    final limit = numeric is int
        ? numeric
        : int.tryParse(explicitLimit?[1] ?? '');
    return ContextRejection(
      limit != null && limit >= 1024 && limit <= 10000000 ? limit : null,
    );
  }
}

/// 只显示本地定义的原因，避免回显密钥或原始请求。
AiEndpointException completionProblem(int status, Object payload) {
  Object? data = payload;
  if (payload is String && payload.trimLeft().startsWith('{')) {
    try {
      data = jsonDecode(payload);
    } on FormatException {
      // 网关返回纯文本或不完整 JSON 时按 HTTP 状态判断。
    }
  }
  if (endpointTimeout(status, data) case final error?) return error;
  final detail = payload.toString();
  final busy = modelBusy(detail);
  return AiEndpointException(
    switch (status) {
      401 || 403 => '接口拒绝访问，请检查登录状态和模型权限',
      404 => '未找到接口或模型，请检查地址和模型名称',
      429 => '请求过于频繁或额度不足，请稍后再试',
      _ when busy => '模型服务繁忙，请稍后重试',
      >= 500 => '模型服务暂时不可用（$status），请稍后重试',
      200 => '模型服务中断了回答，请重试',
      _ => '接口返回 $status，请检查模型和请求格式',
    },
    statusCode: status,
    busy: busy,
    modelMissing:
        status == 404 ||
        RegExp(
          r'model[_ -]not[_ -]found|model.{0,60}(?:does not exist|not found|不存在)',
          caseSensitive: false,
        ).hasMatch(detail),
  );
}

// 部分兼容接口会把内部工具报文串到 content，尤其是没有传 tools 的总结轮。
// 不从这种文本恢复权限或执行工具。代码示例和普通的小于号按原文处理。
final _protocolLine = RegExp(
  r'^[ \t]*(`{3,}|~{3,})|<([｜|]{1,2}DSML[｜|]|[｜|]tool_calls?_begin[｜|]|(?:tool_calls?|function_calls?)(?=[\s>]))',
  multiLine: true,
  caseSensitive: false,
);

String beforeToolProtocol(String text, {bool streaming = true}) {
  if (!text.contains('<')) return text;
  String? fence;
  for (final m in _protocolLine.allMatches(text)) {
    final marker = m[1];
    if (marker != null) {
      if (fence == null) {
        fence = marker;
      } else if (marker.startsWith(fence)) {
        fence = null;
      }
    } else if (fence == null) {
      return text.substring(0, m.start).trimRight();
    }
  }
  if (streaming && fence == null) {
    final pos = text.lastIndexOf('<');
    if (text.length - pos <= 24) {
      final tail = text.substring(pos).toLowerCase().replaceAll('｜', '|');
      if (const [
        '<|dsml|',
        '<||dsml|',
        '<|tool_call_begin|',
        '<|tool_calls_begin|',
        '<tool_call>',
        '<tool_calls>',
        '<function_call>',
        '<function_calls>',
      ].any((prefix) => prefix.startsWith(tail))) {
        return text.substring(0, pos).trimRight();
      }
    }
  }
  return text;
}

class Completion {
  Completion({this.observeUsage = observeTokenUsage});

  final bool observeUsage;
  String text = '', reasoning = '';
  String summary = '';
  String get publicReasoning => summary.isEmpty ? reasoning : summary;
  // 原预算只接受 Chat 的完整拆分。其他口径和部分报告仅用于观测。
  int? contextUsage, chatInputTokens, chatOutputTokens;
  TokenUsage? reportedUsage;
  int? get usage => switch (reportedUsage) {
    TokenUsage(total: final int n) => n,
    TokenUsage(input: final int i, output: final int o) => i + o,
    _ => contextUsage,
  };
  int? get inputTokens => reportedUsage?.input ?? chatInputTokens;
  int? get outputTokens => reportedUsage?.output ?? chatOutputTokens;
  int? get cacheReadTokens => reportedUsage?.read;
  int? get cacheWriteTokens => reportedUsage?.write;
  final calls = <int, Data>{};
  int _toolLength = 0;
  // 摘要会遮住仍在增加的推理内容，计时需分别检查各段实际追加的字符。
  int get _progressLength =>
      text.length + _toolLength + reasoning.length + summary.length;
  bool finished = false, streamed = false;
  String? finishReason;
  void add(Object? event) {
    if (event is! Data) throw const FormatException('无效的回复');
    if (event['usage'] case final Map raw) {
      // 自动压缩沿用原读数，优先显式总量，否则沿用首次完整拆分的和。
      if (raw['total_tokens'] case final int n when n >= 0) contextUsage = n;
      if (raw case {
        'prompt_tokens': final int i,
        'completion_tokens': final int o,
      } when i >= 0 && o >= 0) {
        chatInputTokens = i;
        chatOutputTokens = o;
        contextUsage ??= i + o;
      }
    }
    if (observeUsage) {
      final raw = switch (event) {
        {'type': 'response.completed', 'response': {'usage': final value}} =>
          value,
        _ => event['usage'],
      };
      final next = TokenUsage.parse(raw);
      if (next != null && (next.complete || reportedUsage?.complete != true)) {
        reportedUsage = next;
      }
    }
    if (event['error'] != null || event['type'] == 'error') {
      // 部分网关通过 HTTP 200 的 SSE 传回错误，保留结构化的 code 和 type。
      throw completionProblem(200, event);
    }
    final choices = event['choices'];
    if (choices == null) return;
    if (choices is! List) throw const FormatException('无效的回答列表');
    if (choices.isEmpty) return;
    final choice = choices.first;
    if (choice is! Map) throw const FormatException('无效的回答');
    final m = choice['delta'] ?? choice['message'];
    if (choice['finish_reason'] != null || choice['message'] != null) {
      if (choice['finish_reason'] case final String reason) {
        finishReason = reason;
      }
      finished = true;
    }
    if (m == null) return;
    if (m is! Map) throw const FormatException('无效的内容');
    text += switch (m['content']) {
      final String value => value,
      final List parts =>
        parts.whereType<Map>().map((p) => p['text']).whereType<String>().join(),
      _ => '',
    };
    final content = m['reasoning_content'];
    final thought = content == null || content == '' ? m['reasoning'] : content;
    if (thought is String) reasoning += thought;
    final reported =
        m['reasoning_summary'] ?? (thought is Map ? thought['summary'] : null);
    if (reported is String) summary += reported;
    if (reported is List) {
      summary += reported
          .whereType<Map>()
          .where((p) => p['type'] == 'summary_text')
          .map((p) => p['text'])
          .whereType<String>()
          .where((text) => text.isNotEmpty)
          .join('\n');
    }
    final tools = m['tool_calls'];
    if (tools == null) return;
    if (tools is! List) throw const FormatException('无效的工具请求');
    for (final c in tools) {
      if (c is! Map ||
          (c['index'] != null && c['index'] is! int) ||
          (c['function'] != null && c['function'] is! Map)) {
        throw const FormatException('无效的工具参数');
      }
      final call = calls.putIfAbsent(
        c['index'] ?? calls.length,
        () => {
          'type': 'function',
          'function': {'name': '', 'arguments': ''},
        },
      );
      if (c['id'] != null) {
        if (call['id'] == null && c['id'] is String) {
          _toolLength += (c['id'] as String).length;
        }
        call['id'] = c['id'];
      }
      for (final k in ['name', 'arguments']) {
        final part = c['function']?[k];
        if (part == null) continue;
        final fragment = part is String ? part : jsonEncode(part);
        _toolLength += fragment.length;
        call['function'][k] += fragment;
      }
    }
  }
}

/// 流结束时缺少完整回答，区别于服务端明确拒绝或输出达到限制。
class IncompleteCompletion extends AiEndpointException {
  const IncompleteCompletion() : super('未收到完整回答，请重试');
}

Future<Completion> readCompletion(
  Stream<List<int>> bytes,
  void Function(Completion) update, {
  Duration idleTimeout = const Duration(minutes: 2),
  void Function()? progress,
  bool Function()? active,
  bool observeUsage = observeTokenUsage,
  void Function(TokenUsage?)? onReport,
}) async {
  final result = Completion(observeUsage: observeUsage);
  try {
    return await _readCompletion(
      bytes,
      update,
      result,
      idleTimeout,
      progress,
      active,
    );
  } finally {
    // 错误、截断或协议拒绝时也接收实报。只交付一次，不在这里结算预算。
    if (observeUsage) onReport?.call(result.reportedUsage);
  }
}

Future<Completion> _readCompletion(
  Stream<List<int>> bytes,
  void Function(Completion) update,
  Completion result,
  Duration idleTimeout,
  void Function()? progress,
  bool Function()? active,
) async {
  void receive(String raw) {
    if (!raw.trimLeft().startsWith('{') && modelBusy(raw)) {
      throw completionProblem(200, raw);
    }
    final data = jsonDecode(raw);
    final before = result._progressLength;
    result.add(data);
    if (result._progressLength > before) progress?.call();
    update(result);
    // 最后一片同时携带正文与截断标记时，先交给展示层，绝不执行其中的工具。
    if (data case {'choices': [{'finish_reason': 'length'}, ...]}) {
      throw const AiEndpointException('输出达到限制，请缩短请求');
    }
  }

  final plain = StringBuffer();
  final lines = bytes.transform(utf8.decoder).transform(const LineSplitter());
  await for (final line
      in progress == null ? lines.timeout(idleTimeout) : lines) {
    if (active?.call() == false) throw const AiEndpointException('已停止');
    if (!line.startsWith('data:')) {
      if (!result.streamed &&
          line.isNotEmpty &&
          !line.startsWith(':') &&
          !line.startsWith('event:')) {
        plain.writeln(line);
      }
      continue;
    }
    result.streamed = true;
    final data = line.substring(5).trim();
    if (data == '[DONE]') {
      result.finished = true;
      break;
    }
    if (data.isEmpty) continue;
    receive(data);
  }
  if (!result.streamed && plain.toString().trim().isNotEmpty) {
    if (active?.call() == false) throw const AiEndpointException('已停止');
    receive(plain.toString());
  }
  if (!result.finished ||
      (result.text.trim().isEmpty && result.calls.isEmpty)) {
    throw const IncompleteCompletion();
  }
  if (beforeToolProtocol(result.text, streaming: false) != result.text) {
    throw const AiEndpointException('模型把工具指令当成了正文，未执行这条指令，请重试');
  }
  return result;
}
