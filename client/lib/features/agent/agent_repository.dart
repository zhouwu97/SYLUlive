import 'dart:convert';

import 'package:agent_core/agent_core.dart';
import 'package:dio/dio.dart';

import '../../config/api_constants.dart';
import '../../platform/contracts/preferences_store.dart';
import '../../providers/auth_provider.dart';
import '../../services/app_update_coordinator.dart';
import '../../services/request_id.dart';
import 'agent_api.dart';
import 'agent_figures.dart';
import 'agent_memory.dart';
import 'agent_skills.dart';
import 'agent_tools.dart';

const agentEffortKey = 'device_agent_effort';
const agentVisualizationKey = 'device_agent_visualization';

class AgentEndpoint implements AiEndpoint {
  AgentEndpoint(this.token, this.model, this.version);
  final String token;
  final AppVersionHeaders version;

  String requestBody(List<Data> messages, List<Data> schemas, String? effort) =>
      serializeStreamingRequest(this, {
        'messages': messages,
        if (effort != null) 'reasoning_effort': effort,
        if (schemas.isNotEmpty) 'tools': schemas,
      });

  final String _uuid = RequestId.newId();
  @override
  final String model;
  @override
  Uri get url => Uri.parse('${ApiConstants.baseUrl}/ai/agent/completions');
  @override
  Map<String, String> get headers => {
        ...version.toHeaders(),
        'Authorization': 'Bearer $token',
        'X-Agent-Task-Id': _uuid,
      };
}

class AgentProblem implements Exception {
  const AgentProblem(this.code);
  final String code;
  // 仅首次调用在额度占用前被拒绝时，才能确定没有扣次。
  String failureMessage(bool firstCall) => firstCall &&
          const {
            'agent_body_too_large',
            'agent_daily_limit',
            'agent_model_not_allowed',
            'agent_invalid_request'
          }.contains(code)
      ? '$message。本次不计次数。'
      : message;
  bool get hidden => const {
        'agent_disabled',
        'agent_not_allowed',
        'login_required'
      }.contains(code);
  bool get admissionDenied =>
      hidden ||
      code == 'agent_edu_required' ||
      code == 'agent_version_required';
  String get message => switch (code) {
        'agent_edu_required' => '绑定教务后即可使用校园助手',
        'agent_version_required' => '请更新 App 后使用校园助手',
        'agent_daily_limit' => '今日次数已用完，北京时间次日 00:00 重置',
        'agent_upstream_failed' => '模型服务暂不可用，请稍后重试',
        'agent_task_limit' => '本次任务已达调用上限，请缩小问题范围',
        'agent_body_too_large' => '消息过长，请减少附件或缩短内容',
        'agent_model_not_allowed' => '模型配置已更新，请重新提问',
        'agent_reasoning_unsupported' => '内置模型暂不支持思考强度，请切换自己的 API 或稍后再试',
        'agent_invalid_request' => '请求格式有误，请编辑后重发',
        'agent_quota_unavailable' => '暂时无法查询可用次数，请稍后重试',
        'agent_disabled' || 'agent_not_allowed' => '校园助手暂未开放',
        'login_required' => '请重新登录',
        _ => '暂时无法连接校园助手，请稍后重试',
      };
}

class AgentConfig {
  AgentConfig(Data data)
      : model = data['model'],
        maxEffort = data['max_reasoning_effort'] == 'low' ? 'low' : 'medium',
        prompt = data['system_prompt'],
        fileOverview = data['file_overview'] == true,
        calculate = data['calculate'] == true,
        tools = Map<String, String>.from(data['tools']),
        skills = [
          for (final s in data['skills'] ?? const []) AgentSkill(s as Map)
        ],
        remaining = data['remaining'],
        unlimited = data['unlimited'],
        resetAt = DateTime.parse(data['reset_at']),
        contextTokens = data['budget']['context_tokens'] ?? 32768,
        seconds = data['budget']['timeout_seconds'],
        rounds = data['budget']['max_rounds'],
        perRound = data['budget']['max_tools_per_round'],
        calls = data['budget']['max_calls'];
  final String model, prompt, maxEffort;
  List<String> get levels => [
        for (final level in effortOptions(model))
          if (level == 'low' || level == maxEffort) level
      ];
  String? builtinEffort(String? saved) =>
      levels.contains(saved) ? saved : levels.lastOrNull;
  bool exhausted(AgentApi? api) =>
      api?.enabled != true && !unlimited && remaining == 0 && fresh;
  final Map<String, String> tools;
  final List<AgentSkill> skills;
  final int remaining, seconds, rounds, perRound, calls, contextTokens;
  final bool unlimited, fileOverview, calculate;
  final DateTime resetAt;
  bool get fresh => DateTime.now().isBefore(resetAt);
  String get quota => unlimited
      ? '今日不限次数'
      : fresh
          ? '今日剩余 $remaining 次'
          : '今日次数待刷新';
}

