part of '../course_schedule_provider.dart';

mixin _ScheduleArchives on _ScheduleState {
  /// 从持久化存储加载存档列表
  Future<void> loadArchiveList() async {
    final operation = _captureOperationContext();
    if (operation == null) return;
    final snapshot = await _loadOperationSnapshot(operation);
    if (!_isCurrentOperation(operation)) return;

    _restoreArchiveList(snapshot);

    notifyListeners();
  }

  Future<CourseArchive> saveCurrentAsArchive(String name) =>
      _saveArchive(name, _courses);

  Future<void> importArchiveFromJson(String name, String jsonStr) async {
    final List<dynamic> list = jsonDecode(jsonStr);
    // 简单验证格式
    final courses = _coalesceGraduateCourses(
      list.map((e) => CourseBlock.fromJson(e as Map<String, dynamic>)),
    );
    if (courses.isEmpty) throw Exception('课表数据为空或格式不正确');

    await _saveArchive(name, courses);
  }

  Future<CourseArchive> _saveArchive(
      String name, List<CourseBlock> courses) async {
    _requireIdleSchedule();
    final operation = _captureOperationContext();
    if (operation == null) {
      throw StateError('课表存档缺少有效的账号上下文');
    }
    final store = await _resolveOperationStore(operation);
    if (store == null) {
      throw StateError('课表存档缺少有效的账号上下文');
    }
    final id = 'archive_${DateTime.now().millisecondsSinceEpoch}';
    final archive = CourseArchive(
      id: id,
      name: name,
      createdAt: DateTime.now(),
      courseCount: courses.length,
    );

    await store.saveArchive(
      year: operation.year,
      semester: operation.semester,
      archive: ScheduleArchiveSnapshot(
        id: archive.id,
        name: archive.name,
        createdAt: archive.createdAt,
        courseCount: archive.courseCount,
        courses:
            courses.map((course) => course.toJson()).toList(growable: false),
      ),
    );
    if (!_isCurrentOperation(operation)) {
      throw StateError('课表账号上下文已切换');
    }
    _archives.insert(0, archive);
    notifyListeners();
    return archive;
  }

  /// 载入指定存档
  Future<void> loadArchive(String archiveId) async {
    final loaded = await _runScheduleChange(false, () async {
      await _loadArchive(archiveId);
      return true;
    });
    if (!loaded) throw StateError('课表存档缺少有效的账号上下文');
  }

  Future<void> _loadArchive(String archiveId) async {
    final operation = _captureOperationContext();
    if (operation == null) {
      throw StateError('课表存档缺少有效的账号上下文');
    }
    final store = await _resolveOperationStore(operation);
    if (store == null) {
      throw StateError('课表存档缺少有效的账号上下文');
    }
    final snapshot = await _loadOperationSnapshot(operation);
    if (!_isCurrentOperation(operation)) {
      throw StateError('课表账号上下文已切换');
    }
    ScheduleArchiveSnapshot? archive;
    for (final candidate
        in snapshot?.archives ?? const <ScheduleArchiveSnapshot>[]) {
      if (candidate.id == archiveId) {
        archive = candidate;
        break;
      }
    }
    if (archive == null) throw Exception('课表存档数据不存在');
    final targetCourses =
        _coalesceGraduateCourses(archive.courses.map(CourseBlock.fromJson));
    final (:base, :manual) = _courseSources(targetCourses, operation.term.id);
    final plan = SchedulePlan(
        term: operation.term,
        base: base,
        manual: manual,
        overrides: [],
        hidden: {});
    if (await _savePlan(operation, plan, activeArchiveId: archiveId) !=
        ScheduleWriteResult.persisted) {
      throw StateError('载入存档失败：无法保存完整课表状态');
    }
    _ensureMutationGeneration(operation.generation);
    _publishPlan(plan);
  }

  /// 从当前账号、来源身份和学期的加密快照生成导出 JSON，避免回读已废弃的明文键。
  Future<String> exportArchiveJson(String archiveId) async {
    final operation = _captureOperationContext();
    if (operation == null) {
      throw StateError('课表存档缺少有效的账号上下文');
    }
    final snapshot = await _loadOperationSnapshot(operation);
    if (!_isCurrentOperation(operation)) {
      throw StateError('课表账号上下文已切换');
    }
    ScheduleArchiveSnapshot? archive;
    for (final candidate
        in snapshot?.archives ?? const <ScheduleArchiveSnapshot>[]) {
      if (candidate.id == archiveId) {
        archive = candidate;
        break;
      }
    }
    if (archive == null) throw StateError('课表存档数据不存在');
    return jsonEncode(archive.courses);
  }

  /// 删除指定存档
  Future<void> deleteArchive(String archiveId) async {
    _requireIdleSchedule();
    final operation = _captureOperationContext();
    if (operation == null) return;
    final store = await _resolveOperationStore(operation);
    if (store == null) return;
    await store.deleteArchive(
      year: operation.year,
      semester: operation.semester,
      archiveId: archiveId,
    );
    if (!_isCurrentOperation(operation)) return;
    _archives.removeWhere((a) => a.id == archiveId);
    notifyListeners();
  }

  /// 重命名存档
  Future<void> renameArchive(String archiveId, String newName) async {
    _requireIdleSchedule();
    final operation = _captureOperationContext();
    if (operation == null) return;
    final idx = _archives.indexWhere((a) => a.id == archiveId);
    if (idx < 0) return;
    final old = _archives[idx];
    final renamed = CourseArchive(
      id: old.id,
      name: newName,
      createdAt: old.createdAt,
      courseCount: old.courseCount,
    );
    final store = await _resolveOperationStore(operation);
    if (store == null) return;
    await store.renameArchive(
      year: operation.year,
      semester: operation.semester,
      archiveId: archiveId,
      newName: newName,
    );
    if (!_isCurrentOperation(operation)) return;
    _archives[idx] = renamed;
    notifyListeners();
  }
}
