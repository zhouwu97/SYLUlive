import 'package:flutter/material.dart';
import '../../theme/app_theme_tokens.dart';
import 'agent_attachment.dart';
import 'agent_surface.dart';

class AttachmentMenu extends StatelessWidget {
  const AttachmentMenu(
      {super.key,
      required this.pick,
      required this.canPhoto,
      required this.canFile});
  final ValueChanged<AttachmentSource> pick;
  final bool canPhoto, canFile;
  @override
  Widget build(BuildContext context) {
    final t = AppThemeTokens.of(context);
    return SizedBox(
        width: 288,
        child: AgentGlass(
            child: Padding(
                padding:
                    const EdgeInsets.symmetric(horizontal: 16, vertical: 9),
                child: Column(mainAxisSize: MainAxisSize.min, children: [
                  for (final (source, icon, title, hint) in const [
                    (
                      AttachmentSource.camera,
                      Icons.photo_camera_outlined,
                      '拍照',
                      '拍通知、海报或课表'
                    ),
                    (
                      AttachmentSource.gallery,
                      Icons.image_outlined,
                      '照片',
                      '最多 3 张，自动压缩'
                    ),
                    (
                      AttachmentSource.file,
                      Icons.description_outlined,
                      '文件',
                      'PDF · Word · TXT，10 MB 内'
                    )
                  ]) ...[
                    if (source != AttachmentSource.camera)
                      Divider(indent: 46, height: 1, color: t.divider),
                    Builder(builder: (_) {
                      final enabled =
                          source == AttachmentSource.file ? canFile : canPhoto;
                      return InkWell(
                          onTap: enabled ? () => pick(source) : null,
                          child: Opacity(
                              opacity: enabled ? 1 : .45,
                              child: Container(
                                  constraints:
                                      const BoxConstraints(minHeight: 55.3),
                                  padding:
                                      const EdgeInsets.symmetric(vertical: 5),
                                  child: Row(children: [
                                    CircleAvatar(
                                        radius: 18,
                                        backgroundColor: t.surfaceMuted,
                                        child: Icon(icon,
                                            size: 21, color: t.primary)),
                                    const SizedBox(width: 10),
                                    Expanded(
                                        child: Column(
                                            crossAxisAlignment:
                                                CrossAxisAlignment.start,
                                            children: [
                                          Text(title,
                                              style: TextStyle(
                                                  fontSize: 15,
                                                  fontWeight: FontWeight.w600,
                                                  color: t.textPrimary)),
                                          Text(hint,
                                              style: TextStyle(
                                                  fontSize: 12,
                                                  color: t.textSecondary))
                                        ]))
                                  ]))));
                    })
                  ]
                ]))));
  }
}

/// 思考强度菜单：与附件菜单同一套玻璃样式，当前档位打勾。
class EffortMenu extends StatelessWidget {
  const EffortMenu({super.key, required this.value, required this.select});
  final AgentEffort value;
  final ValueChanged<AgentEffort> select;
  @override
  Widget build(BuildContext context) {
    final t = AppThemeTokens.of(context);
    return SizedBox(
        width: 248,
        child: AgentGlass(
            child: Padding(
                padding:
                    const EdgeInsets.symmetric(horizontal: 16, vertical: 9),
                child: Column(mainAxisSize: MainAxisSize.min, children: [
                  for (final (level, icon, hint) in const [
                    (AgentEffort.low, Icons.bolt_outlined, '简单查询，回答最快'),
                    (AgentEffort.medium, Icons.tune_rounded, '默认，兼顾速度和质量'),
                    (AgentEffort.high, Icons.psychology_outlined, '复杂规划，多想一会'),
                  ]) ...[
                    if (level != AgentEffort.low)
                      Divider(indent: 46, height: 1, color: t.divider),
                    Semantics(
                        selected: level == value,
                        child: InkWell(
                            onTap: () => select(level),
                            child: Container(
                                constraints:
                                    const BoxConstraints(minHeight: 55.3),
                                padding:
                                    const EdgeInsets.symmetric(vertical: 5),
                                child: Row(children: [
                                  CircleAvatar(
                                      radius: 18,
                                      backgroundColor: level == value
                                          ? t.primaryContainer
                                          : t.surfaceMuted,
                                      child: Icon(icon,
                                          size: 21, color: t.primary)),
                                  const SizedBox(width: 10),
                                  Expanded(
                                      child: Column(
                                          crossAxisAlignment:
                                              CrossAxisAlignment.start,
                                          children: [
                                        Text(level.label,
                                            style: TextStyle(
                                                fontSize: 15,
                                                fontWeight: FontWeight.w600,
                                                color: t.textPrimary)),
                                        Text(hint,
                                            style: TextStyle(
                                                fontSize: 12,
                                                color: t.textSecondary))
                                      ])),
                                  if (level == value)
                                    Icon(Icons.check_rounded,
                                        size: 20, color: t.primary)
                                ]))))
                  ]
                ]))));
  }
}

