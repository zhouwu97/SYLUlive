import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../theme/app_theme_tokens.dart';
import 'agent_surface.dart' show agentSymbolFonts;
import 'trace_lesson.dart';
import 'package:shenliyuan/theme/app_icons.dart';

/// 只展示调用方提供的当前帧。布局不预读后续步骤的值或高亮位置。
class TraceDiagram extends StatelessWidget {
  const TraceDiagram({
    super.key,
    required this.kind,
    required this.data,
    required this.values,
    required this.active,
    required this.links,
  });

  final String kind;
  final TraceCase data;
  final List<String> values;
  final List<int> active, links;

  @override
  Widget build(BuildContext context) {
    final t = AppThemeTokens.of(context);
    return DefaultTextStyle.merge(
      style:
          TextStyle(color: t.textPrimary, fontFamilyFallback: agentSymbolFonts),
      child: LayoutBuilder(builder: (context, box) {
        final width = box.hasBoundedWidth ? box.maxWidth : 360.0;
        return kind == 'graph'
            ? _graph(context, t, width)
            : _cells(context, t, width);
      }),
    );
  }

  Widget _scroll(AppThemeTokens t, double width, double extent, Widget child) {
    if (extent <= width + .01) return child;
    return Column(mainAxisSize: MainAxisSize.min, children: [
      SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          primary: false,
          child: SizedBox(width: extent, child: child)),
      const SizedBox(height: 6),
      Wrap(
          alignment: WrapAlignment.center,
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 5,
          children: [
            Icon(AppIcons.swap, size: 17, color: t.textSecondary),
            Text('左右滑动查看更多',
                style: TextStyle(fontSize: 13, color: t.textSecondary)),
          ]),
    ]);
  }

  Size _measure(BuildContext context, String text, TextStyle style) {
    final painter = TextPainter(
        text: TextSpan(text: text, style: style),
        textScaler: MediaQuery.textScalerOf(context),
        textDirection: Directionality.of(context))
      ..layout();
    final size = painter.size;
    painter.dispose();
    return size;
  }

  Widget _cells(BuildContext context, AppThemeTokens t, double width) {
    if (values.isEmpty) {
      return Text('空序列',
          textAlign: TextAlign.center,
          style: TextStyle(color: t.textSecondary));
    }
    final table = kind == 'table';
    final cols = table ? data.cols : values.length;
    final rows = values.length ~/ cols;
    final base = DefaultTextStyle.of(context).style;
    final note =
        base.copyWith(fontSize: 13, height: 1.4, color: t.textSecondary);
    final number =
        base.copyWith(fontSize: 17, height: 1.4, fontWeight: FontWeight.w600);
    final axisWidth = table
        ? _measure(context, '${rows - 1}', note).width.ceilToDouble() + 14
        : 0.0;
    final available = width - axisWidth;
    final margin = table ? 2.0 : 3.0;
    String caption(int i) {
      final name = data.labelAt(i);
      return name.isEmpty && !table ? '$i' : name;
    }

    String value(int i) => values[i].isEmpty ? '—' : values[i];

    // 先按实际字号量列宽。放得下时等分，长短不一时优先让出空白。
    final widths = List.filled(cols, table ? 38.0 : 44.0);
    for (var i = 0; i < values.length; i++) {
      final text = math.max(_measure(context, caption(i), note).width,
          _measure(context, value(i), number).width);
      final cell = text.ceilToDouble() + 14 + 2 * margin;
      widths[i % cols] = math.max(
          widths[i % cols], math.min(cell, math.max(144.0, width * .72)));
    }
    final natural = widths.reduce((a, b) => a + b);
    final extra = math.max(0.0, (available - natural) / cols);
    final equal = widths.every((size) => size <= available / cols);
    Widget axis(int index) => ExcludeSemantics(
          child: Padding(
            padding: const EdgeInsets.all(6),
            child: Text('$index', textAlign: TextAlign.center, style: note),
          ),
        );

    Widget cell(int i) {
      final selected = active.contains(i);
      final pos = table ? '第 ${i ~/ cols} 行，第 ${i % cols} 列' : '下标 $i';
      final name = data.labelAt(i);
      final title = caption(i);
      return Semantics(
        key: ValueKey('trace-cell-$i'),
        label: [
          pos,
          if (name.isNotEmpty) name,
          values[i].isEmpty ? '空' : values[i]
        ].join('，'),
        selected: selected,
        excludeSemantics: true,
        child: Container(
          margin: EdgeInsets.all(margin),
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 10),
          decoration: BoxDecoration(
            color: selected ? t.primaryFill : t.background,
            borderRadius: BorderRadius.circular(table ? 8 : 12),
            border: Border.all(color: selected ? t.primaryFill : t.divider),
          ),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            mainAxisSize: MainAxisSize.min,
            children: [
              if (title.isNotEmpty) ...[
                Text(title,
                    textAlign: TextAlign.center,
                    style: selected
                        ? note.copyWith(color: t.onPrimaryFill)
                        : note),
                const SizedBox(height: 4),
              ],
              Text(value(i),
                  textAlign: TextAlign.center,
                  style: number.copyWith(
                      color: selected ? t.onPrimaryFill : t.textPrimary)),
            ],
          ),
        ),
      );
    }

    return _scroll(
        t,
        width,
        natural + axisWidth,
        Table(
          columnWidths: {
            if (table) 0: FixedColumnWidth(axisWidth),
            for (var i = 0; i < cols; i++)
              i + (table ? 1 : 0): FixedColumnWidth(
                  equal ? available / cols : widths[i] + extra),
          },
          defaultVerticalAlignment: TableCellVerticalAlignment.intrinsicHeight,
          children: [
            if (table)
              TableRow(children: [
                const SizedBox.shrink(),
                for (var c = 0; c < cols; c++) axis(c)
              ]),
            for (var r = 0; r < rows; r++)
              TableRow(children: [
                if (table) axis(r),
                for (var c = 0; c < cols; c++) cell(r * cols + c),
              ]),
          ],
        ));
  }

  Widget _graph(BuildContext context, AppThemeTokens t, double width) {
    final scaler = MediaQuery.textScalerOf(context);
    final scale = math.max(1.0, scaler.scale(16) / 16);
    final style = DefaultTextStyle.of(context).style;
    final title =
        style.copyWith(fontSize: 16, height: 1.2, fontWeight: FontWeight.w700);
    final small =
        style.copyWith(fontSize: 14, height: 1.2, fontWeight: FontWeight.w500);
    Size measure(String s, TextStyle style) => _measure(context, s, style);

    // 节点身份和几何位置不随状态变化。只为放不下的名称引入编号。
    final count = values.length;
    final names = [for (final name in data.labels) measure(name, title)];
    final state = [for (final value in values) measure(value, small)];
    final longNames = [
      for (final size in names)
        size.width > 40 * scale || size.height > 24 * scale,
    ];
    final showDetails = longNames.contains(true) ||
        state.any((s) => s.width > 40 * scale || s.height > 20 * scale);
    final diameter = 62.0 * scale;
    final radius = diameter / 2;
    final spacing = diameter + 48 * scale;
    final minRadius =
        count == 1 ? 0.0 : spacing / (2 * math.sin(math.pi / count));
    final rx = math.max(minRadius, (math.min(width, 440) - diameter - 12) / 2);
    final ry = count <= 2 ? 0.0 : math.max(minRadius, rx * .6);
    // 每个自环独占一条弧，三次贝塞尔曲线最高处是控制点高度的 3/4。
    final loops = <int, int>{};
    final heights = <int, double>{};
    var pad = 0.0;
    for (final (i, e) in data.edges.indexed) {
      if (e.from != e.to) continue;
      final lane = loops[e.from] ?? 0;
      loops[e.from] = lane + 1;
      final height = 44.0 + lane * 12;
      heights[i] = height;
      pad = math.max(pad, height * .75);
    }
    final size = Size(2 * rx + diameter + 12,
        2 * ry + diameter + 12 + (count < 3 ? pad : 2 * pad));
    final center = Offset(size.width / 2, ry + radius + 6 + pad);
    final slots = _ring(count, data.edges);
    final points = List.generate(count, (i) {
      if (count == 1) return center;
      final angle = math.pi * (1 + 2 * slots[i] / count);
      return center + Offset(rx * math.cos(angle), ry * math.sin(angle));
    });

    Widget vertex(int i) {
      final selected = active.contains(i);
      final name = data.labels[i], value = values[i];
      final ink = selected ? t.onPrimaryFill : t.textPrimary;
      return Positioned.fromRect(
        rect: Rect.fromCircle(center: points[i], radius: radius),
        child: Semantics(
          key: ValueKey('trace-node-$i'),
          label: '节点 $name，${value.isEmpty ? "空" : value}',
          selected: selected,
          excludeSemantics: true,
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: selected ? t.primaryFill : t.background,
              shape: BoxShape.circle,
              border: Border.all(
                  color: selected ? t.primaryFill : t.textSecondary,
                  width: 1.5),
            ),
            child:
                Column(mainAxisAlignment: MainAxisAlignment.center, children: [
              Text(longNames[i] ? '#$i' : name,
                  style: title.copyWith(color: ink)),
              if (!showDetails && value.isNotEmpty)
                Text(value, style: small.copyWith(color: ink)),
            ]),
          ),
        ),
      );
    }

    Widget details() {
      final half = (width - 8) / 2;
      final paired = !longNames.contains(true) &&
          state.indexed
              .every((e) => names[e.$1].width + e.$2.width + 32 <= half);
      Widget row(int i) {
        final selected = active.contains(i);
        final ink = selected ? t.onPrimaryFill : t.textPrimary;
        final name = data.labels[i];
        final value = Text(values[i].isEmpty ? '—' : values[i],
            style: small.copyWith(color: ink, height: 1.5));
        final label = Text(longNames[i] ? '#$i · $name' : name,
            style: title.copyWith(color: ink, height: 1.4));
        return Container(
          key: ValueKey('trace-cell-$i'),
          width: paired ? half : width,
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
          decoration: BoxDecoration(
            color: selected ? t.primaryFill : t.surfaceMuted,
            borderRadius: BorderRadius.circular(10),
          ),
          child: longNames[i]
              ? Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: 4,
                  children: [label, value])
              : Row(spacing: 10, children: [label, Expanded(child: value)]),
        );
      }

      return ExcludeSemantics(
          child: Wrap(spacing: 8, runSpacing: 8, children: [
        for (var i = 0; i < count; i++) row(i),
      ]));
    }

    final segments = <(Offset, Offset, double)>[];
    final labels = <Widget>[];
    final outside = <Widget>[];
    final occupied = [
      for (final point in points)
        Rect.fromCircle(center: point, radius: radius + 4),
    ];
    for (final (i, edge) in data.edges.indexed) {
      final a = points[edge.from], b = points[edge.to];
      final selected = links.contains(i);
      final from = data.labels[edge.from], to = data.labels[edge.to];
      final direction = data.directed ? '→' : '—';
      final edgeName = '$from $direction $to';
      final hasLabel = edge.label.isNotEmpty &&
          edge.label != edgeName &&
          edge.label != '$from$direction$to';
      final description = hasLabel ? '$edgeName  ${edge.label}' : edgeName;
      final ink = selected ? t.onPrimaryFill : t.textPrimary;
      Widget badge(String content) => Semantics(
            key: ValueKey('trace-edge-$i'),
            label: '边 $description',
            selected: selected,
            excludeSemantics: true,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 5),
              decoration: BoxDecoration(
                color: selected ? t.primaryFill : t.surfaceMuted,
                borderRadius: BorderRadius.circular(8),
              ),
              child: Text(content, style: small.copyWith(color: ink)),
            ),
          );

      if (edge.from == edge.to) {
        final above = count < 3 || a.dy <= center.dy;
        final anchor = a + Offset(0, (above ? -1 : 1) * (radius - 1));
        segments.add((anchor, anchor, above ? -heights[i]! : heights[i]!));
        outside.add(badge(description));
        continue;
      }
      final unit = (b - a) / (b - a).distance;
      final peers = data.edges
          .where((other) =>
              (other.from == edge.from && other.to == edge.to) ||
              (other.from == edge.to && other.to == edge.from))
          .toList();
      // 同一对节点的正反向边和重复边错开，箭头始终停在节点外侧。
      final lane = peers.length == 1
          ? 0.0
          : (peers.indexOf(edge) / (peers.length - 1) - .5) * radius;
      final shift =
          Offset(-unit.dy, unit.dx) * (edge.from < edge.to ? lane : -lane);
      final gap = unit * (math.sqrt(radius * radius - lane * lane) + 2);
      final start = a + shift + gap, end = b + shift - gap;
      segments.add((start, end, 0));

      // 不让权值遮住节点或互相覆盖。密集边和长文本改在画布下逐条对应。
      final extent = measure(edge.label, small);
      Rect? rect;
      if (peers.length == 1 && extent.width + 22 < (end - start).distance) {
        for (final f in [.5, .33, .67]) {
          final box = Rect.fromCenter(
              center: Offset.lerp(start, end, f)!,
              width: extent.width.ceilToDouble() + 16,
              height: extent.height + 10);
          if (!occupied.any(box.overlaps)) {
            rect = box;
            break;
          }
        }
      }
      if (rect == null) {
        outside.add(badge(description));
      } else if (edge.label.isNotEmpty) {
        occupied.add(rect.inflate(4));
        labels.add(Positioned.fromRect(rect: rect, child: badge(edge.label)));
      } else {
        labels.add(Positioned.fromRect(
            rect: rect,
            child: Semantics(
                key: ValueKey('trace-edge-$i'),
                label: '边 $description',
                selected: selected)));
      }
    }
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _scroll(
            t,
            width,
            size.width,
            Center(
                child: SizedBox.fromSize(
                    size: size,
                    child: Stack(children: [
                      Positioned.fill(
                          child: CustomPaint(
                              painter: _Edges(
                                  segments,
                                  links,
                                  data.directed,
                                  t.primaryFill,
                                  t.textSecondary.withValues(alpha: .65)))),
                      ...labels,
                      for (var i = 0; i < count; i++) vertex(i),
                    ])))),
        if (showDetails) ...[const SizedBox(height: 12), details()],
        if (outside.isNotEmpty) ...[
          const SizedBox(height: 12),
          Wrap(spacing: 8, runSpacing: 8, children: outside),
        ],
      ],
    );
  }
}

