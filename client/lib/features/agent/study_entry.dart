import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../platform/contracts/preferences_store.dart';
import '../../providers/auth_provider.dart';
import '../academic/application/academic_session_controller.dart';
import 'agent_chat.dart';
import 'agent_repository.dart';
import 'agent_surface.dart';

/// 工具箱只检查当前账号能否打开助手。复习内容留在对话输入框，等用户发送。
class StudyEntry extends StatefulWidget {
  const StudyEntry({super.key});

  @override
  State<StudyEntry> createState() => _StudyEntryState();
}

(int?, int?) _identity(AuthProvider? auth) => (
      auth?.isLoggedIn == true ? auth?.user?.id : null,
      auth?.accountSessionEpoch
    );

class _StudyEntryState extends State<StudyEntry> {
  late final owner = _identity(context.read<AuthProvider?>());
  String? error;
  bool loading = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) openChat();
    });
  }

  Future<void> openChat() async {
    final auth = context.read<AuthProvider?>();
    if (loading ||
        _identity(auth) != owner ||
        ModalRoute.isCurrentOf(context) != true) {
      return;
    }
    if (auth == null || !auth.isLoggedIn || auth.user == null) {
      setState(() => error = '请先登录校园账号，再使用校园助手。');
      return;
    }
    final repo = AgentConfigRepository(auth);
    final generation =
        context.read<AcademicSessionController?>()?.contextGeneration;
    setState(() {
      loading = true;
      error = null;
    });
    try {
      final config = await repo.load();
      final prefs = await AppPreferencesStore.getInstance();
      if (!mounted || !repo.current) return;
      if (context.read<AuthProvider?>() != auth ||
          context.read<AcademicSessionController?>()?.contextGeneration !=
              generation) {
        error = '账号已切换，请重试。';
        return;
      }
      if (ModalRoute.isCurrentOf(context) != true) {
        error = '打开已中断，请重试。';
        return;
      }
      Navigator.pushReplacement<void, void>(
          context,
          MaterialPageRoute(
              builder: (_) => AgentChat(
                  repo: repo,
                  initial: config,
                  prefs: prefs,
                  startReview: true)));
    } catch (e) {
      if (!mounted || !repo.current) return;
      error = switch (e) {
        AgentProblem(code: 'offline') => '暂时无法连接校园助手，请检查网络后重试。',
        AgentProblem(code: 'agent_edu_required') => '请先到「工具箱 → 成绩」绑定教务账号，再重试。',
        AgentProblem problem => problem.message,
        _ => '无法打开校园助手，请稍后重试。',
      };
    } finally {
      if (mounted) setState(() => loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final changed =
        context.select<AuthProvider?, (int?, int?)>(_identity) != owner;
    final message = changed ? '账号已切换，请重新打开复习。' : error;
    return AgentPageTheme(
        builder: (context) => Scaffold(
              appBar: const AgentToolbar(title: '复习'),
              body: SafeArea(
                  child: Center(
                      child: SingleChildScrollView(
                          padding: const EdgeInsets.all(24),
                          child: Semantics(
                              liveRegion: true,
                              child: message == null
                                  ? const LinearProgressIndicator(
                                      semanticsLabel: '正在检查助手使用权限')
                                  : Column(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                          Text(message,
                                              textAlign: TextAlign.center),
                                          if (!changed && owner.$1 != null)
                                            TextButton(
                                                onPressed:
                                                    loading ? null : openChat,
                                                child: const Text('重试')),
                                        ]))))),
            ));
  }
}
