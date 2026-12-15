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
  Map<String, dynamic>? _previewRequest;

  int _courseMergeStep = 0; // 0: 选择对象, 1: 确认名称与教师对应, 2: 预览并执行
  GovernanceCourseItem? _sourceCourse; // 被合并课程 (loser)
  GovernanceCourseItem? _targetCourse; // 目标保留课程 (keeper)
  final TextEditingController _finalCourseNameCtrl = TextEditingController();
  final TextEditingController _courseMergeReasonCtrl =
      TextEditingController(text: '学科与课程名称规范化合并');
  final bool _registerCourseAlias = true;

  List<TeacherGovernanceTeacherItem> _sourceCourseTeachers = [];
  List<TeacherGovernanceTeacherItem> _targetCourseTeachers = [];
  bool _isLoadingCourseTeachers = false;
  String? _courseTeachersError;

  // 教师对应关系: sourceTeacherId -> targetTeacherId? (null 表示独立保留为新教师)
  final Map<int, int?> _courseTeacherPairings = {};
  // 合并后的教师名称: sourceTeacherId -> finalTeacherName
  final Map<int, String> _courseTeacherFinalNames = {};

  CourseMergePreviewResult? _coursePreview;
  bool _isLoadingCoursePreview = false;
  String? _coursePreviewError;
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

  Future<List<TeacherGovernanceTeacherItem>> _courseTeachers(
      Dio dio, int id, CancelToken token) async {
    final rows = <TeacherGovernanceTeacherItem>[];
    int? cursor;
    while (true) {
      final page =
          await readGovernanceTeachers(dio, token, subjectId: id, cursor: cursor);
      rows.addAll(page.items);
      if (!page.hasMore) return rows;
      if (page.nextCursor == null || page.nextCursor == cursor) {
        throw const FormatException('教师分页游标无效');
      }
      cursor = page.nextCursor;
    }
  }

  void _swapCourseDirection() {
    setState(() {
      final temp = _sourceCourse;
      _sourceCourse = _targetCourse;
      _targetCourse = temp;
      _courseMergeStep = 0;
      _coursePreview = null;
      _coursePreviewError = null;
      _courseTeacherPairings.clear();
      _courseTeacherFinalNames.clear();
      _sourceCourseTeachers.clear();
      _targetCourseTeachers.clear();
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
      _courseTeachersError = null;
    });

    try {
      final dio = context.read<AuthProvider>().dio;
      _teacherRequest?.cancel();
      final token = _teacherRequest = CancelToken();
      final result = await Future.wait([
        _courseTeachers(dio, _sourceCourse!.id, token),
        _courseTeachers(dio, _targetCourse!.id, token),
      ]);
      if (!mounted || token.isCancelled) return;
      final [sourceItems, targetItems] = result;

      setState(() {
        _sourceCourseTeachers = sourceItems;
        _targetCourseTeachers = targetItems;
        _finalCourseNameCtrl.text = _targetCourse!.name;
        _courseTeacherPairings.clear();
        _courseTeacherFinalNames.clear();

        // 默认匹配策略：若源课程教师与目标课程教师完全同名，预选配对；否则独立迁入
        for (final st in _sourceCourseTeachers) {
          final matchedTarget = _targetCourseTeachers
              .where((tt) =>
                  tt.name.trim().toLowerCase() == st.name.trim().toLowerCase())
              .firstOrNull;
          if (matchedTarget != null) {
            _courseTeacherPairings[st.id] = matchedTarget.id;
            _courseTeacherFinalNames[st.id] = matchedTarget.name;
          } else {
            _courseTeacherPairings[st.id] = null; // 独立迁入保留
            _courseTeacherFinalNames[st.id] = st.name;
          }
        }

        _isLoadingCourseTeachers = false;
        _courseMergeStep = 1;
      });
    } catch (e) {
      if (!mounted || _teacherRequest!.isCancelled) return;
      setState(() {
        _isLoadingCourseTeachers = false;
        _courseTeachersError = '加载课程授课教师失败: $e';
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
      _coursePreviewError = null;
      _coursePreview = null;
    });

    try {
      final dio = context.read<AuthProvider>().dio;
      final teacherPairsPayload = <Map<String, dynamic>>[];
      for (final entry in _courseTeacherPairings.entries) {
        if (entry.value != null) {
          final sourceId = entry.key;
          final targetId = entry.value!;
          final finalTeacherName =
              _courseTeacherFinalNames[sourceId]?.trim() ?? '';
          teacherPairsPayload.add({
            'loser_teacher_id': sourceId,
            'keeper_teacher_id': targetId,
            if (finalTeacherName.isNotEmpty)
              'final_teacher_name': finalTeacherName,
          });
        }
      }

      final payload = <String, dynamic>{
        "reason": reason,
        'keeper_subject_id': _targetCourse!.id,
        'loser_subject_ids': [_sourceCourse!.id],
        'final_course_name': finalName,
        'register_course_aliases': _registerCourseAlias,
        'teacher_pairs': teacherPairsPayload,
      };

      final res = await dio.post(
        '/admin/teacher-governance/course-merge-preview',
        data: payload,
      );

      if (!mounted || requestGeneration != _coursePreviewGeneration) return;
      final data = res.data;
      if (data is Map) {
        setState(() {
          _previewRequest = payload;
          _coursePreview = CourseMergePreviewResult.fromJson(
            Map<String, dynamic>.from(data),
          );
          _isLoadingCoursePreview = false;
          _courseMergeStep = 2;
        });
      } else {
        setState(() {
          _isLoadingCoursePreview = false;
          _coursePreviewError = '预览响应格式异常';
        });
      }
    } on DioException catch (e) {
      if (!mounted || requestGeneration != _coursePreviewGeneration) return;
      final err = e.response?.data is Map ? e.response?.data['error'] : null;
      setState(() {
        _isLoadingCoursePreview = false;
        _coursePreviewError = err?.toString() ?? '预览失败: ${e.message}';
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(_coursePreviewError!),
          backgroundColor: Colors.red,
        ),
      );
    } catch (e) {
      if (!mounted || requestGeneration != _coursePreviewGeneration) return;
      setState(() {
        _isLoadingCoursePreview = false;
        _coursePreviewError = '预览异常: $e';
      });
    }
  }

  Future<void> _executeCourseMerge() async {
    if (_coursePreview == null || !_coursePreview!.mergeAllowed) return;

    final confirmed = await showAppDialog<bool>(
      context: context,
      builder: _governanceDialog(
          context,
          (ctx) => AppAlertDialog(
                title: const Text('确认执行课程合并'),
                content: Text(
                  '将把「${_sourceCourse!.name}」(#${_sourceCourse!.id}) 并入「${_targetCourse!.name}」(#${_targetCourse!.id})。\n\n'
                  '• 合并后课程标准名称：${_coursePreview!.finalCourseName}\n'
                  '• 独立迁入教师：${_coursePreview!.migratingTeachers.length} 位\n'
                  '• 教师条目合并：${_coursePreview!.pairedTeacherMerges.length} 对\n'
                  '• 评价迁移：${_coursePreview!.ratingsMigrated} 条 (去重归档 ${_coursePreview!.ratingsSoftDeleted} 条)\n\n'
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
                    child: Text('确认合并为「${_coursePreview!.finalCourseName}」'),
                  ),
                ],
              )),
    );

    if (confirmed != true || !mounted) return;

    setState(() {
      _isExecutingCourseMerge = true;
    });

    try {
      final dio = context.read<AuthProvider>().dio;
// 只执行刚被确认的同一份配对与名称，不能从输入框重建另一份方案。
      final payload = {
        ..._previewRequest!,
        'snapshot_token': _coursePreview!.snapshotToken
      };

      final res = await dio.post(
        '/admin/teacher-governance/course-merge',
        data: payload,
      );

      if (!mounted) return;
      final msg = res.data is Map && res.data['message'] != null
          ? res.data['message'].toString()
          : '课程合并成功！';

      widget.onMerged();

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(msg), backgroundColor: Colors.green),
      );

      setState(() {
        _isExecutingCourseMerge = false;
        _courseMergeStep = 0;
        _sourceCourse = null;
        _targetCourse = null;
        _coursePreview = null;
        _sourceCourseTeachers.clear();
        _targetCourseTeachers.clear();
        _courseTeacherPairings.clear();
        _courseTeacherFinalNames.clear();
      });

      _previewRequest = null;
    } on DioException catch (e) {
      if (!mounted) return;
      setState(() {
        _isExecutingCourseMerge = false;
      });
      final data = e.response?.data;
      final code = data is Map ? data['code']?.toString() : null;
      final err = data is Map ? data['error']?.toString() : null;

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
            content: Text(err ?? '课程合并执行失败: ${e.message}'),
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
        SnackBar(content: Text('合并执行失败: $e'), backgroundColor: Colors.red),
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
          if (_courseTeachersError != null) ...[
            Container(
              padding: const EdgeInsets.all(AppSpacing.md),
              margin: const EdgeInsets.only(bottom: 12),
              decoration: BoxDecoration(
                color: Colors.red.withValues(alpha: 0.1),
                borderRadius: BorderRadius.circular(AppRadius.md),
              ),
              child: Row(
                children: [
                  const Icon(Icons.error_outline, color: Colors.red, size: 20),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      _courseTeachersError!,
                      style: const TextStyle(color: Colors.red),
                    ),
                  ),
                  TextButton(
                    onPressed: _goToCourseMergeStep1,
                    child: const Text('重试'),
                  ),
                ],
              ),
            ),
          ],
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

          // 2. 授课教师迁移与合并方案
          Row(
            children: [
              Text(
                '2. 授课教师迁移与合并规划',
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.bold,
                  color: isDark ? Colors.white : AppColors.textPrimaryLight,
                ),
              ),
              const SizedBox(width: 8),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                decoration: BoxDecoration(
                  color: AppColors.brandPrimary.withValues(alpha: 0.15),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Text(
                  '${_sourceCourseTeachers.length} 位源教师',
                  style: const TextStyle(
                    fontSize: 11,
                    color: AppColors.brandPrimary,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            '源课程下的不同教师迁入目标后将独立保留；若确认为同一位教师，请选择合并目标并去重评价：',
            style: TextStyle(
              fontSize: 12,
              color: isDark ? Colors.white60 : Colors.black54,
            ),
          ),
          const SizedBox(height: 12),

          if (_sourceCourseTeachers.isEmpty) ...[
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(AppSpacing.md),
              decoration: BoxDecoration(
                color:
                    isDark ? const Color(0xFF1E293B) : const Color(0xFFF1F5F9),
                borderRadius: BorderRadius.circular(AppRadius.md),
              ),
              child: const Text(
                '原课程下暂无活动授课教师，合并将直接归并课程实体元数据并重定向旧 ID。',
                style: TextStyle(fontSize: 12.5),
              ),
            ),
          ] else ...[
            ..._sourceCourseTeachers.map((st) {
              final pairedTargetId = _courseTeacherPairings[st.id];
              final isPaired = pairedTargetId != null;

              return AppCard(
                margin: const EdgeInsets.only(bottom: 10),
                color: isDark ? AppColors.surfaceSecondaryDark : Colors.white,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(AppRadius.md),
                  side: BorderSide(
                    color: isPaired
                        ? AppColors.brandPrimary.withValues(alpha: 0.5)
                        : (isDark
                            ? Colors.white12
                            : AppColors.borderNormalLight),
                    width: isPaired ? 1.5 : 1,
                  ),
                ),
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          CircleAvatar(
                            radius: 12,
                            child: Text(st.name.isNotEmpty ? st.name[0] : '?',
                                style: const TextStyle(fontSize: 11)),
                          ),
                          const SizedBox(width: 8),
                          Text(
                            st.name,
                            style: const TextStyle(
                                fontWeight: FontWeight.bold, fontSize: 14),
                          ),
                          const SizedBox(width: 6),
                          Text(
                            '#${st.id} · ${st.ratingCount} 条评价',
                            style: TextStyle(
                              fontSize: 12,
                              color: isDark ? Colors.white60 : Colors.black54,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      // 单选：独立迁入 vs 合并
                      Row(
                        children: [
                          ChoiceChip(
                            label: const Text('独立迁入目标课程 (推荐)'),
                            selected: !isPaired,
                            onSelected: (val) {
                              if (val) {
                                setState(() {
                                  _courseTeacherPairings[st.id] = null;
                                  _courseTeacherFinalNames[st.id] = st.name;
                                });
                              }
                            },
                          ),
                          const SizedBox(width: 8),
                          ChoiceChip(
                            label: const Text('与目标教师合并'),
                            selected: isPaired,
                            onSelected: (val) {
                              if (val && _targetCourseTeachers.isNotEmpty) {
                                setState(() {
                                  // 选第一个或名字同名的目标教师
                                  final match = _targetCourseTeachers
                                      .where((tt) =>
                                          tt.name.trim() == st.name.trim())
                                      .firstOrNull;
                                  final chosen =
                                      match ?? _targetCourseTeachers.first;
                                  _courseTeacherPairings[st.id] = chosen.id;
                                  _courseTeacherFinalNames[st.id] = chosen.name;
                                });
                              }
                            },
                          ),
                        ],
                      ),
                      if (isPaired) ...[
                        const SizedBox(height: 10),
                        Container(
                          padding: const EdgeInsets.all(10),
                          decoration: BoxDecoration(
                            color: isDark
                                ? const Color(0xFF1E293B)
                                : const Color(0xFFF1F5F9),
                            borderRadius: BorderRadius.circular(AppRadius.sm),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              DropdownButtonFormField<int>(
                                initialValue: pairedTargetId,
                                decoration: const InputDecoration(
                                  labelText: '选择目标保留教师',
                                  isDense: true,
                                  border: OutlineInputBorder(),
                                ),
                                items: _targetCourseTeachers.map((tt) {
                                  return DropdownMenuItem<int>(
                                    value: tt.id,
                                    child: Text(
                                        '${tt.name} (#${tt.id}, ${tt.ratingCount} 评价)'),
                                  );
                                }).toList(),
                                onChanged: (val) {
                                  if (val != null) {
                                    setState(() {
                                      _courseTeacherPairings[st.id] = val;
                                      final target = _targetCourseTeachers
                                          .firstWhere((tt) => tt.id == val);
                                      _courseTeacherFinalNames[st.id] =
                                          target.name;
                                    });
                                  }
                                },
                              ),
                              const SizedBox(height: 8),
                              TextFormField(
                                initialValue:
                                    _courseTeacherFinalNames[st.id] ?? st.name,
                                decoration: const InputDecoration(
                                  labelText: '合并后教师规范姓名',
                                  isDense: true,
                                  border: OutlineInputBorder(),
                                ),
                                onChanged: (val) {
                                  _courseTeacherFinalNames[st.id] = val;
                                },
                              ),
                            ],
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              );
            }),
          ],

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

    if (_coursePreviewError != null) {
      return _buildErrorState(
        _coursePreviewError!,
        _fetchCourseMergePreview,
        isDark,
      );
    }

    if (_coursePreview == null) {
      return const Center(child: Text('无可用预览数据'));
    }

    return _CourseImpact(
        p: _coursePreview!,
        source: _sourceCourse!,
        target: _targetCourse!,
        executing: _isExecutingCourseMerge,
        onSubmit: _executeCourseMerge,
        onEdit: () => setState(() {
              _coursePreview = null;
              _previewRequest = null;
              _courseMergeStep = 1;
            }));
  }
}
