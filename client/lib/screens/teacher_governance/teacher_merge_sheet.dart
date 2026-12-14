part of '../admin_teacher_governance_screen.dart';

class _TeacherMergeBottomSheet extends StatefulWidget {
  final List<TeacherGovernanceTeacherItem> teachers;
  final int? initialKeeperId;
  final VoidCallback onSuccess;

  const _TeacherMergeBottomSheet({
    required this.teachers,
    this.initialKeeperId,
    required this.onSuccess,
  });

  @override
  State<_TeacherMergeBottomSheet> createState() =>
      _TeacherMergeBottomSheetState();
}

enum CrossSubjectDecision {
  unselected,
  teacherOnly,
  mergeSubject,
}

class _TeacherMergeBottomSheetState extends State<_TeacherMergeBottomSheet> {
  late int _keeperId;
  bool _registerAliases = true;
  CrossSubjectDecision _crossSubjectDecision = CrossSubjectDecision.unselected;

  final TextEditingController _finalTeacherNameCtrl = TextEditingController();
  final TextEditingController _reasonCtrl =
      TextEditingController(text: '同教师重名合并治理');

  bool get _isCrossSubject {
    final keeper = widget.teachers.firstWhere(
      (t) => t.id == _keeperId,
      orElse: () => widget.teachers.first,
    );
    final keeperSubj = keeper.subjectId;
    return widget.teachers
            .any((t) => t.id != _keeperId && t.subjectId != keeperSubj) ||
        (_preview != null && _preview!.courseMerges.isNotEmpty);
  }

  bool _isLoadingPreview = false;
  String? _previewError;
  GovernanceMergePreviewResult? _preview;
  bool _isSubmitting = false;
  int _previewGeneration = 0;
  Timer? _previewDebounce;

  @override
  void initState() {
    super.initState();
    _keeperId = widget.initialKeeperId != null &&
            widget.teachers.any((t) => t.id == widget.initialKeeperId)
        ? widget.initialKeeperId!
        : widget.teachers.first.id;

    final initialKeeper = widget.teachers.firstWhere(
      (t) => t.id == _keeperId,
      orElse: () => widget.teachers.first,
    );
    _finalTeacherNameCtrl.text = initialKeeper.name;

    WidgetsBinding.instance.addPostFrameCallback((_) {
      _fetchPreview();
    });
  }

  @override
  void dispose() {
    _previewDebounce?.cancel();
    _previewGeneration++;
    _finalTeacherNameCtrl.dispose();
    _reasonCtrl.dispose();
    super.dispose();
  }

  List<int> get _loserIds {
    return widget.teachers
        .where((t) => t.id != _keeperId)
        .map((t) => t.id)
        .toList();
  }

  Future<void> _fetchPreview() async {
    if (!mounted) return;
    _previewDebounce?.cancel();
    final previousPreview = _preview;
    final requestGeneration = ++_previewGeneration;
    setState(() {
      _isLoadingPreview = true;
      _previewError = null;
      _preview = null;
    });

    try {
      final dio = context.read<AuthProvider>().dio;
      List<Map<String, dynamic>>? courseMergesPayload;
      if (_crossSubjectDecision != CrossSubjectDecision.unselected) {
        final mergeEntity =
            _crossSubjectDecision == CrossSubjectDecision.mergeSubject;
        if (previousPreview != null &&
            previousPreview.courseMerges.isNotEmpty) {
          courseMergesPayload = previousPreview.courseMerges
              .map((cm) => {
                    'loser_subject_id': cm.loserSubjectId,
                    'keeper_subject_id': cm.keeperSubjectId,
                    'merge_subject_entity': mergeEntity,
                  })
              .toList();
        } else {
          final keeper = widget.teachers.firstWhere(
            (t) => t.id == _keeperId,
            orElse: () => widget.teachers.first,
          );
          final keeperSubj = keeper.subjectId;
          final loserSubjs = widget.teachers
              .where((t) => t.id != _keeperId && t.subjectId != keeperSubj)
              .map((t) => t.subjectId)
              .toSet();
          if (loserSubjs.isNotEmpty) {
            courseMergesPayload = loserSubjs
                .map((sid) => {
                      'loser_subject_id': sid,
                      'keeper_subject_id': keeperSubj,
                      'merge_subject_entity': mergeEntity,
                    })
                .toList();
          }
        }
      }

      final payload = {
        'keeper_id': _keeperId,
        'loser_ids': _loserIds,
        'register_teacher_aliases': _registerAliases,
        'final_teacher_name': _finalTeacherNameCtrl.text.trim(),
        if (courseMergesPayload != null) 'course_merges': courseMergesPayload,
      };

      final res = await dio.post(
        '/admin/teacher-governance/merge-preview',
        data: payload,
      );
      if (!mounted || requestGeneration != _previewGeneration) return;
      final data = res.data;
      if (data is Map) {
        setState(() {
          _preview = GovernanceMergePreviewResult.fromJson(
            Map<String, dynamic>.from(data),
          );
          _isLoadingPreview = false;
        });
      } else {
        setState(() {
          _previewError = '预览响应格式异常';
          _isLoadingPreview = false;
        });
      }
    } on DioException catch (e) {
      if (!mounted || requestGeneration != _previewGeneration) return;
      final err = e.response?.data is Map ? e.response?.data['error'] : null;
      setState(() {
        _isLoadingPreview = false;
        _previewError = err?.toString() ?? '预览失败: $e';
      });
    } catch (e) {
      if (!mounted || requestGeneration != _previewGeneration) return;
      setState(() {
        _isLoadingPreview = false;
        _previewError = '预览异常: $e';
      });
    }
  }

