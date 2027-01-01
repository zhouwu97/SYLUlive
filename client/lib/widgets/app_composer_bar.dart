import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../theme/app_colors.dart';
import 'app_card.dart';
import 'package:shenliyuan/theme/app_icons.dart';

typedef AppComposerCanSend = bool Function(TextEditingValue value);

/// 私信与评论共用的底部输入栏外观，业务状态由使用方维护。
class AppComposerBar extends StatelessWidget {
  const AppComposerBar({
    super.key,
    required this.textController,
    required this.focusNode,
    required this.hintText,
    required this.leadingTooltip,
    required this.onLeadingPressed,
    required this.emojiPanelVisible,
    required this.onEmojiPressed,
    required this.canSend,
    required this.onSend,
    this.composerKey,
    this.leadingKey,
    this.inputContainerKey,
    this.inputKey,
    this.emojiKey,
    this.sendContainerKey,
    this.sendKey,
    this.sendTooltip = '发送',
    this.onInputTap,
    this.onKeyEvent,
    this.inputFormatters = const <TextInputFormatter>[],
    this.fieldEnabled = true,
    this.readOnly = false,
    this.leadingLoading = false,
    this.sending = false,
    this.shellColor,
    this.inputFillColor,
    this.inputTextColor,
    this.hintColor,
    this.iconColor,
    this.enabledSendColor,
    this.enabledSendIconColor,
    this.disabledSendColor,
    this.disabledSendIconColor,
    this.dividerColor,
    this.capsule = false,
    this.leadingIcon = AppIcons.plus,
  });

  final TextEditingController textController;
  final FocusNode focusNode;
  final String hintText;
  final String leadingTooltip;
  final VoidCallback? onLeadingPressed;
  final bool emojiPanelVisible;
  final VoidCallback? onEmojiPressed;
  final AppComposerCanSend canSend;
  final VoidCallback? onSend;
  final String sendTooltip;
  final VoidCallback? onInputTap;
  final KeyEventResult Function(FocusNode node, KeyEvent event)? onKeyEvent;
  final List<TextInputFormatter> inputFormatters;
  final bool fieldEnabled;
  final bool readOnly;
  final bool leadingLoading;
  final bool sending;
  final Color? shellColor;
  final Color? inputFillColor;
  final Color? inputTextColor;
  final Color? hintColor;
  final Color? iconColor;
  final Color? enabledSendColor;
  final Color? enabledSendIconColor;
  final Color? disabledSendColor;
  final Color? disabledSendIconColor;
  final Color? dividerColor;

  /// 评论用的样式：图片、表情和发送都收进一个胶囊，点进去才出现发送；
  /// 底面由外层页面提供。
  final bool capsule;
  final IconData leadingIcon;
  final Key? composerKey;
  final Key? leadingKey;
  final Key? inputContainerKey;
  final Key? inputKey;
  final Key? emojiKey;
  final Key? sendContainerKey;
  final Key? sendKey;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final effectiveShellColor = shellColor ??
        (isDark
            ? AppColors.composerSurfaceDark
            : AppColors.composerSurfaceLight);
    final effectiveDividerColor = dividerColor ??
        (isDark
            ? AppColors.composerDividerDark
            : AppColors.composerDividerLight);
    final effectiveInputFillColor = inputFillColor ??
        (isDark ? AppColors.composerInputDark : AppColors.composerInputLight);
    final effectiveInputTextColor = inputTextColor ??
        (isDark ? AppColors.textPrimaryDark : AppColors.textPrimaryLight);
    final effectiveHintColor = hintColor ??
        (isDark ? AppColors.iconMutedDark : AppColors.iconMutedLight);
    final effectiveIconColor = iconColor ??
        (isDark ? AppColors.iconNeutralDark : AppColors.iconNeutralLight);
    final effectiveEnabledSendColor = enabledSendColor ??
        (isDark
            ? AppColors.messageOutgoingDark
            : AppColors.messageOutgoingLight);
    final effectiveEnabledSendIconColor = enabledSendIconColor ?? Colors.white;
    final effectiveDisabledSendColor = disabledSendColor ??
        (isDark
            ? AppColors.disabledControlDark
            : AppColors.disabledControlLight);
    final effectiveDisabledSendIconColor = disabledSendIconColor ??
        (isDark
            ? AppColors.disabledControlTextDark
            : AppColors.disabledControlTextLight);

