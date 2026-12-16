import 'dart:math';

/// 为一次用户确认动作生成短期幂等键。
///
/// 业务层应在一次动作的重试生命周期内复用返回值；不要为每次网络重试
/// 重新生成键，否则服务端无法判断“响应丢失后的同一次提交”。
String newIdempotencyKey([String prefix = 'action']) {
  final random = Random.secure();
  final bytes = List<int>.generate(16, (_) => random.nextInt(256));
  String hex(int value) => value.toRadixString(16).padLeft(2, '0');
  final suffix = bytes.map(hex).join();
  return '${prefix.trim().isEmpty ? 'action' : prefix.trim()}-$suffix';
}

/// 请求无回执、键冲突和权限变化都不能证明上次操作没有落库。
enum IdempotencyOutcome { none, inProgress, needsReview }

IdempotencyOutcome idempotencyOutcomeFor(String? code) {
  return switch (code) {
    'idempotency_request_in_progress' => IdempotencyOutcome.inProgress,
    'idempotency_key_reused' ||
    'idempotency_legacy_conflict' ||
    'idempotency_request_failed' ||
    'idempotency_request_expired' ||
    'idempotency_result_unavailable' ||
    'idempotency_replay_forbidden' =>
      IdempotencyOutcome.needsReview,
    _ => IdempotencyOutcome.none,
  };
}

String idempotencyUserMessage(String? code, String fallback) {
  return switch (idempotencyOutcomeFor(code)) {
    IdempotencyOutcome.needsReview => '请先刷新并核对上次提交的结果，避免重复提交',
    IdempotencyOutcome.inProgress => '上一次提交还在处理，请稍候',
    IdempotencyOutcome.none => fallback,
  };
}

/// 决定本次提交用哪把幂等键。
///
/// [pendingFingerprint] / [pendingKey] 是上一次**未确认送达**的请求身份。
/// 指纹一致才是"原样重试"——复用原键，服务端才能把响应丢失后的重试认成同一次操作；
/// 任何字段变化都算新的一次操作，换新键，否则服务端会按不同请求体拒绝。
///
/// 注意不能反过来规定"每次重试都生成新键"：那只是把幂等冲突换成重复创建。
String resolveIdempotencyKey({
  required String fingerprint,
  String? pendingFingerprint,
  String? pendingKey,
}) {
  if (pendingKey != null && pendingFingerprint == fingerprint) return pendingKey;
  return newIdempotencyKey();
}
