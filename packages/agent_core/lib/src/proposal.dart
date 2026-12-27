import 'dart:async';

import 'session.dart';

class Proposal {
  Proposal({
    required this.type,
    required this.display,
    required this.expiresAt,
    required this.revision,
  });

  final String type;
  final Data display;
  final DateTime expiresAt;
  final int revision;

  /// 宿主在拒绝或执行结果不明时标记，避免本轮换参数再次申请同类写入。
  bool blockFurtherWrites = false;
  bool _consumed = false;
}

class ProposalRegistry {
  final _handlers =
      <
        String,
        ({int Function() revision, FutureOr<void> Function(Proposal) execute})
      >{};

  void register(
    String type, {
    required int Function() currentRevision,
    required FutureOr<void> Function(Proposal) execute,
  }) {
    if (_handlers.containsKey(type)) throw ArgumentError('提案类型已注册');
    _handlers[type] = (revision: currentRevision, execute: execute);
  }

  /// 只由宿主的确认动作调用。先消费确认，避免等待业务写入期间二次派发。
  Future<void> confirm(Proposal proposal) async {
    final handler = _handlers[proposal.type];
    if (handler == null ||
        proposal._consumed ||
        !DateTime.now().isBefore(proposal.expiresAt) ||
        handler.revision() != proposal.revision) {
      throw StateError('确认已失效');
    }
    proposal._consumed = true;
    await handler.execute(proposal);
  }
}
