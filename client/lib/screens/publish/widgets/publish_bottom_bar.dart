import 'package:shenliyuan/widgets/app_glass_button_style.dart';
import 'package:flutter/material.dart';
import '../../../theme/app_theme_tokens.dart';
import '../../../widgets/app_card.dart';

/// Fixed bottom bar with a full-width publish / save button.
class PublishBottomBar extends StatelessWidget {
  final bool isLoading;
  final VoidCallback? onPressed;
  final String label;

  const PublishBottomBar({
    super.key,
    required this.isLoading,
    this.onPressed,
    required this.label,
  });

  @override
  Widget build(BuildContext context) {
    final tokens = AppThemeTokens.of(context);

    return AppCardSurface(
      key: const ValueKey('market-publish-bottom-surface'),
      followCardOpacity: false,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.zero,
        color: tokens.background,
      ),
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
          child: SizedBox(
            width: double.infinity,
            height: 48,
            child: FilledButton(
              onPressed: isLoading ? null : onPressed,
              style: appGlassButtonStyle(
                  context,
                  FilledButton.styleFrom(
                    backgroundColor: tokens.primaryFill,
                    foregroundColor: tokens.onPrimaryFill,
                    disabledBackgroundColor:
                        tokens.primary.withValues(alpha: 0.38),
                    elevation: 0,
                  ),
                  fallbackBackground: tokens.primaryFill),
              child: isLoading
                  ? SizedBox(
                      width: 20,
                      height: 20,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: tokens.onPrimaryFill,
                      ),
                    )
                  : Text(
                      label,
                      style: const TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
            ),
          ),
        ),
      ),
    );
  }
}
