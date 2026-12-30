import 'dart:math' as math;
import 'package:flutter/material.dart';
import '../../../theme/app_theme_tokens.dart';
import 'svg_shapes.dart';

class InlineSvgCanvas extends StatelessWidget {
  const InlineSvgCanvas(
    this.doc, {
    super.key,
  });
  final SafeSvgDocument doc;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return RepaintBoundary(
      child: Semantics(
        image: true,
        label: doc.semanticSummary,
        child: AspectRatio(
          aspectRatio: (doc.fitWidth / doc.fitHeight).clamp(.25, 12),
          child: CustomPaint(
            painter: _SafeSvgPainter(
              doc: doc,
              ink: AppThemeTokens.of(context).textPrimary,
              surface: AppThemeTokens.of(context).card,
              labelStyle: theme.textTheme.bodyMedium ??
                  DefaultTextStyle.of(context).style,
              direction: Directionality.of(context),
            ),
          ),
        ),
      ),
    );
  }
}

typedef _SvgLabelBox = ({Rect bounds, Color color});

// 仅在单帧绘制期间保存少量几何边界。无需读回画布像素或对曲线密集采样。
class _SvgLabelLayout {
  _SvgLabelLayout(this.boxes);
  final List<_SvgLabelBox> boxes;
  final _lines = <Rect>[];
  final _labels = <Rect>[];
  final _samples = <Offset>[];

  // 函数曲线常由密集的折线点构成。均匀采样，限制每帧避让开销。
  void polyline(Canvas canvas, List<(double, double)> points) {
    if (points.length < 5 || _samples.length >= 128) return;
    final transform = Matrix4.fromFloat64List(canvas.getTransform());
    final stride = (points.length / (128 - _samples.length)).ceil();
    for (var i = 0; i < points.length; i += stride) {
      final (x, y) = points[i];
      _samples.add(MatrixUtils.transformPoint(transform, Offset(x, y)));
    }
  }

  void segment(
    Canvas canvas,
    double x,
    double y,
    double x2,
    double y2,
    double width,
  ) {
    if (_lines.length >= 128 || y != y2 || (x2 - x).abs() < 8) return;
    final line = _canvasRect(
      canvas,
      Rect.fromLTRB(
        math.min(x, x2),
        y - width / 2,
        math.max(x, x2),
        y + width / 2,
      ),
    );
    if (line.width > line.height * 4) _lines.add(line);
  }

  void path(Canvas canvas, List<SvgPathCommand> commands, double width) {
    if (commands.length > 256 || _lines.length >= 128) return;
    Offset? last;
    for (final command in commands) {
      switch (command) {
        case SvgMoveTo(:final x, :final y):
          last = Offset(x, y);
        case SvgLineTo(:final x, :final y):
          if (last != null) segment(canvas, last.dx, last.dy, x, y, width);
          last = Offset(x, y);
        default:
          last = null;
      }
    }
  }

  // 只挪动被线条横穿中部的独立标签，保留原图数据和标注框的位置。
  Offset place(Rect label, Rect room) {
    var offset = Offset.zero;
    final gap = label.height * .18;
    bool fits(Offset delta) {
      final candidate = label.shift(delta);
      return candidate.left >= room.left &&
          candidate.right <= room.right &&
          candidate.top >= room.top &&
          candidate.bottom <= room.bottom &&
          !_lines.any(candidate.overlaps) &&
          !_labels.any(candidate.overlaps) &&
          !_samples.any(candidate.inflate(gap).contains) &&
          !boxes.skip(1).any((box) => candidate.overlaps(box.bounds));
    }

    for (final line in _lines) {
      if (line.left > label.left ||
          line.right < label.right ||
          (line.center.dy - label.center.dy).abs() > label.height * .28) {
        continue;
      }
      for (final dy in [
        line.top - gap - label.bottom,
        line.bottom + gap - label.top,
      ]) {
        final delta = Offset(0, dy);
        if (!fits(delta)) continue;
        offset = delta;
        break;
      }
      break;
    }
    final center = label.deflate(gap);
    final crossesCurve =
        label.width > label.height * 1.5 && _samples.any(center.contains);
    final overlapsText = _labels.any(center.overlaps);
    if (offset == Offset.zero && (crossesCurve || overlapsText)) {
      for (final delta in [
        for (final dy in [-1.2, 1.2, -1.65, 1.65]) Offset(0, dy * label.height),
        if (overlapsText && label.width <= 3 * label.height)
          for (final side in [-1, 1])
            Offset(side * (label.width + gap), label.height * 1.2),
      ]) {
        if (fits(delta)) {
          offset = delta;
          break;
        }
      }
    }
    if (_labels.length < 128) _labels.add(label.shift(offset));
    return offset;
  }
}

