import 'dart:math' as math;
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/physics.dart';
import 'package:flutter/services.dart';
import '../theme/app_theme_tokens.dart';
import '../theme/app_motion.dart';
import '../theme/app_theme_style.dart';
import '../features/theme_pack/theme_motion.dart';
import 'liquid_glass/bottom_nav_controller.dart';
import 'liquid_glass/liquid_glass_renderer.dart';
import 'liquid_glass/liquid_glass_dynamics.dart';
import 'liquid_glass/liquid_glass_tilt.dart';
import 'navigation_dock_layout.dart';
import '../features/theme_pack/theme_navigation_images.dart';
import 'package:shenliyuan/theme/app_icons.dart';
export 'liquid_glass/bottom_nav_controller.dart';
export 'liquid_glass/liquid_glass_scene.dart';

/// One physical pill. The optical position is continuous; navigation commits on release.
class LiquidBottomNav extends StatefulWidget {
  static const labels = ['首页', '集市', '课表', '校园', '我'];
  static const icons = [
    AppIcons.home,
    AppIcons.market,
    AppIcons.table,
    AppIcons.campus,
    AppIcons.me
  ];
  static const selectedIcons = [
    AppIcons.homeFill,
    AppIcons.marketFill,
    AppIcons.tableFill,
    AppIcons.campusFill,
    AppIcons.meFill
  ];
  const LiquidBottomNav({
    super.key,
    required this.currentIndex,
    required this.visualIndexListenable,
    required this.onTap,
    this.onNavigationCommitted,
    this.badges = const {},
    this.compare = false,
    this.blur = 6,
    this.tint,
    this.onInteractionStart,
    this.onVisualPositionChanged,
    this.intensity = 1,
    this.shaderEnabled = true,
    this.accent,
    this.axis = Axis.horizontal,
    this.themeImages = const {},
    this.originalIcons = false,
  });
  final int currentIndex;
  final ValueNotifier<double> visualIndexListenable;
  final ValueChanged<int> onTap;
  final ValueChanged<int>? onNavigationCommitted;
  final Map<int, bool> badges;
  final bool compare;
  final double blur;
  final double? tint;
  final VoidCallback? onInteractionStart;
  final ValueChanged<double>? onVisualPositionChanged;
  final double intensity;
  final bool shaderEnabled;
  final Color? accent;
  final Axis axis;
  final ThemeNavigationImages themeImages;
  final bool originalIcons;
  @override
  State<LiquidBottomNav> createState() => _LiquidBottomNavState();
}

