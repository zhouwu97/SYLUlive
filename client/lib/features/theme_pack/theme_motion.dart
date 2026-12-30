import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:provider/provider.dart';

import '../../providers/theme_provider.dart';
import '../../theme/app_motion.dart';
import 'theme_manifest.dart';

/// 首页主图与吸顶切片共享同一个时钟。没有可见的动效时不请求帧。
class _SceneClock extends ValueNotifier<int> {
  _SceneClock(TickerProvider provider) : super(0) {
    _ticker = provider.createTicker(_step);
  }

  late final Ticker _ticker;
  bool active = false;
  int _start = 0;

  void _step(Duration elapsed) {
    final now = _start + elapsed.inMilliseconds;
    if (now - value >= 32) value = now;
  }

  void sync() {
    if (active && hasListeners) {
      if (!_ticker.isActive) {
        _start = value;
        _ticker.start();
      }
    } else if (_ticker.isActive) {
      _ticker.stop();
    }
  }

  @override
  void addListener(VoidCallback listener) {
    super.addListener(listener);
    sync();
  }

  @override
  void removeListener(VoidCallback listener) {
    super.removeListener(listener);
    sync();
  }

  @override
  void dispose() {
    _ticker.dispose();
    super.dispose();
  }
}

class ThemeMotionScene extends StatefulWidget {
  const ThemeMotionScene({
    super.key,
    required this.child,
    this.playback,
    this.paused = false,
    this.frameMs,
  });

  final Widget child;
  final ThemePlayback? playback;
  final bool paused;

  /// 导出或逐帧检查使用确定时刻，不依赖截图时的设备帧率。
  final int? frameMs;

  static ThemePlayback levelOf(BuildContext context) {
    if (AppMotion.reducedMotion(context)) return ThemePlayback.off;
    return context.dependOnInheritedWidgetOfExactType<_Scene>()?.playback ??
        context.watch<ThemeProvider?>()?.playback ??
        ThemePlayback.off;
  }

  static bool feedbackEnabled(BuildContext context) {
    final scene = context.dependOnInheritedWidgetOfExactType<_Scene>();
    return levelOf(context) != ThemePlayback.off &&
        scene?.frameMs == null &&
        scene?.paused != true;
  }

  @override
  State<ThemeMotionScene> createState() => _ThemeMotionSceneState();
}

class _ThemeMotionSceneState extends State<ThemeMotionScene>
    with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  late final _clock = _SceneClock(this);
  bool _visible = false;
  bool _resumed = true;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    final state = WidgetsBinding.instance.lifecycleState;
    _resumed = state == null || state == AppLifecycleState.resumed;
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _resumed = state == AppLifecycleState.resumed;
    _sync();
  }

  void _sync() {
    _clock.active =
        _resumed && _visible && !widget.paused && widget.frameMs == null;
    _clock.sync();
  }

  @override
  Widget build(BuildContext context) {
    _visible = TickerMode.valuesOf(context).enabled &&
        ModalRoute.isCurrentOf(context) != false;
    _sync();
    final level = widget.playback ??
        context.select<ThemeProvider?, ThemePlayback>(
            (p) => p?.playback ?? ThemePlayback.off);
    return _Scene(
        clock: _clock,
        playback: level,
        frameMs: widget.frameMs,
        paused: widget.paused,
        child: widget.child);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _clock.dispose();
    super.dispose();
  }
}

class _Scene extends InheritedWidget {
  const _Scene(
      {required this.clock,
      required this.playback,
      required this.frameMs,
      required this.paused,
      required super.child});

  final _SceneClock clock;
  final bool paused;
  final ThemePlayback playback;
  final int? frameMs;

  @override
  bool updateShouldNotify(_Scene oldWidget) =>
      frameMs != oldWidget.frameMs ||
      paused != oldWidget.paused ||
      playback != oldWidget.playback ||
      clock != oldWidget.clock;
}

/// 只有会动的图层监听时间。离屏页签不持有共享时钟的监听。
class ThemeMotionBuilder extends StatelessWidget {
  const ThemeMotionBuilder({
    super.key,
    required this.builder,
    this.child,
    this.light = false,
    this.fallback,
  });

  final ValueWidgetBuilder<int> builder;
  final Widget? child;
  final Widget? fallback;
  final bool light;