class AgentConfigRepository {
  AgentConfigRepository(this.auth)
      : user = auth.user!.id,
        epoch = auth.accountSessionEpoch {
    if (_verifiedCaches.contains(user)) _admittedAt = _revision;
  }
  late final version = AppVersionHeaders.load();
  final AuthProvider auth;
  final int user, epoch;

  // 校园页和互动复习可以并发取配置。明确拒绝后，较早发出的请求不能恢复准入。
  static final _revocations = <int, int>{};
  // 删除与覆盖都失败时，冷启动无法辨别旧值。本次启动在线核准并保存后才能离线读。
  static final _verifiedCaches = <int>{};
  int get _revision => _revocations[user] ?? 0;
  int? _admittedAt;
  bool get revoked => _admittedAt != _revision;

  Future<bool> _persist(Future<bool> Function() write) async {
    try {
      return await write();
    } catch (_) {
      return false;
    }
  }

  Future<void> revoke() async {
    if (!current) return;
    final revision = _revocations[user] = _revision + 1;
    _verifiedCaches.remove(user);
    final prefs = await AppPreferencesStore.getInstance();
    if (!current) return;
    if (!await _persist(() => prefs.remove(key)) &&
        current &&
        revision == _revision &&
        !_verifiedCaches.contains(user)) {
      // 部分平台删除失败仍可覆盖，空值在下次启动时也不能作为配置使用。
      await _persist(() => prefs.setString(key, ''));
    }
  }

  bool get current =>
      auth.isLoggedIn &&
      auth.user?.id == user &&
      auth.accountSessionEpoch == epoch;
  static const prefix = 'device_agent_config_';
  String get key => '$prefix$user';
  static String consentKey(int user) => 'device_agent_consent_$user';
  static Future<void> clearConfigs() async {
    final prefs = await AppPreferencesStore.getInstance();
    await Future.wait(
        prefs.getKeys().where((k) => k.startsWith(prefix)).map(prefs.remove));
  }

  Future<AgentConfig> load() async {
    final startedAt = _revision;
    void check() {
      if (!current) throw const AgentProblem('login_required');
      if (startedAt != _revision) {
        throw const AgentProblem('agent_not_allowed');
      }
    }

    final prefs = await AppPreferencesStore.getInstance();
    final client = await version;
    check();
    try {
      final response = await auth.dio.get<Data>('/ai/agent/config',
          queryParameters: {
            'client_version': client.versionName,
            'tools': [...agentToolNames, 'file_stats', 'file_table'].join(',')
          },
          options: Options(extra: {
            'expectedAuthSessionEpoch': epoch,
            'expectedAuthUserId': user
          }));
      check();
      final data = response.data!;
      final config = AgentConfig(data);
      final saved =
          await _persist(() => prefs.setString(key, jsonEncode(data)));
      check();
      if (saved) _verifiedCaches.add(user);
      _admittedAt = startedAt;
      return config;
    } on DioException catch (e) {
      final res = e.response;
      check();
      if (res != null && res.statusCode! < 500) {
        await revoke();
        final data = res.data;
        throw AgentProblem(res.statusCode == 401
            ? 'login_required'
            : data is Map
                ? data['code'] ?? 'unknown'
                : 'unknown');
      }
      if (!revoked && _verifiedCaches.contains(user)) {
        final cached = prefs.getString(key);
        if (cached != null && cached.isNotEmpty) {
          return AgentConfig(jsonDecode(cached));
        }
      }
      throw const AgentProblem('offline');
    }
  }
}

/// 自带接口永远不按本站错误协议解析，避免把第三方响应误认作本站指令。
Future<Completion> requestAgentModel(
    ModelExchange exchange,
    AiEndpoint endpoint,
    List<Data> messages,
    List<Data> schemas,
    String? effort,
    void Function(Completion) update,
    {void Function()? checkAccess,
    bool reading = false,
    int? maxAttempts,
    int? maxBytes,
    bool visualization = true,
    ModelAdapter? adapter}) async {
  final api = endpoint is AgentApi ? endpoint : null;
  final answer = await exchange.chat(
      endpoint,
      adapter ??
          api?.adapter() ??
          ModelAdapter(
              effort: {if (effort != null) 'reasoning_effort': effort}),
      messages,
      schemas,
      checkAccess: checkAccess,
      maxAttempts: maxAttempts,
      maxBytes: api == null || reading ? 8 << 20 : maxBytes,
      maxTokens: api?.output,
      safeDraft: (text) =>
          !reading &&
          splitMemory(text, streaming: true).$1 == text &&
          (visualization ||
              plainAgentReply(text, streaming: true) == text.trim()),
      update: (partial) {
        checkAccess?.call();
        api?.checkReply(partial);
        update(partial);
      },
      checkError: (status, body) {
        if (api == null && body.trimLeft().startsWith('{')) {
          if (jsonDecode(body) case {'code': String code}) {
            throw AgentProblem(code);
          }
        }
      });
  api?.checkReply(answer, complete: true);
  if (!visualization && answer.calls.isNotEmpty) {
    answer.text = plainAgentReply(answer.text);
    answer.reasoning = plainAgentReply(answer.reasoning);
  }
  return answer;
}
