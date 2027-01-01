import 'package:flutter/material.dart';

import '../../../theme/app_theme_tokens.dart';
import '../../../widgets/app_card.dart';
import '../../../widgets/settings/settings_field.dart';
import 'package:shenliyuan/theme/app_icons.dart';

/// 投票选项的一行：输入框、删除、拖动排序。
class PollOptionEditor extends StatelessWidget {
  final int index;
  final TextEditingController controller;
  final bool enabled;
  final bool canDelete;
  final VoidCallback onDelete;

  const PollOptionEditor({
    super.key,
    required this.index,
    required this.controller,
    required this.enabled,
    required this.canDelete,
    required this.onDelete,
  });

  @override
  Widget build(BuildContext context) {
    final tokens = AppThemeTokens.of(context);
    return Material(
      type: MaterialType.transparency,
      child: Column(
        children: [
          SizedBox(
            height: 50,
            child: Row(
              children: [
                const SizedBox(width: 16),
                Expanded(
                  child: TextField(
                    controller: controller,
                    enabled: enabled,
                    maxLength: 50,
                    decoration: SettingsField.inputDecoration.copyWith(
                      hintText: '选项 ${index + 1}',
                      hintStyle:
                          TextStyle(fontSize: 16, color: tokens.textTertiary),
                      counterText: '',
                    ),
                  ),
                ),
                if (enabled && canDelete)
                  IconButton(
                    tooltip: '删除选项',
                    onPressed: onDelete,
                    icon: Icon(AppIcons.close,
                        size: 20, color: tokens.textTertiary),
                  ),
                if (enabled)
                  ReorderableDragStartListener(
                    index: index,
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(4, 12, 16, 12),
                      child: Icon(AppIcons.drag,
                          size: 22, color: tokens.textTertiary),
                    ),
                  )
                else
                  const SizedBox(width: 16),
              ],
            ),
          ),
          const AppCardDivider(height: 1, thickness: .5, indent: 16),
        ],
      ),
    );
  }
}
