part of '../course_schedule_provider.dart';

extension _ScheduleRestore on _ScheduleState {
  void _commitSemesterStart(ScheduleTermSnapshot? snapshot) {
    final start = snapshot?.semesterStart;
    _currentTerm = currentTerm.copyWith(
      clearStartDate: start == null,
      startDate:
          start == null ? null : DateTime(start.year, start.month, start.day),
    );
  }

  void _restoreArchiveList(ScheduleTermSnapshot? snapshot) {
    _archives = (snapshot?.archives ?? const <ScheduleArchiveSnapshot>[])
        .map(
          (archive) => CourseArchive(
            id: archive.id,
            name: archive.name,
            createdAt: archive.createdAt.toLocal(),
            courseCount: archive.courseCount,
          ),
        )
        .toList();
  }

  /// 本地学期目录使用 year_semester，学校导入使用 provider_*。
  /// 快照已按当前账号、来源和 year/semester 校验，恢复时沿用其中唯一的
  /// 学校学期 ID，避免把同一学期的课程和调课规则误当成跨学期数据。
  _ScheduleOperationContext _restoreCachedTermIdentity(
    _ScheduleOperationContext operation,
    ScheduleTermSnapshot? snapshot,
  ) {
    final localTermId = '${operation.year}_${operation.semester}';
    if (snapshot == null || operation.term.id != localTermId) return operation;
    final termIds = <String>{};
    for (final course in [
      ...snapshot.baseCourses,
      ...snapshot.manualCourses,
      ...snapshot.courses,
    ]) {
      final key = course['course_key']?.toString().split(':');
      if (key != null &&
          key.length >= 3 &&
          (key[0] == 'edu' || key[0] == 'manual')) {
        termIds.add(key[1]);
      }
    }
    if (termIds.length != 1 ||
        !RegExp(r'^provider_[a-f0-9]{64}$').hasMatch(termIds.single)) {
      return operation;
    }
    // 开学日期可能已由同一快照恢复，沿用最新学期对象保留这些字段。
    final term = currentTerm.copyWith(id: termIds.single);
    _currentTerm = term;
    return _captureOperationContext(term)!;
  }

  /// 用固定操作上下文的学期提交来源模型。
  ///
  /// [termId] 必须来自发起该次操作的学期，不能用 await 之后可能已经变化的
  /// [_currentTerm]——否则切学期过程中读到的来源快照会被当成新学期数据。
  bool _restoreSourceModels(
    ScheduleTermSnapshot? snapshot, {
    String? termId,
  }) {
    final base = snapshot?.baseCourses ?? const <Map<String, dynamic>>[];
    final manual = snapshot?.manualCourses ?? const <Map<String, dynamic>>[];
    if (snapshot?.sourceSnapshotPresent == true) {
      final currentTermId = termId ?? currentTerm.id;
      final filteredBase = base
          .map(CourseBlock.fromJson)
          .where((b) =>
              b.courseKey == null ||
              !b.courseKey!.contains(':') ||
              b.courseKey!.split(':')[1] == currentTermId)
          .toList(growable: false);
      final filteredManual = manual
          .map(CourseBlock.fromJson)
          .where((b) =>
              b.courseKey == null ||
              !b.courseKey!.contains(':') ||
              b.courseKey!.split(':')[1] == currentTermId)
          .toList(growable: false);

      // 已保存的展示课表非空，而原始快照无法匹配当前学期时，不能把
      // 空解析结果当作成功恢复再覆盖磁盘。保留展示并禁止编辑，等待重同步。
      if (snapshot!.courses.isNotEmpty &&
          filteredBase.isEmpty &&
          filteredManual.isEmpty) {
        _baseSchedule = [];
        _manualCourses = [];
        _sourceTrustKnown = true;
        _legacyCacheRequiresResync = true;
        return false;
      }

      final restoredBase = _convertToCourses(
        filteredBase,
        currentTermId,
      );

      final restoredManual = _convertToCourses(filteredManual, currentTermId,
          source: CourseSource.manual);

      _baseSchedule = restoredBase;
      _manualCourses = restoredManual;
      _sourceTrustKnown = true;
      _legacyCacheRequiresResync = false;
      return true;
    }
    _baseSchedule = [];
    _manualCourses = [];
    _sourceTrustKnown = true;
    _legacyCacheRequiresResync = true;
    return false;
  }
}
