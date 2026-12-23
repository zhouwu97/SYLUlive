import 'package:flutter/material.dart';
import '../../theme/app_theme_tokens.dart';
import 'package:agent_core/agent_core.dart' show effortLabels;
import 'agent_motion.dart';
import 'agent_effort.dart';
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
            menu: true,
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
                      return AiPressable(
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

class AgentComposer extends StatelessWidget {
  const AgentComposer(
      {super.key,
      required this.input,
      required this.focus,
      required this.photos,
      required this.file,
      required this.remove,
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
  final bool menu, picking;
  final VoidCallback toggleMenu;
  final VoidCallback? send, stop;
  final String? effort;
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
              child: AiPressable(
                  tooltip: '移除附件',
                  onTap: enabled ? () => remove(index) : null,
                  child: CircleAvatar(
                      radius: 11,
                      backgroundColor: t.textPrimary.withValues(alpha: .78),
                      child: Icon(Icons.close_rounded,
                          size: 15, color: t.surface))))
        ]);
    final wall = AgentStyle.wall(context);
    final attached = photos.isNotEmpty || file != null;
    final still = MediaQuery.disableAnimationsOf(context);
    return TextFieldTapRegion(
        child: ListenableBuilder(
            listenable: Listenable.merge([focus, input]),
            builder: (_, __) {
              final expanded = focus.hasFocus ||
                  input.text.isNotEmpty ||
                  attached ||
                  effortOpen;
              final ready = stop != null ||
                  send != null &&
                      !picking &&
                      (input.text.trim().isNotEmpty || attached) &&
                      (file == null || file!.text != null);
              final ink = wall ? t.primary : t.textPrimary;
              final fg = wall ? t.onPrimary : t.background;
              return TweenAnimationBuilder<double>(
                  duration:
                      still ? Duration.zero : const Duration(milliseconds: 240),
                  curve: Curves.easeOutCubic,
                  tween: Tween(end: expanded ? 1 : 0),
                  builder: (_, v, __) => AgentGlass(
                      radius: 28 - v * 2,
                      raised: true,
                      child: Column(mainAxisSize: MainAxisSize.min, children: [
                        if (photos.isNotEmpty || file != null)
                          SizedBox(
                              height: 76,
                              child: ListView(
                                  scrollDirection: Axis.horizontal,
                                  children: [
                                    for (final (i, image) in photos.indexed)
                                      Align(
                                          alignment: Alignment.topCenter,
                                          child: tile(
                                              i,
                                              Image.memory(image.bytes,
                                                  width: 58,
                                                  height: 58,
                                                  fit: BoxFit.cover))),
                                    if (file case final f?)
                                      Align(
                                          alignment: Alignment.topCenter,
                                          child: tile(
                                              photos.length,
                                              Container(
                                                  width:
                                                      MediaQuery.sizeOf(context)
                                                                      .width <
                                                                  360 &&
                                                              photos.isNotEmpty
                                                          ? 180
                                                          : 214,
                                                  height: 58,
                                                  color: t.surfaceMuted,
                                                  padding: const EdgeInsets
                                                      .symmetric(
                                                      horizontal: 10),
                                                  child: Row(children: [
                                                    Container(
                                                        width: 30,
                                                        height: 38,
                                                        alignment:
                                                            Alignment.center,
                                                        decoration: BoxDecoration(
                                                            color:
                                                                f.type == 'PDF'
                                                                    ? t.error
                                                                    : t.primary,
                                                            borderRadius:
                                                                BorderRadius.circular(
                                                                    6)),
                                                        child: FittedBox(
                                                            child: Text(f.type,
                                                                style: TextStyle(
                                                                    color: f.type ==
                                                                            'PDF'
                                                                        ? Theme.of(context)
                                                                            .colorScheme
                                                                            .onError
                                                                        : t
                                                                            .onPrimary,
                                                                    fontSize:
                                                                        10,
                                                                    fontWeight:
                                                                        FontWeight
                                                                            .bold)))),
                                                    const SizedBox(width: 10),
                                                    Expanded(
                                                        child: Column(
                                                            mainAxisAlignment:
                                                                MainAxisAlignment
                                                                    .center,
                                                            crossAxisAlignment:
                                                                CrossAxisAlignment
                                                                    .start,
                                                            children: [
                                                          Text(f.name,
                                                              maxLines: 1,
                                                              overflow:
                                                                  TextOverflow
                                                                      .ellipsis,
                                                              style: TextStyle(
                                                                  fontSize:
                                                                      13.5,
                                                                  height: 1.35,
                                                                  color: t
                                                                      .textPrimary,
                                                                  fontWeight:
                                                                      FontWeight
                                                                          .w600)),
                                                          FittedBox(
                                                              fit: BoxFit
                                                                  .scaleDown,
                                                              child: Text(
                                                                  f.status,
                                                                  maxLines: 1,
                                                                  overflow: TextOverflow
                                                                      .ellipsis,
                                                                  style: TextStyle(
                                                                      fontSize:
                                                                          11.5,
                                                                      height:
                                                                          1.35,
                                                                      color: f.text ==
                                                                              null
                                                                          ? t.error
                                                                          : t.textSecondary)))
                                                        ]))
                                                  ]))))
                                  ])),
                        Stack(children: [
                          Padding(
                              padding: EdgeInsets.fromLTRB(
                                  52 - 36 * v, 0, 54 - 38 * v, 52 * v),
                              child: ConstrainedBox(
                                  constraints:
                                      const BoxConstraints(minHeight: 56),
                                  child: Align(
                                      alignment: Alignment.centerLeft,
                                      heightFactor: 1,
                                      child: TextField(
                                          controller: input,
                                          focusNode: focus,
                                          enabled: enabled,
                                          minLines: 1,
                                          maxLines: expanded ? 5 : 1,
                                          onTap: menu
                                              ? toggleMenu
                                              : effortOpen
                                                  ? toggleEffort
                                                  : null,
                                          style: TextStyle(
                                              fontSize: 15.5,
                                              height: 1.45,
                                              color: t.textPrimary),
                                          decoration: InputDecoration.collapsed(
                                                  hintText: picking
                                                      ? '正在读取附件…'
                                                      : '问问课表，或粘贴一条通知…',
                                                  hintStyle: TextStyle(
                                                      color: t.textTertiary,
                                                      fontSize: 15.5))
                                              .copyWith(
                                                  filled: false,
                                                  hintMaxLines: 1))))),
                          Positioned(
                              left: 6,
                              right: 8,
                              bottom: 6 + 4 * v,
                              child: Row(children: [
                                AiPressable(
                                    tooltip: menu ? '关闭菜单' : '添加附件',
                                    onTap: enabled ? toggleMenu : null,
                                    child: SizedBox.square(
                                        dimension: 44,
                                        child: Icon(
                                            menu ? Icons.close : Icons.add,
                                            size: 25,
                                            color: t.textPrimary))),
                                const Spacer(),
                                if (v > 0 && effort != null)
                                  Opacity(
                                      opacity: v,
                                      child: AiPressable(
                                          tooltip: '思考强度',
                                          onTap: enabled ? toggleEffort : null,
                                          child: Container(
                                              padding:
                                                  const EdgeInsets.symmetric(
                                                      horizontal: 10,
                                                      vertical: 5),
                                              decoration: BoxDecoration(
                                                  color: effortOpen
                                                      ? effortColor(
                                                              context, effort!)
                                                          .withValues(
                                                              alpha: .12)
                                                      : null,
                                                  borderRadius:
                                                      BorderRadius.circular(
                                                          18)),
                                              child: Row(
                                                  mainAxisSize:
                                                      MainAxisSize.min,
                                                  children: [
                                                    Icon(Icons.speed_rounded,
                                                        size: 21,
                                                        color: effortColor(
                                                            context, effort!)),
                                                    const SizedBox(width: 5),
                                                    Text(effortLabels[effort]!,
                                                        style: TextStyle(
                                                            color: effortColor(
                                                                context,
                                                                effort!),
                                                            fontSize: 14,
                                                            fontWeight:
                                                                FontWeight
                                                                    .w600))
                                                  ])))),
                                const SizedBox(width: 2),
                                AiPressable(
                                    tooltip: stop == null ? '发送' : '停止',
                                    onTap: ready ? stop ?? send : null,
                                    child: SizedBox.square(
                                        dimension: 44,
                                        child: Center(
                                            child: CircleAvatar(
                                                radius: 18,
                                                backgroundColor: ready
                                                    ? ink
                                                    : t.surfaceMuted,
                                                child: Icon(
                                                    stop == null
                                                        ? Icons
                                                            .arrow_upward_rounded
                                                        : Icons.stop_rounded,
                                                    color: ready
                                                        ? fg
                                                        : t.textTertiary,
                                                    size: 21)))))
                              ]))
                        ])
                      ])));
            }));
  }
}
