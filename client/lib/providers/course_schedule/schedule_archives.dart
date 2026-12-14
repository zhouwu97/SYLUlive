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
    final previousSnapshot = snapshot!;
    final previousCourses = List<CourseBlock>.from(_courses);
    final previousBase = List<Course>.from(_baseSchedule);
    final previousManual = List<Course>.from(_manualCourses);
    final previousOverrides = List<ScheduleOverride>.from(_overrides);
    final previousHidden = Set<int>.from(_hiddenCourseIds);
    final previousActiveArchive = previousSnapshot.activeArchiveId;
    final previousResolved = List<ResolvedMeeting>.from(_resolvedMeetings);

    final targetCourses = _coalesceGraduateCourses(
      archive.courses.map(CourseBlock.fromJson),
    );

    final (:base, :manual) = _courseSources(targetCourses, operation.term.id);

    try {
      if (!await _overrideRepository.clearOverrides(
        semesterId: operation.term.id,
        accountId: operation.sourceAccountId,
      )) {
        throw StateError('载入存档失败：无法清除旧调课规则');
      }
      if (!_isCurrentOperation(operation)) {
        throw StateError('课表账号上下文已切换');
      }
      if (!await _saveOperationCoursesSnapshot(
            operation,
            courses: targetCourses,
            baseCourses: base,
            manualCourses: manual,
            hiddenCourseIds: const [],
          ) ||
          !_isCurrentOperation(operation)) {
        throw StateError('载入存档失败：无法保存完整课表状态');
      }
      await store.activateArchive(
        year: operation.year,
        semester: operation.semester,
        archiveId: archiveId,
      );
      if (!_isCurrentOperation(operation)) {
        throw StateError('课表账号上下文已切换');
      }
      _courses = targetCourses;
      _baseSchedule = base;
      _manualCourses = manual;
      _overrides = [];
      _hiddenCourseIds = {};
      _syncResolvedSchedule();
      notifyListeners();
      _syncWidget();
    } catch (_) {
      // 回滚始终使用操作开始时捕获的 Store、账号和学期，切号后也不能写入新会话。
      var rollbackComplete = true;
      try {
        final overridesRestored = await _overrideRepository.saveOverrides(
          semesterId: operation.term.id,
          accountId: operation.sourceAccountId,
          overrides: previousOverrides,
        );
        if (!overridesRestored) rollbackComplete = false;
      } catch (rollbackError) {
        rollbackComplete = false;
        debugPrint('载入存档调课规则回滚失败: ${rollbackError.runtimeType}');
      }
      try {
        await store.writeSourceCourses(
          year: operation.year,
          semester: operation.semester,
          courses: previousSnapshot.courses,
          baseCourses: previousSnapshot.baseCourses,
          manualCourses: previousSnapshot.manualCourses,
          hiddenCourseIds: previousSnapshot.hiddenCourseIds,
        );
      } catch (rollbackError) {
        rollbackComplete = false;
        debugPrint('载入存档课表快照回滚失败: ${rollbackError.runtimeType}');
      }
      try {
        if (previousActiveArchive == null) {
          await store.clearActiveArchive(
              year: operation.year, semester: operation.semester);
        } else {
          await store.activateArchive(
            year: operation.year,
            semester: operation.semester,
            archiveId: previousActiveArchive,
          );
        }
      } catch (rollbackError) {
        rollbackComplete = false;
        debugPrint('载入存档活动状态回滚失败: ${rollbackError.runtimeType}');
      }

      // 旧操作可以补偿旧持久化状态，但绝不能覆盖切换后的当前内存。
      if (_isCurrentOperation(operation)) {
        _courses = previousCourses;
        _baseSchedule = previousBase;
        _manualCourses = previousManual;
        _overrides = previousOverrides;
        _hiddenCourseIds = previousHidden;
        _resolvedMeetings = previousResolved;
        _buildGrid();
        notifyListeners();
        _syncWidget();
      }
      if (!rollbackComplete) {
        throw StateError('载入存档失败，且原课表恢复未完成，请重新打开课表核对');
      }
      throw StateError('载入存档失败，已恢复原课表');
    }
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
