part of 'figure_view.dart';

class FigureIconPainter extends CustomPainter {
  const FigureIconPainter(this.name, this.color);
  final String name;
  final Color color;
  static final _paths = <String, Path>{};

  @override
  void paint(Canvas canvas, Size size) {
    final path = _paths.putIfAbsent(
      name,
      () => figureSvgPath(figureIconPaths[name]!),
    );
    final scale = size.shortestSide / 24;
    canvas.save();
    canvas.translate(
      (size.width - size.shortestSide) / 2,
      (size.height - size.shortestSide) / 2,
    );
    canvas.scale(scale);
    canvas.drawPath(
      path,
      Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.7
        ..strokeJoin = StrokeJoin.round
        ..strokeCap = StrokeCap.round,
    );
    canvas.restore();
  }

  @override
  bool shouldRepaint(FigureIconPainter oldDelegate) =>
      name != oldDelegate.name || color != oldDelegate.color;
}

Widget _icon(String name, Color color, [double size = 18]) => CustomPaint(
    size: Size.square(size), painter: FigureIconPainter(name, color));

Widget _text(BuildContext context, FigureNode n, List<Widget> children) {
  final caption = n.type == 'caption' || n.str('style') == 'caption';
  final title = n.type == 'title' ||
      const {'heading', 'section'}.contains(n.str('style'));
  final size =
      const {'sm': 13.0, 'md': 16.0, 'lg': 19.0, 'xl': 23.0, '2xl': 28.0}[n.str(
            'size',
          )] ??
          n.dim('size')?.clamp(8, 64) ??
          (caption
              ? 12.5
              : title
                  ? 16.0
                  : 14.0);
  final weight = switch (n.str('weight')) {
    'bold' => 700,
    'semibold' => 600,
    'medium' => 500,
    'normal' => 400,
    _ => n.number('weight', title ? 700 : 400).toInt(),
  };
  final align = switch (n.str('textAlign')) {
    'center' => TextAlign.center,
    'end' || 'right' => TextAlign.end,
    'justify' => TextAlign.justify,
    _ => TextAlign.start,
  };
  final style = TextStyle(
    fontSize: size,
    height: title ? 1.32 : 1.5,
    color: _color(context, n.props['color'], foreground: true) ??
        (caption ? _secondary(context) : null),
    fontWeight: FontWeight.values[(weight ~/ 100 - 1).clamp(0, 8)],
    fontFeatures: n.props['tabularNums'] == true
        ? const [FontFeature.tabularFigures()]
        : null,
  );
  if (children.isNotEmpty) {
    return DefaultTextStyle.merge(
      style: style,
      child: Wrap(
        crossAxisAlignment: WrapCrossAlignment.center,
        children: children,
      ),
    );
  }
  final text = Text(n.content.trim(), style: style, textAlign: align);
  if (n.str('subtitle').isEmpty && n.str('tag').isEmpty) return text;
  return Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      _tagged(
        context,
        text,
        n.str('tag'),
        tone:
            n.type == 'title' ? _semanticTone(n.props['tone']) ?? 'gray' : null,
        pill: n.type == 'title',
      ),
      if (n.str('subtitle').isNotEmpty)
        Text(
          n.str('subtitle'),
          style: TextStyle(color: AppThemeTokens.of(context).textSecondary),
        ),
    ],
  );
}

// tone 只选择内置类别，background / color 仍可直接表达实色数据。
String? _semanticTone(Object? raw) => switch (raw) {
      'success' => 'green',
      'danger' => 'red',
      'warning' => 'orange',
      'info' => 'blue',
      String s when figureColors.contains(s) => s,
      _ => null,
    };

BoxDecoration _category(
  String tone,
  bool dark, {
  double radius = 12,
  bool border = true,
}) {
  final color = figureSeriesColor(tone, dark: dark);
  return BoxDecoration(
    color: color.withValues(alpha: dark ? .12 : .09),
    border: border
        ? Border.all(color: color.withValues(alpha: dark ? .55 : .42))
        : null,
    borderRadius: BorderRadius.circular(radius),
  );
}

Widget _tagged(
  BuildContext context,
  Widget title,
  String tag, {
  String? tone,
  bool pill = false,
}) {
  if (tag.isEmpty) return title;
  final tokens = AppThemeTokens.of(context);
  return LayoutBuilder(
    builder: (context, box) => Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      spacing: 8,
      children: [
        Expanded(child: title),
        Container(
          constraints: BoxConstraints(maxWidth: box.maxWidth * .39),
          padding: pill
              ? const EdgeInsets.symmetric(horizontal: 8, vertical: 2)
              : null,
          decoration: pill
              ? _category(tone ?? 'gray', tokens.isDark,
                  border: false, radius: 14)
              : null,
          child: Text(
            tag,
            textAlign: pill ? TextAlign.center : TextAlign.end,
            style: TextStyle(
              fontSize: 12.5,
              height: 1.55,
              color: tone == null
                  ? tokens.textSecondary
                  : figureTextColor(tone, dark: tokens.isDark),
            ),
          ),
        ),
      ],
    ),
  );
}