// 数据未指定坐标。固定第一个点，交换其余位置以减少圆内交叉。
List<int> _ring(int count, List<TraceEdge> edges) {
  final slots = List.generate(count, (i) => i);
  int crossings() {
    final spans = [
      for (final e in edges)
        (
          math.min(slots[e.from], slots[e.to]),
          math.max(slots[e.from], slots[e.to])
        ),
    ];
    var total = 0;
    for (var i = 0; i < spans.length; i++) {
      final (a, b) = spans[i];
      for (var j = 0; j < i; j++) {
        final (c, d) = spans[j];
        if (a < c && c < b && b < d || c < a && a < d && d < b) total++;
      }
    }
    return total;
  }

  var best = crossings();
  for (var i = 1; i < count && best > 0; i++) {
    for (var j = i + 1; j < count && best > 0; j++) {
      final a = slots[i], b = slots[j];
      slots[i] = b;
      slots[j] = a;
      final score = crossings();
      if (score < best) {
        best = score;
      } else {
        slots[i] = a;
        slots[j] = b;
      }
    }
  }
  return slots;
}

// 环的两端落在同一顶点外缘，箭头沿曲线末端的切线进入顶点。
void _drawLoop(
    Canvas canvas, Paint paint, Offset anchor, double height, bool directed) {
  canvas.save();
  canvas.translate(anchor.dx, anchor.dy);
  final arc = Path()
    ..moveTo(-11, 0)
    ..cubicTo(-29, height, 29, height, 11, 0);
  canvas.drawPath(arc, paint..style = PaintingStyle.stroke);
  paint.style = PaintingStyle.fill;
  if (directed) {
    final tangent = Offset(18, height);
    final unit = tangent / tangent.distance;
    final base = const Offset(11, 0) + unit * 9;
    final wing = Offset(-unit.dy, unit.dx) * 4.5;
    final arrow = Path()
      ..moveTo(11, 0)
      ..lineTo((base + wing).dx, (base + wing).dy)
      ..lineTo((base - wing).dx, (base - wing).dy)
      ..close();
    canvas.drawPath(arrow, paint);
  }
  canvas.restore();
}