// 底框和文字可能处在不同的平移组中。统一到画布坐标，再按文字的局部坐标排版。
Rect _canvasRect(Canvas canvas, Rect bounds) => MatrixUtils.transformRect(
      Matrix4.fromFloat64List(canvas.getTransform()),
      bounds,
    );

/// 复用同一套路径解析和绘制命令，供内置线性图标使用。
Path figureSvgPath(String data) =>
    _SafeSvgPainter._buildFlutterPath(parseSvgPathData(data).commands);

class _SafeSvgPainter extends CustomPainter {
  _SafeSvgPainter({
    required this.doc,
    required this.ink,
    required this.surface,
    required this.labelStyle,
    required this.direction,
  });
  final SafeSvgDocument doc;
  final Color ink, surface;
  final TextStyle labelStyle;
  final TextDirection direction;
  @override
  void paint(Canvas canvas, Size size) {
    if (size.shortestSide < 8 || doc.fitWidth <= 0 || doc.fitHeight <= 0) {
      return;
    }
    final scale = math.min(
      size.width / doc.fitWidth,
      size.height / doc.fitHeight,
    );
    final dx = (size.width - doc.fitWidth * scale) / 2;
    final dy = (size.height - doc.fitHeight * scale) / 2;

    canvas.save();
    canvas.clipRect(Offset.zero & size);
    canvas.translate(dx, dy);
    canvas.scale(scale);
    canvas.translate(-doc.fitMinX, -doc.fitMinY);
    final layout = _SvgLabelLayout([
      (
        bounds: _canvasRect(
          canvas,
          Rect.fromLTWH(doc.fitMinX, doc.fitMinY, doc.fitWidth, doc.fitHeight),
        ),
        color: surface,
      ),
    ]);
    for (final node in doc.nodes) {
      _paintNode(canvas, node, 1.0, null, scale, layout);
    }
    canvas.restore();
  }

  void _applyTransforms(Canvas canvas, List<SafeSvgTransform> transforms) {
    for (final t in transforms) {
      switch (t) {
        case SafeSvgTranslate(:final dx, :final dy):
          canvas.translate(dx, dy);
        case SafeSvgRotate(:final degrees, :final cx, :final cy):
          if (cx != 0 || cy != 0) canvas.translate(cx, cy);
          canvas.rotate(degrees * math.pi / 180);
          if (cx != 0 || cy != 0) canvas.translate(-cx, -cy);
        case SafeSvgScale(:final sx, :final sy):
          canvas.scale(sx, sy);
      }
    }
  }

  Color? _resolveFill(
    SafeSvgStyle style, {
    required bool defaultFilled,
    Color? contextStroke,
  }) {
    if (style.fillNone) return null;
    if (style.fillContextStroke && contextStroke != null) {
      return contextStroke;
    }
    return style.fill ?? (defaultFilled ? ink : null);
  }

  Color? _resolveStroke(SafeSvgStyle style, {Color? contextStroke}) {
    if (style.strokeNone) return null;
    if (style.strokeContextStroke && contextStroke != null) {
      return contextStroke;
    }
    return style.stroke;
  }

