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

  ({List<Course> base, List<Course> manual})? _sourceModels(
      ScheduleTermSnapshot? snapshot, String termId) {
    if (snapshot == null || !snapshot.sourceSnapshotPresent) return null;
    List<CourseBlock> matching(List<Map<String, dynamic>> data) => data
        .map(CourseBlock.fromJson)
        .where((b) =>
            b.courseKey == null ||
            !b.courseKey!.contains(':') ||
            b.courseKey!.split(':')[1] == termId)
        .toList();
    final base = matching(snapshot.baseCourses);
    final manual = matching(snapshot.manualCourses);
    if (snapshot.courses.isNotEmpty && base.isEmpty && manual.isEmpty) {
      return null;
    }
    return (
      base: _convertToCourses(base, termId),
      manual: _convertToCourses(manual, termId, source: CourseSource.manual)
    );
  }
}
