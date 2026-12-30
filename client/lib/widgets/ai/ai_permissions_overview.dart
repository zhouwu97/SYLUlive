import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../providers/auth_provider.dart';
import '../../services/ai_permissions_service.dart';
import '../../services/publish_session_scope.dart';
import '../security_session_guard.dart';
import '../settings/settings_switch.dart';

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

  Future<void> _refresh(
      {Future<void> Function(AiPermissionsService)? save}) async {
    if (_busy || !_ownsSession) return;
    final service =
        AiPermissionsService(context.read<AuthProvider>().dio, widget.session);
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      if (save != null) {
        await save(service);
        if (!_ownsSession) return;
      }
      final data = await service.read();
      if (_ownsSession) setState(() => _data = data);
    } catch (_) {
      if (_ownsSession) {
        setState(() {
          _data = null;
          _error = save == null ? '当前服务未能提供权限总览。' : '未能确认保存结果，请重新读取当前权限。';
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
              subtitle: Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: TextButton(
                      onPressed: _refresh, child: const Text('重新读取权限'))))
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
                                      save: (service) => service.setPolicy(
                                          row['scope'] as String, policy));
                                }
                              },
                      ),
                    ])),
          SettingsSwitchRow(
              title: const Text('允许 AI 使用竞赛画像解释匹配'),
              value: data['competition_profile_enabled'] as bool,
              onChanged: (enabled) => _refresh(
                  save: (service) => service.setCompetitionAccess(enabled))),
        ],
      ],
    );
  }
}