  @override
  Widget build(BuildContext context) {
    final scope = context.dependOnInheritedWidgetOfExactType<_Scene>();
    final time = scope?.frameMs;
    if (time != null) return builder(context, time, child);
    final level = ThemeMotionScene.levelOf(context);
    if (level == ThemePlayback.off ||
        (!light && level != ThemePlayback.full) ||
        !TickerMode.valuesOf(context).enabled) {
      return fallback ?? child ?? const SizedBox.shrink();
    }
    if (scope == null) {
      return ThemeMotionScene(
        playback: level,
        child: ThemeMotionBuilder(
            builder: builder, light: light, fallback: fallback, child: child),
      );
    }
    return ValueListenableBuilder<int>(
      valueListenable: scope.clock,
      builder: builder,
      child: child,
    );
  }
}

class ThemeStickerMotion extends StatelessWidget {
  const ThemeStickerMotion(
      {super.key, required this.motion, required this.child});
  final Map motion;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final type = motion['type'];
    final amount =
        (motion[ThemeManifest.motionAmounts[type]] as num).toDouble();
    final delay = motion['delayMs'] as int? ?? 0;
    final period = motion['periodMs'] as int;
    return ThemeMotionBuilder(
      child: RepaintBoundary(child: child),
      builder: (_, time, image) {
        final wave = math.sin(math.max(0, time - delay) * 2 * math.pi / period);
        return switch (type) {
          'swing' => Transform.rotate(
              angle: wave * amount * math.pi / 180, child: image),
          'breathe' =>
            Transform.scale(scale: 1 + amount * (1 + wave) / 200, child: image),
          _ => Transform.translate(
              offset: Offset(0, -amount * wave), child: image),
        };
      },
    );
  }
}

/// 底栏仅在选中状态提交时触发；角饰跟随原控件按下，不占用手势识别器。
class ThemeArtFeedback extends StatefulWidget {
  const ThemeArtFeedback({
    super.key,
    required this.effect,
    required this.child,
    this.selected,
    this.wrap,
  });
  final String? effect;
  final Widget child;
  final bool? selected;
  final Widget Function(Widget animated)? wrap;

  @override
  State<ThemeArtFeedback> createState() => _ThemeArtFeedbackState();
}

class _ThemeArtFeedbackState extends State<ThemeArtFeedback>
    with SingleTickerProviderStateMixin {
  AnimationController? _controller;
  AnimationController get _pulse => _controller ??=
      AnimationController(vsync: this, duration: AppMotion.normal);

  @override
  void didUpdateWidget(ThemeArtFeedback oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.selected == false &&
        widget.selected == true &&
        widget.effect != null &&
        ThemeMotionScene.feedbackEnabled(context)) {
      _pulse.forward(from: 0);
    }
  }

  @override
  Widget build(BuildContext context) {
    final wrap = widget.wrap;
    if (widget.effect == null || !ThemeMotionScene.feedbackEnabled(context)) {
      return wrap?.call(widget.child) ?? widget.child;
    }
    final animated = AnimatedBuilder(
      animation: _pulse,
      child: widget.child,
      builder: (context, art) {
        final amount = math.sin(_pulse.value * math.pi);
        if (widget.effect == 'bounce') {
          return Transform.translate(
              offset: Offset(0, -3 * amount), child: art);
        }
        return DecoratedBox(
          decoration: BoxDecoration(shape: BoxShape.circle, boxShadow: [
            if (amount > .001)
              BoxShadow(
                blurRadius: 10,
                color: Theme.of(context)
                    .colorScheme
                    .primary
                    .withValues(alpha: .35 * amount),
              ),
          ]),
          child: art,
        );
      },
    );
    if (wrap == null) return animated;
    return Listener(
        onPointerDown: (_) => _pulse.forward(from: 0), child: wrap(animated));
  }

  @override
  void dispose() {
    _controller?.dispose();
    super.dispose();
  }
}

class ThemeAmbientLayer extends StatelessWidget {
  const ThemeAmbientLayer(
      {super.key, required this.effect, required this.page});
  final Map? effect;
  final String page;

  @override
  Widget build(BuildContext context) {
    final config = effect;
    if (config == null || !(config['pages'] as List).contains(page)) {
      return const SizedBox.shrink();
    }
    final scheme = Theme.of(context).colorScheme;
    return IgnorePointer(
        child: ExcludeSemantics(
            child: RepaintBoundary(
      child: ThemeMotionBuilder(
        builder: (_, time, __) => CustomPaint(
          size: Size.infinite,
          painter: _Atmosphere(config, time, scheme.primary, scheme.brightness),
        ),
      ),
    )));
  }
}

