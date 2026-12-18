/// 每个数据集的最终处理状态。使用旧缓存表示本次没有刷新成功，但已有数据未被删除。
enum PersonalSyncItemStatus {
  success,
  failed,
  skipped,
  usingOldCache,
  permissionDenied,
}

class PersonalSyncItemResult {
  const PersonalSyncItemResult({
    required this.status,
    this.isPartial = false,
    this.message,
  });

  final PersonalSyncItemStatus status;
  final bool isPartial;
  final String? message;
}
