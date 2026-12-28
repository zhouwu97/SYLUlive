import 'dart:convert';

/// 模型只描述有限的状态序列。渲染器不执行代码，也不根据标题猜学习意图。
class TraceLesson {
  const TraceLesson._(this.title, this.kind, this.parameter, this.cases);

  final String title, kind, parameter;
  final List<TraceCase> cases;

  static const guide = r'''
根据用户意图和材料决定如何讲。需要逐步演示、预测下一步或对比参数时，可用独立的 trace 围栏讲任意主题。不按名称套用示例。只问概念正常回答。尊重用户提供的数据，信息不足先问，测验揭晓前不要在正文、问题或选项标记里透露结果。
需要通解时，先用最小规模和边界情况独立检验关键结论，发现反例就修正。说明结论为何普遍成立，区分可行方案与最优解。
```trace
{"title":"相邻两项求和","kind":"array","cases":[{"name":"示例","initial":["2","3","1"],"steps":[{"ask":"前两项之和？","choices":["4","5"],"answer":1,"values":["2","3","1"],"active":[0,1],"why":"2 + 3 = 5。"},{"values":["2","3","1"],"active":[1,2],"why":"向右移一格，3 + 1 = 4。"}]}]}
```
围栏只含 JSON，所有下标从 0 起。kind 按内容选 array 序列、table 表格或 graph 图。每个 case 有 name、initial 和 steps。initial 为一维短文本数组，可配等长 labels。table 另填 cols（1~8 列，按行铺满，最多 64 格）。graph 用 labels 标明不同顶点（最多 10 个），edges 如 [[0,1,"3"],[1,2,""]]，有向图加 directed:true。array 最多 24 格。
每步给完整等长的新 values 和解释 why，可用 active 标记格或点、links 标记边，均为下标数组。预测同时给 ask、2~6 个不同 choices 和正确下标 answer，并列可答任一项时用下标数组。需要调参数时在顶层给 parameter 名称，给至少两个不同输入的 cases，用 name 表示参数值，各自从头推演。每次选关键的 2~8 步，先验算，禁止脚本和外链。
''';

  static TraceLesson? parse(String source) {
    if (source.length > 32768) return null;
    try {
      final root = jsonDecode(source);
      if (root is! Map<String, dynamic>) return null;
      // 单组推演有时直接给出 initial 和 steps。其余字段仍交给同一个严格解析器。
      const meta = {'title', 'kind', 'parameter', 'cols'};
      final List<dynamic> rows;
      if (root.containsKey('cases')) {
        _fields(root, const {...meta, 'cases'});
        rows = _list(root['cases'], 1, 8);
      } else {
        final single = Map<String, dynamic>.of(root)
          ..removeWhere((key, _) => meta.contains(key));
        rows = [single];
      }
      final kind = _text(root['kind'], 8);
      if (!const {'array', 'table', 'graph'}.contains(kind)) return null;
      // 多组表格可以共享列数，不能让冲突的列数悄悄改变单元格的位置。
      final columns = root['cols'];
      if (root.containsKey('cols') && (kind != 'table' || columns is! int)) {
        return null;
      }
      final cases = [
        for (final item in rows) TraceCase._parse(item, kind, columns),
      ];
      if (cases.map((c) => c.name).toSet().length != cases.length ||
          cases.expand((c) => c.steps).length > 80) {
        return null;
      }
      return TraceLesson._(
        _text(root['title'], 80),
        kind,
        _text(root['parameter'] ?? '输入', 36),
        List.unmodifiable(cases),
      );
    } on FormatException {
      return null;
    }
  }
}

class TraceCase {
  const TraceCase._(this.name, this.initial, this.labels, this.cols, this.edges,
      this.directed, this.steps);

  final String name;
  final List<String> initial, labels;
  final int cols;
  final List<TraceEdge> edges;
  final bool directed;
  final List<TraceStep> steps;

  static TraceCase _parse(Object? item, String kind, Object? columns) {
    final graph = kind == 'graph';
    final table = kind == 'table';
    final row = _fields(item, {
      'name',
      'initial',
      'labels',
      'steps',
      if (table) 'cols',
      if (graph) ...['edges', 'directed'],
    });
    final max = graph ? 10 : (table ? 64 : 24);
    final initial = _cells(row['initial'], 1, max);
    final n = initial.length;
    if (columns != null && row.containsKey('cols') && columns != row['cols']) {
      throw const FormatException();
    }
    final cols = table ? (row['cols'] ?? columns) : n;
    if (cols is! int || cols < 1 || (table && cols > 8) || n % cols != 0) {
      throw const FormatException();
    }
    final labels = row.containsKey('labels')
        ? _cells(row['labels'], n, n)
        : List<String>.generate(n, (i) => graph ? '$i' : '', growable: false);
    if (graph && (labels.toSet().length != n || labels.contains(''))) {
      throw const FormatException();
    }
    final directed = row['directed'] ?? false;
    if (directed is! bool) throw const FormatException();
    final edges = <TraceEdge>[];
    if (graph) {
      for (final raw in _list(row['edges'], 0, 24)) {
        final link = _list(raw, 2, 3);
        final u = _index(link[0], n), v = _index(link[1], n);
        if (u == v) throw const FormatException();
        edges.add(TraceEdge._(u, v, link.length == 3 ? _cell(link[2]) : ''));
      }
    }
    final steps = <TraceStep>[];
    var previous = initial;
    for (final value in _list(row['steps'], 1, 40)) {
      final frame = TraceStep._parse(value, previous, edges.length);
      steps.add(frame);
      previous = frame.values;
    }
    final name = _cell(row['name'] ?? '示例');
    if (name.isEmpty) throw const FormatException();
    return TraceCase._(name, initial, List.unmodifiable(labels), cols,
        List.unmodifiable(edges), directed, List.unmodifiable(steps));
  }
}

