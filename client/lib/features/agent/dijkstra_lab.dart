/// 一轮只确定一个点。保存松弛前的距离，用于解释“为什么改走这条路”。
class DijkstraFrame {
  DijkstraFrame._({
    required this.node,
    required this.settled,
    required this.distance,
    required this.before,
    required this.via,
    required this.improved,
    required this.candidates,
    required this.prediction,
  });

  final String node;
  final Set<String> settled;
  final Map<String, int?> distance;
  final Map<String, int?> before;
  final Map<String, String> via;
  final List<String> improved;
  final Set<String> candidates;
  final String? prediction;

  bool? get correct =>
      prediction == null ? null : candidates.contains(prediction);

  List<String> pathTo(String target) {
    if (distance[target] == null) return const [];
    final path = <String>[target];
    while (via.containsKey(path.last)) {
      path.add(via[path.last]!);
    }
    return path.reversed.toList();
  }
}

/// 使用连通的无向图。开始时已经从 A 更新了邻居，第一次预测就有两个候选点。
class DijkstraLab {
  static const nodes = ['A', 'B', 'C', 'D', 'E', 'F'];
  static const edges = ['AB', 'AC', 'BC', 'BD', 'CD', 'CE', 'DE', 'DF', 'EF'];
  static const _initial = {
    'AB': 6,
    'AC': 2,
    'BC': 1,
    'BD': 3,
    'CD': 7,
    'CE': 5,
    'DE': 2,
    'DF': 3,
    'EF': 5,
  };

  Map<String, int> _weights = _initial;
  final _history = <DijkstraFrame>[];
  String? _guess;

  DijkstraLab() {
    restart();
  }

  Map<String, int> get weights => _weights;
  DijkstraFrame get frame => _history.last;
  int get step => _history.length;
  bool get done => step == nodes.length;
  String? get guess => _guess;

  void setWeight(String edge, int value) {
    if (!_initial.containsKey(edge)) throw ArgumentError.value(edge, 'edge');
    RangeError.checkValueInInterval(value, 0, 12, 'value');
    if (_weights[edge] == value) return;
    _weights = Map.unmodifiable({..._weights, edge: value});
    restart();
  }

  void restart() {
    _history.clear();
    _guess = null;
    advance();
  }

  void reset() {
    _weights = _initial;
    restart();
  }

  void predict(String node) {
    if (!nodes.contains(node) || frame.settled.contains(node)) return;
    _guess = _guess == node ? null : node;
  }

  void back() {
    if (step > 1) _history.removeLast();
    _guess = null;
  }

  void advance() {
    if (done) return;
    final previous = _history.isEmpty ? null : frame;
    final before = previous?.distance ??
        Map<String, int?>.unmodifiable({
          for (final v in nodes) v: v == 'A' ? 0 : null,
        });
    final settled = <String>{...?previous?.settled};
    final reachable =
        nodes.where((v) => !settled.contains(v) && before[v] != null);
    final best =
        reachable.map((v) => before[v]!).reduce((a, b) => a < b ? a : b);
    final candidates = reachable.where((v) => before[v] == best).toSet();
    // 多个点同为最小值时，沿用户猜对的分支继续，这样判定与图中的动作一致。
    final node = candidates.contains(_guess) ? _guess! : candidates.first;
    settled.add(node);

    final distance = Map<String, int?>.of(before);
    final via = <String, String>{...?previous?.via};
    final improved = <String>[];
    for (final edge in edges) {
      if (!edge.contains(node)) continue;
      final other = edge[0] == node ? edge[1] : edge[0];
      if (settled.contains(other)) continue;
      final next = best + _weights[edge]!;
      final old = before[other];
      if (old == null || next < old) {
        distance[other] = next;
        via[other] = node;
        improved.add(other);
      }
    }

    _history.add(DijkstraFrame._(
      node: node,
      settled: Set.unmodifiable(settled),
      distance: Map.unmodifiable(distance),
      before: before,
      via: Map.unmodifiable(via),
      improved: List.unmodifiable(improved),
      candidates: Set.unmodifiable(candidates),
      prediction: _guess,
    ));
    _guess = null;
  }
}
