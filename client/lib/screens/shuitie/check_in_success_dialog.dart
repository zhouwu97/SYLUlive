part of '../shuitie_screen.dart';

class CheckInSuccessDialog extends StatelessWidget {
  final int streakDays;
  final int earnedExp;

  const CheckInSuccessDialog({
    super.key,
    required this.streakDays,
    required this.earnedExp,
  });

  String buildMilestoneText(int days) {
    const milestones = [7, 14, 30, 50, 100, 180, 365];

    final next = milestones.firstWhere(
      (value) => value > days,
      orElse: () => 0,
    );

    if (next == 0) {
      return '已完成全部签到里程碑';
    }

    return '距离连续签到 $next 天还差 ${next - days} 天';
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;

    return Dialog(
      elevation: 0,
      backgroundColor: Colors.transparent,
      insetPadding: const EdgeInsets.symmetric(horizontal: 32),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 304),
        child: AppCardSurface(
          padding: const EdgeInsets.fromLTRB(22, 18, 22, 16),
          decoration: BoxDecoration(
            color: AppThemeTokens.of(context).surfaceElevated,
            borderRadius: BorderRadius.circular(22),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(
                  alpha: isDark ? 0.28 : 0.12,
                ),
                blurRadius: 28,
                offset: const Offset(0, 12),
              ),
            ],
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 44,
                height: 44,
                decoration: BoxDecoration(
                  color: isDark
                      ? const Color(0xFF3A3020) // theme: fixed — 签到奖励或异常状态的识别色
                      : const Color(0xFFFFF3DC), // theme: fixed — 签到奖励或异常状态的识别色
                  borderRadius: BorderRadius.circular(14),
                ),
                child: const Icon(
                  Icons.celebration_rounded,
                  size: 24,
                  color: AppColors.warning,
                ),
              ),
              const SizedBox(height: 10),
              Text(
                '签到成功',
                style: TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.w700,
                  color: AppThemeTokens.of(context).textPrimary,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                '已连续签到',
                style: TextStyle(
                  fontSize: 13,
                  color: AppThemeTokens.of(context).textSecondary,
                ),
              ),
              const SizedBox(height: 2),
              Text.rich(
                TextSpan(
                  children: [
                    TextSpan(
                      text: '$streakDays',
                      style: const TextStyle(
                        fontSize: 28,
                        fontWeight: FontWeight.w800,
                        color: AppColors.warning,
                        height: 1.0,
                      ),
                    ),
                    TextSpan(
                      text: ' 天',
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w600,
                        color: AppThemeTokens.of(context).textSecondary,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 12),
              Container(
                height: 38,
                padding: const EdgeInsets.symmetric(horizontal: 14),
                decoration: BoxDecoration(
                  color: isDark
                      ? const Color(0xFF31291D) // theme: fixed — 签到奖励或异常状态的识别色
                      : const Color(0xFFFFF6E6), // theme: fixed — 签到奖励或异常状态的识别色
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(
                      Icons.bolt_rounded,
                      size: 16,
                      color: AppColors.warning,
                    ),
                    const SizedBox(width: 4),
                    Text(
                      '+$earnedExp',
                      style: const TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w800,
                        color: AppColors.warning,
                      ),
                    ),
                    const SizedBox(width: 4),
                    Text(
                      '经验已到账',
                      style: TextStyle(
                        fontSize: 13,
                        color: AppThemeTokens.of(context).textSecondary,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 8),
              Text(
                buildMilestoneText(streakDays),
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 12,
                  color: AppThemeTokens.of(context).textSecondary,
                  height: 1.2,
                ),
              ),
              const SizedBox(height: 12),
              SizedBox(
                width: double.infinity,
                height: 42,
                child: FilledButton(
                  onPressed: () => Navigator.pop(context),
                  style: FilledButton.styleFrom(
                    backgroundColor: AppThemeTokens.of(context).primary,
                    elevation: 0,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14),
                    ),
                  ),
                  child: const Text(
                    '继续保持',
                    style: TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w600,
                      color: Colors.white,
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
