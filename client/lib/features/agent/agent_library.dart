import '../../widgets/app_dialog.dart';
import 'package:timetable/campus_theme.dart' show AppSheetHandle;
import 'package:shenliyuan/utils/app_feedback.dart';
import 'package:agent_core/agent_core.dart' show Data;
import 'package:flutter/material.dart';

import '../../platform/contracts/preferences_store.dart';
import '../../theme/app_theme_tokens.dart';
import '../../widgets/app_bottom_sheet.dart';
import '../../widgets/app_page_background.dart';
import 'agent_motion.dart';
import 'agent_store.dart';
import 'agent_surface.dart';
import 'agent_turn.dart' show clock;
import 'package:shenliyuan/theme/app_haptics.dart';
import '../../widgets/fading_app_bar.dart';

/// 助手的次级页面与弹层沿用对话页外观：有壁纸用主题色，没有时用素色。
class _Themed extends StatelessWidget {
  const _Themed({required this.builder});
  final WidgetBuilder builder;
  @override
  Widget build(BuildContext context) {
    final wall = AppPageBackground.showsWallpaper(context);
    final theme = Theme.of(context);
    return AgentStyle(
        wallpaper: wall,
        child: Theme(
            data: wall ? theme : AgentStyle.plain(theme),
            child: Builder(builder: builder)));
  }
}

class _Page extends StatelessWidget {
  const _Page({required this.title, required this.children});
  final String title;
  final List<Widget> children;
  @override
  Widget build(BuildContext context) => AppPageBackground(
      builder: (_) => _Themed(builder: (context) {
            final t = AppThemeTokens.of(context);
            final wall = AgentStyle.wall(context);
            return Scaffold(
                backgroundColor: wall
                    ? Colors.transparent
                    : t.isDark
                        ? t.background
                        : t.surfaceMuted,
                appBar: FadingAppBar(child: AppBar(
                    backgroundColor: Colors.transparent,
                    surfaceTintColor: Colors.transparent,
                    elevation: 0,
                    scrolledUnderElevation: 0,
                    centerTitle: true,
                    leading: IconButton(
                        tooltip: '返回',
                        onPressed: () => Navigator.maybePop(context),
                        icon: Icon(Icons.arrow_back_ios_new_rounded,
                            size: 22, color: t.textPrimary)),
                    title: Text(title,
                        style: TextStyle(
                            fontSize: 17,
                            fontWeight: FontWeight.w600,
                            color: t.textPrimary)))),
                body: ListView(
                    padding: EdgeInsets.fromLTRB(
                        16, 8, 16, 24 + MediaQuery.paddingOf(context).bottom),
                    children: children));
          }));
}

class _Card extends StatelessWidget {
  const _Card(this.children);
  final List<Widget> children;
  @override
  Widget build(BuildContext context) {
    final t = AppThemeTokens.of(context);
    final body =
        Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      for (final (i, child) in children.indexed) ...[
        if (i > 0)
          Divider(
              height: .7,
              thickness: .7,
              indent: 16,
              endIndent: 16,
              color: t.divider),
        child
      ]
    ]);
    return AgentStyle.wall(context)
        ? AgentGlass(radius: 18, child: body)
        : ClipRRect(
            borderRadius: BorderRadius.circular(18),
            child: ColoredBox(color: t.card, child: body));
  }
}

class _Note extends StatelessWidget {
  const _Note(this.text, {this.size = 13});
  final String text;
  final double size;
  @override
  Widget build(BuildContext context) {
    final body = Text(text,
        style: TextStyle(
            fontSize: size,
            height: 1.6,
            color: AppThemeTokens.of(context).textSecondary));
    // 壁纸上的角色会压住说明文字，垫一层与卡片相同的底。
    return AgentStyle.wall(context)
        ? Align(
            alignment: Alignment.centerLeft,
            child: Padding(
                padding: const EdgeInsets.only(top: 14, bottom: 8),
                child: AgentGlass(
                    radius: 14,
                    child: Padding(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 14, vertical: 5),
                        child: body))))
        : Padding(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 8), child: body);
  }
}

