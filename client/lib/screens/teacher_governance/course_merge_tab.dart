part of '../admin_teacher_governance_screen.dart';

class _CourseMergeTab extends StatefulWidget {
  const _CourseMergeTab(
      {required this.initialSubjectId,
      required this.initialSubjectName,
      required this.onMerged});
  final int? initialSubjectId;
  final String? initialSubjectName;
  final VoidCallback onMerged;
  @override
  State<_CourseMergeTab> createState() => _CourseMergeTabState();
}

class _CourseMergeTabState extends State<_CourseMergeTab>
    with AutomaticKeepAliveClientMixin {
  @override
  bool get wantKeepAlive => true;
  CancelToken? _teacherRequest;

  int _courseMergeStep = 0; // 0: 选择对象, 1: 确认名称与教师对应, 2: 预览并执行
  GovernanceCourseItem? _sourceCourse; // 被合并课程 (loser)
  GovernanceCourseItem? _targetCourse; // 目标保留课程 (keeper)
  final TextEditingController _finalCourseNameCtrl = TextEditingController();
  final TextEditingController _courseMergeReasonCtrl =
      TextEditingController(text: '学科与课程名称规范化合并');

  CourseTeacherSelection? _teachers;
  bool _isLoadingCourseTeachers = false;

  CourseMergeReview? _review;
  bool _isLoadingCoursePreview = false;
  bool _isExecutingCourseMerge = false;
  int _coursePreviewGeneration = 0;

  @override
  void initState() {
    super.initState();

    if (widget.initialSubjectId != null) {
      _sourceCourse = GovernanceCourseItem(
        id: widget.initialSubjectId!,
        name: widget.initialSubjectName ?? '课程 #${widget.initialSubjectId}',
        teacherCount: 0,
        ratingCount: 0,
        isMerged: false,
      );
    }
  }

  @override
  void dispose() {
    _teacherRequest?.cancel();
    _finalCourseNameCtrl.dispose();
    _courseMergeReasonCtrl.dispose();
    super.dispose();
  }

  void _swapCourseDirection() {
    setState(() {
      final temp = _sourceCourse;
      _sourceCourse = _targetCourse;
      _targetCourse = temp;
      _courseMergeStep = 0;
      _review = null;
      _teachers = null;
    });
  }

  Future<void> _goToCourseMergeStep1() async {
    if (_sourceCourse == null || _targetCourse == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('请先选择被合并课程和目标保留课程')),
      );
      return;
    }
    if (_sourceCourse!.id == _targetCourse!.id) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('被合并课程与目标课程不能是同一个')),
      );
      return;
    }

    setState(() {
      _isLoadingCourseTeachers = true;
    });

    _teacherRequest?.cancel();
    final token = _teacherRequest = CancelToken();
    try {
      final dio = context.read<AuthProvider>().dio;
      final result = await Future.wait([
        readCourseTeachers(dio, _sourceCourse!.id, token),
        readCourseTeachers(dio, _targetCourse!.id, token),
      ]);
      if (!mounted || token.isCancelled) return;
      final [sourceItems, targetItems] = result;

      setState(() {
        _teachers = CourseTeacherSelection(sourceItems, targetItems);
        _finalCourseNameCtrl.text = _targetCourse!.name;

        _isLoadingCourseTeachers = false;
        _courseMergeStep = 1;
      });
    } catch (e) {
      if (!mounted || token.isCancelled) return;
      setState(() {
        _isLoadingCourseTeachers = false;
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('加载教师失败: $e'), backgroundColor: Colors.red),
      );
    }
  }

  Future<void> _fetchCourseMergePreview() async {
    final finalName = _finalCourseNameCtrl.text.trim();
    if (finalName.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('请填写合并后的规范课程名称')),
      );
      return;
    }
    final reason = _courseMergeReasonCtrl.text.trim();
    if (reason.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('请填写合并治理原因')),
      );
      return;
    }

    FocusScope.of(context).unfocus();
    final requestGeneration = ++_coursePreviewGeneration;
    setState(() {
      _isLoadingCoursePreview = true;
      _review = null;
    });

    try {
      final dio = context.read<AuthProvider>().dio;
      final review = await CourseMergeReview.preview(
        dio,
        keeperId: _targetCourse!.id,
        loserId: _sourceCourse!.id,
        finalName: finalName,
        reason: reason,
        teacherPairs: _teachers!.selected,
      );
      if (!mounted || requestGeneration != _coursePreviewGeneration) return;
      setState(() {
        _review = review;
        _isLoadingCoursePreview = false;
        _courseMergeStep = 2;
      });
    } catch (e) {
      if (!mounted || requestGeneration != _coursePreviewGeneration) return;
      setState(() {
        _isLoadingCoursePreview = false;
        _courseMergeStep = 1;
      });
      final message = switch (e) {
        DioException() => AppFeedback.dioErrorMessage(e, fallback: '预览失败，请重试'),
        FormatException() => e.message,
        _ => '预览结果异常，请重新计算',
      };
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(message), backgroundColor: Colors.red),
      );
    }
  }

  Future<void> _executeCourseMerge() async {
    final review = _review;
    if (review == null || _isExecutingCourseMerge) return;
    final impact = review.impact;

    final confirmed = await showAppDialog<bool>(
      context: context,
      builder: _governanceDialog(
          context,
          (ctx) => AppAlertDialog(
                title: const Text('确认执行课程合并'),
                content: Text(
                  '将把「${_sourceCourse!.name}」(#${_sourceCourse!.id}) 并入「${_targetCourse!.name}」(#${_targetCourse!.id})。\n\n'
                  '• 合并后课程标准名称：${impact.finalCourseName}\n'
                  '• 独立迁入教师：${impact.migratingTeachers.length} 位\n'
                  '• 教师条目合并：${impact.pairedTeacherMerges.length} 对\n'
                  '• 评价迁移：${impact.ratingsMigrated} 条 (去重归档 ${impact.ratingsSoftDeleted} 条)\n\n'
                  '此操作不可逆，请确认是否继续？',
                ),
                actions: [
                  TextButton(
                    onPressed: () => Navigator.pop(ctx, false),
                    child: const Text('取消'),
                  ),
                  FilledButton(
                    style: appGlassButtonStyle(
                        context,
                        FilledButton.styleFrom(
                            backgroundColor: AppColors.brandPrimary),
                        fallbackBackground:
                            Theme.of(context).colorScheme.primary),
                    onPressed: () => Navigator.pop(ctx, true),
                    child: Text('确认合并为「${impact.finalCourseName}」'),
                  ),
                ],
              )),
    );

    if (confirmed != true || !mounted || review != _review) return;

    setState(() {
      _isExecutingCourseMerge = true;
    });

    try {
      await review.execute();
      if (!mounted) return;

      widget.onMerged();

      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('课程合并成功！'), backgroundColor: Colors.green),
      );

      setState(() {
        _isExecutingCourseMerge = false;
        _courseMergeStep = 0;
        _sourceCourse = null;
        _targetCourse = null;
        _review = null;
        _teachers = null;
      });
    } on DioException catch (e) {
      if (!mounted) return;
      setState(() {
        _isExecutingCourseMerge = false;
      });
      final data = e.response?.data;
      final code = data is Map ? data['code']?.toString() : null;

      if (code == 'GOVERNANCE_SNAPSHOT_STALE') {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('数据快照已过期，请重新计算影响预览'),
            backgroundColor: Colors.orange,
          ),
        );
        _fetchCourseMergePreview();
      } else {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(AppFeedback.dioErrorMessage(e, fallback: '课程合并执行失败')),
            backgroundColor: Colors.red,
          ),
        );
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _isExecutingCourseMerge = false;
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
            content:
                Text(e is FormatException ? e.message : '未能确认执行结果，请先核对合并记录'),
            backgroundColor: Colors.red),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return Column(
      children: [
        // 步骤进度条
        AppCardSurface(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          decoration: BoxDecoration(
            color: isDark ? AppColors.surfaceSecondaryDark : Colors.white,
            borderRadius: BorderRadius.zero,
            border: Border(
              bottom: BorderSide(
                color: isDark ? Colors.white12 : AppColors.borderNormalLight,
              ),
            ),
          ),
          child: Row(
            children: [
              _buildStepIndicator(0, '1. 选择课程', _courseMergeStep >= 0,
                  _courseMergeStep == 0, isDark),
              const Expanded(child: AppCardDivider(indent: 8, endIndent: 8)),
              _buildStepIndicator(1, '2. 确认对应', _courseMergeStep >= 1,
                  _courseMergeStep == 1, isDark),
              const Expanded(child: AppCardDivider(indent: 8, endIndent: 8)),
              _buildStepIndicator(2, '3. 预览执行', _courseMergeStep >= 2,
                  _courseMergeStep == 2, isDark),
            ],
          ),
        ),
        // 步骤主内容
        Expanded(
          child: switch (_courseMergeStep) {
            0 => AbsorbPointer(
                absorbing: _isLoadingCourseTeachers,
                child: _CourseSelection(
                  source: _sourceCourse,
                  target: _targetCourse,
                  busy: _isLoadingCourseTeachers,
                  swap: _swapCourseDirection,
                  onNext: _goToCourseMergeStep1,
                  pick: (source, course) => setState(() {
                    if (source) {
                      _sourceCourse = course;
                    } else {
                      _targetCourse = course;
                    }
                  }),
                )),
            1 => AbsorbPointer(
                absorbing: _isLoadingCoursePreview,
                child: _buildCourseMergeStep1(isDark)),
            2 => _buildCourseMergeStep2(isDark),
            _ => const SizedBox.shrink(),
          },
        ),
      ],
    );
  }

  Widget _buildStepIndicator(int stepIndex, String title, bool isCompleted,
      bool isActive, bool isDark) {
    const activeColor = AppColors.brandPrimary;
    final inactiveColor = isDark ? Colors.white38 : Colors.grey;

    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        CircleAvatar(
          radius: 10,
          backgroundColor: isActive || isCompleted
              ? activeColor
              : inactiveColor.withValues(alpha: 0.2),
          child: Text(
            '${stepIndex + 1}',
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.bold,
              color: isActive || isCompleted ? Colors.white : inactiveColor,
            ),
          ),
        ),
        const SizedBox(width: 6),
        Text(
          title,
          style: TextStyle(
            fontSize: 12,
            fontWeight: isActive ? FontWeight.bold : FontWeight.normal,
            color: isActive
                ? activeColor
                : (isDark ? Colors.white70 : Colors.black87),
          ),
        ),
      ],
    );
  }

  // Step 1: 确认名称与教师对应关系
  Widget _buildCourseMergeStep1(bool isDark) {
    return SingleChildScrollView(
      padding: const EdgeInsets.all(AppSpacing.md),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // 概览
          AppCard(
            margin: EdgeInsets.zero,
            color: isDark ? AppColors.surfaceSecondaryDark : Colors.white,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(AppRadius.md),
              side: BorderSide(
                color: isDark ? Colors.white12 : AppColors.borderNormalLight,
              ),
            ),
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      '「${_sourceCourse!.name}」',
                      style: const TextStyle(
                        fontWeight: FontWeight.bold,
                        color: Colors.red,
                      ),
                      textAlign: TextAlign.center,
                    ),
                  ),
                  const Icon(Icons.arrow_forward_rounded,
                      size: 20, color: Colors.grey),
                  Expanded(
                    child: Text(
                      '「${_targetCourse!.name}」',
                      style: const TextStyle(
                        fontWeight: FontWeight.bold,
                        color: Colors.green,
                      ),
                      textAlign: TextAlign.center,
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 16),

          // 1. 合并后的规范课程名
          Text(
            '1. 确认合并后的标准课程名称',
            style: TextStyle(
              fontSize: 14,
              fontWeight: FontWeight.bold,
              color: isDark ? Colors.white : AppColors.textPrimaryLight,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            '默认采用目标保留课程名，可点击快捷按钮选用原名或直接输入规范名称：',
            style: TextStyle(
              fontSize: 12,
              color: isDark ? Colors.white60 : Colors.black54,
            ),
          ),
          const SizedBox(height: 8),
          TextField(
            controller: _finalCourseNameCtrl,
            decoration: InputDecoration(
              labelText: '最终标准课程名 (必填)',
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(AppRadius.md),
              ),
              prefixIcon: const Icon(Icons.edit_note, size: 20),
            ),
          ),
          const SizedBox(height: 6),
          Wrap(
            spacing: 8,
            children: [
              ActionChip(
                label: Text('使用目标名: ${_targetCourse!.name}'),
                onPressed: () {
                  setState(() {
                    _finalCourseNameCtrl.text = _targetCourse!.name;
                  });
                },
              ),
              ActionChip(
                label: Text('使用原名: ${_sourceCourse!.name}'),
                onPressed: () {
                  setState(() {
                    _finalCourseNameCtrl.text = _sourceCourse!.name;
                  });
                },
              ),
            ],
          ),
          const SizedBox(height: 12),
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: isDark
                  ? AppColors.surfaceSecondaryDark
                  : AppColors.brandPrimary.withValues(alpha: 0.06),
              borderRadius: BorderRadius.circular(AppRadius.md),
              border: Border.all(
                color: AppColors.brandPrimary.withValues(alpha: 0.25),
              ),
            ),
            child: Row(
              children: [
                const Icon(
                  Icons.info_outline_rounded,
                  size: 18,
                  color: AppColors.brandPrimary,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    '已开启规范回流：原课程名「${_sourceCourse!.name}」将自动登记为目标规范别名，旧课表提评与搜索无缝重定向。',
                    style: TextStyle(
                      fontSize: 12,
                      color:
                          isDark ? Colors.white70 : AppColors.textPrimaryLight,
                      height: 1.4,
                    ),
                  ),
                ),
              ],
            ),
          ),

          const AppCardDivider(height: 24),

          CourseTeacherEditor(selection: _teachers!),
          const AppCardDivider(height: 24),

          // 3. 合并原因
          Text(
            '3. 合并治理原因 (必填)',
            style: TextStyle(
              fontSize: 14,
              fontWeight: FontWeight.bold,
              color: isDark ? Colors.white : AppColors.textPrimaryLight,
            ),
          ),
          const SizedBox(height: 8),
          TextField(
            controller: _courseMergeReasonCtrl,
            decoration: InputDecoration(
              labelText: '操作原因',
              hintText: '如：学科更名、不同写法合并、教务导入重复等',
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(AppRadius.md),
              ),
            ),
          ),

          const SizedBox(height: 24),

          // 按钮栏
          Row(
            children: [
              Expanded(
                child: OutlinedButton(
                  style: appGlassButtonStyle(
                      context,
                      OutlinedButton.styleFrom(
                        minimumSize: const Size(0, 48),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(AppRadius.md),
                        ),
                      )),
                  onPressed: () => setState(() => _courseMergeStep = 0),
                  child: const Text('上一步：重新选课'),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                flex: 2,
                child: FilledButton(
                  style: appGlassButtonStyle(
                      context,
                      FilledButton.styleFrom(
                        backgroundColor: AppColors.brandPrimary,
                        minimumSize: const Size(0, 48),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(AppRadius.md),
                        ),
                      ),
                      fallbackBackground:
                          Theme.of(context).colorScheme.primary),
                  onPressed:
                      _isLoadingCoursePreview ? null : _fetchCourseMergePreview,
                  child: _isLoadingCoursePreview
                      ? const SizedBox(
                          width: 20,
                          height: 20,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: Colors.white,
                          ),
                        )
                      : const Text(
                          '下一步：计算影响并预览',
                          style: TextStyle(
                              fontSize: 15, fontWeight: FontWeight.bold),
                        ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildCourseMergeStep2(bool isDark) {
    if (_isLoadingCoursePreview) {
      return const Center(child: CircularProgressIndicator());
    }

    final review = _review;
    if (review == null) {
      return const Center(child: Text('无可用预览数据'));
    }

    return _CourseImpact(
        p: review.impact,
        source: _sourceCourse!,
        target: _targetCourse!,
        executing: _isExecutingCourseMerge,
        onSubmit: _executeCourseMerge,
        onEdit: () => setState(() {
              _review = null;
              _courseMergeStep = 1;
            }));
  }
}
