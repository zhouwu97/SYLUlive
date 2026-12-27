import 'dart:convert';
import 'ai_endpoint.dart';

class ModelAdapter {
  ModelAdapter({
    Object? saved,
    this.activity,
    Map<String, dynamic> effort = const {},
  }) : _initial = effort {
    if (saved is! Map) return;
    for (final key in _flags) {
      if (saved[key] case final bool value) _profile[key] = value;
    }
    for (final key in _numbers) {
      if (saved[key] case final int n when n >= 0) _profile[key] = n;
    }
  }

  static const _flags = [
    'reasoning_effort',
    'thinking',
    'tools',
    'stream_options',
    'max_tokens',
    'max_completion_tokens',
  ];
  static const _numbers = [
    'toolAttempts',
    'toolSuccesses',
    'firstMs',
    'turnMs',
    'reportedWindow',
    'verifiedWindow',
  ];

  final Map<String, dynamic> _initial;
  final void Function(String)? activity;
  final _profile = <String, Object>{};
  final metrics = <String, int>{};
  Map<String, Object> get snapshot => Map.unmodifiable(_profile);
  int? firstContentMs;

  bool offers(String field) => _profile[field] != false;
  // 普通问答沿用原接口默认值，避免为一个未知可选字段多发请求。
  // 有宿主硬上限时必须发出，即使曾被拒绝也不能无上限重试。
  bool sendOutputLimit({required bool capped, required bool requested}) =>
      capped ||
      (offers('max_tokens') && (requested || _profile['max_tokens'] == true));
  Map<String, dynamic> get effort => {
    for (final entry in _initial.entries)
      if (offers(entry.key)) entry.key: entry.value,
  };

  void _count(String key) =>
      metrics.update(key, (n) => n + 1, ifAbsent: () => 1);

  /// 仅记录实际写入的参数。Responses 的 reasoning.effort 与聊天字段分开。
  void sent(Map<String, dynamic> fields, {bool responses = false}) {
    final level = fields['reasoning_effort'];
    final thought = fields.containsKey('thinking');
    final detail = [
      if (level != null)
        "${responses ? 'reasoning.effort' : 'reasoning_effort'}=$level",
      if (thought) 'thinking.type=enabled',
      if (level == null && !thought) '未发送思考参数',
    ];
    final skipped = [
      if (!responses)
        for (final key in _initial.keys)
          if (!offers(key)) key,
    ];
    final observed = !responses && _initial.keys.any(_profile.containsKey);
    final source = skipped.isNotEmpty
        ? '已观测接口拒绝，略过 ${skipped.join("、")}'
        : observed
        ? '已观测接口接受'
        : '初始配置';
    _count('parameterRecords');
    _count(level == null ? 'withoutEffort' : 'effort_$level');
    if (thought) _count('withThinking');
    activity?.call(
      '请求 ${metrics["parameterRecords"]} · ${detail.join("，")}（$source）',
    );
  }

  void accepted(Map<String, dynamic> fields) {
    for (final key in _flags) {
      if (fields.containsKey(key)) _profile[key] = true;
    }
  }

  /// 只在接口明确拒绝该字段时学习。优先采信结构化参数名，忽略错误里回显的其他字段。
  static String rejectionDetail(String body) {
    try {
      final data = jsonDecode(body);
      final error = data is Map ? data['error'] ?? data : data;
      if (error is Map) {
        final param = error['param'];
        if (param is String && param.isNotEmpty) {
          return 'unsupported ${param.toLowerCase()}';
        }
        return [
          error['code'],
          error['type'],
          error['message'],
        ].join(' ').toLowerCase();
      }
    } on FormatException {
      // 兼容纯文本错误。
    }
    return body.toLowerCase();
  }

  /// 不从超时、鉴权或无关的 4xx 猜测能力。不保存服务端错误原文。
  bool rejectEffort(int status, String body, {bool retry = true}) {
    final sent = effort;
    if (sent.isEmpty || status != 400 && status != 422) return false;
    body = rejectionDetail(body);
    if (!rejectsEffort(status, body)) return false;
    final thinking = RegExp(
      r'\bthinking\b',
      caseSensitive: false,
    ).hasMatch(body);
    final reasoning = RegExp(
      r'\breasoning(?:[_ ]effort)?\b',
      caseSensitive: false,
    ).hasMatch(body);
    var refused = false;
    for (final field in sent.keys) {
      if (field == 'thinking'
          ? !thinking
          : !reasoning && !(thinking && sent.length == 1))
        continue;
      _profile[field] = false;
      refused = true;
      if (retry) {
        fallback(field, '去掉该思考参数重试');
      } else {
        activity?.call('接口拒绝 $field，已记录，本次不重发');
      }
    }
    return refused;
  }

  void fallback(String field, String action) {
    if (_flags.contains(field)) _profile[field] = false;
    _count(switch (field) {
      'stream_options' => 'streamFallbacks',
      'max_tokens' || 'max_completion_tokens' => 'outputFallbacks',
      'tools' => 'toolFallbacks',
      'context' => 'contextFallbacks',
      _ => 'effortFallbacks',
    });
    activity?.call('接口拒绝 $field，$action');
  }

  void toolResult(bool success) {
    void add(String key) => _profile[key] = (_profile[key] as int? ?? 0) + 1;
    add('toolAttempts');
    if (success) add('toolSuccesses');
  }

  void reportedWindow(int limit) => _profile['reportedWindow'] = limit;
  void verifyWindow(int limit) {
    if (limit >= 1024 && limit <= 10000000) {
      _profile['verifiedWindow'] = limit;
    } else {
      _profile.remove('verifiedWindow');
    }
  }

  /// 成功整轮的指数移动平均。兼容重试和工具轮都包含在首字与总耗时中。
  void completed({int? firstMs, required int turnMs}) {
    void sample(String key, int value) {
      final previous = _profile[key] as int?;
      _profile[key] = previous == null
          ? value
          : (3 * previous + value + 2) ~/ 4;
    }

    if (firstMs != null) sample('firstMs', firstMs);
    sample('turnMs', turnMs);
  }
}
