part of '../course_schedule_provider.dart';

/// 会话、课程原始数据和本地调整共用同一份内存状态。
abstract class _ScheduleState extends ChangeNotifier {
  _ScheduleState(this._snapshotStoreBuilder, this._academicRepository,
      this._academicSessionController);

  final AcademicRepository? _academicRepository;
  final AcademicSessionController? _academicSessionController;
  final AccountScopedSnapshotStore Function(String appUserId)?
      _snapshotStoreBuilder;

  String? _userId;
  String? _sourceAccountId;
  String? _identityNamespace;
  AcademicIdentityKey? get academicIdentity =>
      _academicSessionController?.identity;
  ScheduleCacheStore? _scheduleStore;
  Future<void> _scheduleStoreReady = Future<void>.value();
  int _contextGeneration = 0;
  ScheduleSessionPhase _sessionPhase = ScheduleSessionPhase.resolvingIdentity;
  bool _isLoading = false;
  String? _errorMessage;
  bool _legacyCacheRequiresResync = false;
  bool _memoryOnly = false;
  bool get isMemoryOnly => _memoryOnly;
  bool _sourceTrustKnown = false;
  Future<void> _sessionRestoreFuture = Future<void>.value();
  bool _disposed = false;
  bool _scheduleWritePending = false;

  // 学期管理
  CourseTerm? _currentTerm = CourseTermCatalog.inferCurrentTerm();

  CourseTerm get currentTerm =>
      _currentTerm ?? CourseTermCatalog.inferCurrentTerm();

  // 兼容旧的 getters
  String get selectedYear => currentTerm.year;
  int get selectedSemester => currentTerm.semester;
  DateTime? get semesterStart => currentTerm.startDate;

  // 课程数据
  List<CourseBlock> _courses = [];
  Map<int, Map<int, List<CourseBlock>>> _gridData = {};

  // 课程底层结构与本地调整规则
  List<Course> _baseSchedule = [];
  List<ScheduleOverride> _overrides = [];
  List<Course> _manualCourses = [];
  List<ResolvedMeeting> _resolvedMeetings = [];

  final ScheduleResolver _scheduleResolver = const ScheduleResolver();
  final MeetingReconciler _meetingReconciler = const MeetingReconciler();
  final ScheduleOverrideRepository _overrideRepository =
      ScheduleOverrideRepository();
  final ScheduleConflictService _conflictService =
      const ScheduleConflictService();

  List<ResolvedMeeting> get resolvedMeetings => _resolvedMeetings;
  List<ScheduleOverride> get overrides => _overrides;
  List<Course> get baseSchedule => _baseSchedule;
  List<Course> get manualCourses => _manualCourses;

  @visibleForTesting
  void setBaseScheduleForTesting(List<Course> courses) {
    _baseSchedule = courses;
    _sourceTrustKnown = true;
    _legacyCacheRequiresResync = false;
  }

  Set<int> _hiddenCourseIds = {};

  List<CourseArchive> _archives = [];

  Future<void> get restored => _sessionRestoreFuture;
  ScheduleCacheStore? get syncStore => _scheduleStore;
  bool get isLoading => _isLoading;
  String? get errorMessage => _errorMessage;
  List<CourseBlock> get courses => _courses;
  Map<int, Map<int, List<CourseBlock>>> get gridData => _gridData;
  String? get userId => _userId;
  String? get cacheUserId => _userId;
  String? get sourceAccountId => _sourceAccountId;
  List<CourseArchive> get archives => _archives;
  ScheduleSessionPhase get sessionPhase => _sessionPhase;
  bool get isSessionReady => _sessionPhase == ScheduleSessionPhase.ready;
  int get contextGeneration => _contextGeneration;
  bool get legacyCacheRequiresResync => _legacyCacheRequiresResync;
  bool get canMutateSchedule =>
      !_scheduleWritePending &&
      !_memoryOnly &&
      _sourceTrustKnown &&
      !_legacyCacheRequiresResync;

  /// 研究生 Provider 的节次标签不是本科课表的数字时钟，布局必须保留
  /// Provider 行序；即使当前学期没有课程，也不能回退到本科时间轴。
  bool get usesProviderPeriodLayout =>
      _academicSessionController?.providerId ==
          AcademicProviderId.syluGraduate ||
      _courses.any(
        (course) =>
            course.periodOrder != null ||
            (course.periodLabel?.trim().isNotEmpty ?? false),
      );

  /// 返回课表网格需要的行数。本科保持历史 12 节；研究生按原始行序扩展，
  /// 支持稀疏节次和超过 12 行的学校课表。
  int get periodSlotCount {
    if (!usesProviderPeriodLayout) return scheduleSectionStarts.length;
    var maxOrder = -1;
    var maxSection = 0;
    for (final course in _courses) {
      final order = course.periodOrder;
      if (order != null && order >= 0 && order > maxOrder) {
        maxOrder = order;
      }
      if (course.endSection > maxSection) maxSection = course.endSection;
    }
    final countFromOrder = maxOrder + 1;
    final count = countFromOrder > maxSection ? countFromOrder : maxSection;
    return count > 0 ? count : 1;
  }

  /// 页面层用于绑定一次性加载状态的稳定会话标识。
  ///
  /// 空来源账号是有意保留的：它表示认证用户已知，但教务身份仍在恢复，
  /// 不能与已完成绑定的 `appUserId::sourceAccountId` 混为同一会话。
  String get sessionKey => '${_userId ?? ''}::${_sourceAccountId ?? ''}';

  DateTime? _lastFetchedAt;

