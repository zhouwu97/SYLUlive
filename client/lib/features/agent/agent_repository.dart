import 'dart:convert';

import 'package:agent_core/agent_core.dart';
import 'package:dio/dio.dart';

import '../../config/api_constants.dart';
import '../../platform/contracts/preferences_store.dart';
import '../../providers/auth_provider.dart';
import '../../services/app_update_coordinator.dart';
import '../../services/request_id.dart';
import 'agent_skills.dart';
import 'agent_tools.dart';

const agentEffortKey = 'device_agent_effort';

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
  String get message => switch (code) {
        'agent_edu_required' => '绑定教务后即可使用校园助手',
        'agent_version_required' => '请更新 App 后使用校园助手',
        'agent_daily_limit' => '今日次数已用完，北京时间次日 00:00 重置',
        'agent_upstream_failed' => '模型服务暂不可用，请稍后重试',
        'agent_task_limit' => '本次任务已达调用上限，请缩小问题范围',
        'agent_body_too_large' => '消息过长，请减少附件或缩短内容',
        'agent_model_not_allowed' => '模型配置已更新，请重新提问',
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
        prompt = data['system_prompt'],
        tools = Map<String, String>.from(data['tools']),
        skills = [
          for (final s in data['skills'] ?? const []) AgentSkill(s as Map)
        ],
        remaining = data['remaining'],
        unlimited = data['unlimited'],
        resetAt = DateTime.parse(data['reset_at']),
        seconds = data['budget']['timeout_seconds'],
        rounds = data['budget']['max_rounds'],
        perRound = data['budget']['max_tools_per_round'],
        calls = data['budget']['max_calls'];
  final String model, prompt;
  final Map<String, String> tools;
  final List<AgentSkill> skills;
  final int remaining, seconds, rounds, perRound, calls;
  final bool unlimited;
  final DateTime resetAt;
  String get quota => unlimited ? '今日不限次数' : '今日剩余 $remaining 次';
}

class AgentConfigRepository {
  AgentConfigRepository(this.auth)
      : user = auth.user!.id,
        epoch = auth.accountSessionEpoch;
  late final version = AppVersionHeaders.load();
  final AuthProvider auth;
  final int user, epoch;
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
    final prefs = await AppPreferencesStore.getInstance();
    final client = await version;
    if (!current) throw const AgentProblem('login_required');
    try {
      final response = await auth.dio.get<Data>('/ai/agent/config',
          queryParameters: {
            'client_version': client.versionName,
            'tools': agentToolNames.join(',')
          },
          options: Options(extra: {
            'expectedAuthSessionEpoch': epoch,
            'expectedAuthUserId': user
          }));
      if (!current) throw const AgentProblem('login_required');
      final data = response.data!;
      final config = AgentConfig(data);
      await prefs.setString(key, jsonEncode(data));
      return config;
    } on DioException catch (e) {
      final res = e.response;
      if (!current) throw const AgentProblem('login_required');
      if (res != null && res.statusCode! < 500) {
        await prefs.remove(key);
        final data = res.data;
        throw AgentProblem(res.statusCode == 401
            ? 'login_required'
            : data is Map
                ? data['code'] ?? 'unknown'
                : 'unknown');
      }
      final cached = prefs.getString(key);
      if (cached != null) return AgentConfig(jsonDecode(cached));
      throw const AgentProblem('offline');
    }
  }
}

/// 保留代理错误码。每轮复用同一端点和预算，正文只交给流解析器。
Future<Completion> requestAgentModel(
    ModelExchange exchange,
    AgentEndpoint endpoint,
    List<Data> messages,
    List<Data> schemas,
    String? effort,
    void Function(Completion) update) async {
  var bodyStarted = false;
  var pendingCall = false;
  Future<Completion?> attempt(String? effort) async {
    final bytes = utf8.encode(endpoint.requestBody(messages, schemas, effort));
    if (bytes.length > 8 << 20) {
      throw const AgentProblem('agent_body_too_large');
    }
    // 正文开始前遇到繁忙或断连时原样重发。工具结果已在历史里，不会重复执行。
    return exchange.send<Completion?>(endpoint,
        canRetry: () => !bodyStarted,
        hasPendingToolCall: () => pendingCall,
        write: (req, _) {
          exchange.budget.model(input: bytes.length);
          writeStreamingBytes(req, endpoint, bytes);
        },
        read: (status, response) async {
          pendingCall = false;
          if (status != 200) {
            final text = await utf8.decodeStream(response);
            if (effort != null && rejectsEffort(status, text)) {
              return null;
            }
            if (text.trimLeft().startsWith('{')) {
              final json = jsonDecode(text);
              if (json is Map && json['code'] is String) {
                throw AgentProblem(json['code']);
              }
            }
            throw completionProblem(status, text);
          }
          return readCompletion(response, (partial) {
            bodyStarted = bodyStarted || partial.text.trim().isNotEmpty;
            pendingCall = partial.calls.isNotEmpty && !partial.finished;
            update(partial);
          },
              progress: exchange.progress,
              active: () => exchange.budget.active,
              onReport: exchange.budget.observe);
        });
  }

  final answer = await attempt(effort);
  return answer ?? (await attempt(null))!;
}