  void _paintNode(
    Canvas canvas,
    SafeSvgNode node,
    double parentOpacity,
    Color? contextStroke,
    double scale, [
    _SvgLabelLayout? layout,
  ]) {
    final opacity = (parentOpacity * node.style.opacity).clamp(
      0.0,
      1.0,
    );
    if (opacity <= 0.001) return;

    canvas.save();
    _applyTransforms(canvas, node.transforms);

    switch (node) {
      case SafeSvgGroup(:final children):
        for (final child in children) {
          _paintNode(canvas, child, opacity, contextStroke, scale, layout);
        }
      case SafeSvgRect(
          :final x,
          :final y,
          :final width,
          :final height,
          :final rx,
          :final ry,
        ):
        final path = Path();
        if (rx > 0 || ry > 0) {
          path.addRRect(
            RRect.fromRectXY(Rect.fromLTWH(x, y, width, height), rx, ry),
          );
        } else {
          path.addRect(Rect.fromLTWH(x, y, width, height));
        }
        _paintPath(
          canvas,
          path,
          node.style,
          opacity,
          contextStroke,
          scale,
          boxes: layout?.boxes,
        );
      case SafeSvgCircle(:final cx, :final cy, :final r):
        final path = Path()
          ..addOval(Rect.fromCircle(center: Offset(cx, cy), radius: r));
        _paintPath(canvas, path, node.style, opacity, contextStroke, scale);
      case SafeSvgEllipse(:final cx, :final cy, :final rx, :final ry):
        final path = Path()
          ..addOval(
            Rect.fromCenter(
              center: Offset(cx, cy),
              width: rx * 2,
              height: ry * 2,
            ),
          );
        _paintPath(canvas, path, node.style, opacity, contextStroke, scale);
      case SafeSvgLine(:final x1, :final y1, :final x2, :final y2):
        final path = Path()
          ..moveTo(x1, y1)
          ..lineTo(x2, y2);
        final stroke = _paintPath(
          canvas,
          path,
          node.style,
          opacity,
          contextStroke,
          scale,
          defaultFilled: false,
        );
        final dx = x2 - x1, dy = y2 - y1;
        if (stroke != null &&
            opacity * stroke.a * node.style.strokeOpacity > .12) {
          layout?.segment(
            canvas,
            x1,
            y1,
            x2,
            y2,
            node.style.strokeWidth ?? 1.5,
          );
        }
        if (dx * dx + dy * dy > 1e-9) {
          final angle = math.atan2(dy, dx);
          _paintMarkers(
            canvas,
            node.style,
            opacity,
            stroke,
            scale,
            startPoint: (x1, y1),
            startAngle: angle,
            endPoint: (x2, y2),
            endAngle: angle,
          );
        }
      case SafeSvgPoly(:final points, :final closed):
        final path = Path()
          ..addPolygon([for (final (x, y) in points) Offset(x, y)], closed);
        final stroke = _paintPath(
          canvas,
          path,
          node.style,
          opacity,
          contextStroke,
          scale,
          defaultFilled: closed,
        );
        if (!closed && points.length >= 2) {
          if (stroke != null &&
              opacity * stroke.a * node.style.strokeOpacity > .12) {
            layout?.polyline(canvas, points);
          }
          final (x0, y0) = points.first;
          final (x1, y1) = points[1];
          final (xn1, yn1) = points[points.length - 2];
          final (xn, yn) = points.last;
          _paintMarkers(
            canvas,
            node.style,
            opacity,
            stroke,
            scale,
            startPoint: (x0, y0),
            startAngle: math.atan2(y1 - y0, x1 - x0),
            endPoint: (xn, yn),
            endAngle: math.atan2(yn - yn1, xn - xn1),
          );
        }
      case SafeSvgPath(:final parsed):
        final path = _buildFlutterPath(parsed.commands);
        final inMarker = contextStroke != null && node.style.fill == null;
        final stroke = _paintPath(
          canvas,
          path,
          node.style,
          opacity,
          contextStroke,
          scale,
          defaultFilled: node.style.stroke == null,
          markerFallbackFill: inMarker ? contextStroke : null,
        );
        if (stroke != null &&
            !node.style.strokeNone &&
            node.style.stroke != null &&
            opacity * stroke.a * node.style.strokeOpacity > .12) {
          layout?.path(canvas, parsed.commands, node.style.strokeWidth ?? 1.5);
        }
        _paintMarkers(
          canvas,
          node.style,
          opacity,
          stroke,
          scale,
          startPoint: parsed.startPoint,
          startAngle: parsed.startAngle,
          endPoint: parsed.endPoint,
          endAngle: parsed.endAngle,
        );
      case SafeSvgText():
        _paintText(canvas, node, opacity, contextStroke, scale, layout);
    }

    canvas.restore();
  }

