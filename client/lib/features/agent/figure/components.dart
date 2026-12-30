part of 'language.dart';

/// 模板只接受本机组件及对应的属性和事件。
const _boxStyle =
    'gap padding width height size minHeight background radius border clip';
const _layout = 'align justify $_boxStyle flex';
const _type = 'value size weight color textAlign tabularNums';
const _control = 'label value bind:value onChange';
const _commonPaint =
    'color fill stroke strokeWidth fillOpacity strokeOpacity opacity strokeDasharray strokeLinecap strokeLinejoin';
const _markers = 'markerStart markerEnd';
const _paint = '$_commonPaint transform $_markers';
const _textStyle = 'fontSize fontWeight textAnchor dominantBaseline';
const _svgText = 'x y dx dy $_textStyle';
// SVG 展示属性可以使用标准拼写。只映射已有图元属性，事件和绑定不作转换。
const _svgAttributeAliases = {
  'text-anchor': 'textAnchor',
  'dominant-baseline': 'dominantBaseline',
  'font-size': 'fontSize',
  'font-weight': 'fontWeight',
  'fill-opacity': 'fillOpacity',
  'stroke-opacity': 'strokeOpacity',
  'stroke-width': 'strokeWidth',
  'stroke-linecap': 'strokeLinecap',
  'stroke-linejoin': 'strokeLinejoin',
  'stroke-dasharray': 'strokeDasharray',
  'marker-start': 'markerStart',
  'marker-end': 'markerEnd',
};
const _figures = {
  'plot': 'x y curves marks guides span',
  'plane': 'points segments vectors lengths circles angles polygons tones',
  'tiles':
      'values matrix index arcs highlight pointer from result focus pending tones',
  'network':
      'nodes edges tree directed highlight pointer from result focus pending tones',
};

final figureNames = _figures.keys.toSet();
const _svgTags = {
  'g',
  'defs',
  'marker',
  'rect',
  'circle',
  'ellipse',
  'line',
  'polyline',
  'polygon',
  'path',
  'arrow',
  'label',
  'text'
};
const _tags = {
  'card': 'title subtitle tone $_layout',
  'box': 'tone $_layout',
  'row': '$_layout wrap',
  'col': '$_layout wrap',
  'column': '$_layout wrap',
  'grid': '$_layout columns',
  'grid-item': 'icon title tone $_layout',
  'title': 'tag tone $_type',
  'caption': _type,
  'text': '$_type subtitle tag style $_paint $_svgText',
  'icon': 'name color size',
  'spacer': 'size flex',
  'divider': 'color height',
  'button': 'variant label color block disabled onClick ask',
  'list': 'marker connector gap',
  'list-item': 'marker gap title tag label current tone icon group',
  'sequence': 'actors messages',
  'math': 'value block tex',
  'slider': '$_control min max step unit marks',
  'stepper': '$_control min max step unit',
  'segmented': '$_control options',
  'checkbox': _control,
  'image': 'index alt ratio',
  'carousel': 'gap itemWidth',
  'input': '$_control type placeholder unit',
  'date': '$_control min max',
  'timer': 'label minutes seconds',
  'lab': 'kind',
  'quiz': 'items mode',
  'plan': 'tasks',
  'svg': 'viewBox width height $_paint $_svgText',
  'metric': 'label value digits unit accent color',
  'progress': 'label value max unit digits color before showMax target',
  'callout': 'title value tone inline',
  'table': 'caption columns rows',
  'chart': 'type title unit digits x y series labels data stacked height',
  'bar_chart': 'title digits unit series max labels ranked',
  'donut_chart': 'center centerLabel unit digits series percent',
  'code': 'lang source',
  ..._figures,
  'g': '$_paint $_svgText',
  'defs': '',
  'marker': 'id viewBox refX refY markerWidth markerHeight orient $_paint',
  'rect': 'x y width height rx ry $_paint',
  'circle': 'cx cy r $_paint',
  'ellipse': 'cx cy rx ry $_paint',
  'line': 'x1 x2 y1 y2 $_paint',
  'polyline': 'points $_paint',
  'polygon': 'points $_paint',
  'path': 'd $_paint',
  'arrow': 'from to x1 y1 x2 y2 label $_paint $_svgText',
  'label': 'value text at $_svgText $_paint',
};

final figureComponentProperties = {
  for (final e in _tags.entries) e.key: {'flex', ...e.value.split(' ')},
};
