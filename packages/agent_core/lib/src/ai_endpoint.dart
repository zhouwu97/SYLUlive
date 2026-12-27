import 'dart:io';

abstract interface class AiEndpoint {
  Uri get url;
  Map<String, String> get headers;
  String get model;
}

/// 只按接口明确返回的状态和错误标识分类，不从耗时或可回显用户输入的正文猜测。
AiEndpointException? endpointTimeout(int status, Object? data) {
  const upstream = '上游服务响应超时，请稍后重试';
  const request = '接口报告请求超时，请稍后重试';
  if (status == HttpStatus.gatewayTimeout) {
    return AiEndpointException(
      upstream,
      statusCode: status,
      kind: AiErrorKind.interrupted,
    );
  }
  if (status == HttpStatus.requestTimeout) {
    return AiEndpointException(
      request,
      statusCode: status,
      kind: AiErrorKind.interrupted,
    );
  }
  // 保留鉴权、余额、模型不存在及限流等明确的状态。
  if (const {401, 402, 403, 404, 429}.contains(status)) return null;
  if (data is! Map) return null;
  final nested = data['error'];
  if (status == 200 && nested == null && data['type'] != 'error') return null;
  final error = nested is Map ? nested : data;
  for (final field in [error['code'], error['type']]) {
    if (field is! String) continue;
    switch (field.toLowerCase()) {
      case 'upstream_timeout' || 'gateway_timeout':
        return AiEndpointException(
          upstream,
          statusCode: status,
          kind: AiErrorKind.interrupted,
        );
      case 'timeout' || 'timeout_error' || 'request_timeout':
        return AiEndpointException(
          request,
          statusCode: status,
          kind: AiErrorKind.interrupted,
        );
    }
  }
  return null;
}

bool modelBusy(Object? error) => RegExp(
  r'overloaded|over capacity|high demand|\bbusy\b|繁忙|过载',
  caseSensitive: false,
).hasMatch(error.toString());

/// 只有运行中断能保留安全断点。未知错误默认视为拒绝。
enum AiErrorKind { interrupted, rejected }

class AiEndpointException implements Exception {
  const AiEndpointException.interrupted(String message)
    : this(message, kind: AiErrorKind.interrupted);

  const AiEndpointException(
    this.message, {
    this.statusCode,
    this.modelMissing = false,
    this.busy = false,
    this.kind = AiErrorKind.rejected,
  });
  final int? statusCode;
  final bool modelMissing;
  final bool busy;
  final AiErrorKind kind;
  final String message;
  @override
  String toString() => message;
}

bool rejectsEffort(int status, String body) =>
    (status == 400 || status == 422) &&
    RegExp(
      r'\b(reasoning(?:[_ ]effort)?|thinking)\b',
      caseSensitive: false,
    ).hasMatch(body) &&
    RegExp(
      r'unsupported|not (supported|allowed|permitted)|does not support|only supports?|unknown|unrecognized|invalid|unexpected|extra inputs|不支持|无效|不允许',
      caseSensitive: false,
    ).hasMatch(body.toLowerCase().replaceAll('invalid_request', ''));

const effortLabels = {
  'low': '轻度',
  'medium': '中',
  'high': '高',
  'xhigh': '极高',
  'max': 'Ultra',
};
const _standardEfforts = ['low', 'medium', 'high'];
const _extendedEfforts = [..._standardEfforts, 'xhigh'];
const _allEfforts = [..._extendedEfforts, 'max'];
const _maxModels = {
  'gpt-5.6',
  'gpt-5.6-sol',
  'gpt-5.6-terra',
  'gpt-5.6-luna',
  'gpt-6-astra',
  'gpt-6-sol',
  'gpt-6-luna',
  'gpt-6.1-sol',
  'gpt-6.1-terra',
  'gpt-6.2-astra',
  'gpt-6.2-sol',
  'gpt-6.3-astra',
};

String _modelId(String model) => model
    .split('/')
    .last
    .trim()
    .toLowerCase()
    .replaceFirst(RegExp(r'-(?:\d{4}-\d{2}-\d{2}|latest)$'), '');

/// 只为已知支持 max 的型号提供 Ultra。兼容接口的服务商前缀和日期快照不影响匹配。
List<String> effortOptions(String model) {
  final id = _modelId(model);
  if (id.isEmpty ||
      RegExp(r'^(gpt-4|gpt-3|embedding|text-embedding)').hasMatch(id) ||
      id.endsWith('-chat') ||
      id == 'deepseek-reasoner' ||
      id.startsWith('deepseek-r1') ||
      id.startsWith('deepseek-v3')) {
    return const [];
  }
  if (_maxModels.contains(id)) return _allEfforts;
  if (RegExp(r'^deepseek-(?:v4(?:\.1)?-)?(?:flash|pro)$').hasMatch(id)) {
    return const ['low', 'high', 'max'];
  }
  if (RegExp(r'^gpt-5\.[245]-pro$').hasMatch(id)) {
    return const ['medium', 'high', 'xhigh'];
  }
  if (RegExp(r'^gpt-5\.[2-5](?:-(?:mini|nano|codex))?$').hasMatch(id) ||
      id == 'gpt-5.1-codex-max') {
    return _extendedEfforts;
  }
  return _standardEfforts;
}

/// 旧版关闭思考的配置从轻度起步，已知的非推理模型仍不传参数。
String? selectedEffort(String model, String effort) {
  final choices = effortOptions(model);
  if (choices.isEmpty) return null;
  if (choices.contains(effort)) return effort;
  // 已存强度超出新模型的范围时，取它能提供的最高档。
  if (effort == 'max') return choices.last;
  if (effort == 'medium' || effort == 'xhigh') return 'high';
  if (effort == 'off' ||
      model.toLowerCase().contains('deepseek') ||
      RegExp(r'^(gpt-\d|o[134])').hasMatch(_modelId(model))) {
    return choices.first;
  }
  return null;
}
