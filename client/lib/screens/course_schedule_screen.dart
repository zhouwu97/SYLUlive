import 'package:timetable/campus_theme.dart' show AppSheetHandle;
import '../theme/app_motion.dart';
import '../widgets/app_art_icon.dart';
import '../widgets/settings/settings_section.dart';
import '../widgets/settings/settings_tile.dart';
import '../widgets/app_page_background.dart';
import '../widgets/app_bottom_sheet.dart';
import '../widgets/app_dialog.dart';
import 'dart:async';
import 'dart:io';
import 'dart:convert';
import 'package:flutter/material.dart';
import '../services/school_sync.dart';
import 'school_sync_screen.dart';
import 'exam_schedule_screen.dart';
import '../models/exam_schedule.dart';
import '../services/exam_schedule_repository.dart';
import '../widgets/course/week_exam_events.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:share_plus/share_plus.dart';
import '../utils/share_position.dart';
import 'package:file_picker/file_picker.dart';
import '../services/academic_archive_exporter.dart';
import '../providers/auth_provider.dart';
import '../providers/edu_provider.dart';
import '../providers/theme_provider.dart';
import '../providers/course_schedule_provider.dart';
import '../features/academic/application/academic_session_controller.dart';
import '../features/academic/application/academic_login_coordinator.dart';
import '../features/academic/domain/academic_repository.dart'
    show AcademicSourceKind;
import '../features/academic/presentation/academic_login_dialog.dart';
import '../features/academic/presentation/academic_restore_status.dart';
import 'package:timetable/timetable_core.dart'
    show scheduleSectionEnds, scheduleSectionStarts;
import '../services/course_reminder_service.dart';
import '../services/app_resume_coordinator.dart';
import '../utils/app_feedback.dart';
import '../utils/app_navigator.dart' show currentHomeTabIndex;
import 'package:timetable/timetable_theme.dart' show TimetableColors;
import 'package:timetable/timetable_week.dart' hide CourseActionMenu;
import '../widgets/course/course_action_menu.dart' show CourseActionMenu;
import '../widgets/course/client_timetable_theme.dart';
import '../widgets/course/legacy_course_json_panel.dart';
import 'course_schedule_settings_screen.dart';
import 'academic_transfer/academic_transfer_screen.dart';
import 'home_widget_settings_screen.dart';
import 'edu_screen.dart';
import '../services/home_widget_service.dart';
import '../models/course_term.dart';
import '../widgets/course/course_empty_state_card.dart';
import '../widgets/course/course_fetch_progress_dialog.dart';
import '../widgets/course/course_import_sheet.dart';
import '../widgets/course/course_notice_import_sheet.dart';
import '../widgets/course/course_term_switch_sheet.dart';
import '../widgets/course/course_preview_sheet.dart';
import '../widgets/course/course_semester_start_picker.dart';
import '../widgets/campus/campus_theme.dart';
import 'package:shenliyuan/platform/contracts/preferences_store.dart';
import 'schedule/course_detail_sheet.dart';
import 'schedule/course_cancellation_sheet.dart';
import '../theme/app_theme_tokens.dart';
import '../theme/app_theme_style.dart';
import '../widgets/app_card.dart';
import '../theme/app_colors.dart';
import 'package:shenliyuan/theme/app_icons.dart';

export 'package:timetable/timetable_week.dart'
    show
        defaultSlotHeight,
        timeColumnWidth,
        getCourseColorIndex,
        getCourseColor;

part 'schedule/schedule_access.dart';
part 'schedule/schedule_archive_files.dart';
part 'schedule/schedule_archive_sheet.dart';
part 'schedule/schedule_archive_tile.dart';
part 'schedule/schedule_course_editor.dart';
part 'schedule/schedule_fetch.dart';
part 'schedule/schedule_json_import.dart';
part 'schedule/schedule_reminders.dart';
part 'schedule/schedule_settings.dart';
part 'schedule/schedule_share.dart';

/// 课表页的终态判定。
///
/// `empty` 只表示已经确认当前教务会话、保险箱和缓存恢复完成后仍没有课程。
/// 任何身份、存储或异步加载状态未知的阶段都必须停留在 `restoring`，不能
/// 把尚未得到答案的空列表误当成“还没有课表”。
enum ScheduleViewState {
  restoring,
  unbound,
  empty,
  needsSemesterStart,
  ready,
}

