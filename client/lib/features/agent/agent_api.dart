import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:agent_core/agent_core.dart';

import '../../platform/contracts/preferences_store.dart';
import '../../platform/contracts/secure_store.dart';
import '../../services/request_id.dart';

int? parseApiTokens(String input) {
  final text = input.trim();
  final k = RegExp(r'^(\d+)(?:\.(\d{1,3}))?\s*[kK]$').firstMatch(text);
  if (k == null) return int.tryParse(text, radix: 10);
  return int.tryParse('${k[1]}${(k[2] ?? '').padRight(3, '0')}');
}

/// 接口和密钥作为一条安全记录更新，换地址不能沿用旧密钥或旧授权。
class AgentApi implements AiEndpoint {
  AgentApi._(this.base, this._key, this.model, this.recipient, this.effort,
      this.window, this.output, this.seconds, this.calls, this.enabled);

  static const defaultWindow = 258000, defaultOutput = 4096;
  final Uri base;
  final String _key, recipient;
  @override
  final String model;
  final String? effort;
  final int window, output, seconds, calls;
  final bool enabled;
  @override
  Uri get url => Uri.parse('$base/chat/completions');
  @override
  Map<String, String> get headers =>
      {HttpHeaders.authorizationHeader: 'Bearer $_key'};

  String consentKey(int user) => 'device_agent_api_consent_${user}_$recipient';

  static Uri address(String raw) {
    final text = raw.trim();
    final uri = Uri.tryParse(text);
    if (uri == null ||
        uri.scheme != 'https' ||
        uri.host.isEmpty ||
        RegExp(r'[\s\\]').hasMatch(text) ||
        uri.port < 1 ||
        uri.port > 65535) {
      throw const FormatException('请填写有效的 HTTPS 接口地址');
    }
    if (uri.userInfo.isNotEmpty || uri.hasQuery || uri.hasFragment) {
      throw const FormatException('接口地址不能包含凭证、查询参数或片段');
    }
    return Uri.parse(uri
        .toString()
        .replaceFirst(RegExp(r'/+$'), '')
        .replaceFirst(RegExp(r'/chat/completions$'), ''));
  }

  factory AgentApi.configure({
    AgentApi? previous,
    required String addressText,
    required String key,
    required String model,
    String? effort,
    int window = defaultWindow,
    int output = defaultOutput,
    int seconds = 180,
    int calls = 9,
    bool listing = false,
  }) {
    final base = address(addressText);
    final same = previous?.base == base;
    final secret = key.trim().isEmpty && same ? previous!._key : key.trim();
    if (secret.isEmpty || RegExp(r'[^!-~]').hasMatch(secret)) {
      throw const FormatException('请填写 API Key，不能包含空格或换行');
    }
    final id = model.trim();
    if (!listing && id.isEmpty) throw const FormatException('请填写或选择模型');
    if (window < 1024 || window > 10000000) {
      throw const FormatException('上下文长度应在 1024 到 10000000 之间');
    }
    if (output < 1 || output > 100000 || output >= window) {
      throw const FormatException('最大输出应在 1 到 100000 之间且小于上下文长度');
    }
    if (seconds < 10 || seconds > 1800) {
      throw const FormatException('任务时限应在 10 到 1800 秒之间');
    }
    if (calls < 1 || calls > 50) {
      throw const FormatException('模型请求次数应在 1 到 50 次之间');
    }
    return AgentApi._(
        base,
        secret,
        id,
        same ? previous!.recipient : RequestId.newId(),
        selectedEffort(id, effort ?? 'low'),
        window,
        output,
        seconds,
        calls,
        true);
  }

  AgentApi select({bool? enabled, String? effort}) => AgentApi._(
      base,
      _key,
      model,
      recipient,
      effort ?? this.effort,
      window,
      output,
      seconds,
      calls,
      enabled ?? this.enabled);

  ModelAdapter adapter() => ModelAdapter(effort: {
        if (effort != null) ...{
          'reasoning_effort': effort,
          if (base.host == 'api.deepseek.com' ||
              model.toLowerCase().contains('deepseek'))
            'thinking': {'type': 'enabled'},
        }
      });

