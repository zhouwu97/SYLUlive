part of 'agent_chat.dart';

mixin _ChatHistory on _ChatSession {
  Future<void> changeChat({Data? saved, bool toggleTemporary = false}) async {
    if (!current ||
        busy ||
        picking ||
        (saved != null && saved['id'] == chatId)) {
      return;
    }
    final loseChat = temporary && turns.isNotEmpty;
    if (hasDraft || loseChat) {
      final what = [if (loseChat) '临时对话', if (hasDraft) '未发送的内容'].join('和');
      if (!await covered(() => confirmRemoval(context, '放弃$what？', '放弃'))) {
        return;
      }
    }
    if (!current || busy || picking) return;
    setState(() {
      newChat();
      if (toggleTemporary) temporary = !temporary;
      if (saved != null) {
        temporary = false;
        chatId = saved['id'];
        for (final data in saved['turns']) {
          turns.add(AgentTurn.fromJson(data));
        }
      }
    });
    if (saved != null) bottom(force: true);
  }

  Future<void> openMemory() async {
    await store.ready;
    if (!mounted || !current) return;
    await covered(() => Navigator.push<void>(
        context,
        MaterialPageRoute(
            builder: (_) => AgentMemoryPage(store, widget.prefs))));
    if (current) setState(() {});
  }

  Future<void> manage(Data chat) => covered(() async {
        final action = await showAppActionSheet<String>(
            context: context,
            title: AgentStore.nameOf(chat),
            actions: [
              AppSheetAction('pin', chat['pinned'] == true ? '取消置顶' : '置顶'),
              const AppSheetAction('rename', '重命名'),
              const AppSheetAction('delete', '删除', danger: true),
            ]);
        if (!mounted || !current) return;
        switch (action) {
          case 'pin':
            await pinChat(context, store, chat);
          case 'rename':
            await renameChat(context, store, chat);
          case 'delete':
            if (await deleteChat(context, store, chat)) chatRemoved(chat);
        }
      });

  Future<void> clearChats() => covered(() async {
        if (!await confirmRemoval(context, '清除全部对话？', '清除') ||
            !mounted ||
            !current) {
          return;
        }
        await attemptStore(context, store.clearChats);
        chatRemoved(null);
      });

  /// 正在看的对话被删除后回到新对话，避免下次提问又把它存回来。
  void chatRemoved(Data? chat) {
    if (!current || temporary) return;
    if (chat == null || chat['id'] == chatId) {
      setState(newChat);
    } else if (turns.isEmpty) {
      setState(() {});
    }
  }

  /// 每轮结束后保存，失败的提问不进历史。
  Future<void> saveChat() async {
    if (temporary) return;
    final done = turns.where((t) => t.done && t.error == null).toList();
    if (done.isEmpty) return;
    final now = DateTime.now();
    final chat = <String, dynamic>{
      'id': chatId ??= '${now.microsecondsSinceEpoch}',
      'at': now.toIso8601String(),
      'title': done.first.question.replaceAll(RegExp(r'\s+'), ' '),
      'preview': copyAgentAnswer(done.last.answer)
          .replaceAll(RegExp(r'[*#`|>]'), '')
          .replaceAll(RegExp(r'\s+'), ' ')
          .trim(),
      'turns': [for (final t in done) t.toJson()]
    };
    try {
      // 立即转成普通数据，之后的界面变化不影响已存内容。
      await store.saveChat(jsonDecode(jsonEncode(chat)));
    } catch (_) {
      if (mounted && current) {
        AppFeedback.warning('对话未能保存到本机，退出前请复制需要的内容', context: context);
      }
    }
  }

  Future<void> undoMemory(Remembered change) async {
    try {
      await store.undo(change);
    } catch (_) {
      if (current) error = '没有撤销成功，请到“助手的记忆”里删除';
    }
    if (current) setState(() {});
  }
}
