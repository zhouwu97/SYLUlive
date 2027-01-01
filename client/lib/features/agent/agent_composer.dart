import 'package:agent_core/agent_core.dart' show effortLabels;
import 'package:flutter/material.dart';

import '../../theme/app_colors.dart';
import '../../theme/app_motion.dart';
import '../../theme/app_theme_tokens.dart';
import 'agent_attachment.dart';
import 'agent_effort.dart' show effortColor;
import 'agent_icon.dart';
import 'agent_motion.dart';
import 'agent_surface.dart';
import 'package:shenliyuan/theme/app_icons.dart';

class AttachmentMenu extends StatelessWidget {
  const AttachmentMenu({
    super.key,
    required this.pick,
    required this.canPhoto,
    required this.canFile,
  });
  final ValueChanged<AttachmentSource> pick;
  final bool canPhoto, canFile;

  @override
  Widget build(BuildContext context) {
    AgentMenuItem item(
            AttachmentSource source, AgentIcons icon, String label, bool on) =>
        (
          icon: icon,
          label: label,
          onTap: on ? () => pick(source) : null,
          danger: false
        );
    return AgentMenuList([
      item(AttachmentSource.gallery, AgentIcons.image, '照片', canPhoto),
      item(AttachmentSource.camera, AgentIcons.camera, '拍照', canPhoto),
      item(AttachmentSource.file, AgentIcons.file, '文件', canFile),
    ], width: 150);
  }
}

class AgentComposer extends StatelessWidget {
  // 超出自动跟随范围时，空输入框提供回到最新消息的入口。
  static const followDistance = 72.0;

