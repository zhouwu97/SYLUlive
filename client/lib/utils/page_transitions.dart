import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show PredictiveBackEvent, SwipeEdge;

/// 新页面从右侧推入，旧页面左移变暗；返回时原路退回。
///
/// [backGesture] 打开后，侧滑返回时当前页跟着手指右移，下面露出完整的上一页。
class AppPageTransitionsBuilder extends PageTransitionsBuilder {
  const AppPageTransitionsBuilder({
    this.backGesture = false,
    this.freezeUnderneath = false,
  });

  final bool backGesture;

  /// 转场期间把下层页面定格成一张图。毛玻璃页面每帧重算模糊会掉帧。
  final bool freezeUnderneath;

  @override
  Duration get transitionDuration => const Duration(milliseconds: 340);

  @override
  Duration get reverseTransitionDuration => const Duration(milliseconds: 300);

  @override
  Widget buildTransitions<T>(
    PageRoute<T> route,
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) =>
      _PushTransition(
        route: route,
        backGesture: backGesture,
        freezeUnderneath: freezeUnderneath,
        animation: animation,
        secondaryAnimation: secondaryAnimation,
        child: child,
      );
}

class _PushTransition extends StatefulWidget {
  const _PushTransition({
    required this.route,
    required this.backGesture,
    required this.freezeUnderneath,
    required this.animation,
    required this.secondaryAnimation,
    required this.child,
  });

  final PageRoute<dynamic> route;
  final bool backGesture;
  final bool freezeUnderneath;
  final Animation<double> animation;
  final Animation<double> secondaryAnimation;
  final Widget child;

  @override
  State<_PushTransition> createState() => _PushTransitionState();
}

class _PushTransitionState extends State<_PushTransition>
    with WidgetsBindingObserver {
  static final _enter =
      Tween<Offset>(begin: const Offset(1, 0), end: Offset.zero);
  static final _leave =
      Tween<Offset>(begin: Offset.zero, end: const Offset(-.26, 0));

  late var _primary = SettledStartAnimation(widget.animation);
  late var _secondary = SettledStartAnimation(widget.secondaryAnimation);
  final _snapshot = SnapshotController();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    widget.secondaryAnimation.addStatusListener(_updateSnapshot);
    _updateSnapshot(widget.secondaryAnimation.status);
  }

  @override
  void didUpdateWidget(_PushTransition oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.animation != widget.animation) {
      _primary.dispose();
      _primary = SettledStartAnimation(widget.animation);
    }
    if (oldWidget.secondaryAnimation != widget.secondaryAnimation) {
      _secondary.dispose();
      _secondary = SettledStartAnimation(widget.secondaryAnimation);
      oldWidget.secondaryAnimation.removeStatusListener(_updateSnapshot);
      widget.secondaryAnimation.addStatusListener(_updateSnapshot);
    }
    _updateSnapshot(widget.secondaryAnimation.status);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    widget.secondaryAnimation.removeStatusListener(_updateSnapshot);
    _primary.dispose();
    _secondary.dispose();
    _snapshot.dispose();
    super.dispose();
  }

  void _updateSnapshot(AnimationStatus status) => _snapshot.allowSnapshotting =
      widget.freezeUnderneath && status.isAnimating;

  @override
  bool handleStartBackGesture(PredictiveBackEvent backEvent) {
    if (!widget.backGesture ||
        backEvent.isButtonEvent ||
        !widget.route.isCurrent ||
        !widget.route.popGestureEnabled ||
        MediaQuery.disableAnimationsOf(context)) {
      return false;
    }
    SettledStartAnimation.followingFinger = true;
    _touchStart = _touch = backEvent.touchOffset!;
    _dragged = _peak = 0;
    widget.route.handleStartBackGesture(progress: 1);
    return true;
  }

  late Offset _touchStart;
  late Offset _touch;

  /// 页面已经跟着手指移开的比例，和到达这里时系统报告的最大进度。
  double _dragged = 0;
  double _peak = 0;

  /// 页面位置取手指的实际坐标：系统进度在有些手机上移动一小段就到 1，页面会提前飞走。
  /// 取消时系统只回退进度、坐标不再变化，这时按进度的比例退回。
  @override
  void handleUpdateBackGestureProgress(PredictiveBackEvent backEvent) {
    final touch = backEvent.touchOffset!;
    if (touch != _touch) {
      final dx = (touch.dx - _touchStart.dx) *
          (backEvent.swipeEdge == SwipeEdge.left ? 1 : -1);
      final media = MediaQuery.of(context);
      _dragged = (dx / media.devicePixelRatio / media.size.width).clamp(0, 1);
      _touch = touch;
      _peak = backEvent.progress;
    }
    _peak = math.max(_peak, backEvent.progress);
    final kept = _peak == 0 ? 1.0 : backEvent.progress / _peak;
    widget.route.handleUpdateBackGestureProgress(progress: 1 - _dragged * kept);
  }

  @override
  void handleCancelBackGesture() {
    SettledStartAnimation.followingFinger = false;
    widget.route.handleCancelBackGesture();
  }

  /// 路由自带的提交会从头重放退出动画，页面会先跳回原位；这里从松手的位置接着走。
  @override
  void handleCommitBackGesture() {
    SettledStartAnimation.followingFinger = false;
    final navigator = widget.route.navigator!;
    final animation = widget.animation;
    if (widget.route.isCurrent) navigator.pop();
    if (!animation.isAnimating) {
      navigator.didStopUserGesture();
      return;
    }
    late final AnimationStatusListener onEnd;
    onEnd = (_) {
      animation.removeStatusListener(onEnd);
      navigator.didStopUserGesture();
    };
    animation.addStatusListener(onEnd);
  }

  @override
  Widget build(BuildContext context) {
    final rtl = Directionality.of(context);
    final still = MediaQuery.disableAnimationsOf(context);
    // 手势返回时上一页停在原位，露出来的就是完整页面。
    final dragging = widget.route.popGestureInProgress;
    return SlideTransition(
      position: still
          ? const AlwaysStoppedAnimation(Offset.zero)
          : _enter.animate(_primary),
      textDirection: rtl,
      child: SlideTransition(
        position: still || dragging
            ? const AlwaysStoppedAnimation(Offset.zero)
            : _leave.animate(_secondary),
        textDirection: rtl,
        child: CustomPaint(
          foregroundPainter:
              still ? null : _DepthPainter(_primary, _secondary, rtl),
          child: SnapshotWidget(
            controller: _snapshot,
            mode: SnapshotMode.permissive,
            autoresize: true,
            child: widget.child,
          ),
        ),
      ),
    );
  }
}

