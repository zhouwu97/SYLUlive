import 'dart:math' as math;
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter/material.dart';
import 'package:agent_core/agent_core.dart';
import '../../theme/app_theme_tokens.dart';
import '../../theme/app_motion.dart';
import 'agent_icon.dart';
import 'agent_motion.dart';

Color effortColor(BuildContext context, String effort) {
  final t = AppThemeTokens.of(context);
  return effort == 'max'
      ? (t.isDark ? const Color(0xffbb9aff) : const Color(0xff8148ed))
      : t.primary;
}

class EffortMenu extends StatefulWidget {
  const EffortMenu(
      {super.key,
      required this.model,
      this.levels,
      required this.value,
      this.onConfig,
      required this.select});
  final String model, value;
  final List<String>? levels;
  final ValueChanged<String> select;
  final VoidCallback? onConfig;
  @override
  State<EffortMenu> createState() => _EffortCardState();
}

const _trackRadius = 14.0;
const _thumbRadius = 15.0;

class _EffortCardState extends State<EffortMenu> with TickerProviderStateMixin {
  late final position = AnimationController.unbounded(vsync: this);
  late final particles = AnimationController(
    vsync: this,
    duration: const Duration(seconds: 18),
  );
  late List<String> options;
  int index = 0;
  bool dragging = false;
  double grabOffset = 0;
  bool reduceMotion = false;

  @override
  void initState() {
    super.initState();
    _readSelection();
  }

  void _readSelection() {
    options = widget.levels ?? effortOptions(widget.model);
    index = math.max(0, options.indexOf(widget.value));
    position.value = index.toDouble();
    dragging = false;
  }

  @override
  void didUpdateWidget(EffortMenu oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.model != oldWidget.model ||
        widget.levels?.lastOrNull != oldWidget.levels?.lastOrNull ||
        widget.value != oldWidget.value && options[index] != widget.value) {
      _readSelection();
      _syncParticles();
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    reduceMotion = MediaQuery.disableAnimationsOf(context);
    if (reduceMotion && position.isAnimating) position.value = index.toDouble();
    _syncParticles();
  }

  void _syncParticles() {
    if (reduceMotion || options.elementAtOrNull(index) != 'max') {
      particles.stop();
    } else if (!particles.isAnimating) {
      particles.repeat();
    }
  }

  @override
  void dispose() {
    position.dispose();
    particles.dispose();
    super.dispose();
  }

  void _preview(int next, {bool feedback = true}) {
    if (index == next) return;
    if (feedback) HapticFeedback.selectionClick();
    setState(() => index = next);
    _syncParticles();
  }

