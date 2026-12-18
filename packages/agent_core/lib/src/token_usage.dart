import 'dart:convert';

const observeTokenUsage = bool.fromEnvironment(
  'AGENT_OBSERVE_USAGE',
  defaultValue: true,
);

/// 单次响应的累计值。只保存数字和异常状态，不保留上游的原始对象。
class TokenUsage {
  const TokenUsage({
    this.input,
    this.output,
    this.read,
    this.write,
    this.total,
    this.ambiguous = false,
  });

  final int? input, output, read, write, total;
  final bool ambiguous;
  bool get complete => input != null && output != null;
  bool get abnormal =>
      ambiguous || read != null && input != null && read! > input!;

  Map<String, int> get counts => {
    'reportedRequests': 1,
    if (input != null) 'reportedInputTokens': input!,
    if (output != null) 'reportedOutputTokens': output!,
    if (read != null) 'cacheReadTokens': read!,
    if (write != null) 'cacheWriteTokens': write!,
    if (!ambiguous && input != null && read != null) ...{
      'cacheComparableRequests': 1,
      'cacheComparableInputTokens': input!,
      'cacheComparableReadTokens': read!,
    },
    if (abnormal) 'cacheAnomalies': 1,
  };

  static TokenUsage? fromErrorBody(String body) {
    if (!body.contains('"usage"')) return null;
    try {
      final data = jsonDecode(body);
      return data is Map ? parse(data['usage']) : null;
    } on FormatException {
      return null;
    }
  }

  static TokenUsage? parse(Object? raw) {
    if (raw is! Map) return null;
    int? tokens(Object? n) => n is int && n >= 0 ? n : null;
    final chat =
        raw.containsKey('prompt_tokens') ||
        raw.containsKey('completion_tokens') ||
        raw.containsKey('prompt_tokens_details');
    final creation = raw.containsKey('cache_creation_input_tokens');
    final anthropic = creation || raw.containsKey('cache_read_input_tokens');
    final ambiguous =
        anthropic && (chat || raw.containsKey('input_tokens_details'));
    final details =
        raw[chat ? 'prompt_tokens_details' : 'input_tokens_details'];
    final read = anthropic
        ? tokens(raw['cache_read_input_tokens'])
        : details is Map
        ? tokens(details['cached_tokens'])
        : null;
    final write = tokens(raw['cache_creation_input_tokens']);
    var input = tokens(raw[chat ? 'prompt_tokens' : 'input_tokens']);
    final output = tokens(raw[chat ? 'completion_tokens' : 'output_tokens']);
    final total = tokens(raw['total_tokens']);
    // OpenAI 输入已含缓存。Anthropic 将普通输入、读取、创建分列。
    if (input != null && anthropic && !ambiguous) {
      if (read != null) input += read;
      if (write != null) input += write;
    }
    if (input == null &&
        output == null &&
        read == null &&
        write == null &&
        total == null) {
      return null;
    }
    return TokenUsage(
      input: input,
      output: output,
      read: read,
      write: write,
      total: total,
      ambiguous: ambiguous,
    );
  }
}
