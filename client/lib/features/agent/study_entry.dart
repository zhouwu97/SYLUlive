import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../platform/contracts/preferences_store.dart';
import '../../providers/auth_provider.dart';
import '../../theme/app_theme_tokens.dart';
import '../academic/application/academic_session_controller.dart';
import 'agent_chat.dart';
import 'agent_icon.dart';
import 'agent_repository.dart';
import 'agent_surface.dart';
import 'dijkstra_view.dart';
import 'lesson_course.dart';

enum StudyMode { learn, practice, trace, material, offline, dijkstra }

typedef StudyRequest = ({StudyMode mode, String topic});

class StudyEntry extends StatefulWidget {
  const StudyEntry({
    super.key,
    this.hasAttachment = false,
    this.inChat = false,
    this.visual = true,
  });

  final bool hasAttachment, inChat, visual;

  @override
  State<StudyEntry> createState() => _StudyEntryState();
}

(int?, int?) _identity(AuthProvider? auth) => (
      auth?.isLoggedIn == true ? auth?.user?.id : null,
      auth?.accountSessionEpoch
    );

class _StudyEntryState extends State<StudyEntry> {
  final topic = TextEditingController();
  final focus = FocusNode();
  late final owner = _identity(context.read<AuthProvider?>());
  AgentConfigRepository? loading;
  bool missing = false;
  String? error;
  StudyMode? retry;

  @override
  void dispose() {
    topic.dispose();
    focus.dispose();
    super.dispose();
  }

  Future<void> choose(StudyMode mode) async {
    final auth = context.read<AuthProvider?>();
    if (_identity(auth) != owner || ModalRoute.isCurrentOf(context) != true) {
      return;
    }
    final offline = mode == StudyMode.offline || mode == StudyMode.dijkstra;
    if (!offline && loading != null) return;
    final text = offline ? '' : topic.text.trim();
    if (!offline &&
        mode != StudyMode.material &&
        text.isEmpty &&
        !widget.hasAttachment) {
      setState(() => missing = true);
      focus.requestFocus();
      return;
    }
    focus.unfocus();
    final request = (mode: mode, topic: text);
    if (widget.inChat) {
      Navigator.pop<StudyRequest>(context, request);
      return;
    }
    if (offline) {
      // 选择本机课程后，迟到的在线准入结果不得把用户带进对话。
      setState(() => loading = null);
      await Navigator.push<void>(
          context,
          MaterialPageRoute(
              builder: (_) => mode == StudyMode.dijkstra
                  ? const DijkstraView()
                  : const LessonCourse()));
      return;
    }
    if (auth == null || !auth.isLoggedIn || auth.user == null) {
      setState(() => error = '请先登录校园账号，再使用在线复习。离线示例可直接打开。');
      return;
    }
    final repo = AgentConfigRepository(auth);
    final academic = context.read<AcademicSessionController?>();
    final generation = academic?.contextGeneration;
    setState(() {
      loading = repo;
      error = null;
      retry = null;
      missing = false;
    });
    try {
      final config = await repo.load();
      final prefs = await AppPreferencesStore.getInstance();
      if (!mounted ||
          loading != repo ||
          !repo.current ||
          context.read<AuthProvider?>() != auth ||
          ModalRoute.isCurrentOf(context) != true) {
        return;
      }
      if (academic?.contextGeneration != generation) {
        retry = mode;
        error = '教务账号已切换，请重试。';
        return;
      }
      await Navigator.push<void>(
          context,
          MaterialPageRoute(
              builder: (_) => AgentChat(
                  repo: repo,
                  initial: config,
                  prefs: prefs,
                  studyRequest: request)));
    } catch (e) {
      if (!mounted || loading != repo || !repo.current) return;
      retry = mode;
      error = switch (e) {
        AgentProblem(code: 'offline') => '暂时无法连接校园助手，请检查网络后重试。',
        AgentProblem(code: 'agent_edu_required') => '请先到「工具箱 → 成绩」绑定教务账号，再重试。',
        AgentProblem problem => problem.message,
        _ => '无法打开校园助手，请稍后重试。',
      };
    } finally {
      if (mounted && loading == repo) setState(() => loading = null);
    }
  }

  @override
  Widget build(BuildContext context) => AgentPageTheme(builder: _page);

