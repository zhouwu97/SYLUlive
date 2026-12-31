part of 'agent_chat.dart';

mixin _ChatSettings on _ChatSession {
  Future<void> settings() async {
    if (!current || busy || picking || savingEffort) return;
    focus.unfocus();
    library = true;
    final result = await Navigator.push<(AgentApi?,)>(
        context,
        MaterialPageRoute(
            builder: (_) => AgentApiSettings(
                config: config,
                saved: savedApi,
                store: apiStore,
                prefs: widget.prefs,
                current: () => current)));
    library = false;
    if (!current) return;
    setState(() {
      if (result == null) return;
      final before = api;
      savedApi = result.$1;
      if (before != api) forgetPdf();
      if (before?.recipient != api?.recipient) {
        newChat();
        access = newAccess();
      }
    });
  }

  Future<void> selectEffort(String level) async {
    if (!current || busy || savingEffort) return;
    final next = api?.select(effort: level);
    setState(() => savingEffort = true);
    try {
      if (next == null) {
        await widget.prefs.setString(agentEffortKey, level);
      } else {
        await apiStore.save(next);
        if (current) savedApi = next;
      }
    } catch (_) {
      if (current) error = '思考强度保存失败，请重试';
    }
    if (current) setState(() => savingEffort = false);
  }

  Future<void> chooseAccess() async {
    final always = widget.prefs.getBool(access.key) == true;
    final value = await covered(() => showAppActionSheet<bool>(
            context: context,
            title: '读取个人资料 · ${api?.base.host ?? '内置 AI'}',
            actions: [
              AppSheetAction(false, access.conversation ? '取消本次对话授权' : '每次询问',
                  subtitle: '用到课表、成绩等资料时先问你',
                  selected: !always && !access.conversation),
              AppSheetAction(true, '始终允许',
                  subtitle: '不再询问，用到的资料直接发给当前模型服务', selected: always),
            ]));
    if (value == null || !current) return;
    try {
      if (!await widget.prefs.setBool(access.key, value)) {
        throw StateError('授权偏好保存失败');
      }
    } catch (_) {
      if (mounted && current) {
        AppFeedback.warning('资料授权保存失败，请重试', context: context);
      }
      return;
    }
    if (!current) return;
    if (!value) forgetPdf();
    setState(() => access.conversation = false);
  }

  Future<void> refresh({AgentProblem? rejection}) async {
    if (!current || refreshing) return;
    setState(() => refreshing = true);
    try {
      if (rejection != null) {
        // 本站已拒绝本账号。不得用下一次断网时读到的旧配置恢复发送。
        await widget.repo.revoke();
        throw rejection;
      }
      final latest = await widget.repo.load();
      if (!current) return;
      if (api == null && config.model != latest.model) forgetPdf();
      config = latest;
      configError = null;
    } on AgentProblem catch (e) {
      if (!current) return;
      if (widget.repo.revoked) forgetPdf();
      if (e.code == 'login_required') {
        closeSession();
        return;
      }
      // 本人仍在当前会话，可以编辑失败的问题和草稿，重新放行后手动发送。
      configError = e.message;
    } catch (_) {
      configError = '配置加载失败，请重试';
    } finally {
      if (current) setState(() => refreshing = false);
    }
  }
}
