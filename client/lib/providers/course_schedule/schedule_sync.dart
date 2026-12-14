part of '../course_schedule_provider.dart';

mixin _ScheduleSync on _ScheduleState {
  /// 检查是否有缓存的课程（不自动拉取）
  Future<bool> hasCachedCourses() async {
    final cached = await _loadFromCache();
    return cached != null && cached.isNotEmpty;
  }

  Future<bool> loadCachedCoursesIfAvailable() async {
    final operation = _captureOperationContext();
    if (operation == null) return false;
    final snapshot = await _loadOperationSnapshot(operation);
    if (!_isCurrentOperation(operation)) return false;
    return _applyTermSnapshotToMemory(operation, snapshot);
  }

  /// 课程、调课规则和来源模型必须属于同一份学期快照。
  Future<bool> _applyTermSnapshotToMemory(
    _ScheduleOperationContext operation,
    ScheduleTermSnapshot? snapshot,
  ) async {
    if (!_isCurrentOperation(operation)) return false;
    operation = _restoreCachedTermIdentity(operation, snapshot);
    if (!_isCurrentOperation(operation)) return false;
    final cached = snapshot == null || snapshot.courses.isEmpty
        ? const <CourseBlock>[]
        : snapshot.courses.map(CourseBlock.fromJson).toList();
    final loadedOverrides = await _overrideRepository.loadOverrides(
      semesterId: operation.term.id,
      accountId:
          operation.sourceAccountId.isEmpty ? null : operation.sourceAccountId,
    );
    if (!_isCurrentOperation(operation)) return false;
    // 全部停课后展示为空，仍须恢复来源和删除规则，供用户撤销删除。
    if (cached.isEmpty &&
        (snapshot == null ||
            (snapshot.baseCourses.isEmpty && snapshot.manualCourses.isEmpty))) {
      if (_courses.isEmpty) {
        _baseSchedule = [];
        _manualCourses = [];
        _overrides = loadedOverrides;
        _resolvedMeetings = [];
        _buildGrid();
      }
      _sourceTrustKnown = true;
      _legacyCacheRequiresResync = false;
      return false;
    }
    final coalesced = _coalesceGraduateCourses(cached);
    // 一律使用固定操作上下文中的学期与来源账号，不在 await 之后重新读取可变字段。
    final termId = operation.term.id;
    _hiddenCourseIds = snapshot!.hiddenCourseIds.toSet();
    final sourceRestored = _restoreSourceModels(snapshot, termId: termId);
    _overrides = loadedOverrides;
    if (sourceRestored) {
      _syncResolvedSchedule();
    } else {
      _courses = coalesced;
      _buildGrid();
      _errorMessage = '旧版课表缺少原始快照，请重新同步教务后再恢复调课';
    }
    if (sourceRestored && _courses.length != cached.length) {
      await _saveToCache(_courses);
      // 落盘同样让出控制权：写盘后必须再次校验，
      // 避免旧操作覆盖新学期的 loading/error 状态并发出错误的通知。
      if (!_isCurrentOperation(operation)) return false;
    }
    _isLoading = false;
    if (sourceRestored) _errorMessage = null;
    notifyListeners();
    return true;
  }

  Future<int> applyFetchedCourses(
    List<Map<String, dynamic>> rawCourses, {
    bool resetHidden = false,
  }) async {
    final courses = _parseImport(rawCourses);
    if (rawCourses.isNotEmpty && courses.isEmpty) return 0;
    final operation = _captureOperationContext();
    if (operation == null || operation.store == null) return 0;
    return _applyCourses(operation, courses, resetHidden: resetHidden);
  }

  List<CourseBlock> _parseImport(List<Map<String, dynamic>> rawCourses) {
    final fetchedCourses = <CourseBlock>[];

    for (final rawCourse in rawCourses) {
      try {
        final parsed = _courseFromFetchedMap(rawCourse);
        fetchedCourses.add(parsed);
      } catch (e) {
        debugPrint('解析课程失败: ${e.runtimeType}');
      }
    }

    return fetchedCourses;
  }

  Future<int> _applyCourses(
    _ScheduleOperationContext operation,
    List<CourseBlock> fetchedCourses, {
    required bool resetHidden,
    bool restoreTerm = false,
  }) async {
    final ScheduleTermSnapshot? snapshot;
    try {
      snapshot = await _readTermSnapshotStrict(operation);
    } on _ScheduleLocalReadFailure {
      if (_isCurrentOperation(operation)) {
        if (restoreTerm) _sessionPhase = ScheduleSessionPhase.restoreFailed;
        _errorMessage = '本机课表暂时无法读取，已保存的数据未删除';
        notifyListeners();
      }
      return 0;
    }
    if (!_isCurrentOperation(operation)) return 0;
    if (restoreTerm) {
      _sessionPhase = ScheduleSessionPhase.ready;
      _commitSemesterStart(snapshot);
      _restoreArchiveList(snapshot);
      _courses = _coalesceGraduateCourses(
        snapshot?.courses.map(CourseBlock.fromJson) ?? const <CourseBlock>[],
      );
      _buildGrid();
      _restoreSourceModels(snapshot);
    }
    final hidden =
        resetHidden ? <int>{} : snapshot?.hiddenCourseIds.toSet() ?? <int>{};
    final visible = _visibleImportedCourses(fetchedCourses, hidden);
    final termId = operation.term.id;
    final rules = await _overrideRepository.loadOverrides(
        semesterId: termId, accountId: operation.sourceAccountId);
    if (!_isCurrentOperation(operation)) return 0;
    final reconciliation = _meetingReconciler.reconcile(
      oldBaseSchedule: _baseSchedule,
      newEduCourses: _convertToCourses(visible, termId),
      existingOverrides: rules,
      semesterId: termId,
    );
    final saved = await _overrideRepository.saveOverrides(
        semesterId: termId,
        overrides: reconciliation.updatedOverrides,
        accountId: operation.sourceAccountId);
    if (!_isCurrentOperation(operation)) return 0;
    if (!saved) {
      _errorMessage = '调课规则保存失败，请稍后重试';
      notifyListeners();
      return 0;
    }
    _baseSchedule = reconciliation.reconciledCourses;
    _overrides = reconciliation.updatedOverrides;
    _hiddenCourseIds = hidden;
    _populateManualCoursesFromBlocks(_courses.where((c) => c.id < 0));
    _syncResolvedSchedule();
    _legacyCacheRequiresResync = false;
    _sourceTrustKnown = true;
    _isLoading = false;
    _errorMessage = null;
    if (!await _saveOperationCourses(operation, _courses)) {
      if (_isCurrentOperation(operation)) {
        _errorMessage = '课程已获取，但未能安全保存，请稍后重试';
        notifyListeners();
      }
      return 0;
    }
    if (!_isCurrentOperation(operation)) return 0;
    await _clearOperationActiveArchive(operation);
    if (!_isCurrentOperation(operation)) return 0;
    notifyListeners();
    return visible.length;
  }

  /// 拉取课程。默认优先缓存。
  /// [forceRefresh] 强制拉取（用于静默同步或手动刷新）
  /// [onlyCache] 为 true 时，如果没有缓存则不自动拉取，直接返回
  /// [isManualRefresh] 为 true 时，表示用户手动点击了“从教务刷新”，会清除当前存档状态
  Future<void> loadCourses({
    bool forceRefresh = false,
    bool onlyCache = false,
    bool clearUi = false,
    bool isManualRefresh = false,
  }) async {
    final operation = _captureOperationContext();
    if (operation == null || operation.store == null) return;
    if (await _resolveOperationStore(operation) == null) return;

    if (isManualRefresh) {
      await _clearOperationActiveArchive(operation);
      if (!_isCurrentOperation(operation)) return;
    }

    // 保留刷新前的课程数据作为备份
    final backupCourses = List<CourseBlock>.from(_courses);

    final snapshot = await _loadOperationSnapshot(operation);
    if (!_isCurrentOperation(operation)) return;
    if (!forceRefresh &&
        snapshot != null &&
        (snapshot.courses.isNotEmpty ||
            snapshot.baseCourses.isNotEmpty ||
            snapshot.manualCourses.isNotEmpty)) {
      await _applyTermSnapshotToMemory(operation, snapshot);
      return;
    }

    // 缓存未命中且 onlyCache=true 时，不自动拉取
    if (onlyCache) {
      _courses = [];
      _gridData = {};
      _isLoading = false;
      notifyListeners();
      return;
    }

    final activeArchiveId = snapshot?.activeArchiveId;

    // 如果当前处于“查看存档”模式，且不是用户主动的手动刷新，则跳过后续的网络拉取，防止存档被覆盖
    if (activeArchiveId != null && !isManualRefresh) {
      debugPrint('当前处于课表存档模式，跳过后台静默同步');
      return;
    }

    final hidden = snapshot?.hiddenCourseIds.toSet() ?? <int>{};
    if (forceRefresh && clearUi) {
      _courses = [];
      _gridData = {};
    }

    _isLoading = true;
    _errorMessage = null;
    notifyListeners();

    List<CourseBlock>? imported;

    // 原始课表只通过本机教务数据源按需获取。成功后仍写入当前
    // 账号和来源账号隔离的本地加密保险箱，不创建服务端课程副本。
    final localController = _academicSessionController;
    // 来源选择是显式契约：本机来源即使尚未登录，也必须停在本机登录态，
    // 不能因为旧服务端存在绑定信息而静默改走服务端教务接口。
    final localSessionActive = _academicSessionController != null ||
        _academicRepository?.sourceKind == AcademicSourceKind.local;
    if (localSessionActive) {
      if (localController == null) {
        if (!_isCurrentOperation(operation)) return;
        _errorMessage = '本机教务会话控制器未就绪';
      } else {
        try {
          final fetched = await localController.loadCourses(
            year: operation.year,
            semester: operation.semester,
            providerTermId: operation.providerTermId,
          );
          if (fetched == null) {
            if (!_isCurrentOperation(operation)) return;
            _errorMessage = localController.failure?.message ?? '获取课表失败';
          } else {
            if (!_isCurrentOperation(operation)) return;

            if (fetched.courses.isNotEmpty ||
                backupCourses.isEmpty ||
                isManualRefresh) {
              final parsed = fetched.courses
                  .map(_rawCourseToFetchedMap)
                  .map(_courseFromFetchedMap);
              imported = _visibleImportedCourses(parsed, hidden);
            }
          }
        } on AcademicFailure catch (error) {
          if (!_isCurrentOperation(operation)) return;
          _errorMessage = error.message;
        } catch (error) {
          if (!_isCurrentOperation(operation)) return;
          _errorMessage = '解析课表数据失败';
          debugPrint('解析本机教务课表失败: ${error.runtimeType}');
        }
      }
    }
    if (!_isCurrentOperation(operation)) return;

    if (imported != null) {
      final rules = await _overrideRepository.loadOverrides(
          semesterId: operation.term.id, accountId: operation.sourceAccountId);
      if (!_isCurrentOperation(operation)) return;
      _overrides = rules;
      _hiddenCourseIds = hidden;
      _baseSchedule = _convertToCourses(imported, operation.term.id);
      _populateManualCoursesFromBlocks(backupCourses.where((c) => c.id < 0));
      _sourceTrustKnown = true;
      _legacyCacheRequiresResync = false;

      _syncResolvedSchedule();

      final persisted = await _saveOperationCourses(operation, _courses);
      if (!_isCurrentOperation(operation)) return;
      if (!persisted) {
        _errorMessage = '课程已获取，但未能安全保存，请稍后重试';
      }
    } else if (backupCourses.isNotEmpty) {
      _courses = backupCourses;
      _buildGrid();
    }

    _isLoading = false;
    notifyListeners();
    _syncWidget(); // 更新桌面小部件
    debugPrint('课表本机读取完成: count=${_courses.length}');
  }
}
