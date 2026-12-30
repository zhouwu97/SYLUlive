part of 'figure_view.dart';

List<double> _numbers(Object? raw) {
  if (raw is List) {
    return [
      for (final v in raw)
        if (v is List)
          ...v.map(_number).whereType<double>()
        else if (_number(v) case final d?)
          d,
    ];
  }
  if (raw is! String) return [];
  return raw
      .trim()
      .split(RegExp(r'[,\s]+'))
      .map(_number)
      .whereType<double>()
      .toList();
}

Widget _svg(
  BuildContext context,
  FigureNode root,
) {
  final doc = _SvgBuilder(context).build(root);
  return _sized(root, InlineSvgCanvas(doc));
}

/// 直接构造白名单图元，不解析 XML 或加载外链。
class _SvgBuilder {
  _SvgBuilder(this.context);
  final BuildContext context;
  final markers = <String, SafeSvgMarker>{};
  late final ink = AppThemeTokens.of(context).textPrimary;
  int pathBudget = 128 * 1024;

  (double, double, double, double) view(FigureNode n, double w, double h) {
    final v = _numbers(n.props['viewBox']);
    if (v.length != 4 || v[2] <= 0 || v[3] <= 0) return (0, 0, w, h);
    return (v[0], v[1], v[2].clamp(1, 5000), v[3].clamp(1, 5000));
  }

  SafeSvgDocument build(FigureNode root) {
    final (x, y, w, h) = view(root, 340, 200);
    markers['arrow'] = SafeSvgMarker(
      id: 'arrow',
      minX: 0,
      minY: 0,
      viewWidth: 8,
      viewHeight: 8,
      refX: 7,
      refY: 4,
      markerWidth: 5,
      markerHeight: 5,
      orient: 'auto-start-reverse',
      nodes: [
        SafeSvgPath(
          style: const SafeSvgStyle(fillContextStroke: true),
          transforms: const [],
          d: 'M0 0 L8 4 L0 8 Z',
        ),
      ],
    );
    final rootColor =
        _color(context, root.props['color'], foreground: true) ?? ink;
    final base = style(root, const SafeSvgStyle(), rootColor);
    final nodes = children(root, base, rootColor);
    return SafeSvgDocument(
      minX: x,
      minY: y,
      width: w,
      height: h,
      fitMinX: x,
      fitMinY: y,
      fitWidth: w,
      fitHeight: h,
      nodes: [SafeSvgGroup(style: base, transforms: const [], children: nodes)],
      markers: markers,
    );
  }

  String? marker(String raw) {
    if (raw.isEmpty || raw == 'none') return null;
    return RegExp(r'^url\(#([\w-]+)\)$').firstMatch(raw)?[1] ??
        raw.replaceFirst(RegExp('^#'), '');
  }

  SafeSvgStyle style(
    FigureNode n,
    SafeSvgStyle parent,
    Color current, {
    bool inMarker = false,
  }) {
    final text = n.type == 'text' || n.type == 'label';
    final fill = n.str('fill', text ? n.str('color') : '');
    final stroke = n.str(
      'stroke',
      n.type == 'arrow' ? n.str('color', 'default') : '',
    );
    final dash = _numbers(
      n.props['strokeDasharray'],
    ).where((d) => d > 0).take(16).toList();
    Color? paint(String token, {bool fg = false}) => token == 'currentColor'
        ? current
        : _color(context, token, foreground: fg);
    final openPath = n.type == 'polyline' ||
        n.type == 'path' &&
            !inMarker &&
            !RegExp(r'[Zz]\s*$').hasMatch(n.str('d'));
    final unfilled = openPath && fill.isEmpty && parent.fill == null;
    final neutralShape =
        const {'rect', 'ellipse', 'circle', 'polygon'}.contains(n.type) &&
            !inMarker &&
            fill.isEmpty &&
            parent.fill == null &&
            !parent.fillNone;
    final autoStroke = (n.type == 'line' || unfilled) &&
        stroke.isEmpty &&
        !parent.strokeNone &&
        parent.stroke == null;
    final fontWeight = switch (n.str('fontWeight')) {
      'bold' => 700,
      'semibold' => 600,
      'normal' => 400,
      _ => n.dim('fontWeight')?.toInt(),
    };
    return SafeSvgStyle(
      fill:
          neutralShape ? current.withValues(alpha: .12) : paint(fill, fg: text),
      fillNone: fill == 'none' || unfilled,
      stroke: autoStroke ? current : paint(stroke, fg: true),
      strokeNone: stroke == 'none',
      fillContextStroke: fill == 'context-stroke',
      strokeContextStroke: stroke == 'context-stroke',
      strokeWidth:
          n.dim('strokeWidth')?.clamp(0, 64) ?? (n.type == 'arrow' ? 2 : null),
      strokeDasharray: dash.isEmpty ? null : dash,
      strokeLinecap:
          n.props['strokeLinecap'] is String ? n.str('strokeLinecap') : null,
      strokeLinejoin:
          n.props['strokeLinejoin'] is String ? n.str('strokeLinejoin') : null,
      opacity: n.number('opacity', 1).clamp(0, 1),
      fillOpacity: n.number('fillOpacity', 1).clamp(0, 1),
      strokeOpacity: n.number('strokeOpacity', 1).clamp(0, 1),
      fontSize: n.dim('fontSize')?.clamp(1, 120),
      fontWeight: fontWeight,
      textAnchor: n.props['textAnchor'] is String ? n.str('textAnchor') : null,
      dominantBaseline: n.props['dominantBaseline'] is String
          ? n.str('dominantBaseline')
          : text &&
                  !n.props.containsKey('y') &&
                  !n.props.containsKey('at') &&
                  parent.dominantBaseline == null &&
                  n.props.containsKey('x')
              ? 'hanging'
              : null,
      markerEnd: inMarker
          ? null
          : n.type == 'arrow'
              ? marker(n.str('markerEnd', 'arrow'))
              : n.props.containsKey('markerEnd')
                  ? marker(n.str('markerEnd'))
                  : parent.markerEnd,
      markerStart: inMarker
          ? null
          : n.props.containsKey('markerStart')
              ? marker(n.str('markerStart'))
              : parent.markerStart,
    ).inheritFrom(parent);
  }

