import 'package:agent_core/agent_core.dart' show Data;
import 'package:flutter/material.dart';

import '../../theme/app_theme_tokens.dart';
import '../../widgets/app_dialog.dart';
import '../../widgets/glass_capsule.dart';
import 'agent_icon.dart';
import 'agent_library.dart';
import 'agent_motion.dart';
import 'agent_store.dart';
import 'agent_surface.dart';
import 'figure/blocks.dart';
import 'package:shenliyuan/theme/app_icons.dart';

Future<void> pinChat(BuildContext context, AgentStore store, Data chat) =>
    attemptStore(
        context,
        () => store.markChat(
            chat, 'pinned', chat['pinned'] == true ? null : true));

Future<void> renameChat(
    BuildContext context, AgentStore store, Data chat) async {
  final name = await showAppDialog<String>(
      context: context, builder: (_) => _NameDialog(AgentStore.nameOf(chat)));
  if (name == null || !context.mounted) return;
  await attemptStore(context,
      () => store.markChat(chat, 'name', name == chat['title'] ? null : name));
}

/// 确认后删除，返回是否已删除。
Future<bool> deleteChat(
    BuildContext context, AgentStore store, Data chat) async {
  if (!await confirmRemoval(context, '删除这段对话？', '删除') || !context.mounted) {
    return false;
  }
  await attemptStore(context, () => store.deleteChat(chat));
  return true;
}

/// 对话左侧栏：接口、记忆、授权和本机的对话记录。
class AgentSidebar extends StatefulWidget {
  const AgentSidebar(
      {super.key,
      required this.store,
      required this.currentId,
      required this.entries,
      required this.onOpen,
      required this.manage,
      required this.clear,
      required this.onNew});
  final AgentStore store;
  final String? currentId;
  final List<(AgentIcons, String, String, VoidCallback)> entries;
  final ValueChanged<Data> onOpen;

  final Future<void> Function(Data chat) manage;
  final Future<void> Function() clear;
  final VoidCallback onNew;

  @override
  State<AgentSidebar> createState() => _AgentSidebarState();
}

class _AgentSidebarState extends State<AgentSidebar> {
  final input = TextEditingController();
  bool searching = false;
  AgentStore get store => widget.store;

