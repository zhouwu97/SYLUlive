import 'package:flutter/material.dart';
import '../../theme/app_colors.dart';
import '../../theme/app_theme_tokens.dart';
import '../app_art_icon.dart';
import '../app_card.dart';
import 'package:shenliyuan/theme/app_icons.dart';

/// 分组列表的一行：图标、标题、说明、右侧的值和箭头。
///
/// 只有入口页传 [art] 显示插画图标；二级页的设置行只有文字，左缘对齐。
class SettingsTile extends StatelessWidget {
  final AppArt? art;
  final Widget? customIcon;
  final String title;
  final String? subtitle;

  /// 右侧灰色的当前值，例如「首页」「1 条新通知」。
  final String? value;

  /// 需要处理时给当前值换成提醒色。
  final Color? valueColor;

  /// 未读数，大于 0 时在右侧显示红色数字角标。
  final int badge;
  final Widget? trailing;
  final VoidCallback? onTap;
  final bool enabled;
  final bool danger;
  final bool showChevron;
  final int maxSubtitleLines;

  const SettingsTile({
    super.key,
    this.art,
    this.customIcon,
    required this.title,
    this.subtitle,
    this.value,
    this.valueColor,
    this.badge = 0,
    this.trailing,
    this.onTap,
    this.enabled = true,
    this.danger = false,
    this.showChevron = true,
    this.maxSubtitleLines = 2,
  });

  bool get hasLeading => art != null || customIcon != null;

  @override
  Widget build(BuildContext context) {
    final tokens = AppThemeTokens.of(context);
    final secondary = appContentSecondaryColor(context, tokens.textSecondary);
    final hasSubtitle = subtitle != null && subtitle!.isNotEmpty;

    final leading = customIcon ??
        (art == null ? null : AppArtIcon(art!));

    final content = Container(
      constraints: const BoxConstraints(minHeight: 54),
      padding: const EdgeInsets.fromLTRB(16, 3, 12, 3),
      child: Row(
        children: [
          if (leading != null) ...[leading, const SizedBox(width: 12)],
          Expanded(
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 6),
              child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: TextStyle(
                    fontSize: 16,
                    height: 1.35,
                    color: danger ? tokens.error : tokens.textPrimary,
                  ),
                ),
                if (hasSubtitle)
                  Text(
                    subtitle!,
                    maxLines: maxSubtitleLines,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 13,
                      height: 1.4,
                      color: secondary,
                    ),
                  ),
              ],
            ),
            ),
          ),
          if (value != null && value!.isNotEmpty) ...[
            const SizedBox(width: 12),
            ConstrainedBox(
              constraints: BoxConstraints(
                maxWidth: MediaQuery.sizeOf(context).width * .4,
              ),
              child: Text(
                value!,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 15, color: valueColor ?? secondary),
              ),
            ),
          ],
          if (badge > 0) ...[
            const SizedBox(width: 12),
            Semantics(
              label: '$badge 条未读',
              excludeSemantics: true,
              child: Container(
                height: 20,
                constraints: const BoxConstraints(minWidth: 20),
                padding: const EdgeInsets.symmetric(horizontal: 6),
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: AppColors.unread,
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Text(
                  badge > 99 ? '99+' : '$badge',
                  style: const TextStyle(
                    fontSize: 12,
                    height: 1.2,
                    fontWeight: FontWeight.w600,
                    color: Colors.white,
                  ),
                ),
              ),
            ),
          ],
          if (trailing != null) ...[const SizedBox(width: 8), trailing!],
          if (trailing == null && onTap != null && showChevron) ...[
            const SizedBox(width: 3),
            Icon(
              AppIcons.right,
              size: 21,
              color: tokens.chevron,
            ),
          ],
        ],
      ),
    );

    if (!enabled || onTap == null) {
      return Opacity(opacity: enabled ? 1.0 : 0.5, child: content);
    }
    return Material(
      color: Colors.transparent,
      child: InkWell(onTap: onTap, child: content),
    );
  }

  /// 分组内的分隔线：有图标时从文字左侧开始，不穿过图标。
  static List<Widget> divided(List<Widget> rows) => [
        for (var i = 0; i < rows.length; i++) ...[
          if (i > 0)
            AppCardDivider(
              height: 1,
              thickness: .5,
              indent: switch (rows[i]) {
                SettingsTile(hasLeading: true) => 60,
                _ => 16,
              },
            ),
          rows[i],
        ],
      ];
}
