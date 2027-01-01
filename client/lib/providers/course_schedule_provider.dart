import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:dio/dio.dart';
import 'package:jiaowu_dart_poc/jiaowu_dart.dart' hide CourseSource;
import 'package:timetable/timetable_core.dart'
    show
        CourseArchive,
        CourseBlock,
        CustomCourseDraft,
        buildCourseGrid,
        scheduleSectionStarts,
        teachingWeekFor;
import '../features/academic/application/academic_session_controller.dart';
import '../features/academic/domain/academic_failure.dart';
import '../features/academic/domain/academic_provider.dart';
import '../features/academic/domain/academic_repository.dart';
import '../features/campus_data/storage/account_scoped_snapshot_store.dart';
import '../features/campus_data/storage/schedule_cache_store.dart';
import '../features/academic/storage/academic_persistence_gate.dart';
import '../services/home_widget_service.dart';
import '../platform/platform_capabilities.dart';
import '../models/course_term.dart';
import '../utils/deterministic_course_id.dart';
import '../models/schedule/course.dart';
import '../models/schedule/course_source.dart';
import '../models/schedule/meeting.dart';
import '../models/schedule/schedule_override.dart';
import '../models/schedule/resolved_meeting.dart';
import '../services/schedule/schedule_resolver.dart';
import '../services/schedule/schedule_plan.dart';
import '../services/schedule/meeting_reconciler.dart';
import '../services/schedule/schedule_conflict_service.dart';
import '../repositories/schedule_override_repository.dart';

export 'package:timetable/timetable_core.dart'
    show CourseArchive, CourseBlock, CustomCourseDraft;

part 'course_schedule/course_import.dart';
part 'course_schedule/course_sources.dart';
part 'course_schedule/manual_courses.dart';
part 'course_schedule/schedule_adjustments.dart';
part 'course_schedule/schedule_archives.dart';
part 'course_schedule/schedule_restore.dart';
part 'course_schedule/schedule_state.dart';
part 'course_schedule/schedule_storage.dart';
part 'course_schedule/schedule_sync.dart';

/// 课表会话从认证身份到本地快照可用的阶段。
///
/// 课表为空并不等于当前用户真的没有课表：在来源账号尚未恢复、保险箱尚未
/// 打开或缓存尚未读取完成时，UI 必须保留正式框架，不能提前展示空状态 CTA。
enum ScheduleSessionPhase {
  resolvingIdentity,
  openingStore,
  restoringCache,
  restoreFailed,
  ready,
}

