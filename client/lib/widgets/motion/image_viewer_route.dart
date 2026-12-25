import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/physics.dart';
import 'package:flutter/rendering.dart';

import '../../theme/app_motion.dart';

/// 打开全屏看图：点到的那张缩略图从原位放大，关闭时缩回去。
/// 点的不是图片，或者关闭时已经翻到别的图、放大着看，就用淡入淡出。
Future<T?> openImageViewer<T>(BuildContext context, Widget viewer) =>
    Navigator.of(context).push<T>(_ImageViewerRoute<T>(
      viewer: viewer,
      source: _TappedImage.find(context),
    ));

/// 看图页和打开它的动画共用的状态。
class ImageViewerSession {
  /// 页面打开后翻到了别的图。
  bool leftFirstImage = false;
  bool zoomed = false;

  /// 往下拖着准备关闭时，图片离开原位的距离。
  final drag = ValueNotifier<Offset>(Offset.zero);

  /// 动画期间由飞行中的图代替看图页里的图。
  final flying = ValueNotifier<bool>(false);

  double get dragProgress => (drag.value.dy.abs() / 320).clamp(0.0, 1.0);
  double get dragScale => 1 - .25 * dragProgress;

  static ImageViewerSession? maybeOf(BuildContext context) =>
      context.getInheritedWidgetOfExactType<_SessionScope>()?.session;

  void dispose() {
    drag.dispose();
    flying.dispose();
  }
}

class _SessionScope extends InheritedWidget {
  const _SessionScope({required this.session, required super.child});

  final ImageViewerSession session;

  @override
  bool updateShouldNotify(_SessionScope oldWidget) => false;
}

/// 用最后一次按下的位置找到被点的图片，各个入口不用自己传位置。
class _TappedImage {
  _TappedImage(this._render, this.image);

  static Offset? _lastDown;

  final RenderImage _render;
  final ui.Image image;

  Rect? get rect => _render.attached && _render.hasSize
      ? _render.localToGlobal(Offset.zero) & _render.size
      : null;

  static _TappedImage? find(BuildContext context) {
    final position = _lastDown;
    if (position == null) return null;
    final result = HitTestResult();
    RendererBinding.instance
        .hitTestInView(result, position, View.of(context).viewId);
    for (final entry in result.path) {
      final target = entry.target;
      if (target is RenderImage && target.image != null) {
        return _TappedImage(target, target.image!.clone());
      }
    }
    return null;
  }
}

/// 启动时调用一次，记录按下位置。
void trackImageTaps() =>
    GestureBinding.instance.pointerRouter.addGlobalRoute((event) {
      if (event is PointerDownEvent) _TappedImage._lastDown = event.position;
    });

class _ImageViewerRoute<T> extends PageRoute<T> {
  _ImageViewerRoute({required this.viewer, required this.source});

  final Widget viewer;
  final _TappedImage? source;
  final _session = ImageViewerSession();

  @override
  bool get opaque => false;

  @override
  Color? get barrierColor => null;

  @override
  String? get barrierLabel => null;

  @override
  bool get maintainState => true;

  @override
  Duration get transitionDuration => const Duration(milliseconds: 320);

  @override
  Duration get reverseTransitionDuration => const Duration(milliseconds: 260);

  @override
  void dispose() {
    source?.image.dispose();
    _session.dispose();
    super.dispose();
  }

  @override
  Widget buildPage(BuildContext context, Animation<double> animation,
          Animation<double> secondaryAnimation) =>
      _SessionScope(session: _session, child: viewer);

  @override
  Widget buildTransitions(BuildContext context, Animation<double> animation,
          Animation<double> secondaryAnimation, Widget child) =>
      _ImageFlight(
        animation: animation,
        session: _session,
        source: source,
        child: child,
      );
}

class _ImageFlight extends StatefulWidget {
  const _ImageFlight({
    required this.animation,
    required this.session,
    required this.source,
    required this.child,
  });

  final Animation<double> animation;
  final ImageViewerSession session;
  final _TappedImage? source;
  final Widget child;

  @override
  State<_ImageFlight> createState() => _ImageFlightState();
}

class _ImageFlightState extends State<_ImageFlight> {
  static final _open = _SpringCurve(milliseconds: 320, bounce: .15);

  Rect? _thumbnail;
  Rect? _closeFrom;
  double _closeValue = 1;
  Rect? _current;
  bool _flies = false;
  bool _started = false;

  ImageViewerSession get _session => widget.session;