    final leading = SizedBox(
      key: leadingKey,
      width: 44,
      height: 44,
      child: Center(
        child: IconButton(
          tooltip: leadingTooltip,
          onPressed: onLeadingPressed,
          padding: EdgeInsets.zero,
          constraints: const BoxConstraints(minWidth: 44, minHeight: 44),
          icon: leadingLoading
              ? SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: effectiveEnabledSendColor,
                  ),
                )
              : Icon(
                  leadingIcon,
                  size: capsule ? 22 : 24,
                  color: effectiveIconColor,
                ),
        ),
      ),
    );
    final emoji = SizedBox(
      key: emojiKey,
      width: 44,
      height: 44,
      child: IconButton(
        tooltip: emojiPanelVisible ? '打开键盘' : '选择表情',
        onPressed: onEmojiPressed,
        padding: EdgeInsets.zero,
        constraints: const BoxConstraints(minWidth: 44, minHeight: 44),
        icon: Icon(
          emojiPanelVisible
              ? AppIcons.keyboard
              : AppIcons.smile,
          size: capsule ? 22 : 21,
          color: effectiveIconColor,
        ),
      ),
    );
    // 单行时正好撑满 44 高的胶囊，文字与两侧图标居中。
    final textStyle = capsule
        ? const TextStyle(fontSize: 15.5, height: 22 / 15.5)
        : const TextStyle();
    final field = Focus(
      onKeyEvent: onKeyEvent,
      child: Container(
        key: inputContainerKey,
        constraints: const BoxConstraints(minHeight: 44),
        child: TextField(
          key: inputKey,
          controller: textController,
          focusNode: focusNode,
          onTap: onInputTap,
          inputFormatters: inputFormatters,
          enabled: fieldEnabled,
          readOnly: readOnly,
          style: textStyle.copyWith(color: effectiveInputTextColor),
          minLines: 1,
          maxLines: 4,
          textInputAction: TextInputAction.newline,
          decoration: InputDecoration(
            hintText: hintText,
            isDense: true,
            visualDensity: capsule ? VisualDensity.standard : null,
            filled: !capsule,
            fillColor: effectiveInputFillColor,
            hintStyle: textStyle.copyWith(color: effectiveHintColor),
            suffixIconConstraints: const BoxConstraints(
              minWidth: 44,
              maxWidth: 48,
              minHeight: 44,
              maxHeight: 44,
            ),
            suffixIcon: capsule ? null : emoji,
            border: capsule
                ? InputBorder.none
                : OutlineInputBorder(
                    borderRadius: BorderRadius.circular(22),
                    borderSide: BorderSide.none,
                  ),
            contentPadding: capsule
                ? const EdgeInsets.fromLTRB(16, 11, 4, 11)
                : const EdgeInsets.fromLTRB(14, 10, 8, 10),
          ),
        ),
      ),
    );
    final send = ValueListenableBuilder<TextEditingValue>(
      valueListenable: textController,
      builder: (context, value, _) {
        final sendEnabled = !sending && canSend(value);
        final reduceMotion =
            MediaQuery.maybeOf(context)?.disableAnimations ?? false;
        final size = capsule ? 34.0 : 44.0;
        return SizedBox(
          key: sendContainerKey,
          width: 44,
          height: 44,
          child: Center(
            child: AnimatedScale(
              scale: sendEnabled ? 1.0 : 0.94,
              duration: reduceMotion
                  ? Duration.zero
                  : const Duration(milliseconds: 140),
              curve: Curves.easeOutCubic,
              child: IconButton.filled(
                key: sendKey,
                tooltip: sendTooltip,
                onPressed: sendEnabled ? onSend : null,
                padding: EdgeInsets.zero,
                constraints: BoxConstraints(minWidth: size, minHeight: size),
                style: IconButton.styleFrom(
                  fixedSize: Size.square(size),
                  minimumSize: Size.square(size),
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  backgroundColor: sendEnabled
                      ? effectiveEnabledSendColor
                      : effectiveDisabledSendColor,
                  foregroundColor: sendEnabled
                      ? effectiveEnabledSendIconColor
                      : effectiveDisabledSendIconColor,
                  disabledBackgroundColor: effectiveDisabledSendColor,
                  disabledForegroundColor: effectiveDisabledSendIconColor,
                ),
                icon: sending
                    ? SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(
                          strokeWidth: 2.5,
                          color: effectiveEnabledSendIconColor,
                        ),
                      )
                    : Icon(AppIcons.send, size: capsule ? 17 : 20),
              ),
            ),
          ),
        );
      },
    );

    if (capsule) {
      return Padding(
        key: composerKey,
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: effectiveInputFillColor,
            borderRadius: BorderRadius.circular(22),
          ),
          child: Material(
            type: MaterialType.transparency,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Expanded(child: field),
                leading,
                emoji,
                ListenableBuilder(
                  listenable: Listenable.merge([focusNode, textController]),
                  builder: (context, _) => focusNode.hasFocus ||
                          emojiPanelVisible ||
                          sending ||
                          canSend(textController.value)
                      ? send
                      : const SizedBox(width: 2),
                ),
              ],
            ),
          ),
        ),
      );
    }

    return AppCardSurface(
      key: composerKey,
      followCardOpacity: false,
      blur: 0,
      padding: const EdgeInsets.fromLTRB(8, 6, 8, 6),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.zero,
        color: effectiveShellColor,
        border: Border(
          top: BorderSide(color: effectiveDividerColor, width: 1.0),
        ),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          leading,
          const SizedBox(width: 4),
          Expanded(child: field),
          const SizedBox(width: 6),
          send,
        ],
      ),
    );
  }
}