class _LiquidBottomNavState extends State<LiquidBottomNav>
    with TickerProviderStateMixin {
  late final LiquidGlassDynamics _fluid;

  /// 整条胶囊的按压回弹：按下轻胀并轻震，松手带过冲弹回，与咕嘎课程表底栏一致。
  late final _bounce = AnimationController.unbounded(vsync: this, value: 1);
  late final _iconPulse =
      AnimationController(vsync: this, duration: AppMotion.normal);
  late final BottomNavController _drag;
  late final Listenable _motion;
  final GlobalKey _dockKey = GlobalKey();
  final _tilt = LiquidGlassTilt();
  int? _pointerId;
  int? _committedTarget;
  int? _ownedTarget;
  bool _dragging = false;
  bool _startedOnLens = false;
  bool _publishing = false;
  bool _keyboardFocus = false;
  double _itemWidth = 1;
  double _grabOffset = 0;
  double _startX = 0;
  double _startY = 0;
  double _speed = 0;
  Offset _light = const Offset(40, 0);
  VelocityTracker? _tracker;
  bool get _reduceMotion => MediaQuery.disableAnimationsOf(context);
  bool get _vertical => widget.axis == Axis.vertical;
  Offset _fromTrack(Offset point) =>
      _vertical ? Offset(point.dy, point.dx) : point;
  double _velocity(Velocity value) =>
      _vertical ? value.pixelsPerSecond.dy : value.pixelsPerSecond.dx;

  @override
  void initState() {
    super.initState();
    _drag = BottomNavController(
      itemCount: 5,
      initialIndex: widget.currentIndex,
    );
    _fluid = LiquidGlassDynamics(
      vsync: this,
      index: widget.currentIndex.toDouble(),
      shapeElasticity: 1.35,
    )..addListener(_publish);
    _motion = Listenable.merge([_fluid, _tilt, _iconPulse]);
    widget.visualIndexListenable.addListener(_externalPosition);
  }

  void _publish() {
    _publishing = true;
    widget.visualIndexListenable.value = _fluid.position.clamp(0, 4).toDouble();
    widget.onVisualPositionChanged?.call(widget.visualIndexListenable.value);
    _publishing = false;
  }

  void _externalPosition() {
    if (!_publishing && _ownedTarget != null) {
      // A tap can already be settled before the host's older page tween ends.
      // Keep ownership until an explicit external selection or a new gesture.
      _publish();
      return;
    }
    if (!_publishing && _ownedTarget == null && _pointerId == null) {
      _fluid.releaseTo(
        widget.visualIndexListenable.value.clamp(0, 4).toDouble(),
      );
    }
  }

  @override
  void didUpdateWidget(LiquidBottomNav oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.visualIndexListenable != widget.visualIndexListenable) {
      oldWidget.visualIndexListenable.removeListener(_externalPosition);
      widget.visualIndexListenable.addListener(_externalPosition);
    }
    if (oldWidget.axis != widget.axis) {
      // 旋转或分屏改变轨道方向时取消旧手势，旧指针松手不能切到其他页。
      _pointerId = null;
      _tracker = null;
      _dragging = false;
      _ownedTarget = null;
      _committedTarget = null;
      _drag.cancelDrag(widget.currentIndex.toDouble());
      _fluid.snapTo(widget.currentIndex.toDouble());
    }
    if (oldWidget.currentIndex != widget.currentIndex) {
      if (AppThemeStyle.of(context).navFeedback != null &&
          ThemeMotionScene.feedbackEnabled(context)) {
        _iconPulse.forward(from: 0);
      }
      if (_committedTarget != widget.currentIndex) {
        _ownedTarget = null;
        _pointerId = null;
        _dragging = false;
        _settle(widget.currentIndex);
      }
      _committedTarget = null;
    }
  }

  @override
  void dispose() {
    // Flutter 会把抬手继续派发给按下时命中的对象，即使它已因布局切换卸载。
    _pointerId = null;
    _tracker = null;
    _dragging = false;
    widget.visualIndexListenable.removeListener(_externalPosition);
    _bounce.dispose();
    _iconPulse.dispose();
    _fluid.dispose();
    _tilt.dispose();
    super.dispose();
  }

  Offset _local(PointerEvent event) =>
      _fromTrack((_dockKey.currentContext!.findRenderObject()! as RenderBox)
          .globalToLocal(event.position));
  int _index(double x) => ((x - 4) / _itemWidth).floor().clamp(0, 4);
  double _pressure(PointerEvent event) {
    // Mouse clicks and common touch devices report a constant 1. Treat that
    // as the reference's ordinary held state, not invented force measurement.
    final range = event.pressureMax - event.pressureMin;
    if (event.kind == PointerDeviceKind.mouse ||
        range <= 0 ||
        (event.pressureMax == 1 && event.pressure == 1)) {
      return 1;
    }
    return .65 +
        .51 * ((event.pressure - event.pressureMin) / range).clamp(0, 1);
  }

  /// 按下 250ms 略带回弹胀到 [target]，松手 350ms 明显回弹，接着当前速度走，连点不跳。
  void _bounceTo(double target, Duration duration, double bounce) {
    if (_reduceMotion) return;
    _bounce.animateWith(SpringSimulation(
      SpringDescription.withDurationAndBounce(
          duration: duration, bounce: bounce),
      _bounce.value,
      target,
      _bounce.velocity,
    ));
  }

  void _down(PointerDownEvent event) {
    if (_pointerId != null || event.buttons != kPrimaryButton) return;
    final p = _local(event);
    HapticFeedback.lightImpact();
    _bounceTo(1.04, const Duration(milliseconds: 250), .15);
    widget.onInteractionStart?.call();
    _ownedTarget = null;
    _pointerId = event.pointer;
    _startX = p.dx;
    _startY = p.dy;
    _light = _fromTrack(p);
    _speed = 0;
    final center = 4 + (_fluid.position + .5) * _itemWidth;
    _grabOffset = p.dx - center;
    _startedOnLens = _grabOffset.abs() <= _itemWidth * .7;
    _tracker = VelocityTracker.withKind(event.kind)
      ..addPosition(event.timeStamp, event.position);
    if (!_startedOnLens) {
      _grabOffset = 0;
    }
    _fluid.grab(pressure: _pressure(event));
    _fluid.dragTo(
      (p.dx - 4 - _grabOffset) / _itemWidth - .5,
      pressure: _pressure(event),
    );
  }

  void _move(PointerMoveEvent event) {
    if (event.pointer != _pointerId) return;
    final p = _local(event);
    _tracker?.addPosition(event.timeStamp, event.position);
    if (!_dragging && (p.dx - _startX).abs() >= 4) {
      _dragging = true;
      _drag.configureTrack(
        itemWidth: _itemWidth,
        trackLeft: 4 + _itemWidth / 2,
        trackRight: 4 + _itemWidth * 4.5,
      );
      _drag.beginDrag(_fluid.position.clamp(0, 4).toDouble());
      if (!_startedOnLens) _grabOffset = 0;
    }
    if (!_dragging) {
      _fluid.dragTo(
        (p.dx - 4 - _grabOffset) / _itemWidth - .5,
        pressure: _pressure(event),
      );
      return;
    }
    final measured = _velocity(_tracker!.getVelocity());
    _speed = (_speed * .5 + measured * .5).clamp(-3000, 3000);
    _drag.updateDragFromCenter(
      centerX: p.dx - _grabOffset,
      velocityPixelsPerSecond: _speed,
    );
    _light = _fromTrack(p);
    _fluid.dragTo(
      _drag.position,
      pullY: (p.dy - _startY) * .25,
      pressure: _pressure(event),
    );
    setState(() {});
  }

  void _up(PointerUpEvent event) {
    if (event.pointer != _pointerId) return;
    _tracker?.addPosition(event.timeStamp, event.position);
    final velocity =
        _tracker == null ? 0.0 : _velocity(_tracker!.getVelocity());
    final target = _dragging
        ? _drag.endDrag(
            velocityPixelsPerSecond: velocity,
            itemWidth: _itemWidth,
          )
        : _index(_local(event).dx);
    _pointerId = null;
    _tracker = null;
    _dragging = false;
    _commit(target);
    _settle(target);
  }

  void _cancel(PointerCancelEvent event) {
    if (event.pointer != _pointerId) return;
    _pointerId = null;
    _tracker = null;
    _dragging = false;
    _drag.cancelDrag(widget.currentIndex.toDouble());
    _settle(widget.currentIndex);
  }

  void _commit(int target) {
    _ownedTarget = target;
    _committedTarget = target;
    (widget.onNavigationCommitted ?? widget.onTap)(target);
  }

  void _settle(int target) {
    _bounceTo(1, const Duration(milliseconds: 350), .25);
    _speed = 0;
    _fluid.releaseTo(target.toDouble());
  }

  void _accessibleSelect(int index) {
    _pointerId = null;
    _dragging = false;
    _fluid.snapTo(index.toDouble());
    _commit(index);
  }

  KeyEventResult _key(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
      return KeyEventResult.ignored;
    }
    final key = event.logicalKey;
    int? target;
    if (key ==
        (_vertical
            ? LogicalKeyboardKey.arrowDown
            : LogicalKeyboardKey.arrowRight)) {
      target = widget.currentIndex + 1;
    }
    if (key ==
        (_vertical
            ? LogicalKeyboardKey.arrowUp
            : LogicalKeyboardKey.arrowLeft)) {
      target = widget.currentIndex - 1;
    }
    if (key == LogicalKeyboardKey.home) target = 0;
    if (key == LogicalKeyboardKey.end) target = 4;
    if (target == null) return KeyEventResult.ignored;
    _accessibleSelect(target.clamp(0, 4));
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) {
    final feedback = ThemeMotionScene.feedbackEnabled(context)
        ? AppThemeStyle.of(context).navFeedback
        : null;
    return NavigationDockLayout(
      axis: widget.axis,
      child: Focus(
        onKeyEvent: _key,
        onFocusChange: (value) => setState(() => _keyboardFocus = value),
        child: LayoutBuilder(
          builder: (context, constraints) {
            final width = constraints.maxWidth;
            final height = constraints.maxHeight;
            _itemWidth = ((_vertical ? height : width) - 8) / 5;
            _fluid.configure(_itemWidth);
            _fluid.reduced = _reduceMotion;
            _fluid.intensity = widget.intensity.clamp(0, 1);
            return AnimatedBuilder(
              animation: _motion,
              builder: (context, _) {
                final press = _fluid.pressure;
                final lens = Rect.fromCenter(
                  center: _fromTrack(Offset(
                    4 + (_fluid.position.clamp(-.12, 4.12) + .5) * _itemWidth,
                    (_vertical ? width / 2 : 32) + _fluid.vertical,
                  )),
                  width:
                      (_vertical ? width - 8 : _itemWidth) * (1 + .30 * press),
                  height: (_vertical ? _itemWidth : 56) * (1 + .39 * press),
                );
                return MouseRegion(
                  cursor: SystemMouseCursors.click,
                  onHover: (event) =>
                      setState(() => _light = event.localPosition),
                  child: Listener(
                    behavior: HitTestBehavior.opaque,
                    onPointerDown: _down,
                    onPointerMove: _move,
                    onPointerUp: _up,
                    onPointerCancel: _cancel,
                    child: SizedBox(
                      key: const ValueKey('bottom-nav-floating-dock'),
                      height: height,
                      child: Stack(
                        key: _dockKey,
                        clipBehavior: Clip.none,
                        children: [
                          // 只缩放玻璃画面：手势层不随回弹变形，按下的抓取锚点保持不变。
                          Positioned.fill(
                            child: ScaleTransition(
                              scale: _bounce,
                              child: RepaintBoundary(
                              child: LiquidGlassRenderer(
                                feedbackIndex: widget.currentIndex,
                                iconBounce: feedback == 'bounce' ? math.sin(_iconPulse.value * math.pi) : 0,
                                iconGlow: feedback == 'glow' ? math.sin(_iconPulse.value * math.pi) : 0,
                                lens: lens,
                                press: press,
                                axis: widget.axis,
                                bend: _fromTrack(_fluid.bend),
                                stretch: _fluid.stretch,
                                angle: _vertical
                                    ? math.pi / 2 - _fluid.angle
                                    : _fluid.angle,
                                energy: _fluid.energy,
                                enabled: widget.shaderEnabled,
                                pointer: _light +
                                    (_reduceMotion
                                        ? Offset.zero
                                        : _tilt.value *
                                            (_vertical ? height : width) *
                                            .8),
                                labels: LiquidBottomNav.labels,
                                icons: LiquidBottomNav.icons,
                                selectedIcons: LiquidBottomNav.selectedIcons,
                                themeImages: widget.themeImages,
                                originalIcons: widget.originalIcons,
                                badges: widget.badges,
                                accent: widget.accent ??
                                    AppThemeTokens.of(context).navSelected,
                                compare: widget.compare,
                                blur: widget.blur,
                                tint: widget.tint,
                              ),
                            ),
                            ),
                          ),
                          Positioned.fromRect(
                            rect: lens,
                            child: const IgnorePointer(
                              child: SizedBox(
                                key: ValueKey('bottom-nav-selection'),
                              ),
                            ),
                          ),
                          if (_keyboardFocus)
                            Positioned.fill(
                              child: IgnorePointer(
                                child: DecoratedBox(
                                  decoration: BoxDecoration(
                                    borderRadius: BorderRadius.circular(
                                      32,
                                    ),
                                    border: Border.all(
                                      color: widget.accent ??
                                          AppThemeTokens.of(context)
                                              .navSelected,
                                      width: 2,
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          Positioned.fill(
                            child: Padding(
                              padding: _vertical
                                  ? const EdgeInsets.symmetric(vertical: 4)
                                  : const EdgeInsets.symmetric(horizontal: 4),
                              child: Flex(
                                direction: widget.axis,
                                children: List.generate(
                                  5,
                                  (index) => Expanded(
                                    child: Semantics(
                                      key: ValueKey(
                                        'bottom-nav-semantic-$index',
                                      ),
                                      label:
                                          '${LiquidBottomNav.labels[index]}${widget.badges[index] == true ? '，有新消息' : ''}',
                                      button: true,
                                      selected: widget.currentIndex == index,
                                      onTap: () => _accessibleSelect(index),
                                      child: SizedBox.expand(
                                        key: ValueKey(
                                          'bottom-nav-item-$index',
                                        ),
                                        child: const ColoredBox(
                                            color: Colors.transparent),
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                );
              },
            );
          },
        ),
      ),
    );
  }
}
