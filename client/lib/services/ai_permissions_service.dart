import 'package:dio/dio.dart';

import '../features/competition/competition_repository.dart';
import 'publish_session_scope.dart';

final class AiPermissionsService {
  const AiPermissionsService(this._dio, this._session);

  final Dio _dio;
  final PublishSessionScope _session;

  // 同一标识对应多个控件时，无法确认用户修改的是哪一项。
  static bool _uniqueKey(Set<String> seen, Object? value) =>
      value is String &&
      value.isNotEmpty &&
      value.trim() == value &&
      seen.add(value);

  Future<Map<String, dynamic>> read() async {
    final response = await _dio.get('/ai/permissions/overview',
        options: Options(extra: _session.requestExtra));
    final data = response.data;
    if (data is! Map<String, dynamic> ||
        data['services'] is! List ||
        data['permissions'] is! List ||
        data['policies'] is! List ||
        data['competition_profile_enabled'] is! bool) {
      throw const FormatException('invalid permission overview');
    }
    final policies = data['policies'] as List;
    final services = data['services'] as List;
    final permissions = data['permissions'] as List;
    final choices = <String>{};
    final scopes = <String>{};
    final serviceIds = <String>{};
    if (policies.isEmpty ||
        !policies.every((p) =>
            p is Map &&
            p['label'] is String &&
            _uniqueKey(choices, p['value'])) ||
        services.isEmpty ||
        !services.every((s) =>
            s is Map &&
            _uniqueKey(serviceIds, s['id']) &&
            s['title'] is String &&
            s['detail'] is String &&
            s['enabled'] is bool) ||
        permissions.isEmpty ||
        !permissions.every((p) =>
            p is Map &&
            _uniqueKey(scopes, p['scope']) &&
            p['title'] is String &&
            p['detail'] is String &&
            p['editable'] is bool &&
            choices.contains(p['policy']))) {
      throw const FormatException('invalid permission overview rows');
    }
    return data;
  }

  Future<void> setPolicy(String scope, String policy) async {
    await _dio.put('/ai/personal-data-access',
        data: {'scope': scope, 'policy': policy},
        options: Options(extra: _session.requestExtra));
  }

  Future<void> setCompetitionAccess(bool enabled) async {
    await CompetitionRepository(_dio, accessSession: _session)
        .setAiAccess(enabled);
  }
}
