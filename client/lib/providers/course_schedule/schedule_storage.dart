part of '../course_schedule_provider.dart';

/// 固定一次操作的账号、来源和学期。异步返回后只允许原会话接收结果。
class _ScheduleOperationContext {
  const _ScheduleOperationContext({
    required this.generation,
    required this.appUserId,
    required this.sourceAccountId,
    required this.store,
    required this.storeReady,
    required this.term,
    required this.originalTerm,
    required this.year,
    required this.semester,
    this.providerTermId,
  });

  final int generation;
  final String appUserId;
  final String sourceAccountId;
  final ScheduleCacheStore? store;
  final Future<void> storeReady;
  final CourseTerm term;
  final CourseTerm originalTerm;
  final String year;
  final int semester;
  final String? providerTermId;
}

/// 切换学期时必须区分读取失败和快照缺失。
class _ScheduleLocalReadFailure implements Exception {
  const _ScheduleLocalReadFailure(this.cause);

  /// 原始异常，仅用于日志中的类型判断，不向界面透出。
  final Object cause;

  @override
  String toString() => '_ScheduleLocalReadFailure(${cause.runtimeType})';
}

extension _ScheduleStorage on _ScheduleState {
  Future<ScheduleCacheStore?> _resolveOperationStore(
    _ScheduleOperationContext context,
  ) async {
    final store = context.store;
    if (store == null) return null;
    await context.storeReady;
    return _isCurrentOperation(context) ? store : null;
  }

  Future<ScheduleTermSnapshot?> _loadOperationSnapshot(
    _ScheduleOperationContext context,
  ) async {
    final store = await _resolveOperationStore(context);
    if (store == null) return null;
    try {
      final snapshot = await store.readTerm(
        year: context.year,
        semester: context.semester,
      );
      return _isCurrentOperation(context) ? snapshot : null;
    } catch (error) {
      debugPrint('读取加密课表失败: ${error.runtimeType}');
      if (_isCurrentOperation(context) &&
          _sessionPhase == ScheduleSessionPhase.restoringCache) {
        rethrow;
      }
      return null;
    }
  }

  /// 选定学期后，读失败交给界面重试，不能据此清除开学周。
  Future<ScheduleTermSnapshot?> _readTermSnapshotStrict(
    _ScheduleOperationContext context,
  ) async {
    final store = context.store;
    if (store == null) {
      if (!_isCurrentOperation(context)) return null;
      throw const _ScheduleLocalReadFailure('本地存储通道尚未就绪');
    }
    await context.storeReady;
    if (!_isCurrentOperation(context)) return null;
    try {
      final snapshot = await store.readTerm(
        year: context.year,
        semester: context.semester,
      );
      if (!_isCurrentOperation(context)) return null;
      return snapshot;
    } catch (error) {
      if (!_isCurrentOperation(context)) return null;
      debugPrint('切换学期读取加密课表失败: ${error.runtimeType}');
      throw _ScheduleLocalReadFailure(error);
    }
  }

  Future<List<ScheduleOverride>> _readRules(_ScheduleOperationContext operation,
      ScheduleTermSnapshot? snapshot) async {
    final rules = snapshot?.overrides;
    if (rules != null) return rules.map(ScheduleOverride.fromJson).toList();
    if (snapshot == null) return [];
    return _overrideRepository.loadOverrides(
        semesterId: operation.term.id, accountId: operation.sourceAccountId);
  }

  Future<ScheduleWriteResult> _savePlan(
    _ScheduleOperationContext operation,
    SchedulePlan plan, {
    bool selectTerm = false,
    bool clearArchive = false,
    String? activeArchiveId,
  }) async {
    final store = await _resolveOperationStore(operation);
    if (store == null) return ScheduleWriteResult.stale;
    try {
      final result = await store.writeSourceCourses(
        year: operation.year,
        semester: operation.semester,
        selectedTerm: selectTerm ? plan.term.toJson() : null,
        courses: plan.courses.map((course) => course.toJson()).toList(),
        baseCourses: _courseModelsToBlocks(plan.base)
            .map((course) => course.toJson())
            .toList(),
        manualCourses: _courseModelsToBlocks(plan.manual)
            .map((course) => course.toJson())
            .toList(),
        hiddenCourseIds: plan.hidden,
        overrides: plan.overrides.map((rule) => rule.toJson()).toList(),
        clearActiveArchive: clearArchive,
        activeArchiveId: activeArchiveId,
      );
      return _isCurrentOperation(operation)
          ? result
          : ScheduleWriteResult.stale;
    } catch (error) {
      debugPrint('保存加密课表失败: ${error.runtimeType}');
      return ScheduleWriteResult.failed;
    }
  }

  Future<bool> _saveOperationSemesterStart(
    _ScheduleOperationContext context,
    DateTime semesterStart,
  ) async {
    final store = await _resolveOperationStore(context);
    if (store == null) return false;
    try {
      final result = await store.writeSemesterStart(
        year: context.year,
        semester: context.semester,
        semesterStart: semesterStart,
      );
      return result == ScheduleWriteResult.persisted &&
          _isCurrentOperation(context);
    } catch (error) {
      debugPrint('保存加密学期起始日期失败: ${error.runtimeType}');
      return false;
    }
  }

  Future<bool> _saveOperationSelectedTerm(
    _ScheduleOperationContext context,
    CourseTerm term,
  ) async {
    final store = await _resolveOperationStore(context);
    if (store == null) return false;
    try {
      final result = await store.writeSelectedTerm(term.toJson());
      return result == ScheduleWriteResult.persisted &&
          _isCurrentOperation(context);
    } catch (error) {
      debugPrint('保存加密选中学期失败: ${error.runtimeType}');
      return false;
    }
  }

  Future<bool> _clearOperationCourses(
    _ScheduleOperationContext context,
  ) async {
    final store = await _resolveOperationStore(context);
    if (store == null) return false;
    try {
      final result = await store.clearCourses(
        year: context.year,
        semester: context.semester,
      );
      return result == ScheduleWriteResult.persisted &&
          _isCurrentOperation(context);
    } catch (error) {
      debugPrint('清除加密课程失败: ${error.runtimeType}');
      return false;
    }
  }

  /// 只从当前账号和来源账号绑定的 AES-GCM 快照读取课程。
  Future<List<CourseBlock>?> _loadFromCache() async {
    try {
      final operation = _captureOperationContext();
      if (operation == null) return null;
      final snapshot = await _loadOperationSnapshot(operation);
      if (!_isCurrentOperation(operation)) return null;
      if (snapshot == null || snapshot.courses.isEmpty) return null;
      return snapshot.courses.map(CourseBlock.fromJson).toList();
    } catch (error) {
      debugPrint('读取加密课程失败: ${error.runtimeType}');
      if (_sessionPhase == ScheduleSessionPhase.restoringCache) rethrow;
      return null;
    }
  }
}
