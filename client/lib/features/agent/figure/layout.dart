part of 'figure_view.dart';

bool _iconOnly(FigureNode n) =>
    n.children.length == 1 && n.children.single.type == 'icon';

Widget _button(
  BuildContext context,
  FigureNode n,
  List<Widget> children,
  VoidCallback? click,
) {
  final block = n.props['block'] == true;
  final solid = !const {'outline', 'ghost'}.contains(n.str('variant'));
  final square = _iconOnly(n);
  final color = AppThemeTokens.of(context).textPrimary;
  final child = children.isEmpty
      ? Text(n.str('label', n.text), style: const TextStyle(fontSize: 14))
      : Wrap(
          spacing: 4,
          alignment: WrapAlignment.center,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: children,
        );
  return Align(
    widthFactor: 1,
    heightFactor: 1,
    alignment: Alignment.centerLeft,
    child: SizedBox(
      width: square
          ? 40
          : block
              ? double.infinity
              : null,
      height: square ? 40 : null,
      child: TextButton(
        onPressed:
            n.props['disabled'] == true || !n.events.containsKey('onClick')
                ? null
                : click,
        style: TextButton.styleFrom(
          minimumSize: const Size(40, 40),
          padding: square ? EdgeInsets.zero : null,
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          foregroundColor: solid
              ? (color.computeLuminance() < .4 ? Colors.white : Colors.black)
              : color,
          backgroundColor: solid ? color : null,
          side: solid || n.str('variant') == 'ghost'
              ? null
              : BorderSide(
                  color: n.props.containsKey('color')
                      ? color
                      : AppThemeTokens.of(context).divider,
                ),
        ),
        child: child,
      ),
    ),
  );
}

Widget? _layout(
  BuildContext context,
  FigureNode n,
  List<Widget> children,
  VoidCallback? click,
) {
  if (n.text.isNotEmpty &&
      const {
        'box',
        'card',
        'column',
        'col',
        'row',
        'grid',
        'grid-item',
        'list',
        'list-item',
      }.contains(n.type)) {
    final small = _tile(n) ||
        n.type == 'list-item' &&
            (n.str('label').isNotEmpty || n.props.containsKey('tone')) &&
            n.str('icon').isEmpty;
    children = [
      Text(
        n.text.trim(),
        style: TextStyle(
          fontSize: small ? 12.5 : 14,
          height: 1.5,
          color: small && n.str('title').isNotEmpty
              ? n.props.containsKey('tone')
                  ? figureTextColor('gray',
                      dark: AppThemeTokens.of(context).isDark)
                  : AppThemeTokens.of(context).textSecondary
              : null,
        ),
        textAlign: _tile(n) && n.str('title').isEmpty ? TextAlign.center : null,
      ),
    ];
  }
  switch (n.type) {
    case 'box':
    case 'card':
    case 'column':
    case 'col':
    case 'row':
    case 'grid':
    case 'grid-item':
      return _box(context, n, children);
    case 'title':
    case 'text':
    case 'caption':
    case '#text':
      return _text(context, n, children);
    case 'button':
      return _button(context, n, children, click);
    case 'spacer':
      return SizedBox.square(dimension: n.dim('size') ?? 0);
    case 'divider':
      return Divider(
        height: n.dim('height') ?? 1,
        thickness: .75,
        color: _color(context, n.props['color']) ??
            AppThemeTokens.of(context).divider,
      );
    case 'icon':
      return _icon(
        n.str('name'),
        _color(context, n.props['color'], foreground: true) ??
            IconTheme.of(context).color ??
            AppThemeTokens.of(context).textPrimary,
        n.number('size', 18).clamp(8, 96),
      );
    case 'list':
      return _list(context, n, children);
    case 'sequence':
      return _sequence(context, n);
    case 'list-item':
      return _listItem(context, n, children);
    default:
      return null;
  }
}