class _Edges extends CustomPainter {
  const _Edges(this.segments, this.links, this.directed, this.ink, this.muted);
  final List<(Offset, Offset, double)> segments;
  final List<int> links;
  final bool directed;
  final Color ink, muted;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()..strokeCap = StrokeCap.round;
    for (final i in [
      ...segments.asMap().keys.where((i) => !links.contains(i)),
      ...links
    ]) {
      final (start, end, loop) = segments[i];
      final selected = links.contains(i);
      paint
        ..strokeWidth = selected ? 3.2 : 1.6
        ..color = selected ? ink : muted;
      if (loop != 0) {
        _drawLoop(canvas, paint, start, loop, directed);
        continue;
      }
      if (!directed) {
        canvas.drawLine(start, end, paint);
        continue;
      }
      final unit = (end - start) / (end - start).distance;
      final base = end - unit * 9;
      final wing = Offset(-unit.dy, unit.dx) * 4.5;
      canvas.drawLine(start, base, paint);
      canvas.drawPath(
          Path()
            ..moveTo(end.dx, end.dy)
            ..lineTo((base + wing).dx, (base + wing).dy)
            ..lineTo((base - wing).dx, (base - wing).dy)
            ..close(),
          paint);
    }
  }

  @override
  bool shouldRepaint(_Edges oldDelegate) => true;
}
