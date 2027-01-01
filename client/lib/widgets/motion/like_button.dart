import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../theme/app_haptics.dart';
import '../../theme/app_motion.dart';
import '../../theme/app_theme_tokens.dart';
import 'rolling_count.dart';
import 'spring.dart';
import 'package:shenliyuan/theme/app_icons.dart';

/// 全 App 共用的点赞：点上去心形弹回、散开几个小点、数字滚动，并轻轻震一下。
/// 取消点赞只变回空心，不弹也不震。
class LikeButton extends StatefulWidget {
  const LikeButton({
    super.key,
    required this.liked,
    required this.count,
    required this.onTap,
    this.size = 18,
    this.iconKey,
    this.activeIcon = AppIcons.heartFill,
    this.idleIcon = AppIcons.heart,
    this.idleColor,
    this.textStyle,
    this.gap = 5,
    this.showZero = true,
    this.padding = const EdgeInsets.symmetric(horizontal: 6),
    this.minHeight = 40,
    this.countFirst = false,
  });

  final bool liked;
  final int count;
  final VoidCallback? onTap;
  final double size;
  final Key? iconKey;
  final IconData activeIcon;
  final IconData idleIcon;
  final Color? idleColor;
  final TextStyle? textStyle;
  final double gap;
  final bool showZero;
  final EdgeInsetsGeometry padding;
  final double minHeight;

  /// 数字在图标左边，用于靠右排列。
  final bool countFirst;

  @override
  State<LikeButton> createState() => _LikeButtonState();
}

class _LikeButtonState extends State<LikeButton> with TickerProviderStateMixin {
  late final _scale = AnimationController.unbounded(vsync: this, value: 1);
  late final _burst = AnimationController(
      vsync: this, duration: const Duration(milliseconds: 420));

  /// 只有自己点出来的变化才有动画，列表刷新带来的变化直接显示。
  bool _tapped = false;

  @override
  void didUpdateWidget(LikeButton oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.liked == oldWidget.liked || !_tapped) return;
    if (!widget.liked) {
      _scale.value = 1;
      return;
    }
    AppHaptics.light();
    if (AppMotion.reducedMotion(context)) return;
    _scale.value = .6;
    _scale.springTo(1, milliseconds: 420, bounce: .4);
    _burst.forward(from: 0);
  }

  @override
  void dispose() {
    _scale.dispose();
    _burst.dispose();
    super.dispose();
  }

  void _press(bool down) {
    if (widget.onTap == null || AppMotion.reducedMotion(context)) return;
    _scale.animateTo(down ? .86 : 1,
        duration: AppMotion.micro, curve: AppMotion.standard);
  }

  void _tap() {
    _press(false);
    _tapped = true;
    widget.onTap!();
  }

  @override
  Widget build(BuildContext context) {
    final tokens = AppThemeTokens.of(context);
    final color =
        widget.liked ? tokens.error : widget.idleColor ?? tokens.textSecondary;
    final style =
        (widget.textStyle ?? const TextStyle()).copyWith(color: color);
    return Semantics(
      button: widget.onTap != null,
      toggled: widget.liked,
      label: '赞',
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTapDown: widget.onTap == null ? null : (_) => _press(true),
        onTapCancel: widget.onTap == null ? null : () => _press(false),
        onTap: widget.onTap == null ? null : _tap,
        child: Padding(
          padding: widget.padding,
          child: ConstrainedBox(
            constraints: BoxConstraints(minHeight: widget.minHeight),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (widget.countFirst &&
                    (widget.showZero || widget.count > 0)) ...[
                  RollingCount(widget.count, style: style, animate: _tapped),
                  SizedBox(width: widget.gap),
                ],
                RepaintBoundary(
                  child: CustomPaint(
                    painter: _BurstPainter(_burst, tokens.error),
                    child: ScaleTransition(
                      scale: _scale,
                      child: Icon(
                        widget.liked ? widget.activeIcon : widget.idleIcon,
                        key: widget.iconKey,
                        size: widget.size,
                        color: color,
                      ),
                    ),
                  ),
                ),
                if (!widget.countFirst &&
                    (widget.showZero || widget.count > 0)) ...[
                  SizedBox(width: widget.gap),
                  RollingCount(widget.count, style: style, animate: _tapped),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _BurstPainter extends CustomPainter {
  _BurstPainter(this.progress, this.color) : super(repaint: progress);

  final Animation<double> progress;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    if (!progress.isAnimating) return;
    final t = Curves.easeOutCubic.transform(progress.value);
    final paint = Paint()..color = color.withValues(alpha: 1 - t * t);
    final center = size.center(Offset.zero);
    for (var i = 0; i < 7; i++) {
      final angle = -math.pi / 2 + i * 2 * math.pi / 7;
      canvas.drawCircle(
        center + Offset.fromDirection(angle, size.width * (.45 + .5 * t)),
        size.width * .085 * (1 - t * .6),
        paint,
      );
    }
  }

  @override
  bool shouldRepaint(_BurstPainter oldDelegate) => oldDelegate.color != color;
}
