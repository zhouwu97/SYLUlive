import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../widgets/settings/settings_switch.dart';
import '../../widgets/settings/settings_tile.dart';
import '../../platform/contracts/preferences_store.dart';
import '../../providers/auth_provider.dart';
import '../../providers/edu_provider.dart';
import '../../theme/app_theme_tokens.dart';
import '../../utils/app_feedback.dart';
import '../../widgets/glass_capsule.dart';
import '../academic/application/academic_login_coordinator.dart';
import '../academic/application/academic_session_controller.dart';
import '../academic/presentation/academic_login_dialog.dart';
import 'agent_chat.dart';
import 'agent_repository.dart';
import 'package:shenliyuan/theme/app_icons.dart';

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
        Future<void> save(bool v) async {
          await s.data!.setBool(key, v);
          if (mounted) setState(() {});
        }

        return SettingsTile(
          title: '校园助手始终允许读取个人资料',
          subtitle: '仅限内置 AI。成绩、学分要求、二课和体测优先从学校拉取，失败时使用缓存。自己的 API 在助手的“模型与接口”中单独管理授权。',
          maxSubtitleLines: 4,
          onTap: s.data == null ? null : () => save(!value),
          trailing: SettingsSwitch(
              value: value, onChanged: s.data == null ? null : save),
        );
      });
}

/// 校园页右上角胶囊里的助手图标，只对服务端放行的账号显示。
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
        final message = error is AgentProblem ? error.message : '校园助手暂不可用';
        return GlassCapsuleButton(
          tooltip: data != null ? '校园助手' : message,
          icon: Icon(
            AppIcons.spark,
            size: 22,
            color: AppThemeTokens.of(context).primary,
          ),
          onPressed: data != null
              ? () => open(data)
              : () async {
                  AppFeedback.info(message, context: context);
                  if (bind) {
                    final ok = await AcademicLoginDialog.show(context,
                        controller: context.read<AcademicSessionController>(),
                        coordinator: context.read<AcademicLoginCoordinator?>());
                    if (ok == true && context.mounted) {
                      await context.read<EduProvider>().refreshStatus();
                    }
                  }
                  reload();
                },
        );
      });
}
