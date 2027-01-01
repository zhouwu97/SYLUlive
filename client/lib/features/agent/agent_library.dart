import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart' show CustomSemanticsAction;

import '../../platform/contracts/preferences_store.dart';
import '../../theme/app_colors.dart';
import '../../theme/app_theme_tokens.dart';
import '../../utils/app_feedback.dart';
import '../../widgets/app_dialog.dart';
import '../../widgets/settings/settings_switch.dart';
import '../../widgets/settings/settings_tile.dart';
import 'agent_icon.dart';
import 'agent_store.dart';
import 'agent_surface.dart';
import 'package:shenliyuan/theme/app_icons.dart';

/// 助手的二级页面延续对话页的底色和留白，分组之间不叠加卡片。
class AgentSettingsPage extends StatelessWidget {
  const AgentSettingsPage(
      {super.key, required this.title, this.trailing, required this.children});
  final String title;
  final Widget? trailing;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AgentToolbar(title: title, trailing: trailing),
        body: SafeArea(
          top: false,
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 760),
              child: ListView(
                keyboardDismissBehavior:
                    ScrollViewKeyboardDismissBehavior.onDrag,
                padding: const EdgeInsets.fromLTRB(8, 8, 8, 24),
                children: children,
              ),
            ),
          ),
        ),
      );
}

class AgentSettingsGroup extends StatelessWidget {
  const AgentSettingsGroup(
      {super.key, this.title, this.footer, required this.children});
  final String? title, footer;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final t = AppThemeTokens.of(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: 24),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        if (title != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 2, 16, 6),
            child: Semantics(
              header: true,
              child: Text(title!,
                  style: TextStyle(
                    fontSize: 17,
                    height: 1.4,
                    fontWeight: FontWeight.w600,
                    color: t.textPrimary,
                  )),
            ),
          ),
        ...SettingsTile.divided(children),
        if (footer != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
            child: Text(footer!,
                style: TextStyle(
                    fontSize: 13.5, height: 1.5, color: t.textSecondary)),
          ),
      ]),
    );
  }
}

class _ClearButton extends StatelessWidget {
  const _ClearButton({required this.question, required this.clear});
  final String question;
  final Future<void> Function() clear;

  @override
  Widget build(BuildContext context) => Center(
        child: TextButton(
            style: TextButton.styleFrom(
                foregroundColor: AppThemeTokens.of(context).error,
                minimumSize: const Size(120, 46),
                textStyle: Theme.of(context)
                    .textTheme
                    .labelLarge
                    ?.copyWith(fontSize: 16, fontWeight: FontWeight.w500)),
            onPressed: () async {
              if (await confirmRemoval(context, question, '清除') &&
                  context.mounted) {
                await attemptStore(context, clear);
              }
            },
            child: const Text('全部清除')),
      );
}

Future<bool> confirmRemoval(
        BuildContext context, String question, String action) async =>
    await showAppDialog<bool>(
        context: context,
        builder: (context) => AppAlertDialog(
                title: Text(question),
                content: Text('$action后无法恢复。'),
                actions: [
                  TextButton(
                      onPressed: () => Navigator.pop(context),
                      child: const Text('取消')),
                  TextButton(
                      onPressed: () => Navigator.pop(context, true),
                      child: Text(action,
                          style: TextStyle(
                              color: AppThemeTokens.of(context).error)))
                ])) ==
    true;

Future<void> attemptStore(
    BuildContext context, Future<void> Function() action) async {
  try {
    await action();
  } catch (_) {
    if (context.mounted) {
      AppFeedback.info('没有保存成功，请重试', context: context);
    }
  }
}

/// 列表里左滑删除的一行，读屏可用自定义操作删除。
class _SwipeDelete extends StatelessWidget {
  const _SwipeDelete(
      {required super.key, required this.delete, required this.child});
  final VoidCallback delete;
  final Widget child;