class _ClearButton extends StatelessWidget {
  const _ClearButton({required this.question, required this.clear});
  final String question;
  final Future<void> Function() clear;
  @override
  Widget build(BuildContext context) {
    final t = AppThemeTokens.of(context);
    return Padding(
        padding: const EdgeInsets.only(top: 12),
        child: _Card([
          AiPressable(
              onTap: () async {
                final ok = await showAppDialog<bool>(
                    context: context,
                    builder: (context) => AppAlertDialog(
                            title: Text(question),
                            content: const Text('清除后无法恢复。'),
                            actions: [
                              TextButton(
                                  onPressed: () => Navigator.pop(context),
                                  child: const Text('取消')),
                              TextButton(
                                  onPressed: () => Navigator.pop(context, true),
                                  child: Text('清除',
                                      style: TextStyle(color: t.error)))
                            ]));
                if (ok == true && context.mounted) {
                  await _attempt(context, clear);
                }
              },
              child: Container(
                  constraints: const BoxConstraints(minHeight: 50),
                  alignment: Alignment.center,
                  child: Text('全部清除',
                      style: TextStyle(fontSize: 15, color: t.error))))
        ]));
  }
}

Future<void> _attempt(
    BuildContext context, Future<void> Function() action) async {
  try {
    await action();
  } catch (_) {
    if (context.mounted) {
      AppFeedback.info('没有保存成功，请重试', context: context);
    }
  }
}

String _day(DateTime d) => '${d.month} 月 ${d.day} 日';

class AgentMemoryPage extends StatefulWidget {
  const AgentMemoryPage(this.store, this.prefs, {super.key});
  final AgentStore store;
  final AppPreferencesStore prefs;
  @override
  State<AgentMemoryPage> createState() => _AgentMemoryPageState();
}

class _AgentMemoryPageState extends State<AgentMemoryPage> {
  AgentStore get store => widget.store;
  late final key = AgentStore.memoryKey(store.user);

  Future<void> put(BuildContext context, AgentMemory? item,
      {AgentMemory? replace}) async {
    await _attempt(context, () => store.putMemory(item, replace: replace));
    if (mounted) setState(() {});
  }

  Future<void> write(BuildContext context, [AgentMemory? old]) async {
    final text = await showAppDialog<String>(
        context: context, builder: (_) => _MemoryDialog(old?.text ?? ''));
    if (text == null || text == old?.text || !context.mounted) return;
    await put(context, AgentMemory(text), replace: old);
  }

  Future<void> delete(BuildContext context, AgentMemory item) async {
    final messenger = ScaffoldMessenger.of(context);
    await put(context, null, replace: item);
    if (!mounted || store.memories.contains(item)) return;
    messenger
      ..clearSnackBars()
      ..showSnackBar(SnackBar(
          content: const Text('已删除'),
          action: SnackBarAction(
              label: '撤销',
              onPressed: () {
                if (context.mounted) put(context, item);
              })));
  }

  @override
  Widget build(BuildContext context) => _Page(title: '助手的记忆', children: [
        Builder(builder: (context) {
          final t = AppThemeTokens.of(context);
          final on = widget.prefs.getBool(key) == true;
          final count = store.memories.length;
          return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _Card([
                  MergeSemantics(
                      child: Padding(
                          padding: const EdgeInsets.fromLTRB(16, 14, 12, 14),
                          child: Row(children: [
                            Expanded(
                                child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                  Text('使用记忆',
                                      style: TextStyle(
                                          fontSize: 16,
                                          fontWeight: FontWeight.w600,
                                          color: t.textPrimary)),
                                  const SizedBox(height: 4),
                                  Text(
                                      on
                                          ? '提问时参考这些内容，会随问题发给模型'
                                          : '已关闭，提问时不参考，也不会记住新内容',
                                      style: TextStyle(
                                          fontSize: 12.5,
                                          color: t.textSecondary))
                                ])),
                            const SizedBox(width: 12),
                            Switch.adaptive(
                                value: on,
                                activeTrackColor: t.primary,
                                activeThumbColor: Colors.white,
                                onChanged: AppHaptics.ticked((value) async {
                                  await widget.prefs.setBool(key, value);
                                  if (mounted) setState(() {});
                                }))
                          ])))
                ]),
                _Note(store.broken
                    ? '记忆读取失败，可全部清除后重新使用'
                    : count == 0
                        ? '还没有记住内容'
                        : count >= AgentStore.maxMemories
                            ? '已记住 $count 条，已满，删掉几条后才会继续自动记住'
                            : '已记住 $count 条'),
                if (!store.broken)
                  _Card([
                    for (final item in store.memories)
                      Row(children: [
                        Expanded(
                            child: AiPressable(
                                onTap: () => write(context, item),
                                child: Padding(
                                    padding: const EdgeInsets.fromLTRB(
                                        16, 12, 0, 12),
                                    child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          Text(item.text,
                                              style: TextStyle(
                                                  fontSize: 15,
                                                  height: 1.4,
                                                  color: t.textPrimary)),
                                          const SizedBox(height: 3),
                                          Text(_day(item.at),
                                              style: TextStyle(
                                                  fontSize: 12.5,
                                                  color: t.textSecondary))
                                        ])))),
                        IconButton(
                            tooltip: '删除',
                            onPressed: () => delete(context, item),
                            icon: Icon(Icons.delete_outline_rounded,
                                size: 20, color: t.textSecondary)),
                        const SizedBox(width: 4)
                      ]),
                    if (count < AgentStore.maxMemories)
                      AiPressable(
                          onTap: () => write(context),
                          child: Container(
                              constraints: const BoxConstraints(minHeight: 52),
                              padding:
                                  const EdgeInsets.symmetric(horizontal: 16),
                              child: Row(children: [
                                Icon(Icons.add_rounded,
                                    size: 20, color: t.primary),
                                const SizedBox(width: 8),
                                Text('自己写一条',
                                    style: TextStyle(
                                        fontSize: 15,
                                        fontWeight: FontWeight.w600,
                                        color: t.primary))
                              ])))
                  ]),
                const _Note('加密存在本机，不备份到服务器。点一条可以修改。\n成绩和课表不会记，每次都查最新的。',
                    size: 12.5),
                if (count > 0 || store.broken)
                  _ClearButton(
                      question: '清除全部记忆？',
                      clear: () async {
                        await store.clearMemories();
                        if (mounted) setState(() {});
                      })
              ]);
        })
      ]);
}

