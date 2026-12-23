part of '../course_schedule_screen.dart';

extension _ScheduleReminders on _CourseScheduleScreenState {
  Future<void> _syncCourseReminders(CourseScheduleProvider sc) async {
    if (sc.isMemoryOnly) return;
    final generation = sc.contextGeneration;
    final requestId = ++_backgroundStatusRequestId;
    bool current() =>
        mounted &&
        requestId == _backgroundStatusRequestId &&
        generation == sc.contextGeneration;
    final remindersEnabled = await CourseReminderService.instance.isEnabled();
    if (!current()) return;
    if (!remindersEnabled) {
      _redraw(() {
        _courseReminderEnabled = false;
        _scheduledReminderCount = 0;
      });
      return;
    }

    final result = await CourseReminderService.instance.reschedule(
      courses: sc.courses,
      semesterStart: sc.semesterStart,
      identity: sc.academicIdentity,
    );
    final persistedEnabled = await CourseReminderService.instance.isEnabled();
    if (current()) {
      final actualEnabled = result.enabled && persistedEnabled;
      _redraw(() {
        _courseReminderEnabled = actualEnabled;
        _scheduledReminderCount = actualEnabled ? result.scheduledCount : 0;
      });
    }
  }

  Future<void> _toggleCourseReminderFromSettings(
    BuildContext context,
    CourseScheduleProvider sc,
    bool enabled,
  ) async {
    if (_courseReminderBusy) return;
    if (enabled && sc.semesterStart == null) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('请先选择开学第一天')));
      return;
    }
    if (enabled && sc.courses.isEmpty) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('请先从教务导入课表')));
      return;
    }
    final generation = sc.contextGeneration;
    if (enabled && !await _confirmCourseReminderEnable(context)) return;
    if (!mounted || !context.mounted || generation != sc.contextGeneration) {
      return;
    }

    // 使正在返回的旧状态读取失效，避免“关闭后又被旧请求改回开启”。
    ++_backgroundStatusRequestId;
    _redraw(() => _courseReminderBusy = true);
    try {
      final result = await CourseReminderService.instance.setEnabled(
        enabled,
        courses: sc.courses,
        semesterStart: sc.semesterStart,
        identity: sc.academicIdentity,
      );
      if (mounted && context.mounted && generation == sc.contextGeneration) {
        AppFeedback.showSnackBar(context, result.message);
      }
    } catch (error) {
      if (mounted && context.mounted && generation == sc.contextGeneration) {
        AppFeedback.error('课程提醒设置失败，请稍后重试', context: context);
      }
      debugPrint('更新课程提醒状态失败: ${error.runtimeType}');
    } finally {
      if (mounted) _redraw(() => _courseReminderBusy = false);
    }
  }

  Future<void> _changeReminderAdvanceMinutesFromSettings(
    CourseScheduleProvider sc,
    int minutes,
  ) async {
    if (!mounted || _courseReminderBusy) return;
    ++_backgroundStatusRequestId;
    _redraw(() => _courseReminderBusy = true);
    // 设置页在操作结束后统一重新读取快照，写入失败也必须允许再次选择。
    try {
      await CourseReminderService.instance.setAdvanceMinutes(
        minutes,
        courses: sc.courses,
        semesterStart: sc.semesterStart,
        identity: sc.academicIdentity,
      );
    } finally {
      if (mounted) _redraw(() => _courseReminderBusy = false);
    }
  }

  Future<void> _requestBackgroundKeepAliveFromSettings(
    BuildContext context,
  ) async {
    final dialogTheme = CampusTheme.withBrandAccent(Theme.of(context));
    final confirmed = await showAppDialog<bool>(
      context: context,
      builder: (dialogContext) => Theme(
        data: dialogTheme,
        child: AppAlertDialog(
          title: const Text('后台保活授权'),
          content: const Text(
            '请在系统页面允许忽略电池优化、精确闹钟、自启动或后台运行。'
            '这样即使从任务卡片清除应用，课程提醒也能由系统闹钟唤起。'
            '如果在系统设置里强行停止应用，Android 会禁止所有提醒。',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(false),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(dialogContext).pop(true),
              child: const Text('去授权'),
            ),
          ],
        ),
      ),
    );
    if (confirmed != true) return;

    if (mounted) _redraw(() => _backgroundKeepAliveBusy = true);
    final status = await CourseReminderService.instance
        .requestBackgroundKeepAlivePermissions();
    if (!mounted || !context.mounted) return;
    _redraw(() {
      _backgroundKeepAliveStatus = status;
      _backgroundKeepAliveBusy = false;
    });
    AppFeedback.showSnackBar(
      context,
      status.isReady ? '后台保活关键权限已开启' : '已打开系统授权页，返回后可再次点击继续设置',
    );
  }

  String _backgroundKeepAliveSubtitle() {
    final status = _backgroundKeepAliveStatus;
    if (!status.supported) {
      return '当前系统无需额外授权';
    }
    final missing = <String>[];
    if (!status.isIgnoringBatteryOptimizations) {
      missing.add('电池优化白名单');
    }
    if (!status.canScheduleExactAlarms) {
      missing.add('精确闹钟');
    }
    if (missing.isEmpty) {
      return '已授权，清除任务卡后仍由系统闹钟唤起提醒';
    }
    return '建议授权：${missing.join('、')}';
  }

  Future<bool> _confirmCourseReminderEnable(BuildContext context) async {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final ok = await showAppDialog<bool>(
      context: context,
      builder: (dialogContext) => AppAlertDialog(
        title: const Text('开启课程提醒'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('开启后，系统会根据当前课表在每节课开始前提前发送静音提醒。'),
            const SizedBox(height: 12),
            _permissionHint(
              context: dialogContext,
              icon: Icons.notifications_none,
              text: '通知权限用于显示上课提醒，不会改变你的系统铃声设置。',
              isDark: isDark,
            ),
            const SizedBox(height: 8),
            _permissionHint(
              context: dialogContext,
              icon: Icons.schedule,
              text: '精确闹钟用于尽量按时提醒，尤其适合早八和晚课。',
              isDark: isDark,
            ),
            const SizedBox(height: 8),
            _permissionHint(
              context: dialogContext,
              icon: Icons.battery_saver_outlined,
              text: '后台保活用于清除任务卡片后仍能由系统唤起提醒。',
              isDark: isDark,
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('暂不开启'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('继续授权'),
          ),
        ],
      ),
    );
    return ok == true;
  }

  static Widget _permissionHint({
    required BuildContext context,
    required IconData icon,
    required String text,
    required bool isDark,
  }) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(
          icon,
          size: 18,
          color: AppThemeTokens.of(context).textSecondary,
        ),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            text,
            style: TextStyle(
              fontSize: 13,
              height: 1.35,
              color: AppThemeTokens.of(context).textPrimary,
            ),
          ),
        ),
      ],
    );
  }
}