  void _settle(int next, {bool save = true}) {
    dragging = false;
    _preview(next, feedback: save);
    final target = next.toDouble();
    if (reduceMotion || position.value == target) {
      position.value = target;
    } else {
      position.animateTo(
        target,
        duration: AppMotion.fast,
        curve: AppMotion.standard,
      );
    }
    if (save && options[next] != widget.value) {
      widget.select(options[next]);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (options.isEmpty) return const SizedBox.shrink();
    final effort = options[index];
    final colors = AppThemeTokens.of(context);
    final accent = effortColor(context, effort);
    return SizedBox(
      width: 264,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 11, 14, 4),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(effortLabels[effort]!,
                textAlign: TextAlign.center,
                style: TextStyle(
                    fontSize: 16,
                    height: 1.3,
                    fontWeight: FontWeight.w600,
                    color: accent)),
            const SizedBox(height: 2),
            AiPressable(
                tooltip: '模型与接口',
                onTap: widget.onConfig,
                child:
                    Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                  Flexible(
                      child: Text(widget.model,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                              fontSize: 13,
                              height: 1.3,
                              color: colors.textSecondary))),
                  AgentIcon(AgentIcons.right,
                      size: 14, color: colors.textSecondary)
                ])),
            const SizedBox(height: 2),
            if (options.length > 1)
              Semantics(
                label: '思考强度',
                child: SizedBox(
                    height: 44, child: LayoutBuilder(builder: _slider)),
              ),
            if (widget.levels != null)
              Padding(
                  padding: const EdgeInsets.fromLTRB(4, 0, 4, 8),
                  child: Row(children: [
                    if (options.length > 1)
                      Text(effortLabels[options.first]!,
                          style: TextStyle(
                              fontSize: 12, color: colors.textSecondary)),
                    Expanded(
                        child: Text('${effortLabels[options.last]} · 内置最高',
                            textAlign: TextAlign.end,
                            style: TextStyle(
                                fontSize: 12, color: colors.textSecondary)))
                  ])),
          ],
        ),
      ),
    );
  }

  Widget _slider(BuildContext context, BoxConstraints box) {
    final colors = AppThemeTokens.of(context);
    final steps = options.length - 1;
    final rtl = Directionality.of(context) == TextDirection.rtl;
    final travel = math.max(1.0, box.maxWidth - 2 * _trackRadius);
    double distance(Offset point) =>
        (rtl ? box.maxWidth - point.dx : point.dx) - _trackRadius;
    double valueAt(Offset point, [double offset = 0]) =>
        ((distance(point) - offset) / travel).clamp(0.0, 1.0) * steps;
    void move(Offset point) {
      if (!dragging) return;
      position.value = valueAt(point, grabOffset);
      _preview(position.value.round());
    }

    return Stack(
      fit: StackFit.expand,
      children: [
        RepaintBoundary(
          child: CustomPaint(
            painter: EffortTrackPainter(
              position: position,
              particles: particles,
              steps: steps,
              hasUltra: options.last == 'max',
              stars: !reduceMotion,
              rtl: rtl,
              active: colors.primary,
              inactive: colors.textSecondary.withValues(alpha: .12),
              dot: colors.textSecondary.withValues(alpha: .42),
            ),
          ),
        ),
        SliderTheme(
          data: SliderTheme.of(context).copyWith(
            trackHeight: 0,
            thumbColor: Colors.white,
            thumbShape: const RoundSliderThumbShape(
              enabledThumbRadius: _thumbRadius,
              elevation: 2,
            ),
            overlayShape: SliderComponentShape.noOverlay,
          ),
          child: AnimatedBuilder(
            animation: position,
            builder: (context, _) {
              // 原生连续滑块的键盘和读屏操作按百分比增减，转为每次一档。
              final value = position.value;
              int level(double v) {
                if ((v - value).abs() < 1e-6) return index;
                return (index + (v > value ? 1 : -1)).clamp(0, steps);
              }

              return Slider(
                padding: const EdgeInsets.symmetric(horizontal: _trackRadius),
                max: steps.toDouble(),
                value: value,
                semanticFormatterCallback: (v) =>
                    effortLabels[options[level(v)]]!,
                onChanged: (v) => _settle(level(v)),
              );
            },
          ),
        ),
        // 已被识别的拖动被系统取消时也会触发 onHorizontalDragEnd，先撤销预览。
        Listener(
          onPointerCancel: (_) {
            if (!dragging) return;
            final saved = widget.value;
            _settle(options.indexOf(saved), save: false);
          },
          child: MediaQuery(
            // 缩短横拖的起步距离，同时保留小屏弹窗的纵向滚动。
            data: MediaQuery.of(context).copyWith(
              gestureSettings: const DeviceGestureSettings(touchSlop: 2),
            ),
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              excludeFromSemantics: true,
              onTapUp: (d) => _settle(valueAt(d.localPosition).round()),
              onHorizontalDragDown: (d) {
                final offset =
                    distance(d.localPosition) - position.value * travel / steps;
                grabOffset = offset.abs() <= _thumbRadius ? offset : 0;
              },
              onHorizontalDragStart: (d) {
                dragging = true;
                move(d.localPosition);
              },
              onHorizontalDragUpdate: (d) => move(d.localPosition),
              onHorizontalDragEnd: (_) {
                if (dragging) _settle(position.value.round());
              },
            ),
          ),
        ),
      ],
    );
  }
}

