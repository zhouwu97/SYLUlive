import 'schedule_override.dart';

/// 调课规则的影响周次与另一条生效规则重叠。
class ScheduleOverrideOverlapException implements Exception {
  final String message;
  final Set<int> overlappingWeeks;
  final ScheduleOverride existingOverride;

  const ScheduleOverrideOverlapException({
    required this.message,
    required this.overlappingWeeks,
    required this.existingOverride,
  });

  @override
  String toString() => 'ScheduleOverrideOverlapException: $message';
}

/// 校验规则是否与已有活跃规则在 affectedWeeks 上相交（Section 11 强约束）
void validateNoOverlappingOverrides({
  required ScheduleOverride candidate,
  required List<ScheduleOverride> existingList,
  String? editingOverrideId,
}) {
  if (!candidate.isActive) return;

  for (final existing in existingList) {
    if (editingOverrideId != null && existing.id == editingOverrideId) {
      continue;
    }
    if (existing.id == candidate.id) continue;
    if (!existing.isActive || !candidate.type.conflictsWith(existing.type)) {
      continue;
    }

    // 必须是同一个 courseKey 与 meetingKey
    if (existing.courseKey == candidate.courseKey &&
        existing.meetingKey == candidate.meetingKey) {
      final overlap =
          existing.affectedWeeks.intersection(candidate.affectedWeeks);
      if (overlap.isNotEmpty) {
        final sortedOverlap = overlap.toList()..sort();
        throw ScheduleOverrideOverlapException(
          message:
              '第${sortedOverlap.first}-${sortedOverlap.last}周已有本地调整，禁止重复添加',
          overlappingWeeks: overlap,
          existingOverride: existing,
        );
      }
    }
  }
}