class _MemoryDialog extends StatefulWidget {
  const _MemoryDialog(this.text);
  final String text;
  @override
  State<_MemoryDialog> createState() => _MemoryDialogState();
}

class _MemoryDialogState extends State<_MemoryDialog> {
  late final input = TextEditingController(text: widget.text);
  @override
  void dispose() {
    input.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AppAlertDialog(
          title: Text(widget.text.isEmpty ? '自己写一条' : '修改记忆'),
          content: TextField(
              controller: input,
              autofocus: true,
              maxLength: 60,
              minLines: 1,
              maxLines: 3,
              decoration: const InputDecoration(hintText: '例如：晚上 8 点以后不安排事情')),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(context),
                child: const Text('取消')),
            ValueListenableBuilder(
                valueListenable: input,
                builder: (_, value, __) => TextButton(
                    onPressed: value.text.trim().isEmpty
                        ? null
                        : () => Navigator.pop(
                            context,
                            value.text
                                .trim()
                                .replaceAll(RegExp(r'\s*\n\s*'), ' ')),
                    child: const Text('保存')))
          ]);
}

/// 历史对话，点一段返回给对话页继续。
class AgentHistoryPage extends StatefulWidget {
  const AgentHistoryPage(this.store, {super.key});
  final AgentStore store;
  @override
  State<AgentHistoryPage> createState() => _AgentHistoryPageState();
}

(String, String) _when(Data chat) {
  final at = DateTime.parse(chat['at']);
  final now = DateTime.now();
  final days = DateTime(now.year, now.month, now.day)
      .difference(DateTime(at.year, at.month, at.day))
      .inDays;
  return switch (days) {
    <= 0 => ('今天', clock(at)),
    1 => ('昨天', clock(at)),
    _ => ('更早', '${at.month}/${at.day}')
  };
}

class _AgentHistoryPageState extends State<AgentHistoryPage> {
  AgentStore get store => widget.store;
  @override
  Widget build(BuildContext context) => _Page(title: '历史对话', children: [
        Builder(builder: (context) {
          final t = AppThemeTokens.of(context);
          Widget row(Data chat) => Dismissible(
              key: ValueKey(chat['id']),
              direction: DismissDirection.endToStart,
              background: Container(
                  color: t.error,
                  alignment: Alignment.centerRight,
                  padding: const EdgeInsets.only(right: 20),
                  child: const Icon(Icons.delete_outline_rounded,
                      color: Colors.white)),
              onDismissed: (_) {
                final saving = store.deleteChat(chat);
                setState(() {});
                _attempt(context, () => saving);
              },
              child: AiPressable(
                  onTap: () => Navigator.pop(context, chat),
                  child: Padding(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 16, vertical: 13),
                      child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(children: [
                              Expanded(
                                  child: Text(chat['title'],
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                          fontSize: 15,
                                          fontWeight: FontWeight.w600,
                                          color: t.textPrimary))),
                              const SizedBox(width: 12),
                              Text(_when(chat).$2,
                                  style: TextStyle(
                                      fontSize: 12, color: t.textTertiary))
                            ]),
                            const SizedBox(height: 4),
                            Text(chat['preview'],
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                    fontSize: 12.5, color: t.textSecondary))
                          ]))));
          return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (store.broken)
                  const _Note('历史对话读取失败，可全部清除后重新使用')
                else if (store.chats.isEmpty)
                  const _Note('还没有历史对话'),
                for (final group in const ['今天', '昨天', '更早'])
                  if (store.chats.where((c) => _when(c).$1 == group).toList()
                      case final chats when chats.isNotEmpty) ...[
                    _Note(group),
                    _Card([for (final chat in chats) row(chat)])
                  ],
                const _Note(
                    '加密存在本机，最多保留 ${AgentStore.maxChats} 段，退出登录时清除。\n照片和文件不保存。',
                    size: 12.5),
                if (store.chats.isNotEmpty || store.broken)
                  _ClearButton(
                      question: '清除全部历史对话？',
                      clear: () async {
                        await store.clearChats();
                        if (mounted) setState(() {});
                      })
              ]);
        })
      ]);
}