/// 滑块、填充和刻度共用同一段行程。粒子只重绘轨道，跟随填充边界。
class EffortTrackPainter extends CustomPainter {
  EffortTrackPainter({
    required this.position,
    required this.particles,
    required this.steps,
    required this.hasUltra,
    required this.stars,
    required this.rtl,
    required this.active,
    required this.inactive,
    required this.dot,
  }) : super(repaint: Listenable.merge([position, particles]));

  final Animation<double> position, particles;
  final int steps;
  final bool hasUltra, stars, rtl;
  final Color active, inactive, dot;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Rect.fromLTWH(
      0,
      size.height / 2 - _trackRadius,
      size.width,
      2 * _trackRadius,
    );
    final track = RRect.fromRectAndRadius(
      rect,
      const Radius.circular(_trackRadius),
    );
    final spacing = (size.width - 2 * _trackRadius) / steps;
    final x = _trackRadius + position.value * spacing;
    // 拖向最高档时紫色逐渐盖上来。
    final mix = hasUltra ? (position.value - steps + 1).clamp(0.0, 1.0) : 0.0;
    canvas.save();
    if (rtl) {
      canvas.translate(size.width, 0);
      canvas.scale(-1, 1);
    }
    canvas.clipRRect(track);
    canvas.drawRect(rect, Paint()..color = inactive);
    canvas.save();
    canvas.clipRect(Rect.fromLTRB(0, rect.top, x, rect.bottom));
    canvas.drawRect(rect, Paint()..color = active);
    if (mix > 0) _paintUltra(canvas, rect, mix);
    canvas.restore();
    if (mix < 1) {
      final tick = Paint();
      for (var i = 0; i <= steps; i++) {
        final color = i <= position.value ? const Color(0x90FFFFFF) : dot;
        tick.color = color.withValues(alpha: color.a * (1 - mix));
        canvas.drawCircle(
          Offset(_trackRadius + i * spacing, rect.center.dy),
          2.3,
          tick,
        );
      }
    }
    canvas.restore();
  }

  void _paintUltra(Canvas canvas, Rect rect, double mix) {
    const gradient = LinearGradient(colors: [
      Color(0xff2247dd),
      Color(0xff7661fc),
      Color(0xffad80ff),
      Color(0xff7158f9),
    ]);
    canvas.drawRect(
      rect,
      Paint()
        ..color = Colors.white.withValues(alpha: mix)
        ..shader = gradient.createShader(rect),
    );
    if (!stars) return;
    final t = particles.value;
    final angle = t * 2 * math.pi;
    final star = Paint();
    // 每层在一个周期内走整数圈，位置和亮度在循环边界连续。
    for (var i = 0; i < 32; i++) {
      final phase = i * 2.4;
      final x = (i * .618034 + t * (1 + i % 2)) % 1;
      final y =
          .18 + (i * .414214 % 1) * .64 + .11 * math.sin(angle * 3 + phase);
      final glow = .5 + .5 * math.sin(angle * (5 + i % 4) + phase);
      final center = Offset(
        rect.left + rect.width * x,
        rect.top + rect.height * y,
      );
      final radius = .55 + .16 * (i % 4) + .26 * glow;
      if (i % 4 == 3) {
        star.color = Colors.white.withValues(alpha: .12 * glow * mix);
        canvas.drawCircle(center, radius * 2.3, star);
      }
      star.color = Colors.white.withValues(alpha: (.18 + .74 * glow) * mix);
      canvas.drawCircle(center, radius, star);
    }
  }

  @override
  bool shouldRepaint(EffortTrackPainter old) =>
      old.steps != steps ||
      old.stars != stars ||
      old.hasUltra != hasUltra ||
      old.rtl != rtl ||
      old.active != active ||
      old.inactive != inactive ||
      old.dot != dot;
}
