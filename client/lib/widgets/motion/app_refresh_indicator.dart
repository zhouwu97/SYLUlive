import 'package:flutter/material.dart';

import '../../theme/app_haptics.dart';
import '../../theme/app_motion.dart';

/// 下拉刷新：拉到位时转圈图标鼓一下并震动，提示可以松手。
class AppRefreshIndicator extends StatefulWidget {
  const AppRefreshIndicator({
    super.key,
    this.indicatorKey,
    required this.onRefresh,
    required this.child,
    this.color,
    this.backgroundColor,
    this.edgeOffset = 0,
    this.displacement = 40,
    this.notificationPredicate = defaultScrollNotificationPredicate,
    this.triggerMode = RefreshIndicatorTriggerMode.onEdge,
  });

  final GlobalKey<RefreshIndicatorState>? indicatorKey;
  final RefreshCallback onRefresh;
  final Widget child;
  final Color? color;
  final Color? backgroundColor;
  final double edgeOffset;
  final double displacement;
  final ScrollNotificationPredicate notificationPredicate;
  final RefreshIndicatorTriggerMode triggerMode;

  @override
  State<AppRefreshIndicator> createState() => _AppRefreshIndicatorState();
}

class _AppRefreshIndicatorState extends State<AppRefreshIndicator>
    with SingleTickerProviderStateMixin {
  late final _pop = AnimationController(
      vsync: this, duration: const Duration(milliseconds: 240));

  /// 手指拖过的距离；为空表示这次拖动不是从顶部开始的。
  double? _pulled;
  bool _refreshing = false;

  // 与 RefreshIndicator 内部的触发距离一致：可视高度的六分之一。
  bool _onScroll(ScrollNotification notification) {
    if (!widget.notificationPredicate(notification)) return false;
    final metrics = notification.metrics;
    if (notification is ScrollStartNotification) {
      _pulled = notification.dragDetails != null &&
              metrics.extentBefore == 0 &&
              !_refreshing
          ? 0
          : null;
      return false;
    }
    final before = _pulled;
    if (before == null) return false;
    final delta = switch (notification) {
      ScrollUpdateNotification(:final dragDetails?, :final scrollDelta)
          when dragDetails.primaryDelta != null =>
        -(scrollDelta ?? 0),
      OverscrollNotification(:final overscroll) => -overscroll,
      _ => 0.0,
    };
    final threshold = metrics.viewportDimension / 6;
    final after = before + delta;
    _pulled = after;
    if (before < threshold && after >= threshold) {
      _pulled = null;
      AppHaptics.press();
      if (!AppMotion.reducedMotion(context)) _pop.forward(from: 0);
    }
    return false;
  }

  Future<void> _refresh() async {
    _refreshing = true;
    try {
      await widget.onRefresh();
    } finally {
      _refreshing = false;
    }
  }

  @override
  void dispose() {
    _pop.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
        animation: _pop,
        child: NotificationListener<ScrollNotification>(
          onNotification: _onScroll,
          child: widget.child,
        ),
        builder: (context, child) => RefreshIndicator(
          key: widget.indicatorKey,
          onRefresh: _refresh,
          color: widget.color,
          backgroundColor: widget.backgroundColor,
          edgeOffset: widget.edgeOffset,
          displacement: widget.displacement,
          notificationPredicate: widget.notificationPredicate,
          triggerMode: widget.triggerMode,
          // 0 → 1 → 0 的鼓起。
          strokeWidth: RefreshProgressIndicator.defaultStrokeWidth +
              6 * _pop.value * (1 - _pop.value),
          child: child!,
        ),
      );
}