  List<SafeSvgNode> children(
    FigureNode parent,
    SafeSvgStyle inherited,
    Color current, {
    bool inMarker = false,
  }) {
    final out = <SafeSvgNode>[];
    for (final n in parent.children) {
      final color =
          _color(context, n.props['color'], foreground: true) ?? current;
      final s = style(n, inherited, color, inMarker: inMarker);
      final raw = n.str('transform');
      final transforms = raw.length > 256
          ? const <SafeSvgTransform>[]
          : parseSafeSvgTransforms(raw) ?? const <SafeSvgTransform>[];
      final x = n.number('x'), y = n.number('y');
      switch (n.type) {
        case 'defs':
          if (!inMarker) children(n, s, color);
        case 'marker':
          final id = n.str('id');
          if (inMarker || id.isEmpty || markers.length > 32) continue;
          final (mx, my, w, h) = view(n, 10, 10);
          markers[id] = SafeSvgMarker(
            id: id,
            minX: mx,
            minY: my,
            viewWidth: w,
            viewHeight: h,
            refX: n.number('refX', w),
            refY: n.number('refY', h / 2),
            markerWidth: n.number('markerWidth', 5).clamp(1, 40),
            markerHeight: n.number('markerHeight', 5).clamp(1, 40),
            orient: n.str('orient') == 'auto-start-reverse'
                ? 'auto-start-reverse'
                : _number(n.props['orient'])?.toString() ?? 'auto',
            nodes: children(n, s, color, inMarker: true),
          );
        case 'g':
          out.add(
            SafeSvgGroup(
              style: s,
              transforms: transforms,
              children: children(n, s, color, inMarker: inMarker),
            ),
          );
        case 'rect':
          out.add(
            SafeSvgRect(
              style: s,
              transforms: transforms,
              x: x,
              y: y,
              width: n.dim('width') ?? 8,
              height: n.dim('height') ?? 8,
              rx: n.dim('rx') ?? n.dim('ry') ?? 0,
              ry: n.dim('ry') ?? n.dim('rx') ?? 0,
            ),
          );
        case 'circle':
          out.add(
            SafeSvgCircle(
              style: s,
              transforms: transforms,
              cx: n.number('cx'),
              cy: n.number('cy'),
              r: n.dim('r') ?? 0,
            ),
          );
        case 'ellipse':
          out.add(
            SafeSvgEllipse(
              style: s,
              transforms: transforms,
              cx: n.number('cx'),
              cy: n.number('cy'),
              rx: n.dim('rx') ?? 0,
              ry: n.dim('ry') ?? 0,
            ),
          );
        case 'line':
        case 'arrow':
          final from = _numbers(n.props['from']), to = _numbers(n.props['to']);
          final x1 = from.firstOrNull ?? n.number('x1'),
              y1 = from.elementAtOrNull(1) ?? n.number('y1');
          out.add(
            SafeSvgLine(
              style: s,
              transforms: transforms,
              x1: x1,
              y1: y1,
              x2: to.firstOrNull ?? n.number('x2'),
              y2: to.elementAtOrNull(1) ?? n.number('y2'),
            ),
          );
          if (n.type == 'arrow' && n.str('label').isNotEmpty) {
            final label = SafeSvgStyle(
              fill: color,
              textAnchor: s.textAnchor ?? 'middle',
              fontSize: s.fontSize ?? 13,
              opacity: s.opacity,
              fontWeight: s.fontWeight,
              dominantBaseline: s.dominantBaseline,
            );
            out.add(
              SafeSvgText(
                style: label,
                transforms: transforms,
                x: n.number('x', x1),
                y: n.number('y', y1 - 7),
                spans: [
                  SafeSvgTspan(
                    text: n.str('label'),
                    style: label,
                    dx: n.number('dx'),
                    dy: n.number('dy'),
                  ),
                ],
              ),
            );
          }
        case 'polygon':
        case 'polyline':
          final p = _numbers(n.props['points']);
          if (p.length >= 4) {
            out.add(
              SafeSvgPoly(
                style: s,
                transforms: transforms,
                points: [
                  for (var i = 0; i + 1 < p.length; i += 2) (p[i], p[i + 1]),
                ],
                closed: n.type == 'polygon',
              ),
            );
          }
        case 'path':
          final d = n.str('d');
          if (d.isEmpty) continue;
          pathBudget -= d.length;
          if (pathBudget < 0) throw const FormatException('SVG 路径超限');
          out.add(SafeSvgPath(style: s, transforms: transforms, d: d));
        case 'text':
        case 'label':
          if (s.fillNone) continue;
          final at = _numbers(n.props['at']);
          out.add(
            SafeSvgText(
              style: s,
              transforms: transforms,
              x: at.firstOrNull ?? x,
              y: at.elementAtOrNull(1) ?? y,
              spans: [
                SafeSvgTspan(
                  text: n.str('text', n.content),
                  style: s,
                  dx: n.number('dx'),
                  dy: n.number('dy'),
                ),
              ],
            ),
          );
        default:
          throw const FormatException('无效图元');
      }
    }
    return out;
  }
}
