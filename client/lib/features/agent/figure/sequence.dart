part of 'figure_view.dart';

// 表头、生命线与消息端点使用同一组相对坐标。双列时给中间的消息留出更多空间。
double _actorWidth(int count) => count == 2 ? 1 / 3 : 1 / count;
double _lane(int i, int count) {
  final inset = _actorWidth(count) / 2;
  return inset + i * (1 - 2 * inset) / (count - 1);
}

class FigureMessagePainter extends CustomPainter {
  const FigureMessagePainter(this.from, this.to, this.count, this.color);
  final int from, to, count;
  final Color color;

  (Offset, Offset) endpoints(Size size) => (
        Offset(_lane(from, count) * size.width, 3),
        Offset(_lane(to, count) * size.width, size.height - 3),
      );

  @override
  void paint(Canvas canvas, Size size) {
    final (start, end) = endpoints(size);
    final delta = end - start;
    if (delta.distance < 1) return;
    final along = delta / delta.distance;
    final side = Offset(-along.dy, along.dx);
    final pen = Paint()
      ..color = color
      ..strokeWidth = 1.5
      ..strokeCap = StrokeCap.round;
    canvas.drawLine(start, end, pen);
    for (final sign in [-1, 1]) {
      canvas.drawLine(end, end - along * 7 + side * (3.5 * sign), pen);
    }
  }

  @override
  bool shouldRepaint(FigureMessagePainter old) =>
      old.from != from ||
      old.to != to ||
      old.count != count ||
      old.color != color;
}

class _Lifelines extends CustomPainter {
  const _Lifelines(this.count, this.color);
  final int count;
  final Color color;
  @override
  void paint(Canvas canvas, Size size) {
    final pen = Paint()
      ..color = color
      ..strokeWidth = 1;
    for (var i = 0; i < count; i++) {
      final x = _lane(i, count) * size.width;
      for (var y = 0.0; y < size.height; y += 6) {
        canvas.drawLine(
          Offset(x, y),
          Offset(x, math.min(y + 3, size.height)),
          pen,
        );
      }
    }
  }

  @override
  bool shouldRepaint(_Lifelines old) =>
      old.count != count || old.color != color;
}

Widget _sequence(BuildContext context, FigureNode n) {
  final tokens = AppThemeTokens.of(context);
  final actors = (n.props['actors'] as List).cast<String>();
  final messages = (n.props['messages'] as List).cast<List>();
  final count = actors.length;
  const palette = ['blue', 'green', 'purple', 'orange'];
  Widget message(int index, List m) {
    final from = (m[0] as num).toInt(), to = (m[1] as num).toInt();
    final tone = _semanticTone(m.elementAtOrNull(3)) ?? palette[from];
    final ink = figureTextColor(tone, dark: tokens.isDark);
    final center = (_lane(from, count) + _lane(to, count)) / 2;
    // Align 的偏移以剩余宽度为基准。先留出以箭头中点为中心的对称区域，
    // 再在其中排字，避免短标签向屏幕中央偏移。双列则直接在两条线之间换行。
    Widget label(String text, TextStyle style) => FractionallySizedBox(
          alignment: count == 2
              ? Alignment.center
              : center <= .5
                  ? Alignment.centerLeft
                  : Alignment.centerRight,
          widthFactor: count == 2
              ? _lane(1, count) - _lane(0, count)
              : 2 * math.min(center, 1 - center),
          child: Center(
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 5),
              color: count > 2 ? AppThemeTokens.of(context).card : null,
              child: Text(text, style: style, textAlign: TextAlign.center),
            ),
          ),
        );
    return Semantics(
      label:
          '${index + 1} · ${actors[from]} → ${actors[to]}，${m[2]}${m.length > 4 ? '，${m[4]}' : ''}',
      excludeSemantics: true,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          label(
            '${index + 1}  ${m[2]}',
            TextStyle(
              color: ink,
              fontWeight: FontWeight.w600,
              fontSize: 13.5,
              height: 1.4,
            ),
          ),
          CustomPaint(
            size: const Size(0, 22),
            painter: FigureMessagePainter(
              from,
              to,
              count,
              figureSeriesColor(tone, dark: tokens.isDark),
            ),
          ),
          if (m.length > 4)
            label(
              m[4] as String,
              TextStyle(
                  color: _secondary(context), fontSize: 12.5, height: 1.4),
            ),
        ],
      ),
    );
  }

  return Column(
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      LayoutBuilder(
        builder: (context, bounds) => Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            for (final (i, actor) in actors.indexed)
              SizedBox(
                width: bounds.maxWidth * _actorWidth(count),
                child: Container(
                  margin: const EdgeInsets.symmetric(horizontal: 3),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 5,
                    vertical: 7,
                  ),
                  decoration: _category(palette[i], tokens.isDark, radius: 9),
                  child: Text(
                    actor,
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
      CustomPaint(
        painter: _Lifelines(count, tokens.textSecondary.withValues(alpha: .45)),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 10),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            spacing: 10,
            children: [for (final (i, m) in messages.indexed) message(i, m)],
          ),
        ),
      ),
    ],
  );
}