  Widget _page(BuildContext context) {
    final t = AppThemeTokens.of(context);
    final changed =
        context.select<AuthProvider?, (int?, int?)>(_identity) != owner;
    final busy = loading != null;
    final hint = TextStyle(fontSize: 14, height: 1.55, color: t.textSecondary);
    return Scaffold(
      appBar: const AgentToolbar(title: '互动复习'),
      body: SafeArea(
        top: false,
        child: Align(
          alignment: Alignment.topCenter,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 760),
            child: SingleChildScrollView(
              keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
              padding: const EdgeInsets.fromLTRB(20, 24, 20, 40),
              child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (changed)
                      const Text('账号已切换，请重新打开互动复习。')
                    else ...[
                      if (!kIsWeb) ...[
                        Text('想复习什么？',
                            style: TextStyle(
                                fontSize: 26,
                                height: 1.35,
                                fontWeight: FontWeight.w700,
                                color: t.textPrimary)),
                        const SizedBox(height: 10),
                        Text(
                            widget.inChat
                                ? '填写任意科目或知识点。问题会先放进助手输入框，由你确认发送。'
                                : '填写任意科目或知识点，确认预填问题后发送。关闭可视化时，推演以文字进行。',
                            style: hint),
                        if (!widget.visual)
                          Text('可视化已关闭，在线讲解和推演将以文字显示。', style: hint),
                        const SizedBox(height: 22),
                        Semantics(
                            label: '复习主题',
                            child: TextField(
                              key: const ValueKey('study-topic'),
                              controller: topic,
                              focusNode: focus,
                              readOnly: busy,
                              maxLines: 3,
                              minLines: 1,
                              textInputAction: TextInputAction.done,
                              style: TextStyle(
                                  color: t.textPrimary,
                                  fontSize: 16,
                                  height: 1.45),
                              decoration: InputDecoration(
                                hintText: '例如，概率论中的条件概率',
                                hintMaxLines: 2,
                                contentPadding: const EdgeInsets.symmetric(
                                    horizontal: 16, vertical: 14),
                                constraints:
                                    const BoxConstraints(minHeight: 52),
                                hintStyle: TextStyle(color: t.textSecondary),
                                errorText: missing ? '请先填写复习主题' : null,
                                filled: true,
                                fillColor: t.surfaceMuted,
                                border: OutlineInputBorder(
                                    borderSide: BorderSide.none,
                                    borderRadius: BorderRadius.circular(18)),
                              ),
                              onChanged: (_) {
                                if (missing || error != null) {
                                  setState(() {
                                    missing = false;
                                    error = null;
                                    retry = null;
                                  });
                                }
                              },
                            )),
                        const SizedBox(height: 16),
                        AgentActionPair(
                          FilledButton(
                              onPressed:
                                  busy ? null : () => choose(StudyMode.learn),
                              style: agentButton(context),
                              child: const Text('讲解＋练习')),
                          FilledButton(
                              onPressed: busy
                                  ? null
                                  : () => choose(StudyMode.practice),
                              style: agentButton(context, muted: true),
                              child: const Text('只出练习')),
                          labelChars: 5,
                        ),
                        const SizedBox(height: 12),
                        FilledButton.icon(
                          onPressed:
                              busy ? null : () => choose(StudyMode.trace),
                          style: agentButton(context, muted: true),
                          icon: AgentIcon(AgentIcons.chart,
                              size: 18, color: t.textPrimary),
                          label: const Text('交互推演'),
                        ),
                        const SizedBox(height: 24),
                        _StudyOption(
                          icon: AgentIcons.file,
                          title: widget.hasAttachment ? '使用已选材料' : '选择学习材料',
                          description: widget.hasAttachment
                              ? '当前对话已附材料，可直接使用，主题可留空。'
                              : '在助手中选择讲义或题库，主题可留空。',
                          onTap: busy ? null : () => choose(StudyMode.material),
                        ),
                        if (busy)
                          const LinearProgressIndicator(
                              semanticsLabel: '正在检查助手使用权限'),
                        if (error != null)
                          Semantics(
                              liveRegion: true,
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(error!,
                                      style: hint.copyWith(color: t.error)),
                                  if (retry case final mode?)
                                    TextButton(
                                        onPressed: () => choose(mode),
                                        child: const Text('重试')),
                                ],
                              )),
                        Divider(height: 32, color: t.divider),
                      ],
                      _StudyOption(
                        icon: AgentIcons.book,
                        title: '高频电路 · 离线示例',
                        description: '6 节实验课，48 道自编随堂题，无需联网。',
                        onTap: () => choose(StudyMode.offline),
                      ),
                      Divider(height: 20, color: t.divider),
                      _StudyOption(
                        icon: AgentIcons.chart,
                        title: 'Dijkstra 最短路',
                        description: '离线示例 · 调边权，猜下一点。',
                        onTap: () => choose(StudyMode.dijkstra),
                      ),
                    ],
                  ]),
            ),
          ),
        ),
      ),
    );
  }
}

class _StudyOption extends StatelessWidget {
  const _StudyOption(
      {required this.icon,
      required this.title,
      required this.description,
      required this.onTap});

  final AgentIcons icon;
  final String title, description;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final t = AppThemeTokens.of(context);
    return ListTile(
      contentPadding: EdgeInsets.zero,
      horizontalTitleGap: 12,
      leading: AgentIcon(icon, color: t.textPrimary),
      title: Text(title,
          style: TextStyle(
              fontSize: 17,
              height: 1.45,
              fontWeight: FontWeight.w600,
              color: t.textPrimary)),
      subtitle: Text(description,
          style: TextStyle(fontSize: 14, height: 1.55, color: t.textSecondary)),
      trailing: AgentIcon(AgentIcons.right, color: t.textSecondary, size: 18),
      enabled: onTap != null,
      onTap: onTap,
    );
  }
}
