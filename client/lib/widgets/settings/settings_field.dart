import 'package:flutter/material.dart';

import '../../theme/app_theme_tokens.dart';

/// 分组卡里的一行表单：灰色小标题在上，内容在下。
class SettingsField extends StatelessWidget {
  const SettingsField({super.key, required this.label, required this.child});

  /// 无边框的输入框，外框由分组卡提供。
  static const inputDecoration = InputDecoration(
    filled: false,
    isDense: true,
    contentPadding: EdgeInsets.zero,
    border: InputBorder.none,
    enabledBorder: InputBorder.none,
    focusedBorder: InputBorder.none,
  );

  final String label;
  final Widget child;

  @override
  Widget build(BuildContext context) => Container(
        width: double.infinity,
        padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              label,
              style: TextStyle(
                fontSize: 13,
                color: AppThemeTokens.of(context).textSecondary,
              ),
            ),
            const SizedBox(height: 4),
            child,
          ],
        ),
      );
}
