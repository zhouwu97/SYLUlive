/// 只解释围栏内容。入口为 [FigureParser.parse] 和 [FigureTemplate.evaluate]。
library;

import 'dart:math' as math;
import 'dart:typed_data';
import '../lesson.dart';

part 'ast.dart';
part 'parser.dart';
part 'expressions.dart';
part 'statements.dart';
part 'runtime.dart';
part 'builtins.dart';
part 'chart_data.dart';
part 'values.dart';
part 'components.dart';
part 'icon_paths.dart';
part 'visual_properties.dart';
part 'figures.dart';
part 'curves.dart';

class FigureLangException implements Exception {
  final int line;
  final int column;
  final String message;
  const FigureLangException(this.line, this.column, this.message);

  @override
  String toString() => '第 $line 行第 $column 列：$message';
}

class FigureParser {
  FigureTemplate parse(String source) => _Parser(source).parse();

  /// 仅供尚未闭合的围栏展示。交互与存档始终用完整解析结果。
  FigureTemplate parsePrefix(String source) =>
      _Parser(source, prefix: true).parse();

  /// 借用词法作用域，避免把标题、对象字段、箭头函数参数当成工具引用。
  Set<String> unresolvedNames(String source, {Set<String>? declarations}) {
    final names = <String>{};
    try {
      _Parser(source, unresolved: names, declarations: declarations).parse();
    } on FigureLangException {
      // 保留已读过的引用。截断或不合法的模板仍由正式解析拒绝。
    }
    return names;
  }
}

class FigureTemplate {
  final _Source _source;
  final List<_Block> _body;
  final Set<String> stateNames;
  FigureTemplate._(this._source, this._body, this.stateNames);

  /// 新建一次独立求值。快照中已有的 state 不再执行初始化表达式。
  FigureResult evaluate([Map<String, Object?> state = const {}]) =>
      _Runtime(this).render(state);
}

/// 事件绑定当前快照，返回新结果，不修改旧树或调用方的 Map。
typedef FigureEvent = FigureResult Function([Object? value]);

class FigureNode {
  final String type;

  /// 源码中的结构位置，循环每层另带迭代下标，不依赖展开后的兄弟数。
  final String path;
  final Map<String, Object?> props;
  final List<FigureNode> children;

  /// 纯文本内容直接合并。混排时在 children 中按原顺序保留 #text。
  final String text;
  final Map<String, FigureEvent> events;
  FigureNode._(
      this.type, this.path, this.props, this.children, this.text, this.events);

  /// 散点先按整组拟合，再裁剪到视区。只计散点，不计曲线采样。
  String? get scatterNotice {
    if (type != 'plot') return null;
    var outside = 0;
    var trend = false;
    for (final curve in props['curves'] as List) {
      if (curve['scatter'] == null) continue;
      outside += curve['outside'] as int;
      trend |= (curve['paths'] as List).isNotEmpty;
    }
    if (outside == 0) return null;
    final note = '另有 $outside 个点在坐标范围外';
    return trend ? '$note，趋势线按全部数据计算' : note;
  }
}

class FigureResult {
  final FigureTemplate _template;
  final Map<_Declaration, _Binding> _cache;
  final Map<String, Object?> state;
  final List<FigureNode> nodes;

  FigureResult._(this._template, this._cache, this.state, this.nodes);

  /// 排除纯声明、未展开的条件/循环、空容器和只含定义的 SVG。
  bool get hasVisibleNodes {
    bool visible(FigureNode node) {
      // 高层图是叶子。求值时已经验证非空数据和裁剪后的可见性。
      if (figureNames.contains(node.type)) return true;
      if (const {'defs', 'marker', 'spacer'}.contains(node.type) ||
          node.props['opacity'] == 0) {
        return false;
      }
      if (node.text.trim().isNotEmpty) return true;
      if (const {
        '#text',
        'text',
        'caption',
        'title',
        'label',
        'math',
      }.contains(node.type)) {
        return [
              'value',
              'text',
              'tex',
            ].any((k) => (node.props[k]?.toString().trim() ?? '').isNotEmpty) ||
            node.children.any(visible);
      }
      if (node.type == 'svg' || node.type == 'g') {
        return node.children.any(visible);
      }
      if (const {
        'box',
        'row',
        'column',
        'col',
        'grid',
        'grid-item',
        'list',
        'list-item',
        'card',
      }.contains(node.type)) {
        return [
              'title',
              'subtitle',
              if (node.type == 'grid-item') 'icon',
              if (node.type == 'list-item') ...['label', 'tag'],
              'background',
              'border',
              'height',
              'size',
            ].any((k) => node.props[k] != null) ||
            node.children.any(visible);
      }
      return true;
    }

    return nodes.any(visible);
  }

  /// 保留未变更的状态及其派生数据。显式传入的键视为已变更。
  FigureResult update(Map<String, Object?> changes) =>
      _Runtime(_template, previous: this).render(changes);

  Iterable<FigureNode> get allNodes sync* {
    Iterable<FigureNode> visit(List<FigureNode> nodes) sync* {
      for (final node in nodes) {
        yield node;
        yield* visit(node.children);
      }
    }

    yield* visit(nodes);
  }
}

class FigureLineStyle {
  static const plotWidth = 2.2;

  FigureLineStyle(Map spec, double fallback)
      : width = (spec['width'] as num?)?.toDouble() ?? fallback,
        dashed = spec['dashed'] == true,
        explicit = spec.containsKey('width') || spec.containsKey('dashed');

  final double width;
  final bool dashed, explicit;

  String describe(String label) =>
      '$label，${dashed ? "虚线" : "实线"}，线宽 ${width == width.round() ? width.round() : width}';

  static String? error(Map spec) {
    final w = spec['width'];
    if (spec.containsKey('width') &&
        (w is! num || !w.isFinite || w < 1 || w > 4)) {
      return 'width 须为 1 到 4 的有限数';
    }
    if (spec.containsKey('dashed') && spec['dashed'] is! bool) {
      return 'dashed 须为布尔值';
    }
    return null;
  }
}

const Set<String> figureColors = {
  'blue',
  'teal',
  'purple',
  'orange',
  'gray',
  'green',
  'red',
};

double? figureNumber(Object? value, {bool dimension = true}) {
  final n = value is num
      ? value.toDouble()
      : value is String
          ? double.tryParse(value)
          : null;
  if (n == null || !n.isFinite) return null;
  return dimension ? n.clamp(-100000.0, 100000.0) : n;
}

extension FigureControlProperties on FigureNode {
  double number(String key, [double fallback = 0]) {
    // 像素上限只管布局，保留物理量的科学计数值。
    final quantity = (type == 'slider' || type == 'stepper') &&
        const {'min', 'max', 'step', 'value'}.contains(key);
    return figureNumber(props[key], dimension: !quantity) ?? fallback;
  }

  /// 限制离散刻度数量，避免浮点误差漏掉末档。
  (double, double, int) get controlRange {
    final min = number('min', 0);
    final max = number('max', min + 100);
    final span = max - min;
    if (!span.isFinite || span <= 0) return (min, 1.0, 0);
    final requested = number('step', 1);
    final step = (requested > 0 ? requested : 1.0).clamp(span / 100000, span);
    final ticks = span / step;
    final nearest = ticks.round();
    final reachesEnd = min + nearest * step == max ||
        (nearest * step - span).abs() <= span * 1e-14;
    final count = (reachesEnd ? nearest : ticks.floor()).clamp(1, 100000);
    if (min + step == min ||
        max - step == max ||
        !(min + count * step).isFinite) {
      return (min, 1.0, 0);
    }

    return (min, step, count);
  }
}
