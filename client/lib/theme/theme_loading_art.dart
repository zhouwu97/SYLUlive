import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

/// 固定 4×6 图集，逐格绘制，保留源图透明度与 256×124 的帧比例。
class ThemeLoadingArt extends StatefulWidget {
  const ThemeLoadingArt({
    super.key,
    required this.image,
    required this.size,
    required this.fallback,
    this.onCompleted,
  });

  final ImageProvider image;
  final double size;
  final Widget fallback;
  final VoidCallback? onCompleted;

  @override
  State<ThemeLoadingArt> createState() => _ThemeLoadingArtState();
}

class _ThemeLoadingArtState extends State<ThemeLoadingArt>
    with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  static const _step =
      Duration(microseconds: Duration.microsecondsPerSecond ~/ 12);
  late final _ticker = createTicker(_tick);
  Duration _last = Duration.zero;
  int _frame = 0;
  ImageStream? _stream;
  ImageInfo? _image;
  late final _listener = ImageStreamListener(_onImage, onError: _onError);
  bool _animate = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _animate = !MediaQuery.disableAnimationsOf(context) &&
        TickerMode.valuesOf(context).enabled;
    _resolveImage();
    _updatePlayback();
  }

  @override
  void didUpdateWidget(ThemeLoadingArt oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.image != widget.image) _resolveImage();
  }

  void _resolveImage() {
    final stream = widget.image.resolve(createLocalImageConfiguration(context));
    if (_stream?.key == stream.key) return;
    _stream?.removeListener(_listener);
    _image?.dispose();
    _image = null;
    _ticker.stop();
    _frame = 0;
    _stream = stream;
    stream.addListener(_listener);
  }

  void _onImage(ImageInfo info, bool synchronousCall) {
    if (info.image.width != 1024 || info.image.height != 744) {
      info.dispose();
      _onError(const FormatException('加载分镜尺寸不符'), null);
      return;
    }
    _image?.dispose();
    setState(() => _image = info);
    _updatePlayback();
  }

  void _onError(Object error, StackTrace? stack) {
    _image?.dispose();
    // 非空损坏文件解码失败后仍会占用待加载缓存，同一路径修复后应能重新加载。
    unawaited(widget.image
        .evict(configuration: createLocalImageConfiguration(context)));
    setState(() => _image = null);
    _updatePlayback();
    if (widget.onCompleted == null) return;
    // 失败可在添加监听时同步返回。等构建完成再收起首屏，不能关闭已替换的图集。
    final failed = _stream;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && identical(_stream, failed) && _image == null) {
        widget.onCompleted?.call();
      }
    });
  }

  void _updatePlayback() {
    final lifecycle = WidgetsBinding.instance.lifecycleState;
    if (_image != null &&
        _animate &&
        (lifecycle == null || lifecycle == AppLifecycleState.resumed)) {
      if (!_ticker.isActive) {
        _last = Duration.zero;
        _ticker.start();
      }
    } else {
      _ticker.stop();
    }
  }

  void _tick(Duration elapsed) {
    final steps = (elapsed - _last).inMicroseconds ~/ _step.inMicroseconds;
    if (steps == 0) return;
    _last += _step * steps;

    // 首屏布局耗时长时保留每一笔。循环指示器按实际时间追上进度。
    final onCompleted = widget.onCompleted;
    if (onCompleted != null && _frame == 23) {
      _ticker.stop();
      onCompleted();
      return;
    }
    setState(() => _frame = (_frame + (onCompleted == null ? steps : 1)) % 24);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) => _updatePlayback();

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _stream?.removeListener(_listener);
    _ticker.dispose();
    _image?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final image = _image?.image;
    if (image == null) return widget.fallback;
    // 透明分镜的白色笔迹在浅色底上会消失。使用主题深色衬底，保留素材原色。
    final colors = Theme.of(context).colorScheme;
    final background = colors.brightness == Brightness.light
        ? colors.primary
        : colors.onPrimary;
    return ExcludeSemantics(
      child: RepaintBoundary(
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: background,
            borderRadius: BorderRadius.circular(widget.size * .18),
          ),
          child: Padding(
            padding: EdgeInsets.symmetric(
              horizontal: widget.size * .1,
              vertical: widget.size * .05,
            ),
            child: SizedBox(
              width: widget.size * .8,
              height: widget.size * .8 * 124 / 256,
              child: CustomPaint(
                painter: _LoadingFramePainter(image, _animate ? _frame : 0),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _LoadingFramePainter extends CustomPainter {
  const _LoadingFramePainter(this.image, this.frame);
  final ui.Image image;
  final int frame;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawImageRect(
      image,
      Rect.fromLTWH((frame % 4) * 256, (frame ~/ 4) * 124, 256, 124),
      Offset.zero & size,
      Paint()..filterQuality = FilterQuality.low,
    );
  }

  @override
  bool shouldRepaint(_LoadingFramePainter oldDelegate) =>
      oldDelegate.image != image || oldDelegate.frame != frame;
}
