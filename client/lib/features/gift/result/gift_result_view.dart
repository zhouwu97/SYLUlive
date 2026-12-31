import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../widgets/group_chat_dialog.dart' show kGroupChatNumber;
import '../gift_models.dart';
import '../gift_motion.dart';
import '../gift_type.dart';

part 'receipt.dart';
part 'opening_effect.dart';
part 'prize.dart';
part 'wood_slice.dart';
part 'snow_slide.dart';

double _u(double value, double from, double to) => span(value, from, to - from);
double _soft(double value, double from, double to) =>
    smooth(_u(value, from, to));

/// 以服务器返回奖品为零点。背景、主券和实物共用这一段时间，快进也不改变相对时序。
class GiftResultTiming {
  const GiftResultTiming(this.result);
  final GiftResult result;
  bool get rolling => result.animation == 'log' && result.kind == 'secret';
  double get propDuration => result.kind == 'secret' ? 2020 : 1400;
  double get _show => switch (result.animation) {
        'fire' => 856,
        'paper' => 760,
        'lantern' => 980,
        'own' => 3460,
        _ => 0,
      };
  double get slideStart => rolling ? 165 : 420 + _show + 310;
  double get slideDuration => rolling ? 452 : 620;
  double get _start => slideStart + slideDuration;
  double get end => _start + (rolling ? 4760 : propDuration) + 300;

  double quiet(double ms) => rolling
      ? easeOut(_u(ms, 165, 585))
      : _soft(ms, slideStart - 310, slideStart);

  double flash(double ms) {
    if (result.animation != 'fire' || ms >= slideStart) return 0;
    // 第二朵烟花在第一次余光尚未消失时接续，避免出现一帧黑场。
    if (ms < 1012) {
      return .94 * easeOut(_u(ms, 896, 991)) * (1 - _soft(ms, 991, 1791));
    }
    final start = 1 - _soft(1012, 991, 1791);
    return .94 *
        (start + (1 - start) * easeOut(_u(ms, 1012, 1107))) *
        (1 - _soft(ms, 1107, 1907));
  }
}

class GiftResultView extends StatefulWidget {
  const GiftResultView({
    super.key,
    required this.entry,
    required this.ms,
    required this.compact,
    required this.reduced,
    required this.images,
    required this.own,
    required this.onClose,
    required this.sound,
    required this.springFestival,
  });

  final GiftEntry entry;
  final double ms;
  final bool compact, reduced, springFestival;
  final Map<String, ui.Image> images;
  final Uint8List? own;
  final VoidCallback onClose;
  final ValueChanged<String> sound;

  @override
  State<GiftResultView> createState() => _GiftResultViewState();
}

