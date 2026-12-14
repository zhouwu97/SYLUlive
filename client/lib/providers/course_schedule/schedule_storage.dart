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

  Future<bool> _saveOperationCourses(
    _ScheduleOperationContext context,
    List<CourseBlock> courses,
  ) async {
    return _saveOperationCoursesSnapshot(
      context,
      courses: courses,
      baseCourses: _baseSchedule,
      manualCourses: _manualCourses,
      hiddenCourseIds: _hiddenCourseIds,
    );
  }

  Future<bool> _saveOperationCoursesSnapshot(
    _ScheduleOperationContext context, {
    required List<CourseBlock> courses,
    required List<Course> baseCourses,
    required List<Course> manualCourses,
    required Iterable<int> hiddenCourseIds,
  }) async {
    final store = await _resolveOperationStore(context);
    if (store == null) return false;
    try {
      final targetSemesterId = context.term.id;

      // 学期一致性校验：确保存入底层快照的课程均属于当前操作的目标学期，绝不跨学期串入
      final validBaseCourses = baseCourses
          .where((course) =>
              course.semesterId.isEmpty ||
              course.semesterId == targetSemesterId)
          .toList(growable: false);
      if (baseCourses.any(
          (c) => c.semesterId.isNotEmpty && c.semesterId != targetSemesterId)) {
        debugPrint(
            '拦截到跨学期 baseCourses 残留：目标学期=$targetSemesterId, 忽略学期=${baseCourses.map((c) => c.semesterId).where((s) => s != targetSemesterId).toSet()}');
      }

      final validManualCourses = manualCourses
          .where((course) =>
              course.semesterId.isEmpty ||
              course.semesterId == targetSemesterId)
          .toList(growable: false);
      if (manualCourses.any(
          (c) => c.semesterId.isNotEmpty && c.semesterId != targetSemesterId)) {
        debugPrint(
            '拦截到跨学期 manualCourses 残留：目标学期=$targetSemesterId, 忽略学期=${manualCourses.map((c) => c.semesterId).where((s) => s != targetSemesterId).toSet()}');
      }

      final baseBlocks = _courseModelsToBlocks(validBaseCourses);
      final manualBlocks = _courseModelsToBlocks(validManualCourses);
      await store.writeSourceCourses(
        year: context.year,
        semester: context.semester,
        courses:
            courses.map((course) => course.toJson()).toList(growable: false),
        baseCourses:
            baseBlocks.map((course) => course.toJson()).toList(growable: false),
        hiddenCourseIds: hiddenCourseIds,
        manualCourses: manualBlocks
            .map((course) => course.toJson())
            .toList(growable: false),
      );
      return _isCurrentOperation(context);
    } catch (error) {
      debugPrint('保存加密课程失败: ${error.runtimeType}');
      return false;
    }
  }

  Future<bool> _saveOperationSemesterStart(
    _ScheduleOperationContext context,
    DateTime semesterStart,
  ) async {
    final store = await _resolveOperationStore(context);
    if (store == null) return false;
    try {
      await store.writeSemesterStart(
        year: context.year,
        semester: context.semester,
        semesterStart: semesterStart,
      );
      return _isCurrentOperation(context);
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
      await store.writeSelectedTerm(term.toJson());
      return _isCurrentOperation(context);
    } catch (error) {
      debugPrint('保存加密选中学期失败: ${error.runtimeType}');
      return false;
    }
  }

  Future<bool> _clearOperationActiveArchive(
    _ScheduleOperationContext context,
  ) async {
    final store = await _resolveOperationStore(context);
    if (store == null) return false;
    try {
      await store.clearActiveArchive(
        year: context.year,
        semester: context.semester,
      );
      return _isCurrentOperation(context);
    } catch (error) {
      debugPrint('清除加密课表存档状态失败: ${error.runtimeType}');
      return false;
    }
  }

  Future<bool> _clearOperationCourses(
    _ScheduleOperationContext context,
  ) async {
    final store = await _resolveOperationStore(context);
    if (store == null) return false;
    try {
      await store.clearCourses(
        year: context.year,
        semester: context.semester,
      );
      return _isCurrentOperation(context);
    } catch (error) {
      debugPrint('清除加密课程失败: ${error.runtimeType}');
      return false;
    }
  }

  /// 保存课程到当前账号和来源账号绑定的 AES-GCM 保险箱。
  Future<bool> _saveToCache(List<CourseBlock> courses) async {
    final operation = _captureOperationContext();
    if (operation == null) return false;
    return _saveOperationCourses(operation, courses);
  }

  Future<void> _persistResolvedScheduleOrThrow() async {
    if (_userId != null && !await _saveToCache(_courses)) {
      throw StateError('课表保存失败，请稍后重试');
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