  /// 用户修改会影响快照签名的字段时，旧预览必须立刻失效。
  /// 输入姓名采用短防抖，既避免每个按键都发请求，也不会让旧凭证继续保持可提交状态。
  void _schedulePreviewRefresh() {
    _previewDebounce?.cancel();
    _previewGeneration++;
    setState(() {
      _preview = null;
      _previewError = null;
      _isLoadingPreview = false;
    });
    if (_finalTeacherNameCtrl.text.trim().isEmpty) return;
    _previewDebounce = Timer(const Duration(milliseconds: 350), _fetchPreview);
  }

  Future<void> _submitMerge() async {
    if (_preview == null || !_preview!.mergeAllowed) return;
    if (_isCrossSubject &&
        _crossSubjectDecision == CrossSubjectDecision.unselected) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
            content: Text('请先明确选择跨课程处理方式'), backgroundColor: Colors.orange),
      );
      return;
    }
    final finalName = _finalTeacherNameCtrl.text.trim();
    if (finalName.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('请确认最终规范教师姓名')),
      );
      return;
    }
    final reason = _reasonCtrl.text.trim();
    if (reason.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('请填写合并治理原因')),
      );
      return;
    }

    setState(() {
      _isSubmitting = true;
    });

    try {
      final dio = context.read<AuthProvider>().dio;
      final mergeEntity =
          _crossSubjectDecision == CrossSubjectDecision.mergeSubject;
      final courseMergesPayload = (_preview?.courseMerges ?? const [])
          .map((cm) => {
                'loser_subject_id': cm.loserSubjectId,
                'keeper_subject_id': cm.keeperSubjectId,
                'merge_subject_entity': mergeEntity,
              })
          .toList();

      final payload = {
        'keeper_id': _keeperId,
        'loser_ids': _loserIds,
        'snapshot_token': _preview!.snapshotToken,
        'register_teacher_aliases': _registerAliases,
        'final_teacher_name': finalName,
        'reason': reason,
        'course_merges': courseMergesPayload,
      };

      final res = await dio.post(
        '/admin/teacher-governance/merge',
        data: payload,
      );
      if (!mounted) return;
      final msg = res.data is Map && res.data['message'] != null
          ? res.data['message'].toString()
          : '合并成功';
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(msg), backgroundColor: Colors.green),
      );
      Navigator.pop(context);
      widget.onSuccess();
    } on DioException catch (e) {
      if (!mounted) return;
      final data = e.response?.data;
      final code = data is Map ? data['code']?.toString() : null;
      final err = data is Map ? data['error']?.toString() : null;

      if (code == 'GOVERNANCE_SNAPSHOT_STALE' ||
          code == 'GOVERNANCE_SNAPSHOT_REQUIRED') {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('数据已发生变化，请重新确认合并影响'),
            backgroundColor: Colors.orange,
          ),
        );
        _fetchPreview();
      } else {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(err ?? '合并失败: ${e.message}'),
            backgroundColor: Colors.red,
          ),
        );
      }
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('合并失败: $e'), backgroundColor: Colors.red),
      );
    } finally {
      if (mounted) {
        setState(() {
          _isSubmitting = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final bottomInset = MediaQuery.of(context).viewInsets.bottom;
    final finalName = _finalTeacherNameCtrl.text.trim();

    return AppCardSurface(
      constraints: BoxConstraints(
        maxHeight: MediaQuery.of(context).size.height * 0.88,
      ),
      decoration: BoxDecoration(
        color: isDark ? AppColors.surfaceSecondaryDark : Colors.white,
        borderRadius: const BorderRadius.vertical(
          top: Radius.circular(AppRadius.sheet),
        ),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            margin: const EdgeInsets.only(top: 10, bottom: 6),
            width: 40,
            height: 4,
            decoration: BoxDecoration(
              color: Colors.grey.withValues(alpha: 0.3),
              borderRadius: BorderRadius.circular(2),
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: AppSpacing.md),
            child: Row(
              children: [
                const Icon(Icons.merge_type_rounded,
                    color: AppColors.brandPrimary),
                const SizedBox(width: 8),
                Text(
                  '合并教师治理',
                  style: AppTextStyles.titleMedium.copyWith(
                    fontWeight: FontWeight.bold,
                    color: isDark ? Colors.white : AppColors.textPrimaryLight,
                  ),
                ),
                const Spacer(),
                IconButton(
                  icon: const Icon(Icons.close),
                  onPressed: () => Navigator.pop(context),
                ),
              ],
            ),
          ),
          const AppCardDivider(height: 1),
          Expanded(
            child: SingleChildScrollView(
              padding: EdgeInsets.fromLTRB(AppSpacing.md, AppSpacing.sm,
                  AppSpacing.md, bottomInset + 16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  // 第一部分：选择保留的实体 (Keeper)
                  Text(
                    '第一步：选择保留的主教师实体 (Keeper ID)',
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.bold,
                      color: isDark ? Colors.white70 : Colors.black87,
                    ),
                  ),
                  const SizedBox(height: 6),
                  RadioGroup<int>(
                    groupValue: _keeperId,
                    onChanged: (val) {
                      if (val != null && val != _keeperId) {
                        setState(() {
                          _keeperId = val;
                          final selected =
                              widget.teachers.firstWhere((t) => t.id == val);
                          _finalTeacherNameCtrl.text = selected.name;
                        });
                        _fetchPreview();
                      }
                    },
                    child: Column(
                      children: widget.teachers.map((t) {
                        final isSelected = t.id == _keeperId;
                        return RadioListTile<int>(
                          contentPadding: EdgeInsets.zero,
                          value: t.id,
                          activeColor: AppColors.brandPrimary,
                          title: Text(
                            '${t.name} · #${t.id} (${t.subjectName.isNotEmpty ? t.subjectName : t.course})',
                            style: TextStyle(
                              fontWeight: isSelected
                                  ? FontWeight.bold
                                  : FontWeight.normal,
                            ),
                          ),
                          subtitle: Text(
                            '${t.ratingCount} 条评价 · 来源: ${t.canonicalSource}',
                            style: const TextStyle(fontSize: 12),
                          ),
                        );
                      }).toList(),
                    ),
                  ),
                  const SizedBox(height: 12),
                  const AppCardDivider(height: 1),
                  const SizedBox(height: 12),

                  // 第二部分：确认最终姓名与原因
                  Text(
                    '第二步：确认最终规范教师姓名与合并原因',
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.bold,
                      color: isDark ? Colors.white70 : Colors.black87,
                    ),
                  ),
                  const SizedBox(height: 8),
                  TextField(
                    controller: _finalTeacherNameCtrl,
                    decoration: InputDecoration(
                      labelText: '合并后的规范教师姓名 (必填)',
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(AppRadius.md),
                      ),
                      prefixIcon: const Icon(Icons.person, size: 20),
                    ),
                    onChanged: (_) {
                      _schedulePreviewRefresh();
                    },
                  ),
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 8,
                    children: widget.teachers.map((t) {
                      return ActionChip(
                        label: Text('使用「${t.name}」'),
                        onPressed: () {
                          setState(() {
                            _finalTeacherNameCtrl.text = t.name;
                          });
                          _fetchPreview();
                        },
                      );
                    }).toList(),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: _reasonCtrl,
                    decoration: InputDecoration(
                      labelText: '合并原因说明 (必填)',
                      hintText: '如：规范姓名重名合并、用户报送勘误等',
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(AppRadius.md),
                      ),
                    ),
                  ),

                  const SizedBox(height: 12),
                  const AppCardDivider(height: 1),
                  const SizedBox(height: 12),

                  // 第三部分：实体影响预览
                  Text(
                    '第三步：影响评估预览',
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.bold,
                      color: isDark ? Colors.white70 : Colors.black87,
                    ),
                  ),
                  const SizedBox(height: 8),

                  if (_isLoadingPreview) ...[
                    const Center(
                      child: Padding(
                        padding: EdgeInsets.all(24.0),
                        child: CircularProgressIndicator(),
                      ),
                    ),
                  ] else if (_previewError != null) ...[
                    Container(
                      padding: const EdgeInsets.all(AppSpacing.md),
                      decoration: BoxDecoration(
                        color: Colors.red.withValues(alpha: 0.1),
                        borderRadius: BorderRadius.circular(AppRadius.md),
                      ),
                      child: Text(
                        _previewError!,
                        style: const TextStyle(color: Colors.red),
                      ),
                    ),
                  ] else if (_preview != null) ...[
                    _buildPreviewImpactCard(_preview!, isDark),
                  ],

                  const SizedBox(height: 16),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    activeTrackColor: AppColors.brandPrimary,
                    title: const Text('登记被合并教师名称为别名'),
                    subtitle: const Text('后续输入被合并教师姓名时，将自动匹配至保留教师'),
                    value: _registerAliases,
                    onChanged: (val) {
                      setState(() {
                        _registerAliases = val;
                      });
                      _fetchPreview();
                    },
                  ),

                  if (_isCrossSubject) ...[
                    const SizedBox(height: 12),
                    Container(
                      padding: const EdgeInsets.all(AppSpacing.md),
                      decoration: BoxDecoration(
                        color: isDark
                            ? const Color(0xFF1E293B)
                            : const Color(0xFFF1F5F9),
                        borderRadius: BorderRadius.circular(AppRadius.md),
                        border: Border.all(
                          color: _crossSubjectDecision ==
                                  CrossSubjectDecision.unselected
                              ? Colors.orange.withValues(alpha: 0.6)
                              : (isDark ? Colors.white12 : Colors.black12),
                          width: _crossSubjectDecision ==
                                  CrossSubjectDecision.unselected
                              ? 1.5
                              : 1.0,
                        ),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Icon(
                                Icons.alt_route_rounded,
                                size: 18,
                                color: _crossSubjectDecision ==
                                        CrossSubjectDecision.unselected
                                    ? Colors.orange
                                    : AppColors.brandPrimary,
                              ),
                              const SizedBox(width: 8),
                              const Text(
                                '跨课程处理方式（必选）',
                                style: TextStyle(
                                  fontSize: 13.5,
                                  fontWeight: FontWeight.bold,
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 4),
                          Text(
                            '所选教师归属于不同课程，请明确课程实体归属决策：',
                            style: TextStyle(
                              fontSize: 12,
                              color: isDark ? Colors.white60 : Colors.black54,
                            ),
                          ),
                          const SizedBox(height: 8),
                          RadioGroup<CrossSubjectDecision>(
                            groupValue: _crossSubjectDecision,
                            onChanged: (val) {
                              if (val != null) {
                                setState(() {
                                  _crossSubjectDecision = val;
                                });
                                _fetchPreview();
                              }
                            },
                            child: const Column(
                              children: [
                                RadioListTile<CrossSubjectDecision>(
                                  contentPadding: EdgeInsets.zero,
                                  activeColor: AppColors.brandPrimary,
                                  title: Text(
                                    '仅合并教师，保留两个课程实体',
                                    style: TextStyle(
                                        fontSize: 13,
                                        fontWeight: FontWeight.w600),
                                  ),
                                  subtitle: Text(
                                    '被合并教师数据迁移至目标教师名下，原课程实体继续保留（适用于跨体系任教）',
                                    style: TextStyle(fontSize: 11.5),
                                  ),
                                  value: CrossSubjectDecision.teacherOnly,
                                ),
                                AppCardDivider(height: 12),
                                RadioListTile<CrossSubjectDecision>(
                                  contentPadding: EdgeInsets.zero,
                                  activeColor: AppColors.brandPrimary,
                                  title: Text(
                                    '同时归并课程实体',
                                    style: TextStyle(
                                        fontSize: 13,
                                        fontWeight: FontWeight.w600),
                                  ),
                                  subtitle: Text(
                                    '在原课程无其他活动教师时，将原课程归并至保留教师课程',
                                    style: TextStyle(fontSize: 11.5),
                                  ),
                                  value: CrossSubjectDecision.mergeSubject,
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.all(AppSpacing.md),
            child: SizedBox(
              width: double.infinity,
              height: 48,
              child: FilledButton(
                style: appGlassButtonStyle(
                    context,
                    FilledButton.styleFrom(
                      backgroundColor: AppColors.brandPrimary,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(AppRadius.md),
                      ),
                    ),
                    fallbackBackground: Theme.of(context).colorScheme.primary),
                onPressed: (_isLoadingPreview ||
                        _isSubmitting ||
                        _preview == null ||
                        !_preview!.mergeAllowed ||
                        finalName.isEmpty ||
                        (_isCrossSubject &&
                            _crossSubjectDecision ==
                                CrossSubjectDecision.unselected))
                    ? null
                    : _submitMerge,
                child: _isSubmitting
                    ? const SizedBox(
                        width: 20,
                        height: 20,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: Colors.white,
                        ),
                      )
                    : Text(
                        '确认合并为「${finalName.isNotEmpty ? finalName : "选定教师"}」',
                        style: const TextStyle(
                            fontSize: 15, fontWeight: FontWeight.bold),
                      ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
