part of 'figure_view.dart';

/// 沿整条路径按弧长切分，采样点不重置相位，断点处不连线。
/// 极密折返时拉长节距，限制单段的路径提取次数。
Path figureDashedPath(Path path) {
  final out = Path();
  for (final metric in path.computeMetrics()) {
    final length = metric.length;
    final step = math.max(16.0, length / 512);
    for (var d = 0.0; d < length; d += step) {
      out.addPath(
        metric.extractPath(d, math.min(length, d + step / 2)),
        Offset.zero,
      );
    }
  }
  return out;
}

typedef FigureLineKey = ({String label, Color color, FigureLineStyle style});

class FigureLineLegend extends StatelessWidget {
  const FigureLineLegend(this.lines, {super.key});
  final List<FigureLineKey> lines;

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
        child: Padding(
          padding: const EdgeInsets.only(top: 8),
          child: Wrap(
            alignment: WrapAlignment.center,
            spacing: 16,
            runSpacing: 6,
            children: [
              for (final line in lines)
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    CustomPaint(
                        size: const Size(30, 10), painter: _Sample(line)),
                    const SizedBox(width: 6),
                    Flexible(
                      child: Text(
                        line.label,
                        style: const TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ),
                  ],
                ),
            ],
          ),
        ),
      );
}

class _Sample extends CustomPainter {
  _Sample(this.line);
  final FigureLineKey line;

  @override
  void paint(Canvas canvas, Size size) {
    final path = Path()
      ..moveTo(3, size.height / 2)
      ..lineTo(size.width - 3, size.height / 2);
    canvas.drawPath(
      line.style.dashed ? figureDashedPath(path) : path,
      Paint()
        ..color = line.color
        ..style = PaintingStyle.stroke
        ..strokeCap = StrokeCap.round
        ..strokeWidth = line.style.width,
    );
  }

  @override
  bool shouldRepaint(_Sample old) => line != old.line;
}
