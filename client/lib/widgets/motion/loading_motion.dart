import 'package:flutter/material.dart';

import '../../theme/app_motion.dart';

/// 占位灰块统一的慢呼吸。包在灰块外面，不要连卡片底色一起包；
/// 页面切走后由 TickerMode 自动停下。
class SkeletonPulse extends StatefulWidget {
  const SkeletonPulse({super.key, required this.child});

  final Widget child;

  @override
  State<SkeletonPulse> createState() => _SkeletonPulseState();
}

class _SkeletonPulseState extends State<SkeletonPulse>
    with SingleTickerProviderStateMixin {
  late final _controller = AnimationController(
      vsync: this, duration: const Duration(milliseconds: 700));
  late final _opacity = Tween<double>(begin: 1, end: .45)
      .animate(CurvedAnimation(parent: _controller, curve: Curves.easeInOut));

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (AppMotion.reducedMotion(context)) {
      _controller
        ..stop()
        ..value = 0;
    } else if (!_controller.isAnimating) {
      _controller.repeat(reverse: true);
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => RepaintBoundary(
        child: FadeTransition(opacity: _opacity, child: widget.child),
      );
}

/// 首次加载完成时内容淡入并上移一点；[index] 最多错开前三项。
class ContentReveal extends StatefulWidget {
  const ContentReveal({
    super.key,
    required this.child,
    this.index = 0,
    this.enabled = true,
  });

  final Widget child;
  final int index;

  /// 只在创建时读取：从占位变成内容时为 true，之后翻页、刷新传 false。
  final bool enabled;

  @override
  State<ContentReveal> createState() => _ContentRevealState();
}

class _ContentRevealState extends State<ContentReveal>
    with SingleTickerProviderStateMixin {
  static const _fade = 260;
  static const _stagger = 35;

  late final int _delay = widget.index.clamp(0, 2) * _stagger;
  late final _controller = AnimationController(
    vsync: this,
    duration: Duration(milliseconds: _fade + _delay),
    value: widget.enabled ? 0 : 1,
  );
  late final _progress = CurvedAnimation(
    parent: _controller,
    curve: Interval(_delay / (_fade + _delay), 1, curve: AppMotion.standard),
  );

  @override
  void initState() {
    super.initState();
    if (widget.enabled) _controller.forward();
  }

  @override
  void dispose() {
    _progress.dispose();
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final still = AppMotion.reducedMotion(context);
    return AnimatedBuilder(
      animation: _progress,
      child: widget.child,
      builder: (context, child) => Transform.translate(
        offset: Offset(0, still ? 0 : 8 * (1 - _progress.value)),
        child: Opacity(opacity: _progress.value, child: child),
      ),
    );
  }
}

/// [loading] 从 true 变 false 时，把刚出来的内容淡入上移一次；之后的刷新不再播。
class RevealAfterLoading extends StatefulWidget {
  const RevealAfterLoading({
    super.key,
    required this.loading,
    required this.child,
  });

  final bool loading;
  final Widget child;

  @override
  State<RevealAfterLoading> createState() => _RevealAfterLoadingState();
}

class _RevealAfterLoadingState extends State<RevealAfterLoading>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;
  late final Animation<double> _progress;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
        vsync: this, duration: const Duration(milliseconds: 260), value: 1);
    _progress = CurvedAnimation(parent: _controller, curve: AppMotion.standard);
  }

  @override
  void didUpdateWidget(RevealAfterLoading oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.loading && !widget.loading) _controller.forward(from: 0);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final still = AppMotion.reducedMotion(context);
    return FadeTransition(
      opacity: _progress,
      child: AnimatedBuilder(
        animation: _progress,
        child: widget.child,
        builder: (context, child) => Transform.translate(
          offset: Offset(0, still ? 0 : 8 * (1 - _progress.value)),
          child: child,
        ),
      ),
    );
  }
}
