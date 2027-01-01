import 'package:flutter/material.dart';
import '../../theme/app_colors.dart';
import '../../theme/app_theme_tokens.dart';
import 'package:shenliyuan/theme/app_icons.dart';

/// 学分要求模块的状态。只有需要处理的「待补足」带底色：
/// - completed   → 绿勾加「已满足」
/// - in_progress → 灰色百分比，没有学分目标时写「进行中」
/// - shortfall   → 橙色标签「待补足」
/// - unknown     → 灰字「状态未知」
class AcademicRequirementState extends StatelessWidget {
  final String status;

  const AcademicRequirementState({
    super.key,
    required this.status,
    this.progress,
  });

  /// 已获学分占比，只在进行中时显示。
  final double? progress;

  @override
  Widget build(BuildContext context) {
    final tokens = AppThemeTokens.of(context);
    if (status == 'shortfall') {
      return Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
        decoration: BoxDecoration(
          color: tokens.isDark
              ? AppColors.warningSurfaceDark
              : AppColors.warningSurfaceLight,
          borderRadius: BorderRadius.circular(999),
        ),
        child: _text(tokens.warning),
      );
    }
    if (status == 'completed') {
      return Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(AppIcons.check, size: 15, color: tokens.success),
          const SizedBox(width: 3),
          _text(tokens.success),
        ],
      );
    }
    return _text(tokens.textSecondary);
  }

  Widget _text(Color color) => Text(
        _label,
        style:
            TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: color),
      );

  String get _label {
    switch (status) {
      case 'completed':
        return '已满足';
      case 'in_progress':
        return progress == null
            ? '进行中'
            : '${(progress! * 100).clamp(0, 99).floor()}%';
      case 'shortfall':
        return '待补足';
      case 'unknown':
        return '状态未知';
      default:
        return status;
    }
  }
}
