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
    final loadedOverrides = await _readRules(operation, snapshot);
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
    final hidden = snapshot!.hiddenCourseIds.toSet();
    final source = _sourceModels(snapshot, operation.term.id);
    if (source != null) {
      final plan = SchedulePlan(
          term: currentTerm,
          base: source.base,
          manual: source.manual,
          overrides: loadedOverrides,
          hidden: hidden);
      // 部分周停课、换教室等调整不会改变课程块数量。首次迁入时规则和课程须同时落盘。
      final migrateRules =
          snapshot.overrides == null && loadedOverrides.isNotEmpty;
      if (migrateRules || plan.courses.length != cached.length) {
        final result = await _savePlan(operation, plan);
        if (!_isCurrentOperation(operation)) return false;
        if (result != ScheduleWriteResult.persisted) {
          _isLoading = false;
          _sessionPhase = ScheduleSessionPhase.restoreFailed;
          _errorMessage = '本机课表未能安全保存，已保留原数据，请重试恢复';
          notifyListeners();
          return false;
        }
      }
      _publishPlan(plan);
      _errorMessage = null;
    } else {
      _hiddenCourseIds = hidden;
      _overrides = loadedOverrides;
      _baseSchedule = [];
      _manualCourses = [];
      _resolvedMeetings = [];
      _sourceTrustKnown = true;
      _legacyCacheRequiresResync = true;
      _courses = _coalesceGraduateCourses(cached);
      _buildGrid();
      _errorMessage = '旧版课表缺少原始快照，请重新同步教务后再恢复调课';
    }
    _isLoading = false;
    notifyListeners();
    return true;
  }

  Future<int> applyFetchedCourses(
    List<Map<String, dynamic>> rawCourses, {
    bool resetHidden = false,
  }) async {
    if (_scheduleWritePending) return 0;
    final courses = _parseImport(rawCourses);
    if (rawCourses.isNotEmpty && courses.isEmpty) return 0;
    final operation = _captureOperationContext();
    if (operation == null || operation.store == null) return 0;
    return _runScheduleChange(
        0, () => _applyCourses(operation, courses, resetHidden: resetHidden));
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
    bool automatic = false,
  }) async {
    try {
      final snapshot = await _readTermSnapshotStrict(operation);
      if (!_isCurrentOperation(operation)) return 0;
      if (automatic && snapshot?.activeArchiveId != null) return 0;
      final rules = await _readRules(operation, snapshot);
      if (!_isCurrentOperation(operation)) return 0;
      final term = operation.term;
      final sources = _sourceModels(snapshot, term.id);
      final hidden =
          resetHidden ? <int>{} : snapshot?.hiddenCourseIds.toSet() ?? <int>{};
      final visible = _visibleImportedCourses(fetchedCourses, hidden);
      final reconciliation = _meetingReconciler.reconcile(
        oldBaseSchedule:
            sources?.base ?? (restoreTerm ? <Course>[] : _baseSchedule),
        newEduCourses: _convertToCourses(visible, term.id),
        existingOverrides: rules,
        semesterId: term.id,
      );
      final manual = sources?.manual ??
          (restoreTerm
              ? _convertToCourses(
                  (snapshot?.courses ?? const <Map<String, dynamic>>[])
                      .map(CourseBlock.fromJson)
                      .where((c) => c.id < 0),
                  term.id,
                  source: CourseSource.manual)
              : _manualCourses);
      final plan = SchedulePlan(
          term: term,
          base: reconciliation.reconciledCourses,
          manual: manual,
          overrides: reconciliation.updatedOverrides,
          hidden: hidden);
      final result = await _savePlan(operation, plan,
          selectTerm: restoreTerm, clearArchive: true);
      if (result != ScheduleWriteResult.persisted &&
          result != ScheduleWriteResult.memoryOnly) {
        if (_isCurrentOperation(operation)) {
          _errorMessage = '课程已获取，但未能安全保存，请稍后重试';
          notifyListeners();
        }
        return 0;
      }
      if (!_isCurrentOperation(operation)) return 0;
      if (restoreTerm) {
        _currentTerm = term;
        _commitSemesterStart(snapshot);
        _restoreArchiveList(snapshot);
        _sessionPhase = ScheduleSessionPhase.ready;
      }
      _isLoading = false;
      _errorMessage = null;
      _publishPlan(plan, memoryOnly: result == ScheduleWriteResult.memoryOnly);
      notifyListeners();
      return visible.length;
    } on _ScheduleLocalReadFailure {
      if (_isCurrentOperation(operation)) {
        _errorMessage = '本机课表暂时无法读取，已保存的数据未删除';
        notifyListeners();
      }
      return 0;
    }
  }

  Future<bool?> syncSchoolCourses(bool Function() current) async {
    final op = _captureOperationContext();
    if (op == null || !canMutateSchedule || _scheduleWritePending) return false;
    final snapshot = await _readTermSnapshotStrict(op);
    if (!current()) return false;
    if (snapshot?.activeArchiveId != null) return null;
    final result = await _academicSessionController!.loadCourses(
        year: op.year,
        semester: op.semester,
        providerTermId: op.providerTermId);
    if (!current() ||
        !_isCurrentOperation(op) ||
        result == null ||
        result.courses.isEmpty ||
        _scheduleWritePending) {
      return false;
    }
    final blocks = result.courses
        .map(_rawCourseToFetchedMap)
        .map(_courseFromFetchedMap)
        .toList();
    return await _runScheduleChange(
            0,
            () => _applyCourses(op, blocks,
                resetHidden: false, automatic: true)) >
        0;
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
    if (_scheduleWritePending || operation == null || operation.store == null) {
      return;
    }
    if (await _resolveOperationStore(operation) == null) return;

    await _sessionRestoreFuture;
    if (!_isCurrentOperation(operation) || _scheduleWritePending) return;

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
                _courses.isEmpty ||
                isManualRefresh) {
              imported = fetched.courses
                  .map(_rawCourseToFetchedMap)
                  .map(_courseFromFetchedMap)
                  .toList();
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

    if (imported != null && !_scheduleWritePending) {
      await _runScheduleChange(
          0, () => _applyCourses(operation, imported!, resetHidden: false));
      if (!_isCurrentOperation(operation)) return;
    }
    _isLoading = false;
    notifyListeners();
    _syncWidget(); // 更新桌面小部件
    debugPrint('课表本机读取完成: count=${_courses.length}');
  }
}