/// 登录身份和学期在这里切换。编辑、调课和存档共用同一份会话。
class CourseScheduleProvider extends _ScheduleState
    with
        _ScheduleSync,
        _ScheduleAdjustments,
        _ManualCourses,
        _ScheduleArchives {
  // 保留旧构造参数以兼容调用方；教务请求统一由本机会话控制器处理。
  CourseScheduleProvider([
    Dio? legacyDio,
    super.snapshotStoreBuilder,
    super.academicRepository,
    super.academicSessionController,
  ]);

  @override
  void _syncWidget() {
    if (_userId == null) return;
    if (_sessionPhase != ScheduleSessionPhase.ready) return;
    if (!PlatformCapabilities.current.supportsNativeWidget) return;
    // 使用 microtask 避免阻塞 UI
    Future.microtask(() => HomeWidgetService.syncCourseData(this))
        .catchError((Object _) {}); // 同步状态由服务记录，失败不打断主 App 的课表读取。
  }

  /// 兼容旧调用方：同一用户保留已确认的教务来源账号；新用户必须等待
  /// [syncSessionContext] 提供新的来源账号后才允许读写保险箱。
  void setUserId(String userId) {
    final normalizedUserId = userId.trim();
    if (normalizedUserId.isEmpty) {
      clearAllUserState();
      return;
    }
    syncSessionContext(
      normalizedUserId,
      normalizedUserId == _userId ? _sourceAccountId : null,
    );
  }

  /// 同步当前认证用户和教务来源账号。
  ///
  /// 课表数据必须同时绑定两者；任一方变化都会同步清空内存，避免旧课程在
  /// 新账号或新学号上下文中短暂显示。
  void syncSessionContext(String? userId, String? sourceAccountId) {
    final normalizedUserId = userId?.trim() ?? '';
    final normalizedSourceAccountId = sourceAccountId?.trim() ?? '';
    final normalizedIdentityNamespace =
        _academicSessionController?.identity?.storageId;
    if (normalizedUserId.isEmpty) {
      clearAllUserState();
      return;
    }
    if (_userId == normalizedUserId &&
        _sourceAccountId == normalizedSourceAccountId &&
        _identityNamespace == normalizedIdentityNamespace) {
      return;
    }

    _contextGeneration++;
    debugPrint('课表账号上下文已切换，清理旧内存数据');

    _clearTermState();
    _sessionRestoreFuture = Future<void>.value();
    _scheduleWritePending = false;

    _lastFetchedAt = null;
    _userId = normalizedUserId;
    _sourceAccountId = normalizedSourceAccountId;
    _identityNamespace = normalizedIdentityNamespace;
    _currentTerm = CourseTermCatalog.inferCurrentTerm();

    _scheduleStore = normalizedSourceAccountId.isEmpty
        ? null
        : ScheduleCacheStore(
            appUserId: normalizedUserId,
            sourceAccountId: normalizedSourceAccountId,
            identityNamespace: normalizedIdentityNamespace,
            snapshotStore: _snapshotStoreBuilder?.call(normalizedUserId),
            persistenceGate: RegistryAcademicPersistenceGate(normalizedUserId),
          );
    final store = _scheduleStore;
    final generation = _contextGeneration;
    _sessionPhase = store == null
        ? ScheduleSessionPhase.resolvingIdentity
        : ScheduleSessionPhase.openingStore;
    _scheduleStoreReady = store == null
        ? Future<void>.value()
        : store.discardUnownedLegacy().catchError((Object error) {
            debugPrint('丢弃旧课表失败: ${error.runtimeType}');
          });

    if (store != null) {
      _sessionRestoreFuture = _restoreSession(
        generation: generation,
        store: store,
      );
      unawaited(_sessionRestoreFuture);
    }
    notifyListeners();
  }

  bool _isCurrentSession(int generation, ScheduleCacheStore store) {
    return !_disposed &&
        generation == _contextGeneration &&
        identical(store, _scheduleStore);
  }

  /// 打开当前会话的保险箱并完成一次本地恢复。
  Future<void> retryLocalRestore() async {
    if (_scheduleWritePending) return _sessionRestoreFuture;
    final store = _scheduleStore;
    if (store == null || _disposed) return;
    final generation = ++_contextGeneration;
    _sessionRestoreFuture =
        _restoreSession(generation: generation, store: store);
    await _sessionRestoreFuture;
  }

  /// 本地恢复独立于学校会话，不触发学校请求。
  ///
  /// 这条链由 Provider 独占，页面不再通过 `setUserId` 或缓存 Future 参与
  /// session 绑定。即使 EduProvider 的来源账号晚于 App 用户 ID 到达，也会
  /// 产生新的 generation，并从正确 namespace 重新执行这里的恢复流程。
  Future<void> _restoreSession({
    required int generation,
    required ScheduleCacheStore store,
    bool retryTransientFailure = true,
  }) async {
    try {
      await _scheduleStoreReady;
      if (!_isCurrentSession(generation, store)) return;

      _sessionPhase = ScheduleSessionPhase.restoringCache;
      _errorMessage = null;
      notifyListeners();

      // 恢复阶段先建立唯一的快照读取；后续字段从同一 Store 的 Memo 复用，
      // 避免 selectedTerm、学期起始日期和课程各自重复解密同一份密文。
      final snapshot = await store.readSnapshot();
      if (!_isCurrentSession(generation, store)) return;
      _lastFetchedAt = snapshot?.fetchedAt;
      await _restoreSelectedTerm(generation, store);
      if (!_isCurrentSession(generation, store)) return;
      await loadSemesterStart();

      if (!_isCurrentSession(generation, store)) return;

      await loadArchiveList();

      if (!_isCurrentSession(generation, store)) return;

      await loadCachedCoursesIfAvailable();

      if (!_isCurrentSession(generation, store) ||
          _sessionPhase == ScheduleSessionPhase.restoreFailed) {
        return;
      }
      _sessionPhase = ScheduleSessionPhase.ready;
      _syncWidget();
      notifyListeners();
    } catch (error) {
      // 读取失败不能当作缓存不存在。保留密文及现有课程，允许恢复前台或用户重试。
      debugPrint('恢复课表本地会话失败: ${error.runtimeType}');
      if (!_isCurrentSession(generation, store)) return;
      // 进程恢复时平台密钥/文件通道可能尚未就绪，只补一次本地重读，不访问学校。
      if (retryTransientFailure) {
        await Future<void>.delayed(const Duration(milliseconds: 150));
        if (!_isCurrentSession(generation, store)) return;
        return _restoreSession(
          generation: generation,
          store: store,
          retryTransientFailure: false,
        );
      }
      _sessionPhase = ScheduleSessionPhase.restoreFailed;
      _errorMessage = '本机课表暂时无法读取，已保存的数据未删除，请重试恢复';
      notifyListeners();
    }
  }

  Future<void> _restoreSelectedTerm(
    int generation,
    ScheduleCacheStore store,
  ) async {
    final selected = await store.readSelectedTerm();
    if (!_isCurrentSession(generation, store) || selected == null) return;
    try {
      final term = CourseTerm.fromJson(selected);
      if (term.id.trim().isEmpty ||
          term.year.trim().isEmpty ||
          term.semester <= 0 ||
          term.title.trim().isEmpty) {
        return;
      }
      if (term.id != currentTerm.id) _clearTermState();
      _currentTerm = term;
    } catch (error) {
      debugPrint('恢复课表选中学期失败: ${error.runtimeType}');
    }
  }

  /// 彻底清空当前用户所有内存状态（用于登出场景）
  void clearAllUserState() {
    _contextGeneration++;
    _userId = null;
    _sourceAccountId = null;
    _identityNamespace = null;
    _scheduleStore = null;
    _scheduleStoreReady = Future<void>.value();
    _sessionRestoreFuture = Future<void>.value();
    _scheduleWritePending = false;
    _sessionPhase = ScheduleSessionPhase.resolvingIdentity;

    _clearTermState();

    _lastFetchedAt = null;
    _currentTerm = null;

    notifyListeners();
  }

  void syncSessionUser(String? userId) {
    if (userId == null || userId.isEmpty) {
      clearAllUserState();
      return;
    }
    syncSessionContext(userId, _sourceAccountId);
  }

  /// 清除当前学期的加密课程，但保留同学期的用户存档和隐藏状态。
  Future<void> clearCache() async {
    _requireIdleSchedule();
    final operation = _captureOperationContext();
    if (operation == null) return;
    await _clearOperationCourses(operation);
  }

  /// 设置学期起始日期（周一），持久化到加密课表快照。
  Future<void> setSemesterStart(DateTime date) async {
    _requireIdleSchedule();
    final operation = _captureOperationContext();
    if (operation == null || operation.store == null) return;

    // 对齐到周一
    final start = DateTime(
      date.year,
      date.month,
      date.day,
    ).subtract(Duration(days: date.weekday - 1));

    if (!await _saveOperationSemesterStart(operation, start)) return;
    if (!_isCurrentOperation(operation)) return;
    _currentTerm = currentTerm.copyWith(startDate: start);
    notifyListeners();
    _syncWidget();
  }

  Future<void> loadSemesterStart() async {
    final operation = _captureOperationContext();
    if (operation == null) return;
    final snapshot = await _readTermSnapshotStrict(operation);
    if (!_isCurrentOperation(operation)) return;
    _commitSemesterStart(snapshot);
    _syncWidget();
  }

  CourseTerm buildTerm(String year, int semester) {
    final inferred = CourseTermCatalog.inferCurrentTerm();
    final id = '${year}_$semester';
    return CourseTerm(
      id: id,
      year: year,
      semester: semester,
      title: CourseTermCatalog.titleFor(year, semester),
      isCurrent: id == inferred.id,
      maxWeek: 20,
    );
  }

  Future<_ScheduleOperationContext?> _selectStoredTerm(CourseTerm term) async {
    final current = _captureOperationContext()!;
    if (!await _saveOperationSelectedTerm(current, term)) {
      if (_isCurrentOperation(current)) {
        _errorMessage = '本机课表暂时无法切换学期，请稍后重试';
        _isLoading = false;
      }
      return null;
    }
    if (!_isCurrentOperation(current)) return null;
    _clearTermState();
    _currentTerm = term;
    return _captureOperationContext();
  }

  Future<bool> switchTerm(CourseTerm term, {bool loadCache = true}) =>
      _runScheduleChange(false, () => _switchTerm(term, loadCache),
          selectingTerm: true);

  Future<bool> _switchTerm(CourseTerm term, bool loadCache) async {
    final selected = _currentTerm;
    if (selected != null &&
        selected.year == term.year &&
        selected.semester == term.semester &&
        term.id == '${term.year}_${term.semester}' &&
        selected.providerTermId != null) {
      term = term.copyWith(
        id: selected.id,
        providerTermId: selected.providerTermId,
      );
    }

    final operation = await _selectStoredTerm(term);
    if (operation == null || !_isCurrentOperation(operation)) return false;
    _isLoading = true;

    _sessionPhase = ScheduleSessionPhase.restoringCache;

    bool hasCache = false;
    Future<void> loadLocalTermState() async {
      final snapshot = await _readTermSnapshotStrict(operation);
      if (!_isCurrentOperation(operation)) return;
      _commitSemesterStart(snapshot);

      _restoreArchiveList(snapshot);

      if (loadCache) {
        hasCache = await _applyTermSnapshotToMemory(operation, snapshot);
      } else {
        _sourceTrustKnown = true;
        _legacyCacheRequiresResync = false;
        notifyListeners();
      }
    }

    try {
      await loadLocalTermState();
    } catch (error) {
      if (!_isCurrentOperation(operation)) return false;
      // 本地密钥或文件通道刚恢复时可能出现一次性读取失败，重试本地快照
      // 即可恢复已拉取的学期，不应要求用户重新访问教务系统。
      // 只补一次重读，不做 150/300/500ms 的渐进延迟重试碰运气。
      debugPrint('切换学期读取本地快照失败，准备重试: ${error.runtimeType}');
      await Future<void>.delayed(const Duration(milliseconds: 150));
      if (!_isCurrentOperation(operation)) return false;
      try {
        await loadLocalTermState();
      } catch (retryError) {
        if (!_isCurrentOperation(operation)) return false;
        // 最终失败：保留密文、不清开学周、不触发学校密码框，给出可恢复状态。
        _isLoading = false;
        _sessionPhase = ScheduleSessionPhase.restoreFailed;
        _errorMessage = '本机课表暂时无法读取，已保存的数据未删除';
        debugPrint('切换学期重试读取本地快照失败: ${retryError.runtimeType}');
        notifyListeners();
        return false;
      }
    }

    if (!_isCurrentOperation(operation) ||
        _sessionPhase == ScheduleSessionPhase.restoreFailed) {
      return false;
    }
    _isLoading = false;
    // 只有当前操作成功提交后，才把这次切换标记为 ready。
    _sessionPhase = ScheduleSessionPhase.ready;
    _syncWidget();
    // 直接监听 Provider 的调用方也必须能观察到最终 ready 状态。
    notifyListeners();
    return hasCache;
  }

  Future<bool> selectTerm(
    String year,
    int semester, {
    bool clearCurrent = true,
  }) async {
    final term = buildTerm(year, semester);

    if (!clearCurrent &&
        !_scheduleWritePending &&
        currentTerm.year == year &&
        currentTerm.semester == semester) {
      final generation = _contextGeneration;

      await loadSemesterStart();

      if (_disposed || generation != _contextGeneration) return false;

      await loadArchiveList();

      if (_disposed || generation != _contextGeneration) return false;

      return courses.isNotEmpty || await loadCachedCoursesIfAvailable();
    }

    return switchTerm(term, loadCache: true);
  }

  Future<int> applyFetchedCoursesForTerm({
    required CourseTerm term,
    required List<Map<String, dynamic>> rawCourses,
    bool resetHidden = true,
  }) async {
    if (_userId == null) return 0;

    final fetched = _parseImport(rawCourses);
    if (rawCourses.isNotEmpty && fetched.isEmpty) return 0;
    return _runScheduleChange(0, () async {
      final operation = _captureOperationContext(term);
      if (operation == null) return 0;
      return _applyCourses(operation, fetched,
          resetHidden: resetHidden, restoreTerm: true);
    }, selectingTerm: true);
  }
}
