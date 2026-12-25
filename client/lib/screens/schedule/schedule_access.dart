part of '../course_schedule_screen.dart';

extension _ScheduleAccess on _CourseScheduleScreenState {
  // ====== 未登录引导 ======

  Widget _buildLoginPrompt(BuildContext context, bool isDark) {
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 460),
        child: CourseEmptyStateCard(
          type: CourseEmptyStateType.unlogged,
          isDark: isDark,
          onMainAction: () => Navigator.pushNamed(context, '/login'),
        ),
      ),
    );
  }

  Widget _buildBindView(
    BuildContext context,
    EduProvider edu,
    CourseScheduleProvider sc,
    bool isDark,
  ) {
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 460),
        child: CourseEmptyStateCard(
          type: CourseEmptyStateType.unbound,
          isDark: isDark,
          onMainAction: () => _showBindDialog(context, edu, sc),
          onSecondaryAction: () => _openEduManage(context),
        ),
      ),
    );
  }

  Future<void> _showBindDialog(
    BuildContext context,
    EduProvider edu,
    CourseScheduleProvider schedule,
  ) async {
    final controller = context.read<AcademicSessionController>();
    final success = await AcademicLoginDialog.show(
      context,
      controller: controller,
      coordinator: _coordinatorOrNull(),
    );
    if (!context.mounted || success != true) return;
    await edu.refreshStatus();
    if (context.mounted) {
      final sync = context.read<SchoolSync?>();
      if (sync == null ||
          !sync.supported ||
          schedule.isMemoryOnly ||
          !sync.enabled('courses')) {
        schedule.loadCourses(forceRefresh: true);
      }
      AppFeedback.success('教务账号已绑定', context: context);
    }
  }

  AcademicLoginCoordinator? _coordinatorOrNull() {
    try {
      return context.read<AcademicLoginCoordinator>();
    } on ProviderNotFoundException {
      return null;
    }
  }

  Widget _buildNoScheduleState(BuildContext context, bool isDark) {
    final sc = context.watch<CourseScheduleProvider>();
    final isCurrentTerm = sc.currentTerm.isCurrent;

    return SingleChildScrollView(
      padding: EdgeInsets.fromLTRB(
        0,
        16,
        0,
        24 + MediaQuery.paddingOf(context).bottom,
      ),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 460),
          child: CourseEmptyStateCard(
            type: isCurrentTerm
                ? CourseEmptyStateType.noCache
                : CourseEmptyStateType.currentTermNoCache,
            isDark: isDark,
            recommendedTerm: isCurrentTerm
                ? sc.currentTerm
                : CourseTermCatalog.inferCurrentTerm(),
            onMainAction: () => _openCoursePullSheet(context),
            onSecondaryAction: () => _openTermSwitchSheet(context),
          ),
        ),
      ),
    );
  }

  Widget _buildSemesterStartRequiredState(
    BuildContext context,
    CourseScheduleProvider sc,
    bool isDark,
  ) {
    return SingleChildScrollView(
      padding: EdgeInsets.fromLTRB(
        20,
        28,
        20,
        24 + MediaQuery.paddingOf(context).bottom,
      ),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 360),
          child: AppCardSurface(
            key: const ValueKey('schedule-semester-start-required'),
            width: double.infinity,
            padding: const EdgeInsets.fromLTRB(24, 28, 24, 24),
            decoration: BoxDecoration(
              color: AppThemeTokens.of(context).card,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(
                color: AppThemeTokens.of(context).cardBorder,
              ),
              boxShadow: isDark
                  ? null
                  : [
                      BoxShadow(
                        color: Colors.black.withValues(alpha: 0.025),
                        blurRadius: 12,
                        offset: const Offset(0, 5),
                      ),
                    ],
            ),
            child: Column(
              children: [
                Icon(
                  Icons.calendar_month_outlined,
                  size: 42,
                  color: AppThemeTokens.of(context).primary,
                ),
                const SizedBox(height: 16),
                Text(
                  '先设置开学第一周',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    color: AppThemeTokens.of(context).textPrimary,
                    fontSize: 20,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 10),
                Text(
                  '已导入 ${sc.courses.length} 门课程。设置后才会按教学周显示课表，设置前不能切换周次。',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    color: AppThemeTokens.of(context).textSecondary,
                    fontSize: 14,
                    height: 1.5,
                  ),
                ),
                const SizedBox(height: 20),
                FilledButton.icon(
                  onPressed: () => _pickSemesterStart(context),
                  icon: const Icon(Icons.edit_calendar_outlined),
                  label: const Text('设置开学第一周'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  void _openEduManage(BuildContext context) async {
    _didLoad = true;
    await Navigator.of(
      context,
    ).push(MaterialPageRoute(builder: (_) => const EduScreen()));
    if (mounted && context.mounted) {
      final sc = context.read<CourseScheduleProvider>();
      if (mounted && context.mounted) {
        _redraw(() {
          _initializing = sc.courses.isEmpty;
        });
      }
      await sc.loadCachedCoursesIfAvailable();
      await _syncCourseReminders(sc);
      if (mounted && context.mounted) {
        _redraw(() {
          _hasCache = sc.courses.isNotEmpty;
          _initializing = false;
        });
      }
    }
  }
}
