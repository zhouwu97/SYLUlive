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
    return AiEndpointException(upstream, statusCode: status);
  }
  if (status == HttpStatus.requestTimeout) {
    return AiEndpointException(request, statusCode: status);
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
        return AiEndpointException(upstream, statusCode: status);
      case 'timeout' || 'timeout_error' || 'request_timeout':
        return AiEndpointException(request, statusCode: status);
    }
  }
  return null;
}

class AiEndpointException implements Exception {
  const AiEndpointException(
    this.message, {
    this.statusCode,
    this.modelMissing = false,
  });
  final int? statusCode;
  final bool modelMissing;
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
    ).hasMatch(body);