  const AgentComposer(
      {super.key,
      required this.input,
      required this.focus,
      required this.photos,
      required this.file,
      this.editFile,
      this.messages,
      this.onChanged,
      required this.remove,
      required this.menu,
      required this.toggleMenu,
      this.model = '',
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
  final VoidCallback? editFile;
  final ScrollController? messages;
  final ValueChanged<String>? onChanged;
  final ValueChanged<int> remove;
  final bool menu, picking;
  final VoidCallback toggleMenu;
  final VoidCallback? send, stop;
  final String model;
  final String? effort;
  final bool effortOpen;
  final VoidCallback toggleEffort;

  /// 附件缩略图，右上角的叉号露出一半，点按区比图标大。
  Widget _attachments(BuildContext context, bool enabled) {
    final t = AppThemeTokens.of(context);
    Widget tile(int index, Widget child) => Stack(children: [
          Padding(
              padding: const EdgeInsets.fromLTRB(0, 10, 12, 0),
              child: ClipRRect(
                  borderRadius: BorderRadius.circular(14), child: child)),
          Positioned(
              top: 0,
              right: 0,
              child: AiPressable(
                  tooltip: '移除附件',
                  onTap: enabled ? () => remove(index) : null,
                  child: Container(
                      width: 40,
                      height: 40,
                      alignment: const Alignment(.8, -.7),
                      child: CircleAvatar(
                          radius: 11,
                          backgroundColor: t.textPrimary.withValues(alpha: .8),
                          child: Icon(AppIcons.close,
                              size: 15, color: t.card)))))
        ]);
    return SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.only(left: 12, bottom: 6),
        child: Row(spacing: 4, children: [
          for (final (i, image) in photos.indexed)
            tile(
                i,
                Image.memory(image.bytes,
                    width: 58,
                    height: 58,
                    fit: BoxFit.cover,
                    errorBuilder: (_, __, ___) => const SizedBox.square(
                        dimension: 58,
                        child: Icon(AppIcons.imageOff)))),
          if (file case final f?) ...[
            for (final (i, page) in f.pageImages.keys.indexed)
              tile(photos.length + i, AgentPdfTile(f, page, size: 58)),
            tile(
                photos.length + f.pageImages.length,
                editFile == null
                    ? AgentFileTile(f)
                    : AiPressable(
                        tooltip: f.pages == null ? '修改所选列' : '修改发送范围',
                        onTap: enabled ? editFile : null,
                        child: AgentFileTile(f, editable: true))),
          ]
        ]));
  }

  @override
  Widget build(BuildContext context) {
    final t = AppThemeTokens.of(context);
    final enabled = stop == null && !picking;
    final attached = photos.isNotEmpty || file != null;
    final style = TextStyle(fontSize: 15.5, height: 1.45, color: t.textPrimary);
    final keyboard = MediaQuery.viewInsetsOf(context).bottom > 0;
    return SafeArea(
      top: false,
      bottom: !keyboard,
      minimum: const EdgeInsets.only(bottom: 8),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 16, 12, 0),
        child: TextFieldTapRegion(
          child: AgentGlass(
            height: null,
            radius: 27,
            child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (attached) _attachments(context, enabled),
                  ListenableBuilder(
                    listenable: Listenable.merge([focus, input]),
                    builder: (context, _) {
                      final expanded = focus.hasFocus ||
                          input.text.isNotEmpty ||
                          attached ||
                          effortOpen;
                      final ready = enabled &&
                          (input.text.trim().isNotEmpty || attached) &&
                          (file == null || file!.readable);
                      final active = stop != null || ready && send != null;
                      return TweenAnimationBuilder<double>(
                        duration: AppMotion.duration(context, AppMotion.normal,
                            reduced: Duration.zero),
                        curve: AppMotion.standard,
                        tween: Tween(end: expanded ? 1 : 0),
                        builder: (_, v, __) => Stack(children: [
                          Padding(
                            // 安卓选区手柄向下伸出输入框，右侧留出发送按钮的点击区。
                            padding: EdgeInsets.fromLTRB(
                                50 - 34 * v, 4 * v, 52 - 4 * v, 48 * v),
                            child: ConstrainedBox(
                              constraints: const BoxConstraints(minHeight: 54),
                              child: Align(
                                heightFactor: 1,
                                alignment: AlignmentDirectional.centerStart,
                                child: TextField(
                                  controller: input,
                                  onChanged: onChanged,
                                  focusNode: focus,
                                  enabled: enabled,
                                  minLines: 1,
                                  // 附件占用两行输入空间，长文在输入框内滚动。
                                  maxLines: expanded
                                      ? (attached ||
                                              keyboard &&
                                                  MediaQuery.textScalerOf(
                                                              context)
                                                          .scale(16) >
                                                      21
                                          ? 2
                                          : 4)
                                      : 1,
                                  textInputAction: TextInputAction.newline,
                                  onTap: menu
                                      ? toggleMenu
                                      : effortOpen
                                          ? toggleEffort
                                          : null,
                                  style: style,
                                  decoration: InputDecoration.collapsed(
                                    hintText: picking ? '正在读取附件…' : '输入问题',
                                    hintStyle:
                                        style.copyWith(color: t.textTertiary),
                                  ).copyWith(filled: false, hintMaxLines: 1),
                                ),
                              ),
                            ),
                          ),
                          Positioned(
                            left: 5,
                            right: 5,
                            bottom: 5,
                            child: Row(children: [
                              IconButton(
                                tooltip: menu ? '关闭菜单' : '添加附件',
                                onPressed: enabled ? toggleMenu : null,
                                color: t.textPrimary,
                                disabledColor: t.textDisabled,
                                padding: EdgeInsets.zero,
                                constraints: const BoxConstraints.tightFor(
                                    width: 44, height: 44),
                                icon: picking
                                    ? const SizedBox.square(
                                        dimension: 18,
                                        child: CircularProgressIndicator(
                                            strokeWidth: 2))
                                    : Container(
                                        width: 36,
                                        height: 36,
                                        alignment: Alignment.center,
                                        decoration: BoxDecoration(
                                            shape: BoxShape.circle,
                                            color: t.textPrimary
                                                .withValues(alpha: .08 * v)),
                                        child: menu
                                            ? const Icon(AppIcons.close,
                                                size: 21)
                                            : AgentIcon(AgentIcons.plus,
                                                color: enabled
                                                    ? t.textPrimary
                                                    : t.textDisabled)),
                              ),
                              Expanded(
                                child: Align(
                                  alignment: AlignmentDirectional.centerEnd,
                                  child: v > 0 && effort != null
                                      ? Opacity(
                                          opacity: v,
                                          child: _effort(context, enabled))
                                      : null,
                                ),
                              ),
                              ListenableBuilder(
                                  listenable: messages ?? input,
                                  builder: (context, sendButton) {
                                    final scroll = messages;
                                    if (expanded ||
                                        !enabled ||
                                        scroll == null ||
                                        !scroll.hasClients ||
                                        !scroll.position.hasContentDimensions ||
                                        scroll.position.extentAfter <=
                                            followDistance) {
                                      return sendButton!;
                                    }
                                    return IconButton.filledTonal(
                                      tooltip: '回到最新消息',
                                      icon: const Icon(
                                          AppIcons.arrowDown),
                                      onPressed: () => scroll.jumpTo(
                                          scroll.position.maxScrollExtent),
                                    );
                                  },
                                  child: IconButton(
                                    tooltip: stop == null ? '发送' : '停止',
                                    onPressed: stop ?? (ready ? send : null),
                                    constraints: const BoxConstraints.tightFor(
                                        width: 44, height: 44),
                                    padding: EdgeInsets.zero,
                                    icon: CircleAvatar(
                                      radius: 18,
                                      backgroundColor: active
                                          ? t.primaryFill
                                          : t.textPrimary
                                              .withValues(alpha: .08),
                                      child: stop == null
                                          ? AgentIcon(AgentIcons.up,
                                              size: 20,
                                              color: active
                                                  ? t.onPrimaryFill
                                                  : t.textTertiary)
                                          : Icon(AppIcons.stop,
                                              size: 21, color: t.onPrimaryFill),
                                    ),
                                  )),
                            ]),
                          ),
                        ]),
                      );
                    },
                  ),
                ]),
          ),
        ),
      ),
    );
  }

  Widget _effort(BuildContext context, bool enabled) {
    final t = AppThemeTokens.of(context);
    const style = TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600);
    return AiPressable(
        tooltip: '思考强度',
        onTap: enabled ? toggleEffort : null,
        child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 44),
            child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 8),
                child: Row(mainAxisSize: MainAxisSize.min, children: [
                  Flexible(
                      child: Text(model.replaceFirst('gpt-', ''),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: style.copyWith(color: t.textPrimary))),
                  const SizedBox(width: 5),
                  Text(effortLabels[effort]!,
                      style:
                          style.copyWith(color: effortColor(context, effort!)))
                ]))));
  }
}