  @override
  void initState() {
    super.initState();
    store.ready.then((_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    input.dispose();
    super.dispose();
  }

  Future<void> _then(Future<void> work) async {
    await work;
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final t = AppThemeTokens.of(context);
    final note = TextStyle(fontSize: 13, height: 1.5, color: t.textSecondary);
    final query = input.text.trim().toLowerCase();
    final chats = [
      for (final chat in store.ordered)
        if (query.isEmpty ||
            AgentStore.nameOf(chat).toLowerCase().contains(query) ||
            (chat['turns'] as List).any((turn) =>
                '${turn['question']}\n${copyAgentAnswer(turn['answer'])}'
                    .toLowerCase()
                    .contains(query)))
          chat
    ];
    final keyboard = MediaQuery.viewInsetsOf(context).bottom;
    return Material(
      color: t.background,
      child: SafeArea(
        right: false,
        child:
            Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Padding(
              padding: const EdgeInsets.fromLTRB(24, 10, 16, 10),
              child: Row(children: [
                Expanded(
                    child: searching
                        ? TextField(
                            controller: input,
                            autofocus: true,
                            textInputAction: TextInputAction.search,
                            onChanged: (_) => setState(() {}),
                            style:
                                TextStyle(fontSize: 16, color: t.textPrimary),
                            decoration: InputDecoration(
                                hintText: '搜索对话',
                                filled: true,
                                fillColor: t.surfaceMuted,
                                isDense: true,
                                contentPadding: const EdgeInsets.symmetric(
                                    horizontal: 16, vertical: 11),
                                border: const OutlineInputBorder(
                                    borderSide: BorderSide.none,
                                    borderRadius:
                                        BorderRadius.all(Radius.circular(22)))))
                        : FittedBox(
                            fit: BoxFit.scaleDown,
                            alignment: Alignment.centerLeft,
                            child: Text('校园助手',
                                style: TextStyle(
                                    fontSize: 24,
                                    height: 1.3,
                                    fontWeight: FontWeight.w700,
                                    color: t.textPrimary)))),
                const SizedBox(width: 12),
                AgentGlass(
                    child: GlassCapsuleButton(
                        tooltip: searching ? '取消搜索' : '搜索对话',
                        icon: searching
                            ? Icon(AppIcons.close,
                                size: 21, color: t.textPrimary)
                            : AgentIcon(AgentIcons.search,
                                color: t.textPrimary),
                        onPressed: () => setState(() {
                              searching = !searching;
                              input.clear();
                            })))
              ])),
          Expanded(
              child: Padding(
                  padding: EdgeInsets.only(bottom: keyboard),
                  child: ListView(
                      keyboardDismissBehavior:
                          ScrollViewKeyboardDismissBehavior.onDrag,
                      padding: const EdgeInsets.only(bottom: 12),
                      children: [
                        if (!searching) ...[
                          for (final (icon, label, value, tap)
                              in widget.entries)
                            AiPressable(
                                onTap: tap,
                                child: Container(
                                    constraints:
                                        const BoxConstraints(minHeight: 50),
                                    padding: const EdgeInsets.symmetric(
                                        horizontal: 24, vertical: 9),
                                    child: Row(children: [
                                      AgentIcon(icon, color: t.textPrimary),
                                      const SizedBox(width: 14),
                                      Expanded(
                                          child: Wrap(
                                        spacing: 12,
                                        alignment: WrapAlignment.spaceBetween,
                                        crossAxisAlignment:
                                            WrapCrossAlignment.center,
                                        children: [
                                          Text(label,
                                              style: TextStyle(
                                                  fontSize: 16.5,
                                                  height: 1.35,
                                                  color: t.textPrimary)),
                                          Text(value, style: note)
                                        ],
                                      ))
                                    ]))),
                          Divider(
                              height: 20,
                              thickness: .5,
                              indent: 24,
                              endIndent: 24,
                              color: t.divider),
                        ],
                        Padding(
                            padding: const EdgeInsets.fromLTRB(24, 6, 24, 8),
                            child: Semantics(
                                header: true,
                                child: Text('我的对话',
                                    style: note.copyWith(
                                        fontWeight: FontWeight.w600)))),
                        if (chats.isEmpty)
                          Padding(
                              padding: const EdgeInsets.fromLTRB(24, 8, 24, 0),
                              child: Text(
                                  store.broken
                                      ? '对话读取失败，可全部清除后重新使用'
                                      : query.isEmpty
                                          ? '还没有对话'
                                          : '没有找到',
                                  style: note.copyWith(fontSize: 15))),
                        for (final chat in chats) _row(chat, t),
                        if (!searching &&
                            (store.chats.isNotEmpty || store.broken)) ...[
                          Padding(
                              padding: const EdgeInsets.fromLTRB(24, 18, 24, 0),
                              child: Text(
                                  '长按可以置顶、重命名或删除。加密存在本机，最多 ${AgentStore.maxChats} 段，退出登录时清除。照片和文件正文不保存。',
                                  style: note)),
                          Align(
                              alignment: Alignment.centerLeft,
                              child: TextButton(
                                  onPressed: () => _then(widget.clear()),
                                  style: TextButton.styleFrom(
                                      padding: const EdgeInsets.symmetric(
                                          horizontal: 24),
                                      foregroundColor: t.error),
                                  child: const Text('清除全部对话')))
                        ]
                      ]))),
          if (keyboard == 0)
            Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 20, 16),
                child: Align(
                    alignment: Alignment.centerRight,
                    child: FilledButton.icon(
                        onPressed: widget.onNew,
                        style: FilledButton.styleFrom(
                            backgroundColor: t.primaryFill,
                            foregroundColor: t.onPrimaryFill,
                            minimumSize: const Size(0, 50),
                            padding: const EdgeInsets.symmetric(horizontal: 22),
                            shape: const StadiumBorder(),
                            textStyle: Theme.of(context)
                                .textTheme
                                .labelLarge
                                ?.copyWith(
                                    fontSize: 15, fontWeight: FontWeight.w600)),
                        icon: AgentIcon(AgentIcons.edit,
                            size: 19, color: t.onPrimaryFill),
                        label: const Text('新对话'))))
        ]),
      ),
    );
  }

  Widget _row(Data chat, AppThemeTokens t) {
    final current = chat['id'] == widget.currentId;
    final shape = BorderRadius.circular(16);
    return Padding(
        padding: const EdgeInsets.symmetric(horizontal: 10),
        child: Semantics(
            selected: current,
            child: Material(
                color: current
                    ? t.textPrimary.withValues(alpha: .08)
                    : Colors.transparent,
                borderRadius: shape,
                child: InkWell(
                    borderRadius: shape,
                    onTap: () => widget.onOpen(chat),
                    onLongPress: () => _then(widget.manage(chat)),
                    child: Container(
                        constraints: const BoxConstraints(minHeight: 48),
                        padding: const EdgeInsets.symmetric(
                            horizontal: 14, vertical: 10),
                        child: Row(children: [
                          Expanded(
                              child: Text(AgentStore.nameOf(chat),
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                      fontSize: 16,
                                      height: 1.4,
                                      color: t.textPrimary))),
                          if (chat['pinned'] == true) ...[
                            const SizedBox(width: 8),
                            AgentIcon(AgentIcons.pin,
                                size: 16, color: t.textSecondary)
                          ]
                        ]))))));
  }
}

class _NameDialog extends StatefulWidget {
  const _NameDialog(this.name);
  final String name;
  @override
  State<_NameDialog> createState() => _NameDialogState();
}

class _NameDialogState extends State<_NameDialog> {
  late final input =
      TextEditingController(text: widget.name.characters.take(30).toString());
  @override
  void dispose() {
    input.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AppAlertDialog(
          title: const Text('重命名对话'),
          content: TextField(controller: input, autofocus: true, maxLength: 30),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(context),
                child: const Text('取消')),
            ValueListenableBuilder(
                valueListenable: input,
                builder: (_, value, __) => FilledButton(
                    onPressed: value.text.trim().isEmpty
                        ? null
                        : () => Navigator.pop(context, value.text.trim()),
                    child: const Text('保存')))
          ]);
}