  Color? _paintPath(
    Canvas canvas,
    Path path,
    SafeSvgStyle style,
    double opacity,
    Color? contextStroke,
    double scale, {
    bool defaultFilled = true,
    Color? markerFallbackFill,
    List<_SvgLabelBox>? boxes,
  }) {
    final fillColor = _resolveFill(
          style,
          defaultFilled: defaultFilled && markerFallbackFill == null,
          contextStroke: contextStroke,
        ) ??
        (style.fillNone ? null : markerFallbackFill);
    if (fillColor != null) {
      final a = (fillColor.a * opacity * style.fillOpacity).clamp(0.0, 1.0);
      if (boxes != null && a > 0) {
        boxes.add((
          bounds: _canvasRect(canvas, path.getBounds()),
          color: fillColor.withValues(alpha: a),
        ));
      }
      canvas.drawPath(
        path,
        Paint()
          ..color = fillColor.withValues(alpha: a)
          ..style = PaintingStyle.fill
          ..isAntiAlias = true,
      );
    }
    final strokeColor = _resolveStroke(style, contextStroke: contextStroke);
    if (strokeColor != null) {
      final a = (strokeColor.a * opacity * style.strokeOpacity).clamp(0.0, 1.0);
      final rawSw = style.strokeWidth ?? 1.5;
      final sw = scale > 0.05 ? math.max(rawSw, 1.15 / scale) : rawSw;
      final paint = Paint()
        ..color = strokeColor.withValues(alpha: a)
        ..style = PaintingStyle.stroke
        ..strokeWidth = sw
        ..strokeCap = switch (style.strokeLinecap) {
          'butt' => StrokeCap.butt,
          'square' => StrokeCap.square,
          _ => StrokeCap.round,
        }
        ..strokeJoin = switch (style.strokeLinejoin) {
          'miter' => StrokeJoin.miter,
          'bevel' => StrokeJoin.bevel,
          _ => StrokeJoin.round,
        }
        ..isAntiAlias = true;
      final drawn = style.strokeDasharray != null
          ? _dashPath(path, style.strokeDasharray!)
          : path;
      canvas.drawPath(drawn, paint);
    }
    return strokeColor ?? fillColor;
  }

  void _paintMarkers(
    Canvas canvas,
    SafeSvgStyle style,
    double opacity,
    Color? strokeColor,
    double scale, {
    (double, double)? startPoint,
    double? startAngle,
    (double, double)? endPoint,
    double? endAngle,
  }) {
    final sw = style.strokeWidth ?? 1.5;
    if (style.markerStart != null && startPoint != null && startAngle != null) {
      final marker = doc.markers[style.markerStart];
      if (marker != null) {
        _drawMarker(
          canvas,
          marker,
          startPoint,
          startAngle,
          sw,
          opacity,
          strokeColor,
          scale,
          isStart: true,
        );
      }
    }
    if (style.markerEnd != null && endPoint != null && endAngle != null) {
      final marker = doc.markers[style.markerEnd];
      if (marker != null) {
        _drawMarker(
          canvas,
          marker,
          endPoint,
          endAngle,
          sw,
          opacity,
          strokeColor,
          scale,
          isStart: false,
        );
      }
    }
  }

  void _drawMarker(
    Canvas canvas,
    SafeSvgMarker marker,
    (double, double) at,
    double tangentRadians,
    double strokeWidth,
    double opacity,
    Color? strokeColor,
    double scale, {
    required bool isStart,
  }) {
    final angle = switch (marker.orient) {
      'auto-start-reverse' =>
        isStart ? tangentRadians + math.pi : tangentRadians,
      'auto' => tangentRadians,
      _ => (double.tryParse(marker.orient) ?? 0) * math.pi / 180,
    };
    final unit = strokeWidth.clamp(1.0, 3.0);
    final sx = (marker.markerWidth * unit) / marker.viewWidth;
    final sy = (marker.markerHeight * unit) / marker.viewHeight;

    canvas.save();
    canvas.translate(at.$1, at.$2);
    canvas.rotate(angle);
    canvas.scale(sx, sy);
    canvas.translate(-marker.refX, -marker.refY);
    for (final node in marker.nodes) {
      _paintNode(canvas, node, opacity, strokeColor, scale);
    }
    canvas.restore();
  }

