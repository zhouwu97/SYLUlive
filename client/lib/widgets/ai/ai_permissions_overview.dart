import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../providers/auth_provider.dart';
import '../../services/publish_session_scope.dart';
import '../security_session_guard.dart';
import 'package:shenliyuan/theme/app_haptics.dart';

class AiPermissionsOverview extends StatefulWidget {
  const AiPermissionsOverview({super.key, required this.session});
  final PublishSessionScope session;

  @override
  State<AiPermissionsOverview> createState() => _AiPermissionsOverviewState();
}

class _AiPermissionsOverviewState extends State<AiPermissionsOverview> {
  Map<String, dynamic>? _data;
  String? _error;
  bool _busy = false;

  bool get _ownsSession =>
      mounted &&
      SecuritySessionGuard.owns(context.read<AuthProvider>(), widget.session);

  Future<Map<String, dynamic>> _read(Dio dio) async {
    final response = await dio.get('/ai/permissions/overview',
        options: Options(extra: widget.session.requestExtra));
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
    if (policies.isEmpty ||
        !policies.every((p) =>
            p is Map &&
            p['label'] is String &&
            p['value'] is String &&
            choices.add(p['value'] as String)) ||
        services.isEmpty ||
        !services.every((s) =>
            s is Map &&
            s['id'] is String &&
            s['title'] is String &&
            s['detail'] is String &&
            s['enabled'] is bool) ||
        permissions.isEmpty ||
        !permissions.every((p) =>
            p is Map &&
            p['scope'] is String &&
            p['title'] is String &&
            p['detail'] is String &&
            p['editable'] is bool &&
            choices.contains(p['policy']))) {
      throw const FormatException('invalid permission overview rows');
    }
    return data;
  }

  Future<void> _refresh({String? path, Map<String, dynamic>? body}) async {
    if (_busy || !_ownsSession) return;
    final dio = context.read<AuthProvider>().dio;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      if (path != null) {
        await dio.put(path,
            data: body, options: Options(extra: widget.session.requestExtra));
        if (!_ownsSession) return;
      }
      final data = await _read(dio);
      if (_ownsSession) setState(() => _data = data);
    } catch (_) {
      if (_ownsSession) {
        setState(() {
          _data = null;
          _error = path == null ? '当前服务未能提供权限总览。' : '未能确认保存结果，请重新读取当前权限。';
        });
      }
    } finally {
      if (_ownsSession) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final data = _data;
    return ExpansionTile(
      title: const Text('AI 服务与资料权限'),
      onExpansionChanged: (open) {
        if (open) _refresh();
      },
      children: [
        if (_busy)
          const ListTile(title: Text('正在核对 AI 权限…'))
        else if (_error != null)
          ListTile(
              title: Text(_error!),
              trailing:
                  TextButton(onPressed: _refresh, child: const Text('重新读取权限')))
        else if (data != null) ...[
          for (final row in (data['services'] as List).whereType<Map>())
            ListTile(
                title: Text(
                    '${row['title']} · ${row['enabled'] == true ? '站点已配置' : '站点未开放'}'),
                subtitle: Text('${row['detail']}')),
          for (final row in (data['permissions'] as List).whereType<Map>())
            ListTile(
                title: Text('${row['title']}'),
                subtitle: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('${row['detail']}'),
                      DropdownButton<String>(
                        isExpanded: true,
                        value: row['policy'] as String,
                        items: [
                          for (final option
                              in (data['policies'] as List).whereType<Map>())
                            DropdownMenuItem(
                                value: option['value'] as String,
                                child: Text('${option['label']}'))
                        ],
                        onChanged: row['editable'] != true
                            ? null
                            : (policy) {
                                if (policy != null && policy != row['policy']) {
                                  _refresh(
                                      path: '/ai/personal-data-access',
                                      body: {
                                        'scope': row['scope'],
                                        'policy': policy
                                      });
                                }
                              },
                      ),
                    ])),
          SwitchListTile(
              title: const Text('允许 AI 使用竞赛画像解释匹配'),
              value: data['competition_profile_enabled'] as bool,
              onChanged: AppHaptics.ticked((enabled) => _refresh(
                  path: '/user/competition-capability-profile/ai-access',
                  body: {'enabled': enabled}))),
        ],
      ],
    );
  }
}
