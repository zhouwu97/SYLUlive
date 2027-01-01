import 'package:flutter/material.dart';
import '../theme/app_theme_tokens.dart';
import 'app_popup_menu.dart';
import 'package:shenliyuan/theme/app_icons.dart';

class AppPopupAction {
  final String value;
  final String label;
  final IconData icon;
  final bool danger;
  final bool enabled;

  /// 单选菜单里的当前项，右侧打勾。
  final bool selected;

  const AppPopupAction({
    required this.value,
    required this.label,
    required this.icon,
    this.danger = false,
    this.enabled = true,
    this.selected = false,
  });
}

class AppActionPopupMenu extends StatelessWidget {
  final Widget? icon;

  /// 不用图标按钮时的触发控件，例如学期胶囊。
  final Widget? child;
  final List<Object> entries;
  final ValueChanged<String> onSelected;
  final double width;
  final String tooltip;
  final Offset offset;
  final Color? accentColor;
  final Color? dangerColor;

  const AppActionPopupMenu({
    super.key,
    this.icon,
    this.child,
    required this.entries,
    required this.onSelected,
    this.width = 180,
    this.tooltip = '更多操作',
    this.offset = const Offset(0, 8),
    this.accentColor,
    this.dangerColor,
  });

  @override
  Widget build(BuildContext context) {
    final tokens = AppThemeTokens.of(context);
    final textColor = tokens.textPrimary;
    final subColor = tokens.textSecondary;
    final danger = dangerColor ?? tokens.error;
    final accent =
        accentColor ?? Theme.of(context).colorScheme.onSurfaceVariant;

    return AppPopupMenuButton<String>(
      padding: EdgeInsets.zero,
      tooltip: tooltip,
      icon: icon,
      position: PopupMenuPosition.under,
      offset: offset,
      color: tokens.surfaceElevated,
      surfaceTintColor: Colors.transparent,
      elevation: 14,
      shadowColor: Colors.black.withValues(alpha: .32),
      constraints: BoxConstraints.tightFor(width: width),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(20),
      ),
      onSelected: onSelected,
      itemBuilder: (context) {
        final result = <PopupMenuEntry<String>>[];

        for (final entry in entries) {
          if (entry is Divider) {
            result.add(const PopupMenuDivider(height: 8));
          } else if (entry is AppPopupAction) {
            final itemColor = entry.danger
                ? danger
                : entry.enabled
                    ? textColor
                    : subColor;

            result.add(
              PopupMenuItem<String>(
                value: entry.value,
                enabled: entry.enabled,
                height: 46,
                padding: const EdgeInsets.symmetric(horizontal: 18),
                child: Row(
                  children: [
                    Icon(
                      entry.icon,
                      size: 20,
                      color: entry.danger ? danger : accent,
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text(
                        entry.label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 15.5,
                          height: 1.2,
                          color: itemColor,
                        ),
                      ),
                    ),
                    if (entry.selected)
                      Icon(
                        AppIcons.check,
                        size: 18,
                        color: Theme.of(context).colorScheme.primary,
                      ),
                  ],
                ),
              ),
            );
          }
        }

        return result;
      },
      child: child,
    );
  }
}
