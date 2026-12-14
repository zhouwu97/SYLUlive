part of '../admin_teacher_governance_screen.dart';

class _DuplicatesTab extends StatefulWidget {
  const _DuplicatesTab(
      {required this.revision, required this.onMerge, required this.onCount});
  final int revision;
  final _OpenTeacherMerge onMerge;
  final ValueChanged<int> onCount;
  @override
  State<_DuplicatesTab> createState() => _DuplicatesTabState();
}

class _DuplicatesTabState extends State<_DuplicatesTab>
    with AutomaticKeepAliveClientMixin {
  @override
  bool get wantKeepAlive => true;
  CancelToken? _request;
  @override
  void initState() {
    super.initState();
    _loadCandidateGroups();
  }

  @override
  void didUpdateWidget(covariant _DuplicatesTab oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.revision != widget.revision) _loadCandidateGroups();
  }

  @override
  void dispose() {
    _request?.cancel();
    super.dispose();
  }

  List<TeacherGovernanceCandidateGroup> _candidateGroups = [];
  bool _isLoadingGroups = false;
  String? _groupsError;

  Future<void> _loadCandidateGroups() async {
    _request?.cancel();
    final token = _request = CancelToken();
    setState(() {
      _isLoadingGroups = true;
      _groupsError = null;
    });
    try {
      final dio = context.read<AuthProvider>().dio;
      final res = await dio.get('/admin/teacher-governance/duplicate-groups',
          cancelToken: token);
      if (!mounted || token.isCancelled) return;
      final items = _extractList(res.data, 'groups');
      setState(() {
        _candidateGroups = items
            .whereType<Map<String, dynamic>>()
            .map(TeacherGovernanceCandidateGroup.fromJson)
            .toList();
        _isLoadingGroups = false;
      });
      widget.onCount(_candidateGroups.length);
    } catch (e) {
      if (!mounted || token.isCancelled) return;
      setState(() {
        _isLoadingGroups = false;
        _groupsError =
            GovernanceApiErrorMapper.format(e, fallback: '加载疑似重复分组失败');
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final isDark = Theme.of(context).brightness == Brightness.dark;

    if (_isLoadingGroups && _candidateGroups.isEmpty) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_groupsError != null && _candidateGroups.isEmpty) {
      return _buildErrorState(_groupsError!, _loadCandidateGroups, isDark);
    }
    if (_candidateGroups.isEmpty) {
      return _buildEmptyState(
        '暂无待处理的疑似重复教师',
        '系统目前未检测到同课程下高置信或疑似名称重复的教师条目。',
        _loadCandidateGroups,
        isDark,
      );
    }

    return RefreshIndicator(
      onRefresh: _loadCandidateGroups,
      child: ListView.builder(
        padding: const EdgeInsets.all(AppSpacing.md),
        itemCount: _candidateGroups.length,
        itemBuilder: (ctx, index) {
          final group = _candidateGroups[index];
          return _buildCandidateGroupCard(group, isDark);
        },
      ),
    );
  }

  Widget _buildCandidateGroupCard(
      TeacherGovernanceCandidateGroup group, bool isDark) {
    Color badgeBg;
    Color badgeText;
    switch (group.confidence) {
      case GovernanceConfidence.high:
        badgeBg = isDark ? const Color(0xFF064E3B) : const Color(0xFFD1FAE5);
        badgeText = isDark ? const Color(0xFF6EE7B7) : const Color(0xFF047857);
        break;
      case GovernanceConfidence.suspected:
        badgeBg = isDark ? const Color(0xFF78350F) : const Color(0xFFFEF3C7);
        badgeText = isDark ? const Color(0xFFFCD34D) : const Color(0xFFB45309);
        break;
      case GovernanceConfidence.hint:
        badgeBg = isDark ? const Color(0xFF1E3A8A) : const Color(0xFFDBEAFE);
        badgeText = isDark ? const Color(0xFF93C5FD) : const Color(0xFF1D4ED8);
        break;
    }

    return AppCard(
      margin: const EdgeInsets.only(bottom: AppSpacing.md),
      color: isDark ? AppColors.surfaceSecondaryDark : Colors.white,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppRadius.lg),
        side: BorderSide(
          color: isDark ? Colors.white12 : AppColors.borderNormalLight,
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.md),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    group.courseName.isNotEmpty ? group.courseName : '未分类课程',
                    style: AppTextStyles.titleMedium.copyWith(
                      color: isDark ? Colors.white : AppColors.textPrimaryLight,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ),
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                  decoration: BoxDecoration(
                    color: badgeBg,
                    borderRadius: BorderRadius.circular(AppRadius.sm),
                  ),
                  child: Text(
                    group.confidence.label,
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: badgeText,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),
            if (group.reasons.isNotEmpty) ...[
              Wrap(
                spacing: 6,
                runSpacing: 4,
                children: group.reasons.map((r) {
                  return Text(
                    '• $r',
                    style: TextStyle(
                      fontSize: 12,
                      color: isDark ? Colors.white60 : Colors.black54,
                    ),
                  );
                }).toList(),
              ),
              const SizedBox(height: 10),
            ],
            const AppCardDivider(height: 1),
            const SizedBox(height: 10),
            ...group.teachers.map((t) {
              final isSuggested = t.id == group.suggestedKeeperId;
              return Padding(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Row(
                  children: [
                    CircleAvatar(
                      radius: 14,
                      backgroundColor: isSuggested
                          ? AppColors.brandPrimary
                          : Colors.grey.withValues(alpha: 0.3),
                      child: Text(
                        t.name.isNotEmpty ? t.name.substring(0, 1) : '?',
                        style: TextStyle(
                          fontSize: 12,
                          color: isSuggested
                              ? Colors.white
                              : (isDark ? Colors.white70 : Colors.black87),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Text(
                      t.name,
                      style: TextStyle(
                        fontSize: 14,
                        fontWeight:
                            isSuggested ? FontWeight.bold : FontWeight.normal,
                        color:
                            isDark ? Colors.white : AppColors.textPrimaryLight,
                      ),
                    ),
                    const SizedBox(width: 6),
                    _buildSourceBadge(t.canonicalSource, isDark),
                    if (t.verified) ...[
                      const SizedBox(width: 4),
                      _buildVerifiedBadge(isDark),
                    ],
                    if (isSuggested) ...[
                      const SizedBox(width: 6),
                      AppCardSurface(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 6, vertical: 1),
                        decoration: BoxDecoration(
                          color: AppColors.brandPrimary.withValues(alpha: 0.15),
                          borderRadius: BorderRadius.circular(4),
                        ),
                        child: const Text(
                          '建议保留',
                          style: TextStyle(
                            fontSize: 10,
                            color: AppColors.brandPrimary,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    ],
                    const Spacer(),
                    Text(
                      '${t.ratingCount} 评价 · ${t.pendingCount} 待审',
                      style: TextStyle(
                        fontSize: 12,
                        color: isDark ? Colors.white54 : Colors.black45,
                      ),
                    ),
                  ],
                ),
              );
            }),
            const SizedBox(height: 12),
            if (!group.mergeAllowed) ...[
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(AppSpacing.sm),
                decoration: BoxDecoration(
                  color: Colors.amber.withValues(alpha: isDark ? 0.15 : 0.1),
                  borderRadius: BorderRadius.circular(AppRadius.sm),
                ),
                child: Row(
                  children: [
                    const Icon(Icons.info_outline,
                        size: 16, color: Colors.amber),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        group.mergeBlockReason.isNotEmpty
                            ? group.mergeBlockReason
                            : '跨课程同名教师。请使用顶部的【课程合并】功能进行统筹治理。',
                        style: TextStyle(
                          fontSize: 12,
                          color: isDark ? Colors.amber[200] : Colors.amber[900],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ] else ...[
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  FilledButton.icon(
                    style: appGlassButtonStyle(
                        context,
                        FilledButton.styleFrom(
                          backgroundColor: AppColors.brandPrimary,
                          padding: const EdgeInsets.symmetric(
                              horizontal: AppSpacing.md, vertical: 8),
                        ),
                        fallbackBackground:
                            Theme.of(context).colorScheme.primary),
                    onPressed: () {
                      widget.onMerge(
                        context,
                        group.teachers,
                        initialKeeperId: group.suggestedKeeperId,
                      );
                    },
                    icon: const Icon(Icons.merge_type_rounded, size: 16),
                    label: const Text('处理合并'),
                  ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }
}
