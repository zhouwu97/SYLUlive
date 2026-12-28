part of 'figure_view.dart';

typedef _ScatterGroup = ({
  List<Offset> centers,
  List data,
  String label,
  Color color,
});

/// 仅在点按时查找。选中态留在视图内，不触发模板求值、拟合或聊天事件。
class _ScatterView extends StatefulWidget {
  const _ScatterView({
    required this.painter,
    required this.size,
    required this.note,
    super.key,
  });
  final FigurePainter painter;
  final Size size;
  final String? note;
  @override
  State<_ScatterView> createState() => _ScatterViewState();
}

class _ScatterViewState extends State<_ScatterView> {
  (int, int)? selected;
  double get scale => widget.size.width / widget.painter.viewBox.width;

  void _pick(TapUpDetails event) {
    final p = event.localPosition / scale;
    var distance = math.pow(22 / scale, 2);
    (int, int)? nearest;
    for (final (i, group) in widget.painter.scatter.indexed) {
      for (final (j, center) in group.centers.indexed) {
        final d = (center - p).distanceSquared;
        if (d < distance) {
          distance = d;
          nearest = (i, j);
        }
      }
    }
    if (nearest != selected) setState(() => selected = nearest);
  }

  String _number(num value) {
    final rounded = double.parse(value.toStringAsPrecision(6));
    if (rounded == 0) return '0';
    if (rounded.abs() < 1e15 && rounded == rounded.truncate()) {
      return rounded.truncate().toString();
    }
    return rounded.toString();
  }

  @override
  Widget build(BuildContext context) {
    final painter = widget.painter;
    final groups = painter.scatter;
    final index = selected;
    final group = index == null ? null : groups[index.$1];
    final position = group == null ? null : group.centers[index!.$2] * scale;
    final values = group == null ? null : group.data[index!.$2] as List;
    return SizedBox(
      width: widget.size.width,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTapUp: groups.isEmpty ? null : _pick,
            child: Stack(
              children: [
                RepaintBoundary(
                  child: CustomPaint(size: widget.size, painter: painter),
                ),
                if (position != null)
                  Positioned(
                    left: position.dx - 8,
                    top: position.dy - 8,
                    child: IgnorePointer(
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          border: Border.all(color: group!.color, width: 2),
                        ),
                        child: const SizedBox.square(dimension: 16),
                      ),
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 4),
          if (groups.isNotEmpty)
            Wrap(
              alignment: WrapAlignment.center,
              spacing: 12,
              runSpacing: 4,
              children: [
                for (final series in groups)
                  Text.rich(
                    TextSpan(
                      children: [
                        TextSpan(
                          text: '● ',
                          style: TextStyle(color: series.color),
                        ),
                        TextSpan(text: series.label),
                      ],
                    ),
                    style: const TextStyle(fontSize: 13),
                  ),
              ],
            ),
          if (widget.note case final note?) ...[
            const SizedBox(height: 4),
            Text(
              note,
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 12,
                color: AppThemeTokens.of(context).textSecondary,
              ),
            ),
          ],
          if (groups.isNotEmpty) const SizedBox(height: 4),
          if (groups.isNotEmpty)
            Text(
              values == null
                  ? '点按散点查看坐标'
                  : '${group!.label} · x = ${_number(values[0])}，y = ${_number(values[1])}',
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 13,
                color: values == null
                    ? AppThemeTokens.of(context).textSecondary
                    : null,
              ),
            ),
        ],
      ),
    );
  }
}
