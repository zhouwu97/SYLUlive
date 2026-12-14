part of '../course_schedule_provider.dart';

mixin _ScheduleAdjustments on _ScheduleState {
  Meeting _requireSourceMeeting({
    required String courseKey,
    required String meetingKey,
    required Set<int> affectedWeeks,
    String? sourceSnapshotHash,
  }) {
    final source = _visibleBaseSchedule
        .where((c) => c.courseKey == courseKey)
        .expand((c) => c.meetings)
        .where((m) => m.meetingKey == meetingKey)
        .firstOrNull;
    if (source == null) throw StateError('无法定位原始课程，请重新同步课表');
    if (sourceSnapshotHash?.isNotEmpty == true &&
        source.computeSnapshotHash() != sourceSnapshotHash) {
      throw StateError('原始课程已更新，请重新打开课程后调整');
    }
    final sourceWeeks = source.weeks.isEmpty
        ? List.generate(currentTerm.maxWeek, (i) => i + 1).toSet()
        : source.weeks;
    if (affectedWeeks.isEmpty || !sourceWeeks.containsAll(affectedWeeks)) {
      throw StateError('所选原周次中存在不上课的周次，请重新选择');
    }
    return source;
  }

  /// 创建或更新时间调整规则 (Section 18 - 20)
  ScheduleConflictCheckResult previewReschedule({
    required String courseKey,
    required String meetingKey,
    required Set<int> affectedWeeks,
    required int toWeekday,
    required int toStartSection,
    required int toEndSection,
    int weekOffset = 0,
    String? overrideId,
    String? sourceSnapshotHash,
  }) {
    _requireSourceMeeting(
        courseKey: courseKey,
        meetingKey: meetingKey,
        affectedWeeks: affectedWeeks,
        sourceSnapshotHash: sourceSnapshotHash);
    final targetWeeks = affectedWeeks.map((w) => w + weekOffset).toSet();
    if (targetWeeks.any((w) => w < 1 || w > currentTerm.maxWeek)) {
      throw StateError('目标周次超出本学期范围');
    }
    if (toWeekday < 1 ||
        toWeekday > 7 ||
        toStartSection < 1 ||
        toEndSection < toStartSection) {
      throw StateError('目标上课时间无效');
    }
    // 编辑时先撤销旧规则再预览，避免遗漏被旧规则移走的原周次。
    final before = _scheduleResolver.resolve(
      baseSchedule: _visibleBaseSchedule,
      overrides: _overrides.where((o) => o.id != overrideId).toList(),
      manualCourses: _manualCourses,
      semesterId: currentTerm.id,
      totalTeachingWeeks: currentTerm.maxWeek,
    );
    return _conflictService.check(
      currentResolved: before,
      targetCourseKey: courseKey,
      targetMeetingKey: meetingKey,
      targetWeekday: toWeekday,
      targetStartSection: toStartSection,
      targetEndSection: toEndSection,
      targetWeeks: targetWeeks,
      sourceWeeks: affectedWeeks,
    );
  }

  Future<void> _applySavedOverrides(
      CourseTerm term, String? accountId, int generation) async {
    final savedOverrides = await _overrideRepository.loadOverrides(
      semesterId: term.id,
      accountId: accountId,
    );
    _ensureMutationGeneration(generation);
    _overrides = savedOverrides;
    _syncResolvedSchedule();
    try {
      await _persistResolvedScheduleOrThrow();
    } catch (e) {
      debugPrint('调整规则已保存，更新展示快照失败: ${e.runtimeType}');
    }
    _ensureMutationGeneration(generation);
    notifyListeners();
  }

  Future<ScheduleOverride> createRescheduleOverride({
    required String courseKey,
    required String meetingKey,
    required Set<int> affectedWeeks,
    int weekOffset = 0,
    bool replaceSameCourse = false,
    required int toWeekday,
    required int toStartSection,
    required int toEndSection,
    String? toRoom,
    required String sourceSnapshotHash,
    int? fromWeekday,
    int? fromStartSection,
    int? fromEndSection,
    String? fromRoom,
    bool allowConflict = false,
    String? overrideId,
  }) async {
    final generation = _contextGeneration;
    final term = currentTerm;
    final accountId = _sourceAccountId;
    await _ensureTrustedSourceForMutation();
    _ensureMutationGeneration(generation);
    final effectiveId =
        overrideId ?? 'ov_${DateTime.now().millisecondsSinceEpoch}';
    var status = ScheduleOverrideStatus.active;

    final conflictCheck = previewReschedule(
      courseKey: courseKey,
      meetingKey: meetingKey,
      affectedWeeks: affectedWeeks,
      weekOffset: weekOffset,
      toWeekday: toWeekday,
      toStartSection: toStartSection,
      toEndSection: toEndSection,
      overrideId: overrideId,
      sourceSnapshotHash: sourceSnapshotHash,
    );
    if (conflictCheck.conflicts
        .any((c) => !replaceSameCourse || !c.canReplaceSameCourse)) {
      if (!allowConflict) {
        throw StateError('存在课程时间冲突，请确认或重新选择时间');
      }
      status = ScheduleOverrideStatus.conflicted;
    }

    final override = ScheduleOverride(
      id: effectiveId,
      semesterId: term.id,
      courseKey: courseKey,
      meetingKey: meetingKey,
      type: ScheduleOverrideType.reschedule,
      status: status,
      affectedWeeks: affectedWeeks,
      weekOffset: weekOffset,
      replaceSameCourse: replaceSameCourse,
      toWeekday: toWeekday,
      toStartSection: toStartSection,
      toEndSection: toEndSection,
      toRoom: toRoom,
      sourceSnapshotHash: sourceSnapshotHash,
      fromWeekday: fromWeekday,
      fromStartSection: fromStartSection,
      fromEndSection: fromEndSection,
      fromRoom: fromRoom,
      createdAt:
          _overrides.where((o) => o.id == effectiveId).firstOrNull?.createdAt ??
              DateTime.now(),
      updatedAt: DateTime.now(),
    );

    // 先完整解析候选课表，校验通过后才落盘。
    _scheduleResolver.resolve(
      baseSchedule: _visibleBaseSchedule,
      overrides: [..._overrides.where((o) => o.id != effectiveId), override],
      manualCourses: _manualCourses,
      semesterId: term.id,
      totalTeachingWeeks: term.maxWeek,
    );
    final persisted = await _overrideRepository.upsertOverride(
      override: override,
      accountId: accountId,
    );
    _ensureMutationGeneration(generation);
    if (!persisted) {
      throw StateError('调课规则保存失败，请稍后重试');
    }
    await _applySavedOverrides(term, accountId, generation);
    return override;
  }

  /// 停课保留教务源快照；只从当前正在编辑的调整中拆出所选原周次。
  Future<ScheduleOverride> createCancelOverride({
    required String courseKey,
    required String meetingKey,
    required Set<int> affectedWeeks,
    required String sourceSnapshotHash,
    String? overrideId,
  }) async {
    final generation = _contextGeneration;
    final term = currentTerm;
    final accountId = _sourceAccountId;
    await _ensureTrustedSourceForMutation();
    _ensureMutationGeneration(generation);
    final source = _requireSourceMeeting(
        courseKey: courseKey,
        meetingKey: meetingKey,
        affectedWeeks: affectedWeeks,
        sourceSnapshotHash: sourceSnapshotHash);
    final editing = _overrides.where((o) => o.id == overrideId).firstOrNull;
    if (overrideId != null &&
        (editing == null ||
            !editing.isActive ||
            editing.type == ScheduleOverrideType.cancel ||
            editing.courseKey != courseKey ||
            editing.meetingKey != meetingKey ||
            !editing.affectedWeeks.containsAll(affectedWeeks))) {
      throw StateError('课程安排已变化，请重新打开课程后删除');
    }
    final now = DateTime.now();
    final updated = <ScheduleOverride>[];
    for (final existing in _overrides) {
      if (!existing.isActive ||
          existing.courseKey != courseKey ||
          existing.meetingKey != meetingKey ||
          existing.affectedWeeks.intersection(affectedWeeks).isEmpty) {
        updated.add(existing);
        continue;
      }
      if (existing.id != overrideId) {
        throw StateError('所选周次已有其他本地调整，请重新打开课程后删除');
      }
      final remaining = existing.affectedWeeks.difference(affectedWeeks);
      if (remaining.isNotEmpty) {
        updated
            .add(existing.copyWith(affectedWeeks: remaining, updatedAt: now));
      }
    }
    var index = 0;
    ScheduleOverride cancel(Meeting meeting, Set<int> weeks, String snapshot,
            {ScheduleOverride? previous}) =>
        ScheduleOverride(
          id: 'ov_cancel_${now.microsecondsSinceEpoch}_${index++}',
          semesterId: term.id,
          courseKey: courseKey,
          meetingKey: meeting.meetingKey,
          type: ScheduleOverrideType.cancel,
          affectedWeeks: weeks,
          weekOffset: previous?.weekOffset ?? 0,
          toWeekday: previous?.toWeekday,
          toStartSection: previous?.toStartSection,
          toEndSection: previous?.toEndSection,
          toRoom: previous?.toRoom,
          sourceSnapshotHash: snapshot,
          fromWeekday: meeting.weekday,
          fromStartSection: meeting.startSection,
          fromEndSection: meeting.endSection,
          fromRoom: meeting.room,
          createdAt: now,
          updatedAt: now,
        );
    final cancellation =
        cancel(source, affectedWeeks, sourceSnapshotHash, previous: editing);
    updated.add(cancellation);
    // 合并显示的原安排也属于本次删除；只处理 Resolver 实际合并的未调整周次。
    if (editing?.replaceSameCourse == true) {
      final targetWeeks = editing!.targetWeeksFor(affectedWeeks);
      for (final course
          in _visibleBaseSchedule.where((c) => c.courseKey == courseKey)) {
        for (final meeting in course.meetings) {
          if (meeting.weekday != editing.toWeekday ||
              meeting.startSection != editing.toStartSection ||
              meeting.endSection != editing.toEndSection) {
            continue;
          }
          var remaining = meeting.weeks.isEmpty
              ? List.generate(term.maxWeek, (i) => i + 1).toSet()
              : meeting.weeks;
          for (final rule in _overrides.where((o) =>
              o.isActive &&
              o.courseKey == courseKey &&
              o.meetingKey == meeting.meetingKey)) {
            remaining = remaining.difference(rule.affectedWeeks);
          }
          final mergedWeeks = remaining.intersection(targetWeeks);
          if (mergedWeeks.isNotEmpty) {
            updated.add(
                cancel(meeting, mergedWeeks, meeting.computeSnapshotHash()));
          }
        }
      }
    }
    _scheduleResolver.resolve(
        baseSchedule: _visibleBaseSchedule,
        overrides: updated,
        manualCourses: _manualCourses,
        semesterId: term.id,
        totalTeachingWeeks: term.maxWeek);
    final persisted = await _overrideRepository.saveOverrides(
        semesterId: term.id, accountId: accountId, overrides: updated);
    _ensureMutationGeneration(generation);
    if (!persisted) throw StateError('删除课程保存失败，请稍后重试');
    await _applySavedOverrides(term, accountId, generation);
    return cancellation;
  }

  /// 创建或更新教室调整规则 (Section 22)
  Future<ScheduleOverride> createChangeRoomOverride({
    required String courseKey,
    required String meetingKey,
    required Set<int> affectedWeeks,
    required String toRoom,
    required String sourceSnapshotHash,
    String? fromRoom,
    String? overrideId,
  }) async {
    final generation = _contextGeneration;
    final term = currentTerm;
    final accountId = _sourceAccountId;
    await _ensureTrustedSourceForMutation();
    _ensureMutationGeneration(generation);
    final effectiveId =
        overrideId ?? 'ov_${DateTime.now().millisecondsSinceEpoch}';
    final override = ScheduleOverride(
      id: effectiveId,
      semesterId: term.id,
      courseKey: courseKey,
      meetingKey: meetingKey,
      type: ScheduleOverrideType.changeRoom,
      status: ScheduleOverrideStatus.active,
      affectedWeeks: affectedWeeks,
      toRoom: toRoom,
      sourceSnapshotHash: sourceSnapshotHash,
      fromRoom: fromRoom,
      createdAt: DateTime.now(),
      updatedAt: DateTime.now(),
    );

    final persisted = await _overrideRepository.upsertOverride(
      override: override,
      accountId: accountId,
    );
    _ensureMutationGeneration(generation);
    if (!persisted) {
      throw StateError('教室调整保存失败，请稍后重试');
    }
    await _applySavedOverrides(term, accountId, generation);
    return override;
  }

  /// 更新已有调整规则 (Section 26)
  Future<ScheduleOverride> updateExistingOverride({
    required ScheduleOverride updated,
    bool allowConflict = false,
  }) async {
    final generation = _contextGeneration;
    final term = currentTerm;
    final accountId = _sourceAccountId;
    await _ensureTrustedSourceForMutation();
    _ensureMutationGeneration(generation);
    final persisted = await _overrideRepository.upsertOverride(
      override: updated,
      accountId: accountId,
    );
    _ensureMutationGeneration(generation);
    if (!persisted) {
      throw StateError('调课规则保存失败，请稍后重试');
    }
    await _applySavedOverrides(term, accountId, generation);
    return updated;
  }

  /// 恢复教务原课 (Section 25: 删除 Override，重跑 Resolver)
  Future<void> restoreBaseMeeting(String overrideId) async {
    final generation = _contextGeneration;
    final term = currentTerm;
    final accountId = _sourceAccountId;
    await _ensureTrustedSourceForMutation();
    _ensureMutationGeneration(generation);
    final overrideIdx = _overrides.indexWhere((o) => o.id == overrideId);
    if (overrideIdx < 0) {
      throw StateError('未找到对应的调课规则');
    }
    final targetOverride = _overrides[overrideIdx];
    final hasBaseMeeting = _baseSchedule.any((c) =>
        c.courseKey == targetOverride.courseKey &&
        c.meetings.any((m) => m.meetingKey == targetOverride.meetingKey));
    if (!hasBaseMeeting && targetOverride.type != ScheduleOverrideType.cancel) {
      throw StateError('当前没有对应课程的原始教务快照，无法恢复原安排，请重新同步教务');
    }
    final persisted = await _overrideRepository.deleteOverride(
      overrideId: overrideId,
      semesterId: term.id,
      accountId: accountId,
    );
    _ensureMutationGeneration(generation);
    if (!persisted) {
      throw StateError('恢复原安排失败，请稍后重试');
    }
    await _applySavedOverrides(term, accountId, generation);
  }

  /// 重新确认变更后的课表调整 (Section 10 & 17)
  Future<void> confirmNeedsReviewOverride(String overrideId) async {
    final idx = _overrides.indexWhere((o) => o.id == overrideId);
    if (idx < 0) return;
    final current = _overrides[idx];
    final courseMatches =
        _baseSchedule.where((c) => c.courseKey == current.courseKey);
    final course = courseMatches.isNotEmpty ? courseMatches.first : null;
    final meetingMatches =
        course?.meetings.where((m) => m.meetingKey == current.meetingKey);
    final meeting = (meetingMatches != null && meetingMatches.isNotEmpty)
        ? meetingMatches.first
        : null;
    final newHash =
        meeting?.computeSnapshotHash() ?? current.sourceSnapshotHash;

    final updated = current.copyWith(
      status: ScheduleOverrideStatus.active,
      sourceSnapshotHash: newHash,
      updatedAt: DateTime.now(),
    );
    await updateExistingOverride(updated: updated);
  }
}