/// 点顶部标题打开的面板，返回要继续的对话。
Future<Data?> showAgentLibrary(
        BuildContext context, AgentStore store, AppPreferencesStore prefs) =>
    showAppModalBottomSheet<Data>(
        glass: false,
        context: context,
        isScrollControlled: true,
        useSafeArea: true,
        backgroundColor: Colors.transparent,
        builder: (_) => _Themed(
            builder: (context) => _Library(store: store, prefs: prefs)));

class _Library extends StatefulWidget {
  const _Library({required this.store, required this.prefs});
  final AgentStore store;
  final AppPreferencesStore prefs;
  @override
  State<_Library> createState() => _LibraryState();
}

class _LibraryState extends State<_Library> {
  Future<void> open(Widget page) async {
    final chat = await Navigator.push<Data>(
        context, MaterialPageRoute(builder: (_) => page));
    if (!mounted) return;
    if (chat != null) {
      Navigator.pop(context, chat);
    } else {
      setState(() {});
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = AppThemeTokens.of(context);
    final store = widget.store;
    final on = widget.prefs.getBool(AgentStore.memoryKey(store.user)) == true;
    return Container(
        decoration: BoxDecoration(
            color: t.card,
            borderRadius:
                const BorderRadius.vertical(top: Radius.circular(28))),
        padding: EdgeInsets.fromLTRB(
            24, 9, 24, 20 + MediaQuery.paddingOf(context).bottom),
        child: SingleChildScrollView(
            child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
              const Center(
                  child: AppSheetHandle(margin: EdgeInsets.only(bottom: 14))),
              for (final (icon, title, hint, page) in [
                (
                  Icons.bookmark_border_rounded,
                  '助手的记忆',
                  '${store.memories.length} 条，${on ? '已开启' : '未开启'}',
                  AgentMemoryPage(store, widget.prefs)
                ),
                (
                  Icons.history_rounded,
                  '历史对话',
                  store.chats.isEmpty ? '还没有' : '最近 ${store.chats.length} 段',
                  AgentHistoryPage(store)
                )
              ])
                AiPressable(
                    onTap: () => open(page),
                    child: Padding(
                        padding: const EdgeInsets.symmetric(vertical: 11),
                        child: Row(children: [
                          CircleAvatar(
                              radius: 19,
                              backgroundColor: t.primaryContainer,
                              child: Icon(icon, size: 20, color: t.primary)),
                          const SizedBox(width: 14),
                          Expanded(
                              child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                Text(title,
                                    style: TextStyle(
                                        fontSize: 16,
                                        fontWeight: FontWeight.w600,
                                        color: t.textPrimary)),
                                Text(hint,
                                    style: TextStyle(
                                        fontSize: 12.5, color: t.textSecondary))
                              ])),
                          Icon(Icons.chevron_right_rounded,
                    size: 20,
                    color: AppThemeTokens.of(context).chevron)
                        ]))),
              if (store.chats.isNotEmpty) ...[
                Divider(height: 17, thickness: .7, color: t.divider),
                Padding(
                    padding: const EdgeInsets.symmetric(vertical: 8),
                    child: Text('最近',
                        style:
                            TextStyle(fontSize: 13, color: t.textSecondary))),
                for (final chat in store.chats.take(3))
                  AiPressable(
                      onTap: () => Navigator.pop(context, chat),
                      child: Container(
                          constraints: const BoxConstraints(minHeight: 46),
                          child: Row(children: [
                            Expanded(
                                child: Text(chat['title'],
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                        fontSize: 15, color: t.textPrimary))),
                            const SizedBox(width: 12),
                            Text(
                                switch (_when(chat)) {
                                  ('今天', final time) => '今天 $time',
                                  ('昨天', _) => '昨天',
                                  _ => _day(DateTime.parse(chat['at']))
                                },
                                style: TextStyle(
                                    fontSize: 12.5, color: t.textTertiary))
                          ])))
              ]
            ])));
  }
}