class AgentPdfTile extends StatelessWidget {
  const AgentPdfTile(this.file, this.page, {super.key, required this.size});
  final AgentFile file;
  final int page;
  final double size;

  @override
  Widget build(BuildContext context) => Semantics(
      label: 'PDF 第 $page 页',
      excludeSemantics: true,
      child: SizedBox.square(
          dimension: size,
          child: Stack(fit: StackFit.expand, children: [
            ColoredBox(
                color: Colors.white,
                child: Image(
                    image: ResizeImage(MemoryImage(file.pageImages[page]!),
                        width: 180, height: 180, policy: ResizeImagePolicy.fit),
                    fit: BoxFit.contain)),
            Align(
                alignment: Alignment.bottomCenter,
                child: ColoredBox(
                    color: Colors.black54,
                    child: Text('第 $page 页',
                        style: const TextStyle(
                            color: Colors.white, fontSize: 11))))
          ])));
}

/// 一份文件附件，输入框和已发送的提问共用。
class AgentFileTile extends StatelessWidget {
  const AgentFileTile(this.file,
      {super.key, this.width = 214, this.editable = false});
  final AgentFile file;
  final double width;
  final bool editable;

  @override
  Widget build(BuildContext context) {
    final t = AppThemeTokens.of(context);
    return Container(
      width: width,
      constraints: const BoxConstraints(minHeight: 58),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      color: t.textPrimary.withValues(alpha: .05),
      child: Row(children: [
        Container(
          width: 32,
          height: 38,
          alignment: Alignment.center,
          padding: const EdgeInsets.symmetric(horizontal: 3),
          decoration: BoxDecoration(
              color: file.type == 'PDF' ? AppColors.dangerFill : t.primary,
              borderRadius: BorderRadius.circular(7)),
          child: FittedBox(
              child: Text(file.type,
                  style: TextStyle(
                      fontSize: 10,
                      fontWeight: FontWeight.w700,
                      color: file.type == 'PDF' ? Colors.white : t.onPrimary))),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: 4,
              children: [
                Text(file.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                        fontSize: 14,
                        height: 1.35,
                        fontWeight: FontWeight.w500,
                        color: t.textPrimary)),
                Text(file.status,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                        fontSize: 12,
                        height: 1.35,
                        color: file.readable ? t.textSecondary : t.error)),
                if (editable)
                  Text(file.pages == null ? '修改所选列' : '修改发送范围',
                      style: TextStyle(fontSize: 13, color: t.primary))
              ]),
        ),
      ]),
    );
  }
}