  /// 最近一次课表同步时间（来自保险箱快照 fetchedAt）；无缓存时为 null。
  DateTime? get lastFetchedAt => _lastFetchedAt;

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }

  void _syncWidget();

  void _clearTermState() {
    _memoryOnly = false;
    _courses = [];
    _gridData = {};
    _baseSchedule = [];
    _overrides = [];
    _manualCourses = [];
    _resolvedMeetings = [];
    _hiddenCourseIds = {};
    _archives = [];
    _errorMessage = null;
    _sourceTrustKnown = false;
    _legacyCacheRequiresResync = false;
    _isLoading = false;
  }

  _ScheduleOperationContext? _captureOperationContext([CourseTerm? term]) {
    final appUserId = _userId;
    if (appUserId == null || appUserId.isEmpty) return null;
    final selectedTerm = term ?? currentTerm;
    return _ScheduleOperationContext(
      generation: _contextGeneration,
      appUserId: appUserId,
      sourceAccountId: _sourceAccountId ?? '',
      store: _scheduleStore,
      storeReady: _scheduleStoreReady,
      term: selectedTerm,
      originalTerm: currentTerm,
      year: selectedTerm.year,
      semester: selectedTerm.semester,
      providerTermId: selectedTerm.providerTermId,
    );
  }

  bool _isCurrentOperation(_ScheduleOperationContext context) {
    return !_disposed &&
        context.generation == _contextGeneration &&
        context.appUserId == _userId &&
        context.sourceAccountId == (_sourceAccountId ?? '') &&
        identical(context.store, _scheduleStore) &&
        context.originalTerm.year == currentTerm.year &&
        context.originalTerm.semester == currentTerm.semester &&
        context.originalTerm.providerTermId == currentTerm.providerTermId;
  }

  List<Course> get _visibleBaseSchedule =>
      SchedulePlan.visibleCourses(_baseSchedule, _hiddenCourseIds);

  SchedulePlan _plan(
          {List<ScheduleOverride>? rules,
          List<Course>? manual,
          Set<int>? hidden}) =>
      SchedulePlan(
          term: currentTerm,
          base: _baseSchedule,
          manual: manual ?? _manualCourses,
          overrides: rules ?? _overrides,
          hidden: hidden ?? _hiddenCourseIds);

  void _publishPlan(SchedulePlan plan, {bool memoryOnly = false}) {
    _memoryOnly = memoryOnly;
    _baseSchedule = plan.base;
    _manualCourses = plan.manual;
    _hiddenCourseIds = plan.hidden;
    _overrides = plan.overrides;
    _resolvedMeetings = plan.meetings;
    _courses = plan.courses;
    if (!memoryOnly) _legacyCacheRequiresResync = false;
    _sourceTrustKnown = true;
    _buildGrid();
    _syncWidget();
  }

  void _requireIdleSchedule() {
    if (_scheduleWritePending) throw StateError('正在更新课表，请稍后再修改');
  }

  // 选择学期可以依序等待。编辑基于当前展示的快照，不能排队后再用旧草稿覆盖新内容。
  Future<T> _runScheduleChange<T>(T cancelled, Future<T> Function() change,
      {bool selectingTerm = false}) async {
    final store = _scheduleStore;
    if (_disposed || store == null) return cancelled;
    if (!selectingTerm) _requireIdleSchedule();
    final previous = _sessionRestoreFuture;
    final done = Completer<void>();
    _sessionRestoreFuture = done.future;
    _scheduleWritePending = true;
    try {
      notifyListeners();
      await previous;
      if (_disposed || !identical(store, _scheduleStore)) return cancelled;
      if (selectingTerm) _contextGeneration++;
      final result = await change();
      if (selectingTerm && !identical(_sessionRestoreFuture, done.future)) {
        return cancelled;
      }
      return result;
    } finally {
      done.complete();
      if (!_disposed && identical(_sessionRestoreFuture, done.future)) {
        _scheduleWritePending = false;
        notifyListeners();
      }
    }
  }

  Future<void> _commitEdit(SchedulePlan plan, int generation) async {
    final operation = _captureOperationContext();
    if (operation == null) {
      _ensureMutationGeneration(generation);
      _publishPlan(plan);
      notifyListeners();
      return;
    }
    final saved = await _runScheduleChange(false, () async {
      if (await _savePlan(operation, plan) != ScheduleWriteResult.persisted) {
        return false;
      }
      _ensureMutationGeneration(generation);
      _publishPlan(plan);
      return true;
    });
    if (!saved) {
      _ensureMutationGeneration(generation);
      throw StateError('设备未能写入课表快照');
    }
  }

  void _ensureMutationGeneration(int generation) {
    if (_disposed || generation != _contextGeneration) {
      throw StateError('账号或学期已切换，请重新打开课表后操作');
    }
  }

  void _buildGrid() => _gridData = buildCourseGrid(_courses);

  List<CourseBlock> getCoursesAt(int weekday, int section) {
    return _gridData[weekday]?[section] ?? [];
  }

  bool isCourseStart(CourseBlock course, int section) {
    return course.startSection == section;
  }

  int? getAcademicWeek(DateTime date) =>
      teachingWeekFor(date, semesterStart: semesterStart);

  bool isCourseActive(CourseBlock course, int academicWeek) =>
      course.isActiveInWeek(academicWeek);

  Future<void> _ensureTrustedSourceForMutation() async {
    _requireIdleSchedule();
    await _sessionRestoreFuture;
    if (_memoryOnly) throw StateError('当前课表仅供临时查看，请先开启本机保存并重新拉取');
    if (!_sourceTrustKnown || _legacyCacheRequiresResync) {
      throw StateError('旧版课表缺少原始快照，请先重新同步教务后再修改课表');
    }
  }
}