/// 上层页面左缘的投影，和下层页面的压暗。
class _DepthPainter extends CustomPainter {
  _DepthPainter(this.entering, this.covered, this.direction)
      : super(repaint: Listenable.merge([entering, covered]));

  final Animation<double> entering;
  final Animation<double> covered;
  final TextDirection direction;

  static const _edge = 22.0;

  @override
  void paint(Canvas canvas, Size size) {
    if (covered.value > 0) {
      canvas.drawRect(Offset.zero & size,
          Paint()..color = Colors.black.withValues(alpha: .18 * covered.value));
    }
    if (entering.value <= 0 || entering.value >= 1) return;
    final ltr = direction == TextDirection.ltr;
    final rect =
        Rect.fromLTWH(ltr ? -_edge : size.width, 0, _edge, size.height);
    canvas.drawRect(
      rect,
      Paint()
        ..shader = LinearGradient(
          begin: ltr ? Alignment.centerRight : Alignment.centerLeft,
          end: ltr ? Alignment.centerLeft : Alignment.centerRight,
          colors: const [Color(0x24000000), Color(0x00000000)],
        ).createShader(rect),
    );
  }

  @override
  bool? hitTest(Offset position) => false;

  @override
  bool shouldRepaint(_DepthPainter oldDelegate) =>
      oldDelegate.entering != entering ||
      oldDelegate.covered != covered ||
      oldDelegate.direction != direction;
}

/// 转场第一帧要搭建新页面或重新排版旧页面，常常超时。这里等那一帧画完再开始走，
/// 避免动画一出现就已经跳过一截；中途反向时从当前位置接着走。
@visibleForTesting
class SettledStartAnimation extends Animation<double>
    with AnimationLocalListenersMixin, AnimationLocalStatusListenersMixin {
  SettledStartAnimation(this.parent) {
    _value = parent.value;
    parent.addListener(_tick);
    parent.addStatusListener(_statusChanged);
    if (parent.isAnimating) _restart();
  }

  static const _forward = Cubic(.2, .8, .2, 1);
  static const _reverse = Cubic(.3, .6, .3, 1);

  /// 侧滑返回时手指还没松开：上下两层都直接用手势进度，不走曲线。
  static bool followingFinger = false;

  final Animation<double> parent;
  late double _value;
  double _from = 0;
  double? _anchor;
  int _ticks = 0;
  bool _followed = false;

  @override
  double get value => switch (parent.status) {
        AnimationStatus.completed => 1,
        AnimationStatus.dismissed => 0,
        _ => _value,
      };

  @override
  AnimationStatus get status => parent.status;

  void _restart() {
    if (_followed) {
      // 松手后立刻接着走，不再等一帧。
      _followed = false;
      _from = _anchor = _value;
      _ticks = 2;
      return;
    }
    // 新页面先在屏幕外搭一帧，那一帧的进度是假的「已完成」，从头或从尾开始时以实际进度为准。
    final v = parent.value;
    if (v == 0 || v == 1) _value = v;
    _from = _value;
    _anchor = null;
    _ticks = 0;
  }

  void _statusChanged(AnimationStatus status) {
    if (status.isAnimating) {
      if (!followingFinger) _restart();
    } else {
      _value = status.isCompleted ? 1 : 0;
    }
    notifyStatusListeners(status);
  }

  void _tick() {
    if (parent.isAnimating) {
      final v = parent.value;
      if (followingFinger) {
        _value = v;
        _followed = true;
        notifyListeners();
        return;
      }
      if (_followed) _restart();
      if (++_ticks >= 2) {
        final forward = parent.status == AnimationStatus.forward;
        final target = forward ? 1.0 : 0.0;
        final anchor = _anchor ??= v;
        final span = (target - anchor).abs();
        final t = span == 0 ? 1.0 : ((v - anchor).abs() / span).clamp(0.0, 1.0);
        _value = _from +
            (target - _from) * (forward ? _forward : _reverse).transform(t);
      }
    }
    notifyListeners();
  }

  @override
  void didRegisterListener() {}

  @override
  void didUnregisterListener() {}

  void dispose() {
    parent.removeListener(_tick);
    parent.removeStatusListener(_statusChanged);
    clearListeners();
    clearStatusListeners();
  }
}
