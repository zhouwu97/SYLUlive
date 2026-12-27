import 'dart:async';
import 'dart:math' as math;
import 'ai_endpoint.dart';
import 'token_usage.dart';

/// 费用使用用户填写的同一货币，每百万 Token 单价。只估计模型部分。
class TaskLimits {
  const TaskLimits({
    this.input = 0,
    this.output = 0,
    this.inputPrice = 0,
    this.outputPrice = 0,
    this.cost = 0,
    this.window = 0,
    this.recovery = false,
  });
  final int input, output, window;
  final double inputPrice, outputPrice, cost;
  final bool recovery;
  bool get capped => cost > 0 || output > 0;
  factory TaskLimits.read(Object? raw) {
    if (raw is! Map) return const TaskLimits();
    num number(String k) {
      final n = raw[k];
      return n is num && n.isFinite && n >= 0 && n <= 100000000 ? n : 0;
    }

    return TaskLimits(
      input: number('input').toInt(),
      output: number('output').toInt(),
      inputPrice: number('inputPrice').toDouble(),
      outputPrice: number('outputPrice').toDouble(),
      cost: number('cost').toDouble(),
      window: number('window').toInt(),
      recovery: raw['recovery'] == true,
    );
  }
  Map<String, dynamic> toJson() => {
    'input': input,
    'output': output,
    'window': window,
    'cost': cost,
    'inputPrice': inputPrice,
    'outputPrice': outputPrice,
    'recovery': recovery,
  };
}

/// 每次发送创建一个预算。兼容重试、辅助请求及从安全断点继续时沿用同一账本。
class AgentBudget {
  AgentBudget({
    this.observeUsage = observeTokenUsage,
    this.deadline = const Duration(minutes: 3),
    this.maxRequests = maxModels,
    this.policy = const TaskLimits(),
    Stopwatch? stopwatch,
  }) : _elapsed = (stopwatch ?? Stopwatch())..start();
  static const maxModels = 9, maxTools = 24;
  final Duration deadline;
  final int maxRequests;
  final TaskLimits policy;
  final bool observeUsage;
  // counts 会随消息写盘，snapshot 会进恢复点。观测仅覆盖本次进程实际发出的请求。
  final _requests = <Map<String, int>>[];
  List<Map<String, int>> get requestUsage => [
    for (final row in _requests) Map.unmodifiable(row),
  ];
  Map<String, int> get usageCounts {
    if (!observeUsage) return const {};
    final sums = {
      'usageRequests': _requests.length,
      'reportedRequests': 0,
      'cacheComparableRequests': 0,
      'cacheAnomalies': 0,
    };
    for (final row in _requests) {
      row.forEach((key, value) => sums[key] = (sums[key] ?? 0) + value);
    }
    return sums;
  }

  final Stopwatch _elapsed;
  final _timers = <void Function()>{};
  int _spentMs = 0, _models = 0;
  int get remainingModels => maxRequests - _models;
  int _repairs = 0, _compatibility = 0, _supplements = 0;
  int get repairRequests => _repairs;
  bool get reportSupplemented => _supplements != 0;
  int _input = 0,
      _output = 0,
      _reportedIn = 0,
      _reportedOut = 0,
      _reportedTotal = 0;
  int? _reservedInput, _reservedOutput;
  final _tools = <String, int>{};
  final _stopped = Completer<void>();
  Future<void> get whenCancelled => _stopped.future;
  bool get _cancelled => _stopped.isCompleted;
  Duration get elapsed => _elapsed.elapsed + Duration(milliseconds: _spentMs);
  bool get expired => elapsed >= deadline;
  Duration get remaining => expired ? Duration.zero : deadline - elapsed;
  bool get active => !_cancelled && !expired;
  String? stopReason;
  void cancel({String? reason}) {
    if (_cancelled) return;
    stopReason = reason;
    _stopped.complete();
  }

  /// 停止本地等待不保证供应商取消已发出的请求。
  Future<T> wait<T>(Future<T> work) => Future.any([
    work,
    whenCancelled.then<T>(
      (_) => throw AiEndpointException.interrupted(stopReason ?? '已停止'),
    ),
  ]);

  String get timeoutMessage => '任务超时（${deadline.inSeconds} 秒），已停止后续请求';

  /// 独立调用者也有整轮截止点。整个工具循环共用，重试时不重新开始。
  Future<T> withinDeadline<T>(Future<T> Function() work) =>
      _timed(work, deadline, timeoutMessage);

  Future<T> withinTool<T>(FutureOr<T> Function() work) =>
      _timed(work, elapsed + const Duration(seconds: 30), '工具等待超时，已停止');

  // 整轮、模型与工具的计时可以嵌套。截止点都以实际运行时间为准。
  Future<T> _timed<T>(
    FutureOr<T> Function() work,
    Duration end,
    String reason,
  ) async {
    check();
    Timer? timer;
    void syncTimer() {
      timer?.cancel();
      if (_elapsed.isRunning) {
        timer = Timer(end - elapsed, () => cancel(reason: reason));
      }
    }

    _timers.add(syncTimer);
    syncTimer();
    try {
      return await wait(Future.sync(work));
    } finally {
      _timers.remove(syncTimer);
      timer?.cancel();
    }
  }

  Future<T> userWait<T>(Future<T> work) async {
    _elapsed.stop();
    for (final sync in _timers) {
      sync();
    }
    try {
      return await wait(work);
    } finally {
      if (!_cancelled) {
        _elapsed.start();
        for (final sync in _timers) {
          sync();
        }
      }
    }
  }

