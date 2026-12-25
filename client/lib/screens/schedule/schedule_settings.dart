part of '../course_schedule_screen.dart';

extension _ScheduleSettings on _CourseScheduleScreenState {
  static const _scheduleOpacityKey = 'card_opacity';
  static const _scheduleSlotHeightKey = 'slot_height';
  static const _scheduleFontScaleKey = 'schedule_font_scale';

  void _readScheduleFontScale(AppPreferencesStore prefs) {
    _scheduleFontScale =
        (prefs.getDouble(_scheduleFontScaleKey) ?? 1).clamp(0.8, 1.5);
  }

  ScheduleColorOption get _effectiveScheduleTextColor =>
      context.read<ThemeProvider>().scheduleTextColorPreference;
  ScheduleColorOption get _effectiveScheduleCourseColor =>
      context.read<ThemeProvider>().scheduleCourseColorPreference;

  Future<void> _loadSettings() async {
    try {
      final prefs = await AppPreferencesStore.getInstance();

      // 关键路径：不涉及原生通道的高耗时操作，仅读取本地配置
      if (!mounted) return;
      _redraw(() {
        _scheduleCardOpacity = prefs.getDouble(_scheduleOpacityKey) ?? 0.55;
        _scheduleSlotHeight =
            prefs.getDouble(_scheduleSlotHeightKey) ?? defaultSlotHeight;
        _readScheduleFontScale(prefs);
        _reminderAdvanceMinutes =
            prefs.getInt('course_reminder_advance_minutes') ?? 5;
        _settingsLoaded = true; // 立即放行 UI 渲染
      });

      // 非关键路径：异步加载后台服务状态和提醒状态，不阻塞 UI
      _loadBackgroundStatusAsync();
    } catch (e) {
      debugPrint('加载课表设置失败: ${e.runtimeType}');
      if (mounted) {
        _redraw(() {
          _settingsLoaded = true;
        });
      }
    }
  }

  Future<void> _loadBackgroundStatusAsync() async {
    final requestId = ++_backgroundStatusRequestId;
    try {
      final remindersEnabled = await CourseReminderService.instance.isEnabled();
      final reminderCount =
          await CourseReminderService.instance.pendingCourseReminderCount();
      final backgroundStatus = await CourseReminderService.instance
          .backgroundKeepAliveStatus()
          .timeout(
            const Duration(seconds: 2),
            onTimeout: () =>
                const CourseBackgroundKeepAliveStatus.unsupported(),
          );
      if (mounted && requestId == _backgroundStatusRequestId) {
        _redraw(() {
          _courseReminderEnabled = remindersEnabled;
          _scheduledReminderCount = reminderCount;
          _backgroundKeepAliveStatus = backgroundStatus;
        });
      }
    } catch (e) {
      debugPrint('后台保活状态检查失败: ${e.runtimeType}');
    }
  }

  Future<void> _saveOpacity(double v) async {
    final prefs = await AppPreferencesStore.getInstance();
    await prefs.setDouble(_scheduleOpacityKey, v);
  }

  Future<void> _saveSlotHeight(double v) async {
    final prefs = await AppPreferencesStore.getInstance();
    await prefs.setDouble(_scheduleSlotHeightKey, v);
  }