@visibleForTesting
ScheduleViewState resolveScheduleViewState({
  required bool eduStatusLoaded,
  required bool eduBound,
  required ScheduleSessionPhase sessionPhase,
  required bool isLoading,
  required bool isInitializing,
  required bool hasCourses,
  required bool hasSemesterStart,
}) {
  if (!eduStatusLoaded) return ScheduleViewState.restoring;
  if (!eduBound) return ScheduleViewState.unbound;
  if (sessionPhase != ScheduleSessionPhase.ready ||
      (isLoading && !hasCourses) ||
      isInitializing) {
    return ScheduleViewState.restoring;
  }
  if (!hasCourses) return ScheduleViewState.empty;
  if (!hasSemesterStart) return ScheduleViewState.needsSemesterStart;
  return ScheduleViewState.ready;
}

class CourseScheduleScreen extends StatefulWidget {
  const CourseScheduleScreen({super.key});

  @override
  State<CourseScheduleScreen> createState() => _CourseScheduleScreenState();
}

class _CourseScheduleScreenState extends State<CourseScheduleScreen> {
  late DateTime _weekStart;
  late PageController _weekPageController;
  bool _didLoad = false;
  bool _initializing = true;
  bool _hasCache = false;
  bool _settingsLoaded = false;
  String? _loadedSessionKey;
  int? _primedGeneration;
  Future<bool>? _cachePrimeFuture;
  double _scheduleCardOpacity = 0.4;
  double _scheduleSlotHeight = defaultSlotHeight;
  double _scheduleFontScale = 1;
  bool _courseReminderEnabled = false;
  int _reminderAdvanceMinutes = 5;
  bool _courseReminderBusy = false;
  int _scheduledReminderCount = 0;
  int _backgroundStatusRequestId = 0;
  bool _isFetchingCourses = false;
  bool _isImportingCourses = false;
  CourseBackgroundKeepAliveStatus _backgroundKeepAliveStatus =
      const CourseBackgroundKeepAliveStatus.unsupported();
  bool _backgroundKeepAliveBusy = false;
  VoidCallback? _unregisterResumeRefresh;

  void _redraw(VoidCallback update) => setState(update);

  List<ExamModel> _exams = const [];

  Future<void> _loadExams() async {
    final exams = await ExamScheduleRepository().load();
    if (mounted) setState(() => _exams = exams);
  }

  // 有限分页：page 0 = 第1周，page n = 第 n+1 周。边界由 itemCount 提供，
  // 不再用「第 10000 页当中心」的无限分页方案。
  int _weekSettleToken = 0;

  static DateTime _mondayOf(DateTime d) {
    return DateTime(
      d.year,
      d.month,
      d.day,
    ).subtract(Duration(days: d.weekday - 1));
  }

  String _lastTermId = '';
  DateTime? _lastSemesterStart;

  DateTime _pageAnchorDate(CourseScheduleProvider sc) {
    final start = sc.currentTerm.startDate;
    if (start != null) {
      final now = DateTime.now();
      final end = start.add(Duration(days: sc.currentTerm.maxWeek * 7));
      if (now.isBefore(start)) return start;
      if (now.isAfter(end)) {
        return start.add(Duration(days: (sc.currentTerm.maxWeek - 1) * 7));
      }
      return _mondayOf(now);
    }
    return _mondayOf(DateTime.now());
  }

  @override
  void initState() {
    super.initState();
    _weekStart = _mondayOf(DateTime.now());
    // 开学日在缓存加载后才可知，先无 initialPage，等 semesterStart 到位后由 _resetWeekPager 跳到正确教学周。
    _weekPageController = PageController();
    _loadSettings();
    _loadExams();
    ExamScheduleRepository.changes.addListener(_loadExams);
    WidgetsBinding.instance.addPostFrameCallback((_) => _tryAutoLogin());
    _unregisterResumeRefresh =
        AppResumeCoordinator.instance.registerVisibleRefresh(
      _refreshAfterResume,
      isVisible: () => currentHomeTabIndex.value == 2,
    );
  }