class _GiftResultViewState extends State<GiftResultView>
    with SingleTickerProviderStateMixin {
  GiftResult get result => widget.entry.result!;
  GiftResultTiming get timing => GiftResultTiming(result);
  late final AnimationController _replay =
      AnimationController(vsync: this, value: 1);
  bool _resumeReplay = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!TickerMode.valuesOf(context).enabled) {
      _resumeReplay = _resumeReplay || _replay.isAnimating;
      _replay.stop();
    } else if (_resumeReplay) {
      _resumeReplay = false;
      _replay.forward();
    }
  }

  @override
  void didUpdateWidget(GiftResultView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.reduced || oldWidget.entry != widget.entry) {
      _resumeReplay = false;
      _replay.value = 1;
      return;
    }
    final clock = timing;
    bool crosses(double t) => oldWidget.ms < t && widget.ms >= t;
    if (crosses(clock.slideStart)) {
      if (clock.rolling) {
        HapticFeedback.lightImpact();
      } else {
        HapticFeedback.heavyImpact();
      }
    }
    if (!clock.rolling) return;
    if (crosses(clock._start + 1030)) widget.sound('roll');
    final before = _LogPose(oldWidget.ms - clock._start).d;
    final now = _LogPose(widget.ms - clock._start).d;
    for (final d in const [131, 244, 332, 421, 512]) {
      if (before < d && now >= d) {
        if (d == 332) {
          HapticFeedback.heavyImpact();
        } else if (d == 244 || d == 421) {
          HapticFeedback.mediumImpact();
        } else {
          HapticFeedback.lightImpact();
        }
      }
    }
  }

  @override
  void dispose() {
    _replay.dispose();
    super.dispose();
  }

  void _play() {
    if (_replay.isAnimating) return;
    _replay.duration = Duration(milliseconds: timing.propDuration.round());
    _replay.forward(from: 0);
  }

  @override
  Widget build(BuildContext context) {
    final t = widget.ms;
    final clock = timing;
    if (t < clock.slideStart) {
      return _OpeningEffect(
          ms: t,
          timing: clock,
          springFestival: widget.springFestival,
          own: widget.own);
    }
    final elapsed = t - clock._start;
    final small = widget.compact;
    final top = small ? 212.0 : 298.0;
    final showing = easeInOut(
        _u(t, clock.slideStart, clock.slideStart + clock.slideDuration * .62));
    final scale = .96 + .04 * easeInOut(_u(t, clock.slideStart, clock._start));
    final done = easeOut(_u(t, clock.end - 300, clock.end));
    final miss = clock.rolling && elapsed < 2740;
    final prop =
        _u(elapsed, clock.rolling ? 2740 : 0, clock.end - clock._start - 300);
    final active = clock.rolling && elapsed > 782 && elapsed < 4220;
    final slide = active ? _SnowSlide(elapsed, small) : null;
    final slope = widget.images['slope'];
    final paper = _Receipt(
      entry: widget.entry,
      miss: miss,
      grain: widget.images['grain'],
      mud: clock.rolling && !miss ? widget.images['mud'] : null,
    );
    Widget stage = Stack(
      fit: StackFit.expand,
      clipBehavior: Clip.none,
      children: [
        if (slide != null && slope != null && slide.camera > 0)
          Positioned(
              left: -21,
              top: slide.base - 190,
              width: 432,
              height: 1296,
              child: Opacity(
                  opacity: _soft(slide.camera, 0, .5),
                  // 长屏露出坡底时用镜像接续，保持接缝处明暗一致。
                  child: Column(children: [
                    Expanded(child: RawImage(image: slope, fit: BoxFit.fill)),
                    Expanded(
                        child: Transform.flip(
                            flipY: true,
                            child: RawImage(image: slope, fit: BoxFit.fill))),
                  ]))),
        Positioned(
          left: 36,
          top: top - (small ? 67 : 58) * (1 - showing),
          width: 318,
          height: 204,
          child: IgnorePointer(
            ignoring: done < .9,
            child: ExcludeSemantics(
              excluding: miss || done < .9,
              child: Opacity(
                  opacity: showing,
                  child: Transform.scale(
                    alignment: const Alignment(0, .92),
                    scale: scale,
                    child: slide == null
                        ? paper
                        : slide.transformReceipt(paper, top),
                  )),
            ),
          ),
        ),
        if (slide != null && elapsed >= 1030)
          IgnorePointer(
              child: CustomPaint(
                  painter: _RollingWood(slide, widget.images['log']))),
        if (prop > 0) _prize(top, prop, done > .9, active),
        if (done > 0)
          Positioned(
              top: (small ? 432 : 525) + 10 * (1 - done),
              left: small ? 25 : 31,
              right: small ? 25 : 31,
              child: IgnorePointer(
                  ignoring: done < .9,
                  child: Opacity(
                    opacity: done,
                    child: _Collect(
                        result: result,
                        compact: small,
                        onClose: widget.onClose),
                  ))),
      ],
    );
    if (slide != null && slide.shake != 0) {
      stage = Transform.translate(
          offset: Offset(0, slide.shake),
          child: Transform.scale(
              scale: 1 + slide.shake.abs() * .0037, child: stage));
    }
    return stage;
  }

  Widget _prize(double top, double progress, bool ready, bool live) {
    final custom = widget.images['custom'] != null;
    final (edge, seat) = custom
        ? (176.0, 16.0)
        : switch (result.kind) {
            'bili' => (216.0, 54.0),
            'card' => (194.0, 38.0),
            'exp' => (194.0, 73.0),
            _ => (208.0, 30.0),
          };
    final enabled = ready && !widget.reduced;
    return Positioned(
      width: edge,
      height: edge,
      left: 195 - edge / 2,
      top: top + seat - edge,
      child: AnimatedBuilder(
        animation: _replay,
        builder: (context, child) {
          final u = progress * (widget.reduced ? 1 : _replay.value);
          final k = _u(u, 0, .5);
          final secret = result.kind == 'secret';
          final rise = live ? (widget.compact ? 202 : 181) : 42;
          final arc = live ? (widget.compact ? 119 : 144) : 46;
          final drop = _u(u, 0, custom ? .38 : .22);
          final offset = secret
              ? Offset(
                  -(live ? 75.0 : 31) * (1 - k),
                  rise * (1 - k) -
                      4 * arc * k * (1 - k) -
                      7 * math.sin(math.pi * _u(u, .5, .57)),
                )
              : Offset(
                  0,
                  -(1 - drop * drop) *
                      (custom
                          ? 47
                          : result.kind == 'exp'
                              ? 0
                              : 20));
          final v = _u(u, .5, .61);
          final paint = CustomPaint(painter: _Prize(result, widget.images, u));
          return Opacity(
            opacity: _u(u, 0, 1 / 14),
            child: Transform.translate(
              offset: offset,
              child: Transform.scale(
                scale: secret ? .38 + .62 * _soft(k, 0, 1) : 1,
                child: Transform.rotate(
                  angle: secret
                      ? 5 * math.pi / 180 * math.sin(2 * math.pi * v) * (1 - v)
                      : 0,
                  child: Semantics(
                    label: enabled ? '重播奖品动作' : '奖品',
                    button: enabled,
                    child: InkWell(
                      onTap: enabled ? _play : null,
                      splashFactory: NoSplash.splashFactory,
                      highlightColor: Colors.transparent,
                      child: paint,
                    ),
                  ),
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}