  Future<void> _openCourseSettings(
    BuildContext context,
    CourseScheduleProvider sc,
  ) async {
    final initialSnapshot = await _reloadCourseSettingsSnapshot(sc);
    if (!mounted || !context.mounted) return;

    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => CourseScheduleSettingsScreen(
          initialSnapshot: initialSnapshot,
          callbacks: CourseScheduleSettingsCallbacks(
            reloadSnapshot: () => _reloadCourseSettingsSnapshot(sc),
            refreshCourses: () => _openCoursePullSheet(context),
            openArchive: () => _showArchiveSheet(context, sc),
            pickSemesterStart: () => _pickSemesterStart(context),
            shareSchedule: () => _shareSchedule(sc),
            toggleReminder: (enabled) =>
                _toggleCourseReminderFromSettings(context, sc, enabled),
            changeReminderAdvanceMinutes: (minutes) =>
                _changeReminderAdvanceMinutesFromSettings(sc, minutes),
            requestBackgroundKeepAlive: () =>
                _requestBackgroundKeepAliveFromSettings(context),
            openHomeWidgets: () => _openHomeWidgetSettings(context, sc),
            updateScheduleOpacity: _updateScheduleOpacityFromSettings,
            updateScheduleSlotHeight: _updateScheduleSlotHeightFromSettings,
            updateScheduleFontScale: _updateScheduleFontScaleFromSettings,
            updateScheduleTextColor: _updateScheduleTextColorFromSettings,
            updateScheduleCourseColor: _updateScheduleCourseColorFromSettings,
            resetScheduleDisplay: _resetScheduleDisplayFromSettings,
            scanToWeb: () => Navigator.of(context).push<void>(
              MaterialPageRoute(
                builder: (_) => AcademicTransferScreen(
                  dio: context.read<AuthProvider>().dio,
                ),
              ),
            ),
          ),
        ),
      ),
    );

    if (mounted) _redraw(() {});
  }

  Future<CourseScheduleSettingsSnapshot> _reloadCourseSettingsSnapshot(
    CourseScheduleProvider sc,
  ) async {
    // 显示设置也要从存储重读，不能只刷新提醒/后台状态。
    final prefs = await AppPreferencesStore.getInstance();
    if (mounted) {
      _redraw(() {
        _scheduleCardOpacity = prefs.getDouble(_scheduleOpacityKey) ?? 0.55;
        _scheduleSlotHeight =
            prefs.getDouble(_scheduleSlotHeightKey) ?? defaultSlotHeight;
        _readScheduleFontScale(prefs);
        _reminderAdvanceMinutes =
            prefs.getInt('course_reminder_advance_minutes') ?? 5;
      });
    }
    await _loadBackgroundStatusAsync();
    return _courseSettingsSnapshot(sc);
  }

  CourseScheduleSettingsSnapshot _courseSettingsSnapshot(
    CourseScheduleProvider sc,
  ) {
    return CourseScheduleSettingsSnapshot(
      courseCount: sc.courses.length,
      semesterStartText: sc.semesterStart == null
          ? '未设置'
          : '${sc.semesterStart!.year} 年 ${sc.semesterStart!.month} 月 '
              '${sc.semesterStart!.day} 日',
      reminderEnabled: _courseReminderEnabled,
      reminderAdvanceMinutes: _reminderAdvanceMinutes,
      reminderBusy: _courseReminderBusy,
      scheduledReminderCount: _scheduledReminderCount,
      backgroundKeepAliveSubtitle: _backgroundKeepAliveSubtitle(),
      backgroundKeepAliveReady: _backgroundKeepAliveStatus.isReady,
      backgroundKeepAliveSupported: _backgroundKeepAliveStatus.supported,
      backgroundKeepAliveBusy: _backgroundKeepAliveBusy,
      scheduleCardOpacity: _scheduleCardOpacity,
      scheduleSlotHeight: _scheduleSlotHeight,
      scheduleFontScale: _scheduleFontScale,
      scheduleTextColor: _effectiveScheduleTextColor,
      scheduleCourseColor: _effectiveScheduleCourseColor,
      defaultSlotHeight: defaultSlotHeight,
      minimumSlotHeight: 55,
      maximumSlotHeight: 120,
    );
  }

  Future<void> _openHomeWidgetSettings(
    BuildContext context,
    CourseScheduleProvider sc,
  ) async {
    await HomeWidgetService.syncCourseData(sc);
    if (!mounted || !context.mounted) return;
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => const HomeWidgetSettingsScreen(),
      ),
    );
  }

  Future<void> _updateScheduleOpacityFromSettings(
    double value,
  ) async {
    if (mounted) _redraw(() => _scheduleCardOpacity = value);
    await _saveOpacity(value);
  }

  Future<void> _updateScheduleSlotHeightFromSettings(double value) async {
    if (mounted) _redraw(() => _scheduleSlotHeight = value);
    await _saveSlotHeight(value);
  }

  Future<void> _resetScheduleDisplayFromSettings() async {
    await _updateScheduleFontScaleFromSettings(1);
    await _updateScheduleTextColorFromSettings(ScheduleColorOption.theme);
    await _updateScheduleCourseColorFromSettings(ScheduleColorOption.theme);
    if (mounted) {
      _redraw(() {
        _scheduleCardOpacity = 0.55;
        _scheduleSlotHeight = defaultSlotHeight;
      });
    }
    await _saveOpacity(0.55);
    await _saveSlotHeight(defaultSlotHeight);
  }

  Future<void> _updateScheduleFontScaleFromSettings(double value) async {
    final prefs = await AppPreferencesStore.getInstance();
    if (!await prefs.setDouble(_scheduleFontScaleKey, value)) {
      throw StateError('字体大小未保存');
    }
    if (mounted) _redraw(() => _scheduleFontScale = value);
  }

  Future<void> _updateScheduleTextColorFromSettings(
    ScheduleColorOption value,
  ) async {
    if (!await context
        .read<ThemeProvider>()
        .setScheduleColorPreference(text: true, value: value)) {
      throw StateError('文字颜色未保存');
    }
  }

  Future<void> _updateScheduleCourseColorFromSettings(
    ScheduleColorOption value,
  ) async {
    if (!await context
        .read<ThemeProvider>()
        .setScheduleColorPreference(text: false, value: value)) {
      throw StateError('课程块颜色未保存');
    }
    // 颜色已保存，桌面小组件的色条跟着换；刷新失败会记在小组件页的同步状态里。
    unawaited(HomeWidgetService.syncAll().catchError((Object _) {}));
  }

  Future<void> _showArchiveSheet(
      BuildContext context, CourseScheduleProvider sc) async {
    final generation = sc.contextGeneration;
    final result = await showAppModalBottomSheet<_ArchiveResult>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
      ),
      builder: (_) =>
          _ScheduleArchiveSheet(schedule: sc, generation: generation),
    );
    if (!mounted || !context.mounted || generation != sc.contextGeneration) {
      return;
    }
    if (result == _ArchiveResult.refresh) {
      await _fetchCourses(context);
    } else if (result == _ArchiveResult.loaded) {
      _redraw(() {
        _hasCache = sc.courses.isNotEmpty;
        _didLoad = true;
      });
      await _syncCourseReminders(sc);
    }
  }
}