class TraceEdge {
  const TraceEdge._(this.from, this.to, this.label);
  final int from, to;
  final String label;
}

class TraceStep {
  const TraceStep._(this.values, this.active, this.links, this.why, this.ask,
      this.choices, this.answers);

  final List<String> values, choices;
  final List<int> active, links, answers;
  final String ask, why;

  static TraceStep _parse(Object? item, List<String> previous, int edgeCount) {
    final row = _fields(item, const {
      'values',
      'active',
      'links',
      'why',
      'ask',
      'choices',
      'answer',
    });
    final n = previous.length;
    final values = _cells(row['values'], n, n);
    final active = row.containsKey('active')
        ? _indices(row['active'], n)
        : List<int>.unmodifiable([
            for (var i = 0; i < n; i++)
              if (previous[i] != values[i]) i,
          ]);
    final links = _indices(row['links'] ?? const [], edgeCount);
    final why = _text(row['why'], 600);
    if (!row.keys.any(const {'ask', 'choices', 'answer'}.contains)) {
      return TraceStep._(values, active, links, why, '', const [], const []);
    }
    final ask = _text(row['ask'], 300);
    final choices = _cells(row['choices'], 2, 6, limit: 120);
    final answer = row['answer'];
    final answers =
        _indices(answer is List ? answer : [answer], choices.length);
    if (answers.isEmpty ||
        choices.contains('') ||
        choices.toSet().length != choices.length) {
      throw const FormatException();
    }
    return TraceStep._(values, active, links, why, ask, choices, answers);
  }
}

/// 只保留当前输入的已揭晓记录。下一步的问题可以先看，解释和结果由 revealed 提供。
class TracePlayer {
  TracePlayer(this.lesson);

  final TraceLesson lesson;
  final _history = <int?>[];
  int _caseIndex = 0;
  int? _guess;

  int get caseIndex => _caseIndex;
  TraceCase get current => lesson.cases[caseIndex];
  int get step => _history.length;
  bool get done => step == current.steps.length;
  List<String> get values => revealed?.values ?? current.initial;
  TraceStep? get next => done ? null : current.steps[step];
  TraceStep? get revealed => step == 0 ? null : current.steps[step - 1];
  int? get guess => _guess;
  int? get prediction => step == 0 ? null : _history.last;
  bool? get correct =>
      prediction == null ? null : revealed!.answers.contains(prediction);

  void selectCase(int index) {
    if (index == caseIndex) return;
    _caseIndex = RangeError.checkValidIndex(index, lesson.cases);
    restart();
  }

  void predict(int choice) {
    final options = next?.choices;
    if (options == null || choice < 0 || choice >= options.length) return;
    _guess = _guess == choice ? null : choice;
  }

  void advance() {
    if (done) return;
    _history.add(_guess);
    _guess = null;
  }

  void back() {
    if (_history.isNotEmpty) _history.removeLast();
    _guess = null;
  }

  void restart() {
    _history.clear();
    _guess = null;
  }
}

Map<String, dynamic> _fields(Object? value, Set<String> allowed) {
  if (value is! Map<String, dynamic> || !value.keys.every(allowed.contains)) {
    throw const FormatException();
  }
  return value;
}

List<dynamic> _list(Object? value, int min, int max) {
  if (value is! List || value.length < min || value.length > max) {
    throw const FormatException();
  }
  return value;
}

String _text(Object? value, int limit, {bool blank = false}) {
  if (value is! String ||
      value.length > limit ||
      !blank && value.trim().isEmpty) {
    throw const FormatException();
  }
  return value.trim();
}

String _cell(Object? value, {int limit = 40}) {
  if (value is num && value.isFinite) return value.toString();
  return _text(value, limit, blank: true);
}

List<String> _cells(Object? value, int min, int max, {int limit = 40}) =>
    List.unmodifiable(
        _list(value, min, max).map((v) => _cell(v, limit: limit)));

int _index(Object? value, int n) {
  if (value is! int || value < 0 || value >= n) throw const FormatException();
  return value;
}

List<int> _indices(Object? value, int n) {
  final result = _list(value, 0, n).map((v) => _index(v, n)).toList();
  if (result.toSet().length != result.length) throw const FormatException();
  return List.unmodifiable(result);
}
