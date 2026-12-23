import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

class AiPressable extends StatefulWidget {
  const AiPressable({
    super.key,
    required this.child,
    this.onTap,
    this.tooltip,
  });
  final Widget child;
  final VoidCallback? onTap;
  final String? tooltip;

  @override
  State<AiPressable> createState() => _AiPressableState();
}

class _AiPressableState extends State<AiPressable>
    with SingleTickerProviderStateMixin {
  late final c = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 100),
    reverseDuration: const Duration(milliseconds: 320),
  );

  @override
  void dispose() {
    c.dispose();
    super.dispose();
  }

  void down() => c.forward();
  void up() => c.reverse(from: 1);

  @override
  Widget build(BuildContext context) {
    final enabled = widget.onTap != null;
    final still = MediaQuery.disableAnimationsOf(context);
    Widget body = AnimatedBuilder(
      animation: c,
      child: widget.child,
      builder: (context, child) {
        // 按下 ease-out，松手带一点过冲的弹簧（照稿子 cubic-bezier(.3,1.5,.5,1)）。
        final t = c.status == AnimationStatus.reverse
            ? 1 - const Cubic(.3, 1.5, .5, 1).transform(1 - c.value)
            : Curves.easeOut.transform(c.value);
        if (still) return Opacity(opacity: 1 - .12 * c.value, child: child);
        return Transform.scale(scale: 1 - .03 * t, child: child);
      },
    );
    body = GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTapDown: enabled ? (_) => down() : null,
      onTapUp: enabled ? (_) => up() : null,
      onTapCancel: enabled ? up : null,
      onTap: widget.onTap == null
          ? null
          : () {
              HapticFeedback.lightImpact();
              widget.onTap!();
            },
      child: body,
    );
    final tip = widget.tooltip;
    return Semantics(
      button: true,
      enabled: enabled,
      label: tip,
      child: tip == null
          ? body
          : Tooltip(message: tip, excludeFromSemantics: true, child: body),
    );
  }
}

class AiRise extends StatefulWidget {
  const AiRise({super.key, required this.child, this.delay = Duration.zero});
  final Widget child;
  final Duration delay;

  @override
  State<AiRise> createState() => _AiRiseState();
}

class _AiRiseState extends State<AiRise> with SingleTickerProviderStateMixin {
  late final Timer _start;
  late final c = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 420),
  );

  @override
  void initState() {
    super.initState();
    _start = Timer(widget.delay, () => c.forward());
  }

  @override
  void dispose() {
    _start.cancel();
    c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final still = MediaQuery.disableAnimationsOf(context);
    return AnimatedBuilder(
      animation: c,
      child: widget.child,
      builder: (context, child) {
        final t = const Cubic(.2, .8, .2, 1).transform(c.value);
        return Opacity(
          opacity: t,
          child: Transform.translate(
            offset: Offset(0, still ? 0 : 8 * (1 - t)),
            child: child,
          ),
        );
      },
    );
  }
}

class AiShimmerLabel extends StatefulWidget {
  const AiShimmerLabel(this.text, {super.key, this.size = 15});
  final String text;
  final double size;

  @override
  State<AiShimmerLabel> createState() => _AiShimmerLabelState();
}

class _AiShimmerLabelState extends State<AiShimmerLabel>
    with SingleTickerProviderStateMixin {
  late final c = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1600),
  );
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.disableAnimationsOf(context)) {
      c.stop();
    } else if (!c.isAnimating) {
      c.repeat();
    }
  }

  @override
  void dispose() {
    c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final ink = Theme.of(context).colorScheme.onSurface;
    if (MediaQuery.disableAnimationsOf(context)) {
      return Text(widget.text,
          style: TextStyle(color: ink, fontSize: widget.size));
    }
    final dim = ink.withValues(alpha: .35);
    return AnimatedBuilder(
      animation: c,
      builder: (context, _) {
        final t = c.value;
        // 小圆点：前半程放大变实，后半程缩回。
        final pulse = .5 - (t - .5).abs();
        return Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 8 + pulse * 4,
              height: 8 + pulse * 4,
              margin: EdgeInsets.all(2 - pulse * 2),
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: ink.withValues(alpha: .55 + pulse * .8),
              ),
            ),
            const SizedBox(width: 10),
            Flexible(
                child: ShaderMask(
              blendMode: BlendMode.srcIn,
              shaderCallback: (r) => LinearGradient(
                begin: Alignment(-1 + t * 4 - 1.5, 0),
                end: Alignment(t * 4 - 1.5, 0),
                colors: [dim, ink, dim],
                stops: const [0, .5, 1],
              ).createShader(r),
              child: Text(
                widget.text,
                style: TextStyle(
                  fontSize: widget.size,
                  fontWeight: FontWeight.w500,
                  letterSpacing: .2,
                ),
              ),
            )),
          ],
        );
      },
    );
  }
}
