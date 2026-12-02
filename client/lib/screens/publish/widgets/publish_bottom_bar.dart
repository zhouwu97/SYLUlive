import 'package:shenliyuan/widgets/app_glass_button_style.dart';
import 'package:flutter/material.dart';
import '../../../widgets/app_card.dart';

/// Fixed bottom bar with a full-width publish / save button.
class PublishBottomBar extends StatelessWidget {
  final bool isLoading;
  final VoidCallback? onPressed;
  final String label;
  final Color accent;

  const PublishBottomBar({
    super.key,
    required this.isLoading,
    this.onPressed,
    required this.label,
    this.accent = const Color(0xFFFF7A45),
  });

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return AppCardSurface(
      key: const ValueKey('market-publish-bottom-surface'),
      followCardOpacity: false,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.zero,
        color: isDark ? const Color(0xFF1E2226) : Colors.white,
        border: Border(
          top: BorderSide(
            color: isDark
                ? Colors.white.withValues(alpha: 0.06)
                : const Color(0xFFF1E5DC),
          ),
        ),
      ),
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
          child: SizedBox(
            width: double.infinity,
            height: 52,
            child: FilledButton(
              onPressed: isLoading ? null : onPressed,
              style: appGlassButtonStyle(
                  context,
                  FilledButton.styleFrom(
                    backgroundColor: accent,
                    foregroundColor: Colors.white,
                    disabledBackgroundColor: accent.withValues(alpha: 0.38),
                    elevation: 0,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(18),
                    ),
                  ),
                  fallbackBackground: Theme.of(context).colorScheme.primary),
              child: isLoading
                  ? const SizedBox(
                      width: 20,
                      height: 20,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: Colors.white,
                      ),
                    )
                  : Text(
                      label,
                      style: const TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
            ),
          ),
        ),
      ),
    );
  }
}
