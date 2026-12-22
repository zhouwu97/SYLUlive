import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../platform/contracts/preferences_store.dart';
import '../../providers/auth_provider.dart';
import '../../providers/edu_provider.dart';
import '../../theme/app_theme_tokens.dart';
import '../../widgets/app_card.dart';
import '../academic/application/academic_login_coordinator.dart';
import '../academic/application/academic_session_controller.dart';
import '../academic/presentation/academic_login_dialog.dart';
import 'agent_chat.dart';
import 'agent_repository.dart';

class AgentPrivacySetting extends StatefulWidget {
  const AgentPrivacySetting(this.user, {super.key});
  final int user;
  @override
  State<AgentPrivacySetting> createState() => _AgentPrivacySettingState();
}

class _AgentPrivacySettingState extends State<AgentPrivacySetting> {
  late final prefs = AppPreferencesStore.getInstance();
  @override
  Widget build(BuildContext context) => FutureBuilder<AppPreferencesStore>(
      future: prefs,
      builder: (context, s) {
        final key = AgentConfigRepository.consentKey(widget.user);
        final value = s.data?.getBool(key) ?? false;
        return SwitchListTile(
            title: const Text('校园助手始终允许读取个人资料'),
            subtitle:
                const Text('成绩、学分要求、二课和体测会先从学校拉取，失败或超时时使用本机缓存。关闭后，助手每次读取前会询问'),
            value: value,
            onChanged: s.data == null
                ? null
                : (v) async {
                    await s.data!.setBool(key, v);
                    if (mounted) setState(() {});
                  });
      });
}

class AgentEntry extends StatelessWidget {
  const AgentEntry({super.key, required this.refresh});
  final int refresh;
  @override
  Widget build(BuildContext context) {
    final auth = context.watch<AuthProvider?>();
    if (auth == null || !auth.isLoggedIn || auth.user == null) {
      return const SizedBox.shrink();
    }
    final generation =
        context.watch<AcademicSessionController?>()?.contextGeneration;
    return _Entry(auth,
        key: ValueKey(
            (auth.user!.id, auth.accountSessionEpoch, generation, refresh)));
  }
}

class _Entry extends StatefulWidget {
  const _Entry(this.auth, {super.key});
  final AuthProvider auth;
  @override
  State<_Entry> createState() => _EntryState();
}

class _EntryState extends State<_Entry> {
  late final repo = AgentConfigRepository(widget.auth);
  late Future<AgentConfig> config = repo.load();
  void reload() {
    if (mounted && repo.current) {
      setState(() {
        config = repo.load();
      });
    }
  }

  Future<void> open(AgentConfig config) async {
    final prefs = await AppPreferencesStore.getInstance();
    if (!mounted || !repo.current) return;
    await Navigator.push(
        context,
        MaterialPageRoute(
            builder: (_) =>
                AgentChat(repo: repo, initial: config, prefs: prefs)));
    reload();
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<AgentConfig>(
      future: config,
      builder: (context, s) {
        if (s.connectionState != ConnectionState.done) {
          return const SizedBox.shrink();
        }
        final error = s.error;
        final data = s.data;
        // 只有服务端确认放行（拿到配置，或通过灰度后的教务/版本提示）才显示入口，
        // 离线和未知错误不向未开放的账号暴露入口。
        if (data == null &&
            !(error is AgentProblem &&
                const {'agent_edu_required', 'agent_version_required'}
                    .contains(error.code))) {
          return const SizedBox.shrink();
        }
        final bind =
            error is AgentProblem && error.code == 'agent_edu_required';
        final tokens = AppThemeTokens.of(context);
        return AppCard(
            margin: const EdgeInsets.only(top: 10),
            child: ListTile(
              leading: Icon(
                  data != null
                      ? Icons.auto_awesome_rounded
                      : Icons.info_outline,
                  color: tokens.primary),
              title: Text(data != null
                  ? '校园助手'
                  : error is AgentProblem
                      ? error.message
                      : '校园助手暂不可用'),
              subtitle: data != null ? Text('课表、竞赛、日程 · ${data.quota}') : null,
              trailing: Icon(data != null
                  ? Icons.chevron_right
                  : bind
                      ? Icons.link
                      : Icons.refresh),
              onTap: data != null
                  ? () => open(data)
                  : () async {
                      if (bind) {
                        final ok = await AcademicLoginDialog.show(context,
                            controller:
                                context.read<AcademicSessionController>(),
                            coordinator:
                                context.read<AcademicLoginCoordinator?>());
                        if (ok == true && context.mounted) {
                          await context.read<EduProvider>().refreshStatus();
                        }
                      }
                      reload();
                    },
            ));
      });
}
