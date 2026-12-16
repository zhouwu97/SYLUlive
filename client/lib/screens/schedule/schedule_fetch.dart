part of '../course_schedule_screen.dart';

const Duration _courseFetchTimeout = Duration(seconds: 25);

extension _ScheduleFetch on _CourseScheduleScreenState {
  /// 从教务系统重新获取课表。
  Future<void> _fetchCourses(BuildContext context) async {
    if (_isFetchingCourses) return;
    final edu = context.read<EduProvider>();
    final sc = context.read<CourseScheduleProvider>();

    final openingGeneration = sc.contextGeneration;

    final messenger = ScaffoldMessenger.of(context);

    if (!edu.isBound) {
      messenger.showSnackBar(const SnackBar(content: Text('请先绑定教务账号')));
      return;
    }

    final academicController = context.read<AcademicSessionController>();
    final academicReady = await ensureAcademicSessionForRead(
      context,
      controller: academicController,
      coordinator: _coordinatorOrNull(),
    );

    if (!mounted ||
        !context.mounted ||
        openingGeneration != sc.contextGeneration) {
      return;
    }

    if (!academicReady) {
      messenger.showSnackBar(
        const SnackBar(content: Text('教务会话尚未恢复，未开始拉取课表；请按提示登录后重试')),
      );
      return;
    }

    final confirm = await showAppDialog<bool>(
      context: context,
      builder: (context) => AppAlertDialog(
        title: const Text('从教务刷新'),
        content: const Text('将从教务系统重新拉取当前学期课表，并覆盖当前教务课表数据。自定义课程会保留。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text('取消',
                style:
                    TextStyle(color: AppThemeTokens.of(context).textSecondary)),
          ),
          ElevatedButton(
            onPressed: () => Navigator.pop(context, true),
            style: ElevatedButton.styleFrom(
                backgroundColor: AppThemeTokens.of(context).primary,
                foregroundColor: AppThemeTokens.of(context).onPrimary),
            child: const Text('刷新'),
          ),
        ],
      ),
    );

    if (confirm != true ||
        !mounted ||
        !context.mounted ||
        openingGeneration != sc.contextGeneration) {
      return;
    }

    if (mounted && context.mounted) {
      _redraw(() {
        _isFetchingCourses = true;
        _initializing = sc.courses.isEmpty;
      });
    }

    final navigator = Navigator.of(context, rootNavigator: true);
    final progress = DialogRoute<void>(
      context: context,
      barrierDismissible: false,
      barrierColor: Colors.black54,
      builder: (_) => const AppSolidSurfaceScope(
          child: PopScope(canPop: false, child: CourseFetchProgressDialog())),
    );
    unawaited(navigator.push(progress));
    void closeProgress() {
      if (progress.isActive) navigator.removeRoute(progress);
    }

    bool current() => mounted && sc.contextGeneration == openingGeneration;

    final requestedTerm = sc.currentTerm;
    final requestedGeneration = sc.contextGeneration;
    try {
      final result = await edu
          .getCourses(requestedTerm.year, requestedTerm.semester,
              providerTermId: requestedTerm.providerTermId)
          .timeout(_courseFetchTimeout);
      if (mounted &&
          context.mounted &&
          (sc.contextGeneration != requestedGeneration ||
              sc.currentTerm.id != requestedTerm.id)) {
        return;
      }

      if (!mounted || !context.mounted) return;

      if (result == null || !result.success) {
        closeProgress(); // 关闭加载弹窗
        final errorMsg = result?.errorMessage ?? '未知错误';
        AppFeedback.showErrorDialog(
          context,
          title: '获取课表失败',
          message:
              '这次没有拿到课表，页面会继续保留当前数据。\n\n可能原因：\n1. 教务系统临时不可用或网络波动。\n2. 教务登录状态过期，需要重新绑定。\n3. 当前学期暂时没有课表数据。\n\n详细原因：$errorMsg',
        );
        return;
      }

      final courses = result.data ?? const <Map<String, dynamic>>[];
      if (courses.isEmpty) {
        closeProgress(); // 关闭加载弹窗
        AppFeedback.showErrorDialog(
          context,
          title: '没有可导入的课程',
          message: '教务系统返回了空课表。请确认选择的是当前学期；如果学期正确，可能是学校暂未开放该学期课表。',
        );
        return;
      }

      final imported = await sc.applyFetchedCourses(courses);
      if (!mounted || !context.mounted || !current()) return;
      if (imported == 0) {
        closeProgress();
        AppFeedback.showErrorDialog(context,
            title: '导入未完成',
            message: sc.errorMessage ?? '没有可导入的课程，请检查课表内容与隐藏设置。');
        return;
      }

      // 课表成功读取是本机教务会话已实际可用的明确节点；若登录后的
      // 身份声明因短暂网络故障未送达，这里补一次并把失败明确反馈给用户。
      final bindingWarning =
          await _coordinatorOrNull()?.synchronizeIdentityBinding(force: true);

      if (!mounted || !context.mounted || !current()) return;

      Object? reminderError;
      try {
        await _syncCourseReminders(sc);
      } catch (error) {
        reminderError = error;
      }

      if (!mounted || !context.mounted || !current()) return;

      if (mounted && context.mounted) {
        _redraw(() {
          _hasCache = sc.courses.isNotEmpty;
          _didLoad = true;
        });
      }

      closeProgress();

      messenger.showSnackBar(
        SnackBar(
          content: Text(
            sc.isMemoryOnly
                ? '本机保存已关闭，课表仅供本次查看'
                : reminderError != null
                    ? '课表已拉取，但课程提醒同步失败；课表数据已保存。'
                    : bindingWarning != null
                        ? '课表已拉取，但教务身份暂未同步；联网后会自动重试。'
                        : '课表已拉取。首次导入请点击顶部“设置周数”，选择开学第一天。',
          ),
          duration: const Duration(seconds: 4),
        ),
      );

      if (!sc.isMemoryOnly) _showFetchSuccess(context, sc.courses.length);
    } on TimeoutException {
      if (mounted && context.mounted && current()) {
        closeProgress();
        AppFeedback.showErrorDialog(
          context,
          title: '获取课表超时',
          message:
              '已经等待 ${_courseFetchTimeout.inSeconds} 秒，教务系统仍未返回结果。\n\n你可以稍后重试，或先检查教务账号是否仍然有效；当前页面不会继续卡在加载中。',
        );
      }
    } catch (e) {
      if (mounted && context.mounted && current()) {
        closeProgress();
        AppFeedback.showErrorDialog(
          context,
          title: '导入过程异常',
          message: '课表导入未完成。\n\n详细原因：$e',
        );
      }
    } finally {
      closeProgress();

      if (mounted && context.mounted) {
        _redraw(() {
          _isFetchingCourses = false;
          _initializing = false;
          _hasCache = sc.courses.isNotEmpty;
        });
      }
    }
  }

  void _showFetchSuccess(BuildContext context, int count) {
    final navigator = Navigator.of(context, rootNavigator: true);
    final success = DialogRoute<void>(
        context: context,
        barrierDismissible: false,
        barrierColor: Colors.black26,
        builder: (ctx) => AppSolidSurfaceScope(
              child: Center(
                child: TweenAnimationBuilder<double>(
                  tween: Tween(begin: 0.0, end: 1.0),
                  duration: const Duration(milliseconds: 500),
                  curve: Curves.elasticOut,
                  builder: (context, value, child) {
                    return Transform.scale(
                      scale: value,
                      child: AppCardSurface(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 32,
                          vertical: 24,
                        ),
                        decoration: BoxDecoration(
                          color: AppThemeTokens.of(context).card,
                          borderRadius: BorderRadius.circular(24),
                          boxShadow: [
                            BoxShadow(
                              color: Colors.black.withValues(alpha: 0.1),
                              blurRadius: 20,
                              spreadRadius: 5,
                            ),
                          ],
                        ),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Container(
                              padding: const EdgeInsets.all(12),
                              decoration: BoxDecoration(
                                color: Colors.green.shade50,
                                shape: BoxShape.circle,
                              ),
                              child: const Icon(
                                Icons.check_circle,
                                color: Colors.green,
                                size: 48,
                              ),
                            ),
                            const SizedBox(height: 16),
                            Text(
                              '导入成功！',
                              style: TextStyle(
                                fontSize: 18,
                                fontWeight: FontWeight.bold,
                                color: Theme.of(context).colorScheme.onSurface,
                                decoration: TextDecoration.none,
                              ),
                            ),
                            const SizedBox(height: 8),
                            Text(
                              '已为您更新 $count 门课程',
                              style: TextStyle(
                                fontSize: 14,
                                color: AppThemeTokens.of(context).textSecondary,
                                decoration: TextDecoration.none,
                                fontWeight: FontWeight.normal,
                              ),
                            ),
                          ],
                        ),
                      ),
                    );
                  },
                ),
              ),
            ));
    unawaited(navigator.push(success));
    Future.delayed(const Duration(milliseconds: 1500), () {
      if (success.isActive) navigator.removeRoute(success);
    });
  }

  Future<void> _openCoursePullSheet(BuildContext context) async {
    if (_isFetchingCourses || _isImportingCourses) return;

    final edu = context.read<EduProvider>();
    final sc = context.read<CourseScheduleProvider>();

    final generation = sc.contextGeneration;

    if (!edu.isBound) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('请先绑定教务账号')),
      );
      return;
    }

    final controller = context.read<AcademicSessionController>();
    final ready = await ensureAcademicSessionForRead(
      context,
      controller: controller,
      coordinator: _coordinatorOrNull(),
    );

    if (!ready ||
        !mounted ||
        !context.mounted ||
        generation != sc.contextGeneration) {
      return;
    }

    final result = await CourseImportSheet.show(
      context,
      eduProvider: edu,
      initialYear: sc.currentTerm.year,
      initialSemester: sc.currentTerm.semester,
    );

    if (result == null ||
        !mounted ||
        !context.mounted ||
        generation != sc.contextGeneration) {
      return;
    }

    final confirm = await CoursePreviewSheet.show(
      context,
      courses: result.courses,
      year: result.year,
      semester: result.semester,
      termTitle: result.term.title,
      eduProvider: edu,
    );

    if (confirm != true ||
        !mounted ||
        !context.mounted ||
        generation != sc.contextGeneration) {
      return;
    }

    final oldTerm = sc.currentTerm;
    final sameTerm = oldTerm.id == result.term.id;
    final targetTerm = result.term;

    _redraw(() {
      _isFetchingCourses = true;
      _isImportingCourses = true;
      _didLoad = true;
      _initializing = false;
    });

    try {
      final session = sc.sessionKey;

      final importedCount = await sc.applyFetchedCoursesForTerm(
        term: targetTerm,
        rawCourses: result.courses,
        resetHidden: true,
      );

      if (!mounted || !context.mounted || sc.sessionKey != session) return;

      if (importedCount == 0) {
        final rawCount = result.courses.length;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              sc.errorMessage ??
                  (rawCount == 0
                      ? '该学期没有可导入的课程，请确认学期是否正确'
                      : '课表已获取但解析失败，请检查课程字段格式'),
            ),
          ),
        );
        return;
      }

      if (sc.currentTerm.id != targetTerm.id) return;
      final loadedGeneration = sc.contextGeneration;
      await _syncCourseReminders(sc);
      if (!mounted ||
          !context.mounted ||
          loadedGeneration != sc.contextGeneration) {
        return;
      }

      _redraw(() {
        _resetWeekPager(sc, _pageAnchorDate(sc));
        _initializing = false;
        _didLoad = true;
        _hasCache = sc.courses.isNotEmpty;
      });

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            sc.isMemoryOnly
                ? '本机保存已关闭，课表仅供本次查看'
                : sameTerm
                    ? '当前学期课表已刷新'
                    : '已拉取并切换到 ${sc.currentTerm.title}',
          ),
        ),
      );
    } catch (e) {
      if (!mounted || !context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('课表拉取失败：$e')),
      );
    } finally {
      if (mounted && context.mounted) {
        _redraw(() {
          _isFetchingCourses = false;
          _isImportingCourses = false;
          _initializing = false;
          _hasCache = sc.courses.isNotEmpty;
        });
      }
    }
  }

  Future<void> _openTermSwitchSheet(BuildContext context) async {
    if (_isFetchingCourses || _isImportingCourses) return;

    final edu = context.read<EduProvider>();
    final sc = context.read<CourseScheduleProvider>();
    final messenger = ScaffoldMessenger.of(context);

    final generation = sc.contextGeneration;
    final session = sc.sessionKey;

    final term = await CourseTermSwitchSheet.show(
      context,
      currentTerm: sc.currentTerm,
      enrollmentYear: edu.enrollmentYear,
    );

    if (term == null || !mounted || generation != sc.contextGeneration) return;

    _redraw(() {
      _didLoad = true;
      _initializing = false;
    });

    final restored = await sc.switchTerm(term, loadCache: true);

    if (!mounted || sc.sessionKey != session) return;

    if (!restored && sc.errorMessage != null) {
      messenger.showSnackBar(
        SnackBar(content: Text(sc.errorMessage!)),
      );
    }

    _redraw(() {
      _resetWeekPager(sc, _pageAnchorDate(sc));
      _hasCache = sc.courses.isNotEmpty;
      _initializing = false;
      _didLoad = true;
    });
  }
}