class AgentComposer extends StatelessWidget {
  const AgentComposer(
      {super.key,
      required this.input,
      required this.focus,
      required this.photos,
      required this.file,
      required this.remove,
      required this.personal,
      required this.togglePersonal,
      required this.menu,
      required this.toggleMenu,
      required this.effort,
      required this.effortOpen,
      required this.toggleEffort,
      required this.send,
      required this.stop,
      required this.picking});
  final TextEditingController input;
  final FocusNode focus;
  final List<AgentPhoto> photos;
  final AgentFile? file;
  final ValueChanged<int> remove;
  final bool personal, menu, picking;
  final VoidCallback togglePersonal, toggleMenu;
  final VoidCallback? send, stop;
  final AgentEffort effort;
  final bool effortOpen;
  final VoidCallback toggleEffort;

  @override
  Widget build(BuildContext context) {
    final t = AppThemeTokens.of(context);
    final enabled = stop == null && !picking;
    Widget tile(int index, Widget child) => Stack(children: [
          Padding(
              padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 5),
              child: ClipRRect(
                  borderRadius: BorderRadius.circular(12), child: child)),
          Positioned(
              right: 0,
              top: 0,
              child: IconButton.filled(
                  tooltip: '移除附件',
                  constraints:
                      const BoxConstraints.tightFor(width: 22, height: 22),
                  padding: EdgeInsets.zero,
                  style: IconButton.styleFrom(
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      backgroundColor: t.textPrimary.withValues(alpha: .78),
                      foregroundColor: t.surface),
                  onPressed: enabled ? () => remove(index) : null,
                  icon: const Icon(Icons.close_rounded, size: 16)))
        ]);
    Widget pill(Widget child, {bool active = false}) => Container(
        constraints: const BoxConstraints(minHeight: 30),
        padding: const EdgeInsets.symmetric(horizontal: 11),
        decoration: BoxDecoration(
            color: active ? t.primaryContainer : t.surface,
            borderRadius: BorderRadius.circular(20),
            border: active ? null : Border.all(color: t.divider)),
        child: child);
    final shade = personal
        ? (t.isDark ? t.onPrimaryContainer : t.primary)
        : t.textSecondary;
    return AgentGlass(
        radius: 26,
        child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              if (photos.isNotEmpty || file != null)
                SizedBox(
                    height: 76,
                    child:
                        ListView(scrollDirection: Axis.horizontal, children: [
                      for (final (i, image) in photos.indexed)
                        Align(
                            alignment: Alignment.topCenter,
                            child: tile(
                                i,
                                Image.memory(image.bytes,
                                    width: 58, height: 58, fit: BoxFit.cover))),
                      if (file case final f?)
                        Align(
                            alignment: Alignment.topCenter,
                            child: tile(
                                photos.length,
                                Container(
                                    width: MediaQuery.sizeOf(context).width <
                                                360 &&
                                            photos.isNotEmpty
                                        ? 180
                                        : 214,
                                    height: 58,
                                    color: t.surfaceMuted,
                                    padding: const EdgeInsets.symmetric(
                                        horizontal: 10),
                                    child: Row(children: [
                                      Container(
                                          width: 30,
                                          height: 38,
                                          alignment: Alignment.center,
                                          decoration: BoxDecoration(
                                              color: f.type == 'PDF'
                                                  ? t.error
                                                  : t.primary,
                                              borderRadius:
                                                  BorderRadius.circular(6)),
                                          child: FittedBox(
                                              child: Text(f.type,
                                                  style: TextStyle(
                                                      color: f.type == 'PDF'
                                                          ? Theme.of(context)
                                                              .colorScheme
                                                              .onError
                                                          : t.onPrimary,
                                                      fontSize: 10,
                                                      fontWeight:
                                                          FontWeight.bold)))),
                                      const SizedBox(width: 10),
                                      Expanded(
                                          child: Column(
                                              mainAxisAlignment:
                                                  MainAxisAlignment.center,
                                              crossAxisAlignment:
                                                  CrossAxisAlignment.start,
                                              children: [
                                            Text(f.name,
                                                maxLines: 1,
                                                overflow: TextOverflow.ellipsis,
                                                style: TextStyle(
                                                    fontSize: 13.5,
                                                    height: 1.35,
                                                    color: t.textPrimary,
                                                    fontWeight:
                                                        FontWeight.w600)),
                                            FittedBox(
                                                fit: BoxFit.scaleDown,
                                                child: Text(f.status,
                                                    maxLines: 1,
                                                    overflow:
                                                        TextOverflow.ellipsis,
                                                    style: TextStyle(
                                                        fontSize: 11.5,
                                                        height: 1.35,
                                                        color: f.text == null
                                                            ? t.error
                                                            : t.textSecondary)))
                                          ]))
                                    ]))))
                    ])),
              Padding(
                  padding: const EdgeInsets.symmetric(vertical: 7.75),
                  child: TextField(
                      controller: input,
                      focusNode: focus,
                      enabled: enabled,
                      minLines: 1,
                      maxLines: 5,
                      onTap: menu ? toggleMenu : null,
                      style: TextStyle(
                          fontSize: 15.5, height: 1.45, color: t.textPrimary),
                      decoration: InputDecoration.collapsed(
                              hintText: picking ? '正在读取附件…' : '问问课表，或粘贴一条通知…',
                              hintStyle: TextStyle(
                                  color: t.textTertiary, fontSize: 15.5))
                          .copyWith(filled: false))),
              const SizedBox(height: 6),
              Row(children: [
                IconButton.filled(
                    tooltip: menu ? '关闭菜单' : '添加附件',
                    constraints:
                        const BoxConstraints.tightFor(width: 32, height: 32),
                    padding: EdgeInsets.zero,
                    style: IconButton.styleFrom(
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        backgroundColor:
                            menu ? t.primaryContainer : t.surfaceMuted,
                        foregroundColor:
                            menu ? t.onPrimaryContainer : t.textPrimary),
                    onPressed: enabled ? toggleMenu : null,
                    icon: Icon(menu ? Icons.close : Icons.add, size: 22)),
                const SizedBox(width: 8),
                Expanded(
                    child: Wrap(spacing: 8, runSpacing: 4, children: [
                  Semantics(
                      toggled: personal,
                      child: InkWell(
                          borderRadius: BorderRadius.circular(20),
                          onTap: enabled ? togglePersonal : null,
                          child: pill(
                              Row(mainAxisSize: MainAxisSize.min, children: [
                                Icon(
                                    personal
                                        ? Icons.verified_user_outlined
                                        : Icons.shield_outlined,
                                    color: shade,
                                    size: 16),
                                const SizedBox(width: 4),
                                Text(personal ? '我的数据' : '我的数据 · 关',
                                    style:
                                        TextStyle(color: shade, fontSize: 12.5))
                              ]),
                              active: personal))),
                  InkWell(
                      borderRadius: BorderRadius.circular(20),
                      onTap: enabled ? toggleEffort : null,
                      child: Tooltip(
                          message: '思考强度',
                          child: pill(
                              Row(mainAxisSize: MainAxisSize.min, children: [
                                Icon(Icons.bolt_outlined,
                                    size: 17,
                                    color: effortOpen
                                        ? t.onPrimaryContainer
                                        : t.textSecondary),
                                Text(effort.label,
                                    style: TextStyle(
                                        fontSize: 12.5,
                                        color: effortOpen
                                            ? t.onPrimaryContainer
                                            : t.textSecondary)),
                                Icon(
                                    effortOpen
                                        ? Icons.keyboard_arrow_up_rounded
                                        : Icons.keyboard_arrow_down_rounded,
                                    size: 16,
                                    color: effortOpen
                                        ? t.onPrimaryContainer
                                        : t.textSecondary)
                              ]),
                              active: effortOpen)))
                ])),
                ValueListenableBuilder(
                    valueListenable: input,
                    builder: (_, value, __) {
                      final ready = value.text.trim().isNotEmpty ||
                          photos.isNotEmpty ||
                          file != null;
                      return IconButton.filled(
                          tooltip: stop == null ? '发送' : '停止',
                          constraints: const BoxConstraints.tightFor(
                              width: 38, height: 38),
                          padding: EdgeInsets.zero,
                          style: IconButton.styleFrom(
                              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                              backgroundColor: t.primary,
                              foregroundColor: t.onPrimary,
                              disabledBackgroundColor:
                                  t.primary.withValues(alpha: .35),
                              disabledForegroundColor: t.onPrimary),
                          onPressed: stop ??
                              (ready &&
                                      !picking &&
                                      (file == null || file!.text != null)
                                  ? send
                                  : null),
                          icon: Icon(
                              stop == null
                                  ? Icons.arrow_upward_rounded
                                  : Icons.stop_rounded,
                              size: 21));
                    })
              ])
            ])));
  }
}
