import 'package:flutter/material.dart';
import 'package:timetable/campus_theme.dart' show AppSheetHandle;

import '../theme/app_theme_tokens.dart';
import 'app_bottom_sheet.dart';
import 'package:shenliyuan/theme/app_icons.dart';

class AppSheetAction<T> {
  const AppSheetAction(
    this.value,
    this.label, {
    this.icon,
    this.subtitle,
    this.danger = false,
    this.selected = false,
  });

  final T value;
  final String label;
  final IconData? icon;
  final String? subtitle;
  final bool danger;

  /// 单选列表里的当前项，右侧打勾。
  final bool selected;
}

/// 从底部弹出的选项列表，点一项就返回它的值。
Future<T?> showAppActionSheet<T>({
  required BuildContext context,
  required String title,
  required List<AppSheetAction<T>> actions,
  RouteSettings? routeSettings,
}) =>
    showAppModalBottomSheet<T>(
      context: context,
      routeSettings: routeSettings,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: AppThemeTokens.of(context).background,
      builder: (context) => _ActionSheet<T>(title: title, actions: actions),
    );

class _ActionSheet<T> extends StatelessWidget {
  const _ActionSheet({required this.title, required this.actions});

  final String title;
  final List<AppSheetAction<T>> actions;

  @override
  Widget build(BuildContext context) {
    final tokens = AppThemeTokens.of(context);
    return SafeArea(
      top: false,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const AppSheetHandle(margin: EdgeInsets.only(top: 10, bottom: 14)),
          Text(
            title,
            style: TextStyle(
              fontSize: 17,
              fontWeight: FontWeight.w600,
              color: tokens.textPrimary,
            ),
          ),
          Flexible(
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 16),
              child: Material(
                color: tokens.card,
                borderRadius: BorderRadius.circular(20),
                clipBehavior: Clip.antiAlias,
                child: Column(
                  children: [
                    for (final (index, action) in actions.indexed) ...[
                      if (index > 0)
                        Divider(
                          height: 1,
                          thickness: .5,
                          indent: action.icon == null ? 18 : 54,
                          color: tokens.divider,
                        ),
                      _row(context, tokens, action),
                    ],
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _row(
      BuildContext context, AppThemeTokens tokens, AppSheetAction<T> action) {
    final color = action.danger ? tokens.error : tokens.textPrimary;
    return Semantics(
      selected: action.selected,
      child: InkWell(
        onTap: () => Navigator.pop(context, action.value),
        child: Container(
          constraints: const BoxConstraints(minHeight: 54),
          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 9),
          child: Row(
            children: [
              if (action.icon != null) ...[
                Icon(action.icon, size: 22, color: color),
                const SizedBox(width: 14),
              ],
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(action.label,
                        style:
                            TextStyle(fontSize: 16, height: 1.35, color: color)),
                    if (action.subtitle != null)
                      Text(action.subtitle!,
                          style: TextStyle(
                              fontSize: 13,
                              height: 1.4,
                              color: tokens.textSecondary)),
                  ],
                ),
              ),
              if (action.selected)
                Icon(AppIcons.check, size: 22, color: tokens.primary),
            ],
          ),
        ),
      ),
    );
  }
}