  @override
  Widget build(BuildContext context) => Semantics(
        customSemanticsActions: {
          const CustomSemanticsAction(label: '删除'): delete
        },
        child: Dismissible(
          key: key!,
          direction: DismissDirection.endToStart,
          background: Container(
              color: AppColors.dangerFill,
              alignment: Alignment.centerRight,
              padding: const EdgeInsets.only(right: 24),
              child: const Icon(AppIcons.trash,
                  size: 22, color: Colors.white)),
          onDismissed: (_) => delete(),
          child: child,
        ),
      );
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
    await attemptStore(context, () => store.putMemory(item, replace: replace));
    if (mounted) setState(() {});
  }

  Future<void> write(BuildContext context, [AgentMemory? old]) async {
    final text = await showAppDialog<String>(
        context: context, builder: (_) => _MemoryDialog(old?.text ?? ''));
    if (text == null || text == old?.text || !context.mounted) return;
    if (text.isEmpty) return delete(context, old!);
    await put(
        context, AgentMemory(text, requiresAccess: old?.requiresAccess == true),
        replace: old);
  }

  Future<void> delete(BuildContext context, AgentMemory item) async {
    final messenger = ScaffoldMessenger.of(context);
    final saving = put(context, null, replace: item);
    // 左滑后这一行要立刻从列表里消失。
    setState(() {});
    await saving;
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
  Widget build(BuildContext context) => AgentPageTheme(builder: _page);

  Widget _page(BuildContext context) {
    final on = widget.prefs.getBool(key) == true;
    final count = store.memories.length;
    final primary = AppThemeTokens.of(context).primary;
    Future<void> toggle(bool value) async {
      await widget.prefs.setBool(key, value);
      if (mounted) setState(() {});
    }

    return AgentSettingsPage(title: '助手的记忆', children: [
      AgentSettingsGroup(footer: '临时对话和带附件的提问不使用记忆。', children: [
        MergeSemantics(
            child: SettingsTile(
          title: '使用记忆',
          subtitle: on ? '提问时选取相关内容发给模型' : '已关闭，提问时不参考，也不会记住新内容',
          maxSubtitleLines: 8,
          onTap: () => toggle(!on),
          trailing: SettingsSwitch(value: on, onChanged: toggle),
        ))
      ]),
      AgentSettingsGroup(
        title: store.broken
            ? null
            : count == 0
                ? '还没有记住内容'
                : count >= AgentStore.maxMemories
                    ? '已记住 $count 条，已满，删掉几条后才会继续自动记住'
                    : '已记住 $count 条',
        footer:
            '${count == 0 ? '' : '点一条可以修改，左滑删除。'}加密存在本机，不备份到服务器。成绩和课表不写入长期记忆。',
        children: [
          if (store.broken)
            const SettingsTile(title: '记忆读取失败，可全部清除后重新使用')
          else ...[
            for (final item in store.memories)
              _SwipeDelete(
                key: ObjectKey(item),
                delete: () => delete(context, item),
                child: SettingsTile(
                    title: item.text,
                    subtitle: _day(item.at),
                    onTap: () => write(context, item)),
              ),
            if (count < AgentStore.maxMemories)
              InkWell(
                onTap: () => write(context),
                child: Container(
                  constraints: const BoxConstraints(minHeight: 54),
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: Row(children: [
                    AgentIcon(AgentIcons.plus, color: primary),
                    const SizedBox(width: 8),
                    Expanded(
                        child: Text('自己写一条',
                            style: TextStyle(
                                fontSize: 16,
                                fontWeight: FontWeight.w500,
                                color: primary)))
                  ]),
                ),
              ),
          ],
        ],
      ),
      if (count > 0 || store.broken)
        _ClearButton(
            question: '清除全部记忆？',
            clear: () async {
              await store.clearMemories();
              if (mounted) setState(() {});
            })
    ]);
  }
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
            // 返回空字符串表示删除。
            if (widget.text.isNotEmpty)
              TextButton(
                  onPressed: () => Navigator.pop(context, ''),
                  style: TextButton.styleFrom(
                      foregroundColor: AppThemeTokens.of(context).error),
                  child: const Text('删除')),
            TextButton(
                onPressed: () => Navigator.pop(context),
                child: const Text('取消')),
            ValueListenableBuilder(
                valueListenable: input,
                builder: (_, value, __) => FilledButton(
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