  Future<void> _tryAutoLogin() async {
    final auth = context.read<AuthProvider>();
    if (!auth.isLoggedIn || auth.user == null) return;
    final coordinator = _coordinatorOrNull();
    if (coordinator == null) return;
    if (coordinator.controller.sourceKind == AcademicSourceKind.local &&
        !await coordinator.hasSavedCredential()) {
      return;
    }
    final outcome = await coordinator.ensureAuthenticated();
    if (!mounted || !outcome.isSuccess) return;
    await context.read<EduProvider>().refreshStatus();
  }

  @override
  void dispose() {
    ExamScheduleRepository.changes.removeListener(_loadExams);
    _unregisterResumeRefresh?.call();
    _weekPageController.dispose();
    super.dispose();
  }

  void _autoLoad(EduProvider edu, CourseScheduleProvider sc) async {
    _resetLoadStateIfSessionChanged(sc);
    if (_isFetchingCourses || _isImportingCourses) return;
    final auth = context.read<AuthProvider>();
    if (!auth.isLoggedIn) return;
    if (!edu.isStatusLoaded) return;
    if (_didLoad &&
        _loadedSessionKey == sc.sessionKey &&
        _primedGeneration == sc.contextGeneration) {
      return;
    }
    if (!edu.isBound) {
      _didLoad = true;
      _loadedSessionKey = sc.sessionKey;
      _primedGeneration = sc.contextGeneration;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) setState(() => _initializing = false);
      });
      return;
    }
    // 教务状态已绑定不代表来源学号已经同步到课表会话。此时不能把空缓存
    // 判定为“暂无课表”，应等待 Provider 完成正确 namespace 的恢复。
    if (!sc.isSessionReady) {
      if (!_initializing) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) setState(() => _initializing = true);
        });
      }
      return;
    }
    if (sc.isLoading) return;

    final sessionKey = sc.sessionKey;
    final generation = sc.contextGeneration;
    _didLoad = true;
    _loadedSessionKey = sessionKey;
    _primedGeneration = generation;

    // Provider 是 session 的唯一所有者；页面只在 ready 阶段补一次幂等缓存读，
    // 用于覆盖“缓存刚写入、Provider 的首次 restore 已经结束”的正常路径。
    // Future 与 generation 成对失效，不能跨账号或来源账号复用。
    final hasCache = sc.courses.isNotEmpty ||
        await _primeCachedCourses(sc).timeout(
          const Duration(seconds: 2),
          onTimeout: () => false,
        );
    // 提醒同步失败或平台通道缓慢不能阻塞已恢复的课表。
    unawaited(_syncCourseReminders(sc).catchError((Object _) {}));
    if (sessionKey != sc.sessionKey || generation != sc.contextGeneration) {
      return;
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        setState(() {
          _hasCache = hasCache || sc.courses.isNotEmpty;
          _initializing = false;
        });
      }
    });

    if (hasCache) {
      _silentSync(sc);
    }
  }

  void _silentSync(CourseScheduleProvider sc) async {
    try {
      // 未登录不请求
      if (!context.read<AuthProvider>().isLoggedIn) return;
      await _syncCourseReminders(sc);
    } catch (_) {}
  }

  Future<void> _refreshAfterResume() async {
    final auth = context.read<AuthProvider>();
    final edu = context.read<EduProvider>();
    final schedule = context.read<CourseScheduleProvider>();
    final user = auth.user;
    if (!auth.isLoggedIn ||
        user == null ||
        !edu.isBound ||
        _isFetchingCourses ||
        _isImportingCourses) {
      return;
    }

    // 页面只恢复本地状态。联网频率和并发由账号级 SchoolSync 统一管理。
    if (schedule.sessionPhase == ScheduleSessionPhase.restoreFailed) {
      await schedule.retryLocalRestore();
      if (!mounted) return;
    }
    if (mounted) {
      final anchor = _pageAnchorDate(schedule);
      if (!_weekStart.isAtSameMomentAs(anchor)) {
        setState(() => _resetWeekPager(schedule, anchor));
      }
    }

    await _syncCourseReminders(schedule);
    if (mounted) {
      setState(() {
        _hasCache = _hasCache || schedule.courses.isNotEmpty;
      });
    }
  }

  /// 供恢复策略回归测试触发与 AppResumeCoordinator 相同的本地同步路径。
  @visibleForTesting
  Future<void> refreshAfterResumeForTesting() => _refreshAfterResume();

  void _resetLoadStateIfSessionChanged(CourseScheduleProvider sc) {
    if (_loadedSessionKey == sc.sessionKey &&
        _primedGeneration == sc.contextGeneration) {
      return;
    }
    _loadedSessionKey = null;
    _primedGeneration = null;
    _didLoad = false;
    _hasCache = false;
    _cachePrimeFuture = null;
    _initializing = true;
  }

  Future<bool> _primeCachedCourses(CourseScheduleProvider sc) {
    final generation = sc.contextGeneration;
    if (_primedGeneration == generation && _cachePrimeFuture != null) {
      return _cachePrimeFuture!;
    }
    _primedGeneration = generation;
    return _cachePrimeFuture = _loadCachedCoursesForSession(sc, generation);
  }

  Future<bool> _loadCachedCoursesForSession(
    CourseScheduleProvider sc,
    int generation,
  ) async {
    try {
      final loaded = await sc.loadCachedCoursesIfAvailable();
      if (generation != sc.contextGeneration) return false;
      return loaded;
    } catch (error) {
      debugPrint('课表会话缓存恢复失败: ${error.runtimeType}');
      return false;
    }
  }

  int _pageForWeekStart(CourseScheduleProvider sc, DateTime weekStart) {
    final semesterStart = sc.semesterStart;
    if (semesterStart == null) return 0;
    final normalizedStart = _mondayOf(semesterStart);
    final normalizedWeek = _mondayOf(weekStart);
    final diffDays = normalizedWeek.difference(normalizedStart).inDays;
    final page = diffDays ~/ 7;
    return page.clamp(0, sc.currentTerm.maxWeek - 1);
  }

  DateTime _weekStartForPage(CourseScheduleProvider sc, int page) {
    final semesterStart = sc.semesterStart;
    if (semesterStart == null) return _mondayOf(DateTime.now());
    return timetableWeekStartForPage(semesterStart, page);
  }

  bool _canDragWeek(CourseScheduleProvider sc) {
    return sc.semesterStart != null &&
        !_isFetchingCourses &&
        !_isImportingCourses &&
        !_initializing;
  }

  void _resetWeekPager(CourseScheduleProvider sc, DateTime anchor) {
    if (sc.semesterStart == null) {
      _weekStart = _mondayOf(anchor);
      return;
    }
    final page = _pageForWeekStart(sc, anchor);
    final weekStart = _weekStartForPage(sc, page);
    _weekStart = weekStart;
    _weekSettleToken++;
    if (_weekPageController.hasClients) {
      _weekPageController.jumpToPage(page);
    } else {
      // 分页器尚未挂载（如首次设置开学周），重建 controller 使首帧直接落在合法周，
      // 避免先渲染出第 0 页、再跳一次造成标题与页面错位。
      final old = _weekPageController;
      _weekPageController = PageController(initialPage: page);
      old.dispose();
    }
  }

  void _syncWeekStartAfterPageScroll(CourseScheduleProvider sc) {
    if (!mounted || !_weekPageController.hasClients) return;
    final page = _weekPageController.page;
    if (page == null) return;
    final settledPage = page.round().clamp(0, sc.currentTerm.maxWeek - 1);
    final nextWeekStart = _weekStartForPage(sc, settledPage);
    if (_weekStart.isAtSameMomentAs(nextWeekStart)) return;
    setState(() => _weekStart = nextWeekStart);
  }

  @override
  Widget build(BuildContext context) =>
      ClientTimetableTheme(child: _buildPage(context));

  Widget _buildPage(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    // 课表和首页一样铺白底，其余页面是浅灰底配白卡。
    final background = AppThemeTokens.of(context).card;
    final lightBackground =
        ThemeData.estimateBrightnessForColor(background) == Brightness.light;
    final overlayStyle = (lightBackground
            ? SystemUiOverlayStyle.dark
            : SystemUiOverlayStyle.light)
        .copyWith(
      statusBarColor: Colors.transparent,
      systemNavigationBarColor: Colors.transparent,
    );

    if (!_settingsLoaded) {
      return _buildStableScheduleShell(overlayStyle, isDark);
    }

    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: overlayStyle,
      child: Scaffold(
        // 输入弹层负责键盘避让，避免底下的课表被压缩。
        resizeToAvoidBottomInset: false,
        // 课表路由由 GlobalBackgroundWrapper 提供页面背景，保持透明以展示自定义壁纸。
        backgroundColor:
            AppPageBackground.color(context, AppThemeTokens.of(context).card),
        body: SafeArea(
          bottom: false,
          child: Consumer<AuthProvider>(
            builder: (context, auth, _) {
              if (!auth.isLoggedIn) {
                return _buildLoginPrompt(context, isDark);
              }
              return Consumer2<EduProvider, CourseScheduleProvider>(
                builder: (context, edu, sc, _) {
                  _autoLoad(edu, sc);

                  // 学期或开学周发生变化时，都要同步周分页器的日期基准。
                  // 仅比较学期 ID 会遗漏同一学期内重新设置开学周的场景。
                  if (sc.currentTerm.id != _lastTermId ||
                      sc.semesterStart != _lastSemesterStart) {
                    _lastTermId = sc.currentTerm.id;
                    _lastSemesterStart = sc.semesterStart;
                    if (_weekPageController.hasClients) {
                      WidgetsBinding.instance.addPostFrameCallback((_) {
                        if (mounted) {
                          setState(() {
                            _resetWeekPager(sc, _pageAnchorDate(sc));
                          });
                        }
                      });
                    } else {
                      // 首次挂载前直接在 build 中重建 controller，让首帧落在正确周。
                      _resetWeekPager(sc, _pageAnchorDate(sc));
                    }
                  }

                  // 空课表是 terminal state：只有所有身份、本地会话和课程读取
                  // 都确认完成后，才能向用户展示“还没有课表”。
                  final viewState = resolveScheduleViewState(
                    eduStatusLoaded: edu.isStatusLoaded,
                    eduBound: edu.isBound,
                    sessionPhase: sc.sessionPhase,
                    isLoading: sc.isLoading,
                    isInitializing: _initializing && sc.courses.isEmpty,
                    hasCourses: sc.courses.isNotEmpty,
                    hasSemesterStart: sc.semesterStart != null,
                  );
                  switch (viewState) {
                    case ScheduleViewState.restoring:
                      return _buildScheduleSessionRestoringState(sc, isDark);
                    case ScheduleViewState.unbound:
                      return _buildBindView(context, edu, sc, isDark);
                    case ScheduleViewState.empty:
                      return _buildStableEmptySchedule(sc, isDark);
                    case ScheduleViewState.needsSemesterStart:
                      return Column(
                        children: [
                          _buildDateHeader(sc),
                          TimetableWeekdayHeader(_weekStart,
                              withTimeGutter: true),
                          Expanded(
                            child: _buildSemesterStartRequiredState(
                              context,
                              sc,
                              isDark,
                            ),
                          ),
                        ],
                      );
                    case ScheduleViewState.ready:
                      break;
                  }

                  return _buildStableCourseSurface(sc);
                },
              );
            },
          ),
        ),
      ),
    );
  }

  /// 设置读取期间也保持正式课表的空间结构，避免 GlobalBackgroundWrapper
  /// 下面出现透明空 Scaffold。状态仍统一经过 [resolveScheduleViewState] 判定，
  /// 不在设置加载期间把未知状态降级成空课表。
  Widget _buildStableScheduleShell(
    SystemUiOverlayStyle overlayStyle,
    bool isDark,
  ) {
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: overlayStyle,
      child: Scaffold(
        backgroundColor:
            AppPageBackground.color(context, AppThemeTokens.of(context).card),
        body: SafeArea(
          bottom: false,
          child: Consumer<AuthProvider>(
            builder: (context, auth, _) {
              if (!auth.isLoggedIn) {
                return _buildLoginPrompt(context, isDark);
              }
              return Consumer2<EduProvider, CourseScheduleProvider>(
                builder: (context, edu, sc, _) {
                  _autoLoad(edu, sc);
                  final viewState = resolveScheduleViewState(
                    eduStatusLoaded: edu.isStatusLoaded,
                    eduBound: edu.isBound,
                    sessionPhase: sc.sessionPhase,
                    isLoading: sc.isLoading,
                    isInitializing: _initializing && sc.courses.isEmpty,
                    hasCourses: sc.courses.isNotEmpty,
                    hasSemesterStart: sc.semesterStart != null,
                  );
                  switch (viewState) {
                    case ScheduleViewState.restoring:
                      return _buildScheduleSessionRestoringState(sc, isDark);
                    case ScheduleViewState.unbound:
                      return _buildBindView(context, edu, sc, isDark);
                    case ScheduleViewState.empty:
                      return _buildStableEmptySchedule(sc, isDark);
                    case ScheduleViewState.needsSemesterStart:
                      return _buildStableSemesterStartState(
                          context, sc, isDark);
                    case ScheduleViewState.ready:
                      return _buildStableCourseSurface(sc);
                  }
                },
              );
            },
          ),
        ),
      ),
    );
  }

  Widget _buildStableEmptySchedule(
    CourseScheduleProvider sc,
    bool isDark,
  ) {
    return Column(
      children: [
        _buildDateHeader(sc),
        TimetableWeekdayHeader(_weekStart, withTimeGutter: true),
        Expanded(child: _buildNoScheduleState(context, isDark)),
      ],
    );
  }

  /// 认证用户已绑定教务，但来源账号或本地快照仍在恢复时的正式框架。
  ///
  /// 这里不放“课表拉取”CTA：在 session ready 之前，空列表只是中间态，
  /// 不能向用户暗示当前学期确实没有课表。
  Widget _buildScheduleSessionRestoringState(
    CourseScheduleProvider sc,
    bool isDark,
  ) {
    return Column(
      key: const ValueKey('schedule-session-restoring'),
      children: [
        _buildDateHeader(sc),
        TimetableWeekdayHeader(_weekStart, withTimeGutter: true),
        Expanded(
          child: Center(
            child: AcademicRestoreStatus(
              key: ValueKey(sc.sessionKey),
              error:
                  sc.errorMessage ?? context.watch<EduProvider>().errorMessage,
              onRetry: () async {
                final edu = context.read<EduProvider>();
                if (!edu.isStatusLoaded) await edu.refreshStatus();
                if (!mounted) return;
                await sc.retryLocalRestore();
                if (!mounted) return;
                setState(() {
                  _didLoad = false;
                  _initializing = false;
                });
              },
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildStableSemesterStartState(
    BuildContext context,
    CourseScheduleProvider sc,
    bool isDark,
  ) {
    return Column(
      children: [
        _buildDateHeader(sc),
        TimetableWeekdayHeader(_weekStart, withTimeGutter: true),
        Expanded(
          child: _buildSemesterStartRequiredState(context, sc, isDark),
        ),
      ],
    );
  }

  Widget _buildStableCourseSurface(CourseScheduleProvider sc) {
    final sync = context.watch<SchoolSync?>();
    return TimetableWeekView(
      header: Column(mainAxisSize: MainAxisSize.min, children: [
        _buildDateHeader(sc),
        if (sync != null &&
            sync.supported &&
            (sync.unread || sc.courses.any((c) => c.hasConflict)))
          TextButton.icon(
              onPressed: () => SchoolSyncScreen.open(context),
              icon: const Icon(AppIcons.cal),
              label: Text(sc.courses.any((c) => c.hasConflict)
                  ? '存在课程冲突 · 查看安排'
                  : '教务安排有更新 · 查看变更')),
      ]),
      courses: sc.courses,
      events: weekExamEvents(
        _exams,
        sc.courses,
        semesterStart: sc.semesterStart!,
        slotCount: sc.periodSlotCount,
        fontScale: _scheduleFontScale,
        onTap: () => Navigator.push(
          context,
          MaterialPageRoute(builder: (_) => const ExamScheduleScreen()),
        ),
      ),
      weekStart: _weekStart,
      academicWeek: sc.getAcademicWeek(_weekStart) ?? 1,
      semesterStart: sc.semesterStart!,
      maxWeek: sc.currentTerm.maxWeek,
      slotCount: sc.periodSlotCount,
      controller: _weekPageController,
      canDragWeek: _canDragWeek(sc),
      onWeekSettled: () => _syncWeekStartAfterPageScroll(sc),
      onCourseTap: _showDetail,
      fontScale: _scheduleFontScale,
      slotHeight: _scheduleSlotHeight,
      cardOpacity: _scheduleCardOpacity,
      textColor: _effectiveScheduleTextColor.color,
      courseColor: _effectiveScheduleCourseColor.color,
      tintedText: _effectiveScheduleTextColor == ScheduleColorOption.tinted,
      readableText: scheduleReadableText(
        TimetableColors.of(context),
        textColor: _effectiveScheduleTextColor,
        courseColor: _effectiveScheduleCourseColor,
      ),
      titleStyle: AppThemeStyle.of(context).title,
      emptyArt: ThemeStateArt(
        size: 88,
        fallback: Icon(AppIcons.cup,
            size: 48, color: AppThemeTokens.of(context).textTertiary),
      ),
    );
  }

  // ====== 回到本周 ======

  /// 当前展示周是否就是自然周（周一起点）。
  bool get _isShowingCurrentWeek =>
      _weekStart.isAtSameMomentAs(_mondayOf(DateTime.now()));

  void _goBackToCurrentWeek() {
    if (!_weekPageController.hasClients) return;
    final sc = context.read<CourseScheduleProvider>();
    if (sc.semesterStart == null) return;
    final targetPage = _pageForWeekStart(sc, _mondayOf(DateTime.now()));
    final settleToken = ++_weekSettleToken;
    if (MediaQuery.disableAnimationsOf(context)) {
      _weekPageController.jumpToPage(targetPage);
      if (mounted) {
        setState(() => _weekStart = _weekStartForPage(sc, targetPage));
      }
      return;
    }
    _weekPageController
        .animateToPage(
      targetPage,
      duration: const Duration(milliseconds: 260),
      curve: Curves.easeOutCubic,
    )
        .then((_) {
      if (!mounted || settleToken != _weekSettleToken) return;
      setState(() => _weekStart = _weekStartForPage(sc, targetPage));
    });
  }

  Widget _buildDateHeader(CourseScheduleProvider sc) {
    return TimetableDateHeader(
      weekStart: _weekStart,
      academicWeek: sc.getAcademicWeek(_weekStart),
      termTitle: sc.currentTerm.title,
      titleStyle: AppThemeStyle.of(context).title,
      onPickSemesterStart: () => _pickSemesterStart(context),
      onSelectTerm: () => _openTermSwitchSheet(context),
      onBackToCurrentWeek: _isShowingCurrentWeek ? null : _goBackToCurrentWeek,
      addKey: const ValueKey('schedule-ai-import'),
      addTooltip: 'AI 导入课表',
      onAdd: !sc.isSessionReady ||
              sc.isLoading ||
              _initializing ||
              _isFetchingCourses ||
              _isImportingCourses
          ? null
          : () => _openNoticeImport(sc),
      menu: CourseActionMenu(
          isDark: Theme.of(context).brightness == Brightness.dark,
          onSelected: (action) {
            switch (action) {
              case CourseMenuAction.syncFromEdu:
                _openCoursePullSheet(context);
                break;
              case CourseMenuAction.switchTerm:
                _openTermSwitchSheet(context);
                break;

              case CourseMenuAction.archives:
                _showArchiveSheet(context, sc);
                break;
              case CourseMenuAction.cancelledCourses:
                unawaited(_showCancelledCourses(sc));
                break;
              case CourseMenuAction.addCustomCourse:
                unawaited(_showAddCourseDialog(context));
                break;
              case CourseMenuAction.share:
                _shareSchedule(sc);
                break;
              case CourseMenuAction.settings:
                _openCourseSettings(context, sc);
                break;
              case CourseMenuAction.setSemesterStart:
                unawaited(_pickSemesterStart(context));
                break;
            }
          }),
    );
  }
}