  // 文字不能走色块的深色映射，否则默认的白字会再次变成卡片底色。
  Color _labelColor(Color source, Color background) {
    final l = background.computeLuminance();
    bool readable(Color color) {
      final fg = color.computeLuminance();
      return (math.max(fg, l) + .05) / (math.min(fg, l) + .05) >= 4.5;
    }

    if (readable(source)) return source;
    // 图例靠色相区分数据系列。先沿原色调寻找对比度足够的明度。
    final hsl = HSLColor.fromColor(source);
    if (hsl.saturation >= .16) {
      var near = hsl.lightness;
      var far = l > .18 ? 0.0 : 1.0;
      for (var i = 0; i < 6; i++) {
        final mid = (near + far) / 2;
        if (readable(hsl.withLightness(mid).toColor())) {
          far = mid;
        } else {
          near = mid;
        }
      }
      final tinted = hsl.withLightness(far).toColor();
      if (readable(tinted)) return tinted;
    }
    final fallback = readable(ink)
        ? ink
        : readable(Colors.white)
            ? Colors.white
            : Colors.black;
    return fallback.withValues(alpha: source.a);
  }

  void _paintText(
    Canvas canvas,
    SafeSvgText node,
    double opacity,
    Color? contextStroke,
    double scale,
    _SvgLabelLayout? layout,
  ) {
    final boxes = layout?.boxes;
    final transform = Matrix4.fromFloat64List(canvas.getTransform());
    final inverse = Matrix4.tryInvert(transform);
    if (inverse == null) return;
    final viewport = boxes == null
        ? null
        : MatrixUtils.transformRect(inverse, boxes.first.bounds);
    var curX = node.x;
    var curY = node.y;
    for (final span in node.spans) {
      final s = span.style;
      if (span.x != null) curX = span.x!;
      if (span.y != null) curY = span.y!;
      curX += span.dx;
      curY += span.dy;
      final baseSize = s.fontSize ?? 14.0;
      final anchor = MatrixUtils.transformPoint(transform, Offset(curX, curY));
      var bounds = viewport;
      var background = surface;
      if (boxes != null && viewport != null) {
        for (var i = 1; i < boxes.length; i++) {
          final box = boxes[i];
          if (!box.bounds.contains(anchor)) continue;
          background = Color.alphaBlend(box.color, background);
          final local = MatrixUtils.transformRect(inverse, box.bounds);
          // 线条或小色标并非标签框，不要把文字挤进图标里。
          if (local.width >= baseSize * 2 && local.height >= baseSize) {
            bounds = viewport.intersect(local);
          }
        }
      }
      final source = s.fillContextStroke ? contextStroke : s.fill;
      final fill = _labelColor(source ?? ink, background);
      final a = (fill.a * opacity * s.fillOpacity).clamp(0.0, 1.0);
      // 避免桌面大 viewBox 缩到手机屏后文字缩成蚂蚁字，按比例温和兜底可读字号。
      final minLogical = scale > 0.05 ? 11.2 / scale : baseSize;
      final fontSize = baseSize < minLogical
          ? math.min(minLogical, baseSize * 1.4)
          : baseSize;
      final weight = _fontWeight(s.fontWeight);
      // 贴近底边的刻度充分使用剩余高度，避免行间距把数字推回柱体内。
      final bottomTick = viewport != null &&
          bounds == viewport &&
          curY >= viewport.bottom - fontSize * .5 &&
          !span.text.contains('\n');
      final tp = TextPainter(
        text: TextSpan(
          text: span.text,
          style: labelStyle.copyWith(
            color: fill.withValues(alpha: a),
            fontSize: fontSize,
            fontWeight: weight,
            height: bottomTick ? 1 : 1.2,
          ),
        ),
        textDirection: direction,
        textAlign: switch (s.textAnchor) {
          'middle' => TextAlign.center,
          'end' => TextAlign.right,
          _ => TextAlign.left,
        },
      )..layout();

      // 短标签只差几像素时等比缩放，长文本先换行，保留完整内容。
      final room = bounds == null
          ? null
          : EdgeInsets.fromLTRB(
              5,
              2,
              5,
              bottomTick ? 0 : 2,
            ).deflateRect(bounds);
      final fit = room != null && room.width >= 1 && room.height >= 1;
      if (fit && tp.width > room.width * 1.25) {
        tp.layout(maxWidth: room.width);
      }
      final factor = fit
          ? math.min(
              1.0,
              math.min(room.width / tp.width, room.height / tp.height),
            )
          : 1.0;
      final w = tp.width * factor, h = tp.height * factor;

      final dx = switch (s.textAnchor) {
        'middle' => curX - w / 2,
        'end' => curX - w,
        _ => curX,
      };
      final dy = switch (s.dominantBaseline) {
        'middle' || 'central' => curY - h / 2,
        'hanging' || 'text-before-edge' => curY,
        'text-after-edge' || 'ideographic' => curY - h,
        _ => curY - h * 0.78,
      };
      var left = fit
          ? dx.clamp(room.left, math.max(room.left, room.right - w)).toDouble()
          : dx;
      var top = fit
          ? dy.clamp(room.top, math.max(room.top, room.bottom - h)).toDouble()
          : dy;
      if (layout != null &&
          fit &&
          bounds == viewport &&
          node.spans.length == 1 &&
          transform[1] == 0 &&
          transform[4] == 0 &&
          transform[0] > 0 &&
          transform[5] > 0) {
        final offset = layout.place(
          MatrixUtils.transformRect(transform, Rect.fromLTWH(left, top, w, h)),
          MatrixUtils.transformRect(transform, room),
        );
        left += offset.dx / transform[0];
        top += offset.dy / transform[5];
      }
      canvas.save();
      canvas.translate(left, top);
      canvas.scale(factor);
      tp.paint(canvas, Offset.zero);
      canvas.restore();
      tp.dispose();
    }
  }