  void check({bool model = false}) {
    if (_cancelled) throw AiEndpointException.interrupted(stopReason ?? '已停止');
    if (expired) throw AiEndpointException.interrupted(timeoutMessage);
    if (model && _models >= maxRequests) {
      throw const AiEndpointException.interrupted('模型请求次数已达上限');
    }
  }

  int get _attempts => _tools.values.fold(0, (n, v) => n + v);
  int get remainingTools => maxTools - _attempts;
  bool toolExhausted(String name, int maximum) =>
      remainingTools <= 0 || (_tools[name] ?? 0) >= maximum;
  void tool(String name, int maximum) {
    check();
    if (toolExhausted(name, maximum)) {
      throw const AiEndpointException.interrupted('本轮工具调用已达上限');
    }
    _tools[name] = (_tools[name] ?? 0) + 1;
  }

  double _price(int i, int o) => i * policy.inputPrice + o * policy.outputPrice;
  int allocation(int input, int requested) {
    check(model: true);
    if (input < 0 ||
        requested <= 0 ||
        policy.input > 0 && _input + input > policy.input) {
      throw const AiEndpointException.interrupted('本轮输入 Token 预算不足');
    }
    var out = policy.output > 0
        ? math.min(requested, policy.output - _output)
        : requested;
    if (policy.cost > 0) {
      if (policy.inputPrice <= 0 || policy.outputPrice <= 0) {
        throw const AiEndpointException('请先配置模型单价');
      }
      out = math.min(
        out,
        ((policy.cost * 1000000 - _price(_input + input, _output)) /
                policy.outputPrice)
            .floor(),
      );
    }
    if (out < 1) throw const AiEndpointException.interrupted('本轮输出或费用预算不足');
    return out;
  }

  void model({
    int input = 4096,
    int output = 4096,
    bool repair = false,
    bool supplement = false,
    bool compatibility = false,
    bool deferObservation = false,
  }) {
    if (repair && _repairs != 0) throw const AiEndpointException('本轮已发起修订');
    if (supplement && reportSupplemented) {
      throw const AiEndpointException('本轮已发起报告补充');
    }
    if (allocation(input, output) < output) {
      throw const AiEndpointException.interrupted('本轮模型预算不足');
    }
    _models++;
    if (repair) _repairs++;
    if (supplement) _supplements++;
    if (compatibility) _compatibility++;
    _input += input;
    _output += output;
    _reservedInput = input;
    _reservedOutput = output;
    if (!deferObservation) sent();
  }

  /// 主请求需先预留并写检查点，到实际写出时才计入观测分母。
  void sent() {
    if (observeUsage) _requests.add({'estimatedInputTokens': _reservedInput!});
  }

  void observe(TokenUsage? report) {
    if (!observeUsage ||
        report == null ||
        !active ||
        _reservedInput == null ||
        _requests.isEmpty ||
        _requests.last.containsKey('reportedRequests')) {
      return;
    }
    _requests.last.addAll(report.counts);
  }

  /// 只在供应商返回拆分用量时结算预留。失败或没有计量的调用保留预估。
  void usage(int input, int output) {
    if (_reservedInput == null || input < 0 || output < 0 || !active) return;
    if (observeUsage) observe(TokenUsage(input: input, output: output));
    _input += input - _reservedInput!;
    _output += output - _reservedOutput!;
    _reportedIn += input;
    _reportedOut += output;
    _reportedTotal += input + output;
    _reservedInput = _reservedOutput = null;
  }

  void totalUsage(int? total) {
    if (total == null || total < 0 || _reservedInput == null || !active) return;
    if (observeUsage) observe(TokenUsage(total: total));
    _reportedTotal += total;
    _reservedInput = _reservedOutput = null;
  }

  Map<String, int> get counts => {
    'modelRequests': _models,
    if (_repairs > 0) 'repairRequests': _repairs,
    if (reportSupplemented) 'reportSupplements': _supplements,
    if (_compatibility > 0) 'compatibilityRetries': _compatibility,
    if (_attempts > 0) 'toolAttempts': _attempts,
    if (_reportedIn + _reportedOut > 0) ...{
      'inputTokens': _reportedIn,
      'outputTokens': _reportedOut,
    },
    if (_reportedTotal > 0) 'reportedTokens': _reportedTotal,
    if (policy.cost > 0) 'estimatedMicros': _price(_input, _output).ceil(),
  };

  Map<String, dynamic> get snapshot => {
    ...counts,
    'spentMs': elapsed.inMilliseconds,
    'tools': {..._tools},
    'input': _input,
    'output': _output,
  };
  factory AgentBudget.restore(Map raw, TaskLimits policy) {
    int read(String key) {
      final value = raw[key] ?? 0;
      if (value is! int || value < 0 || value > 1000000000) {
        throw const FormatException('无效任务计量');
      }
      return value;
    }

    final b = AgentBudget(policy: policy)
      .._models = read('modelRequests')
      .._repairs = read('repairRequests')
      .._supplements = read('reportSupplements')
      .._compatibility = read('compatibilityRetries')
      .._spentMs = read('spentMs')
      .._input = read('input')
      .._output = read('output')
      .._reportedIn = read('inputTokens')
      .._reportedOut = read('outputTokens')
      .._reportedTotal = read('reportedTokens');
    for (final entry in (raw['tools'] as Map).entries) {
      if (entry.value is! int || entry.value < 0 || entry.value > maxTools) {
        throw const FormatException('无效工具计量');
      }
      b._tools[entry.key as String] = entry.value as int;
    }
    if (b._attempts != read('toolAttempts')) {
      throw const FormatException('工具记录不完整');
    }
    b.check(model: true);
    return b;
  }
}