class _Atmosphere extends CustomPainter {
  _Atmosphere(this.config, this.time, this.color, this.brightness);
  final Map config;
  final int time;
  final Color color;
  final Brightness brightness;

  // 同一配置下，预览、全屏、导出的粒子初始位置一致。
  @override
  void paint(Canvas canvas, Size size) {
    final period = config['periodMs'] as int;
    final type = config['type'];
    final count = config['count'] as int;
    final paint = Paint();
    final leaf = Path()
      ..moveTo(-4, 3)
      ..quadraticBezierTo(-6, -3, 5, -4)
      ..quadraticBezierTo(6, 3, -4, 3);
    canvas.save();
    canvas.clipRect(Offset.zero & size);
    for (var i = 0; i < count; i++) {
      final cycle = (time / period + i * .618034) % 1;
      final angle = cycle * math.pi * 2;
      final fade = math.sin(cycle * math.pi);
      final x = size.width * ((i * .381966 + .13) % 1) +
          math.sin(angle + i) * (8 + i % 11);
      final y = size.height * cycle;
      final scale = .7 + (i % 5) * .13;
      switch (type) {
        case 'leaves':
          canvas.save();
          canvas.translate(x, y);
          canvas.rotate(i + angle * 1.5);
          canvas.scale(scale);
          paint.color = Color.lerp(color, const Color(0xFFE78C32), .78)!
              .withValues(alpha: fade * .8);
          canvas.drawPath(leaf, paint);
          canvas.restore();
        case 'snow':
          paint.color = (brightness == Brightness.dark
                  ? Colors.white
                  : Color.lerp(color, Colors.white, .45)!)
              .withValues(alpha: fade * .82);
          canvas.drawCircle(Offset(x, y), 2.4 * scale, paint);
        case 'fireflies':
          final point = Offset(x, size.height - y);
          final glow = brightness == Brightness.dark
              ? const Color(0xFFFFEF84)
              : const Color(0xFFCB8A10);
          paint.color = glow.withValues(alpha: fade * .2);
          canvas.drawCircle(point, 6 * scale, paint);
          paint.color = glow.withValues(alpha: fade * .9);
          canvas.drawCircle(point, 2 * scale, paint);
        case 'glow':
          final r = math.min(110.0, size.shortestSide * .26) * scale;
          final point = Offset(
              x, size.height * ((i * .273 + .2) % 1) + math.cos(angle) * 20);
          paint.shader = RadialGradient(colors: [
            color.withValues(alpha: .08 * fade),
            color.withValues(alpha: 0),
          ]).createShader(Rect.fromCircle(center: point, radius: r));
          canvas.drawCircle(point, r, paint);
      }
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(_Atmosphere oldDelegate) =>
      time != oldDelegate.time ||
      config != oldDelegate.config ||
      color != oldDelegate.color ||
      brightness != oldDelegate.brightness;
}

/// 静态分镜只解码一次；逐帧平移可见窗口，不创建多帧位图。
class ThemeAtlas extends StatelessWidget {
  const ThemeAtlas(
      {super.key, required this.image, required this.fallback, this.frame});
  final ImageProvider image;
  final Widget fallback;
  final int? frame;

  static Widget crop(Widget sprite, int index, {bool preview = false}) {
    final cols = preview ? 3 : 4;
    final rows = preview ? 4 : 6;
    final width = preview ? 320.0 : 256.0;
    final height = preview ? 180.0 : 124.0;
    return FittedBox(
      child: SizedBox(
        width: width,
        height: height,
        child: Stack(clipBehavior: Clip.hardEdge, children: [
          Positioned(
            left: -(index % cols) * width,
            top: -(index ~/ cols) * height,
            width: cols * width,
            height: rows * height,
            child: sprite,
          ),
        ]),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
        child: IgnorePointer(
            child: Image(
          image: image,
          fit: BoxFit.fill,
          excludeFromSemantics: true,
          errorBuilder: (_, __, ___) => fallback,
          frameBuilder: (_, decoded, current, ___) {
            if (current == null) return fallback;
            if (frame != null) return crop(decoded, frame!);
            return ThemeMotionBuilder(
              light: true,
              fallback: fallback,
              builder: (_, time, child) => crop(child!, time * 12 ~/ 1000 % 24),
              child: decoded,
            );
          },
        )),
      );
}
