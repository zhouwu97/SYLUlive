import 'package:flutter/material.dart';

import '../../theme/app_theme_tokens.dart';

/// 教师、专业评价页底部的「写评价」。
class RatingWriteBar extends StatelessWidget {
  final VoidCallback onPressed;

  const RatingWriteBar({super.key, required this.onPressed});

  @override
  Widget build(BuildContext context) {
    final tokens = AppThemeTokens.of(context);
    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 10),
        child: FilledButton(
          onPressed: onPressed,
          style: FilledButton.styleFrom(
            backgroundColor: tokens.primaryFill,
            foregroundColor: tokens.onPrimaryFill,
            minimumSize: const Size.fromHeight(48),
            shape: const StadiumBorder(),
            textStyle:
                const TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
          ),
          child: const Text('写评价'),
        ),
      ),
    );
  }
}
