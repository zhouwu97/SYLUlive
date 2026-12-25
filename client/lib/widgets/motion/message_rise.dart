import 'package:flutter/material.dart';

import '../../theme/app_motion.dart';

/// 新消息从输入框方向升上来，上面的旧消息跟着平移。
/// 进度由 [appearedAt] 算出，列表重建或消息换了编号也接着走。
class MessageRise extends StatefulWidget {
  const MessageRise({super.key, required this.appearedAt, required this.child});

  /// 为空时不做动画。
  final DateTime? appearedAt;
  final Widget child;

  @override
  State<MessageRise> createState() => _MessageRiseState();
}

class _MessageRiseState extends State<MessageRise>
    with SingleTickerProviderStateMixin {
  static const _duration = Duration(milliseconds: 280);

  late final AnimationController _controller;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(vsync: this, duration: _duration);
    _sync();
  }

  @override
  void didUpdateWidget(MessageRise oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.appearedAt != oldWidget.appearedAt) _sync();
  }

  void _sync() {
    final start = widget.appearedAt;
    final elapsed =
        start == null ? _duration : DateTime.now().difference(start);
    if (elapsed >= _duration) {
      _controller.value = 1;
    } else {
      _controller.forward(
          from: elapsed.inMicroseconds / _duration.inMicroseconds);
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (widget.appearedAt == null || AppMotion.reducedMotion(context)) {
      return widget.child;
    }
    return AnimatedBuilder(
      animation: _controller,
      child: widget.child,
      builder: (context, child) {
        final t = AppMotion.standard.transform(_controller.value);
        return ClipRect(
          clipBehavior: t == 1 ? Clip.none : Clip.hardEdge,
          child: Align(
            alignment: Alignment.topCenter,
            heightFactor: t,
            child: child,
          ),
        );
      },
    );
  }
}