  // 回显凭据的供应商响应不能进入历史、提案或后续本站工具。
  void checkReply(Completion result, {bool complete = false}) {
    bool containsKey(Data call) {
      if (call.toString().contains(_key)) return true;
      if (!complete) return false;
      try {
        return jsonDecode(call['function']['arguments'])
            .toString()
            .contains(_key);
      } on FormatException {
        // 无效参数由运行时退回模型修正。
        return false;
      }
    }

    if (result.text.contains(_key) ||
        result.reasoning.contains(_key) ||
        result.summary.contains(_key) ||
        result.calls.values.any(containsKey)) {
      throw const AiEndpointException('接口返回了凭证，已停止处理，请更换密钥');
    }
  }

  Future<List<String>> listModels(
      HttpClient client, void Function() check) async {
    final request = await client.getUrl(Uri.parse('$base/models'));
    check();
    request.followRedirects = false;
    headers.forEach(request.headers.set);
    final response = await request.close();
    if (response.statusCode != 200) {
      if (response.statusCode == 404) {
        throw const AiEndpointException('接口没有提供模型列表，请手动填写模型');
      }
      throw completionProblem(response.statusCode, '');
    }
    final data = jsonDecode(await utf8.decodeStream(response));
    final list = switch (data) {
      {'data': List items} || List items => items,
      _ => const [],
    };
    final ids = <String>{};
    for (final row in list) {
      final id = row is Map ? row['id'] : row;
      if (id is String &&
          id.trim().isNotEmpty &&
          !id.contains(_key) &&
          !RegExp(r'embed|rerank|whisper|tts|speech|moderation|dall-e',
                  caseSensitive: false)
              .hasMatch(id)) {
        ids.add(id.trim());
      }
    }
    return ids.toList()..sort();
  }

  Future<String> testConnection(
      HttpClient client, void Function() check) async {
    final watch = Stopwatch()..start();
    final budget =
        AgentBudget(deadline: Duration(seconds: seconds), maxRequests: calls);
    final reply = await ModelExchange(client, budget).chat(
        this,
        adapter(),
        [
          {'role': 'user', 'content': '仅回复 OK'}
        ],
        [],
        checkAccess: check,
        maxTokens: output, update: (part) {
      if (part.text.trim().isNotEmpty) watch.stop();
    });
    checkReply(reply, complete: true);
    if (reply.text.trim().isEmpty || reply.interrupted) {
      throw const AiEndpointException('接口没有返回完整正文');
    }
    return '连接成功 · ${reply.streamed ? '流式首字' : '整段'} ${watch.elapsedMilliseconds} 毫秒';
  }
}

class AgentApiStore {
  AgentApiStore(this.user, {AppSecretStore? secrets})
      : _secrets = secrets ?? AppSecretStore.current();
  final int user;
  final AppSecretStore _secrets;
  String get _name => 'device_agent_api_$user';
  // 退出和换号由认证协调器触发。先等已交给系统的写入结束，再删除同账号密钥。
  static final _saving = <int, Future<void>>{};

  Future<AgentApi?> load() async {
    final raw = await _secrets.read(_name);
    if (raw == null) return null;
    final data = jsonDecode(raw);
    return AgentApi._(
        Uri.parse(data['base']),
        data['key'],
        data['model'],
        data['recipient'],
        data['effort'],
        data['window'],
        data['output'],
        data['seconds'],
        data['calls'],
        data['enabled']);
  }

  Future<void> save(AgentApi api) async {
    final pending = _saving[user] = _secrets.write(
        _name,
        jsonEncode({
          'base': api.base.toString(),
          'key': api._key,
          'model': api.model,
          'recipient': api.recipient,
          'effort': api.effort,
          'window': api.window,
          'output': api.output,
          'seconds': api.seconds,
          'calls': api.calls,
          'enabled': api.enabled,
        }));
    try {
      await pending;
    } finally {
      _saving.remove(user);
    }
  }

  Future<void> clear() async {
    await _saving[user]?.catchError((Object _) {});
    await _secrets.delete(_name);
    final prefs = await AppPreferencesStore.getInstance();
    for (final key in prefs
        .getKeys()
        .where((k) => k.startsWith('device_agent_api_consent_${user}_'))
        .toList()) {
      await prefs.remove(key);
    }
  }
}