  @override
  void initState() {
    super.initState();
    _thumbnail = widget.source?.rect;
    widget.animation.addStatusListener(_statusChanged);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // 路由刚推入时先在屏幕外搭一帧，那时动画显示为已完成，不能拿它判断。
    if (!_started) {
      _started = true;
      _flies = _thumbnail != null && !AppMotion.reducedMotion(context);
      _session.flying.value = _flies;
    }
  }

  @override
  void dispose() {
    widget.animation.removeStatusListener(_statusChanged);
    super.dispose();
  }

  void _statusChanged(AnimationStatus status) {
    if (status == AnimationStatus.completed) {
      setState(() => _flies = false);
      _session.flying.value = false;
    } else if (status == AnimationStatus.reverse) {
      final target = widget.source?.rect;
      final interrupted = _flies ? _current : null;
      setState(() {
        _closeValue = widget.animation.value;
        _closeFrom = interrupted ?? _draggedRect();
        _thumbnail = target;
        _flies = target != null &&
            !_session.leftFirstImage &&
            !_session.zoomed &&
            !AppMotion.reducedMotion(context);
      });
      _session.flying.value = _flies;
    }
  }

  /// 图片在看图页里完整显示时的位置。
  Rect _fullRect() {
    final media = MediaQuery.of(context);
    final top = media.padding.top +
        (Theme.of(context).appBarTheme.toolbarHeight ?? kToolbarHeight);
    final area = Rect.fromLTRB(0, top, media.size.width, media.size.height);
    final image = widget.source!.image;
    final fitted = applyBoxFit(
      BoxFit.contain,
      Size(image.width.toDouble(), image.height.toDouble()),
      area.size,
    ).destination;
    return Rect.fromCenter(
        center: area.center, width: fitted.width, height: fitted.height);
  }

  Rect? _draggedRect() {
    if (widget.source == null) return null;
    final full = _fullRect();
    return Rect.fromCenter(
      center: full.center + _session.drag.value,
      width: full.width * _session.dragScale,
      height: full.height * _session.dragScale,
    );
  }

  Rect _flightRect() {
    final v = widget.animation.value;
    if (widget.animation.status == AnimationStatus.reverse) {
      final t = _closeValue == 0 ? 1.0 : 1 - v / _closeValue;
      return Rect.lerp(
          _closeFrom, _thumbnail, Curves.easeOutCubic.transform(t))!;
    }
    return Rect.lerp(_thumbnail, _fullRect(), _open.transform(v))!;
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
        animation: Listenable.merge([widget.animation, _session.drag]),
        child: widget.child,
        builder: (context, child) {
          final v = widget.animation.value;
          final rect = _flies ? _current = _flightRect() : null;
          final shade = Curves.easeOut.transform((v * 1.45).clamp(0.0, 1.0));
          return Stack(
            fit: StackFit.expand,
            children: [
              ColoredBox(
                color: Colors.black
                    .withValues(alpha: shade * (1 - .7 * _session.dragProgress)),
              ),
              Opacity(opacity: v, child: child),
              if (rect != null)
                Positioned.fromRect(
                  rect: rect,
                  child: IgnorePointer(
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(14 * (1 - shade)),
                      child: RawImage(
                          image: widget.source!.image, fit: BoxFit.cover),
                    ),
                  ),
                ),
            ],
          );
        },
      );
}

class _SpringCurve extends Curve {
  _SpringCurve({required int milliseconds, required double bounce})
      : _seconds = milliseconds / 1000,
        _spring = SpringSimulation(
          SpringDescription.withDurationAndBounce(
            duration: Duration(milliseconds: milliseconds),
            bounce: bounce,
          ),
          0,
          1,
          0,
        );

  final double _seconds;
  final SpringSimulation _spring;

  @override
  double transformInternal(double t) {
    // 收尾时补齐弹簧还没走完的一点点距离。
    final end = _spring.x(_seconds);
    return _spring.x(t * _seconds) + (1 - end) * t;
  }
}

/// 只在单指、没放大时往下（或往上）拖图关闭；两指缩放时让给缩放手势。
class SingleTouchVerticalDragRecognizer extends VerticalDragGestureRecognizer {
  SingleTouchVerticalDragRecognizer({required this.enabled});

  final bool Function() enabled;
  int _pointers = 0;

  @override
  bool isPointerAllowed(PointerEvent event) =>
      enabled() && super.isPointerAllowed(event);

  @override
  void addAllowedPointer(PointerDownEvent event) {
    if (++_pointers > 1) {
      resolve(GestureDisposition.rejected);
      return;
    }
    super.addAllowedPointer(event);
  }

  @override
  void didStopTrackingLastPointer(int pointer) {
    _pointers = 0;
    super.didStopTrackingLastPointer(pointer);
  }
}