  static FontWeight _fontWeight(int? w) => switch (w) {
        null => FontWeight.w500,
        <= 300 => FontWeight.w300,
        <= 400 => FontWeight.w400,
        <= 500 => FontWeight.w500,
        <= 600 => FontWeight.w600,
        _ => FontWeight.w700,
      };

  static Path _buildFlutterPath(List<SvgPathCommand> commands) {
    final path = Path();
    for (final cmd in commands) {
      switch (cmd) {
        case SvgMoveTo(:final x, :final y):
          path.moveTo(x, y);
        case SvgLineTo(:final x, :final y):
          path.lineTo(x, y);
        case SvgCubicTo(
            :final x1,
            :final y1,
            :final x2,
            :final y2,
            :final x,
            :final y,
          ):
          path.cubicTo(x1, y1, x2, y2, x, y);
        case SvgQuadTo(:final x1, :final y1, :final x, :final y):
          path.quadraticBezierTo(x1, y1, x, y);
        case SvgArcTo(
            :final rx,
            :final ry,
            :final rotation,
            :final largeArc,
            :final clockwise,
            :final x,
            :final y,
          ):
          if (rx <= 0 || ry <= 0) {
            path.lineTo(x, y);
          } else {
            path.arcToPoint(
              Offset(x, y),
              radius: Radius.elliptical(rx, ry),
              rotation: rotation,
              largeArc: largeArc,
              clockwise: clockwise,
            );
          }
        case SvgClosePath():
          path.close();
      }
    }
    return path;
  }

  static Path _dashPath(Path source, List<double> pattern) {
    final out = Path();
    final dashes = pattern.length.isOdd ? [...pattern, ...pattern] : pattern;
    for (final metric in source.computeMetrics()) {
      var dist = 0.0;
      var idx = 0;
      var segments = 0;
      while (dist < metric.length && segments < 256) {
        final len = dashes[idx % dashes.length].clamp(1.0, 200.0);
        final next = math.min(dist + len, metric.length);
        if (idx.isEven) {
          out.addPath(metric.extractPath(dist, next), Offset.zero);
          segments++;
        }
        dist = next;
        idx++;
      }
    }
    return out;
  }

  @override
  bool shouldRepaint(_SafeSvgPainter old) =>
      old.doc != doc ||
      old.ink != ink ||
      old.surface != surface ||
      old.labelStyle != labelStyle ||
      old.direction != direction;
}
