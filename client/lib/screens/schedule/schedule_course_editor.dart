part of '../course_schedule_screen.dart';

extension _ScheduleCourseEditor on _CourseScheduleScreenState {
  Future<void> _pickSemesterStart(BuildContext context) async {
    final sc = context.read<CourseScheduleProvider>();
    final generation = sc.contextGeneration;
    final picked = await CourseSemesterStartPicker.show(
      context,
      term: sc.currentTerm,
      initialMonday: sc.semesterStart,
    );
    if (picked != null &&
        mounted &&
        context.mounted &&
        generation == sc.contextGeneration) {
      await sc.setSemesterStart(picked);
      if (!mounted || !context.mounted || generation != sc.contextGeneration) {
        return;
      }
      if (sc.semesterStart != picked) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('开学第一周保存失败，请重试')),
        );
        return;
      }

      // 保存后立即刷新当前周和 PageController 的共同基准，避免页面仍停留在旧周。
      _redraw(() {
        _lastTermId = sc.currentTerm.id;
        _lastSemesterStart = sc.semesterStart;
        _resetWeekPager(sc, _pageAnchorDate(sc));
      });

      await _syncCourseReminders(sc);
      if (!mounted || !context.mounted) return;
      final savedStart = sc.semesterStart!;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            '开学第一周已更新：${_ymd(savedStart)}（周一）',
          ),
        ),
      );
    }
  }

  Future<void> _openNoticeImport(CourseScheduleProvider sc) async {
    if (!sc.canMutateSchedule) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('请先同步教务课表，再添加 AI 识别的课程')),
      );
      return;
    }
    final auth = context.read<AuthProvider>();
    final authEpoch = auth.accountSessionEpoch;
    final userId = auth.user?.id;
    final generation = sc.contextGeneration;
    final termId = sc.currentTerm.id;
    bool isSameSession() =>
        mounted &&
        auth.isLoggedIn &&
        auth.accountSessionEpoch == authEpoch &&
        auth.user?.id == userId &&
        sc.contextGeneration == generation &&
        sc.currentTerm.id == termId &&
        sc.isSessionReady;

    if (sc.semesterStart == null) await _pickSemesterStart(context);
    final start = sc.semesterStart;
    if (!mounted || start == null || userId == null || !isSameSession()) return;
    bool isCurrent() => isSameSession() && sc.semesterStart == start;

    _redraw(() => _isImportingCourses = true);
    try {
      final outcome = await showAppModalBottomSheet<CourseNoticeImportOutcome>(
        context: context,
        isScrollControlled: true,
        useRootNavigator: true,
        useSafeArea: true,
        isDismissible: false,
        enableDrag: false,
        showDragHandle: false,
        constraints: const BoxConstraints(maxWidth: 540),
        backgroundColor: AppThemeTokens.of(context).background,
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
        ),
        builder: (_) => CourseNoticeImportSheet(
          auth: auth,
          schedule: sc,
          semesterStart: start,
          isCurrent: isCurrent,
        ),
      );
      if (!mounted || outcome == null || !isCurrent()) return;
      _redraw(() {
        _hasCache = sc.courses.isNotEmpty;
        _resetWeekPager(sc, _weekStartForPage(sc, outcome.firstWeek - 1));
      });
      final count = outcome.count;
      final conflict = outcome.conflicts ? '，与已有课程时间重叠' : '';
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            count == 0 ? '识别到的课程已在课表中' : '已添加 $count 门课程$conflict',
          ),
        ),
      );
      if (count > 0) {
        unawaited(_syncCourseReminders(sc).catchError((Object _) {}));
      }
    } finally {
      if (mounted) _redraw(() => _isImportingCourses = false);
    }
  }

  Future<void> _showAddCourseDialog(BuildContext context,
      {CourseBlock? editCourse}) async {
    final sc = context.read<CourseScheduleProvider>();
    final generation = sc.contextGeneration;
    final termId = sc.currentTerm.id;
    final json = TextEditingController();
    final classLabel = TextEditingController();
    try {
      await showTimetableCourseEditor(
        context,
        editCourse: editCourse,
        currentWeek: sc.getAcademicWeek(_weekStart) ?? 1,
        maxWeek: sc.currentTerm.maxWeek,
        maxSection: sc.periodSlotCount < 12 ? 12 : sc.periodSlotCount,
        isCurrent: () =>
            mounted &&
            generation == sc.contextGeneration &&
            termId == sc.currentTerm.id,
        scopeChangedMessage: '账号或学期已切换，请关闭后重新打开课表',
        dialogBuilder: AppAlertDialog.new,
        onSave: (draft) async {
          if (editCourse == null) {
            await sc.addCustomCourse(
                name: draft.name,
                weekday: draft.weekday,
                startSection: draft.startSection,
                endSection: draft.endSection,
                startWeek: draft.weeks.first,
                endWeek: draft.weeks.last,
                teacher: draft.teacher,
                location: draft.location);
          } else {
            await sc.editCustomCourse(
                id: editCourse.id,
                name: draft.name,
                weekday: draft.weekday,
                startSection: draft.startSection,
                endSection: draft.endSection,
                startWeek: draft.weeks.first,
                endWeek: draft.weeks.last,
                teacher: draft.teacher,
                location: draft.location,
                note: draft.note);
          }
        },
        onSaved: () {
          if (!mounted || generation != sc.contextGeneration) return;
          unawaited(_syncCourseReminders(sc).catchError((Object _) {}));
          _redraw(() => _hasCache = true);
        },
        importTab: (
          content: LegacyCourseJsonPanel(
              jsonController: json, classController: classLabel),
          action: (ctx) => FilledButton(
                onPressed: () {
                  if (mounted && generation == sc.contextGeneration) {
                    _handleAiImport(ctx, json.text);
                  }
                },
                child: const Text('解析并导入'),
              ),
        ),
      );
    } finally {
      json.dispose();
      classLabel.dispose();
    }
  }

  // ====== 课程详情 ======
  Future<void> _showDetail(CourseBlock c) async {
    final sc = context.read<CourseScheduleProvider>();
    final generation = sc.contextGeneration;
    final currentWeek = sc.getAcademicWeek(_weekStart) ?? 1;
    final changed = await CourseDetailSheet.show(
      context,
      course: c,
      currentAcademicWeek: currentWeek,
      onEditCustomCourse: () => _showAddCourseDialog(context, editCourse: c),
      onDeleteCustomCourse: () => _confirmDeleteCourse(c),
    );
    if (changed == true && mounted && generation == sc.contextGeneration) {
      await _syncCourseReminders(sc);
    }
  }

  Future<void> _showCancelledCourses(CourseScheduleProvider provider) async {
    final generation = provider.contextGeneration;
    await CancelledCoursesSheet.show(context, provider: provider);
    if (mounted && generation == provider.contextGeneration) {
      await _syncCourseReminders(provider);
    }
  }

  Future<void> _confirmDeleteCourse(CourseBlock c) async {
    final sc = context.read<CourseScheduleProvider>();
    final generation = sc.contextGeneration;

    final confirmed = await showAppDialog<bool>(
      context: context,
      builder: (ctx) => AppAlertDialog(
        title: const Text('删除课程'),
        content: const Text('确定要删除这门自定义课程吗？'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('取消'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text(
              '删除',
              style: TextStyle(color: Colors.red),
            ),
          ),
        ],
      ),
    );

    if (confirmed == true && mounted && generation == sc.contextGeneration) {
      await sc.removeCustomCourse(c.id);
      if (generation != sc.contextGeneration) return;

      if (mounted) _redraw(() {});
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('课程已删除')),
        );
      }
    }
  }
}
