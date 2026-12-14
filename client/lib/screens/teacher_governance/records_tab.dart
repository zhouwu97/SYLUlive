part of '../admin_teacher_governance_screen.dart';

class _RecordsTab extends _GovernanceListTab {
  const _RecordsTab({required super.revision});
  @override
  State<_RecordsTab> createState() => _RecordsTabState();
}

class _RecordsTabState
    extends _GovernanceListState<_RecordsTab, TeacherMergeRecordItem> {
  @override
  String get _failure => '加载处理记录失败';
  @override
  Future<GovernancePageResult<TeacherMergeRecordItem>> _fetch(
          Dio dio, CancelToken token, int page, int? cursor) =>
      _readGovernancePage(
          dio, 'merge-records', 'records', TeacherMergeRecordItem.fromJson,
          token: token, params: {if (cursor != null) 'cursor': cursor});

  @override
  Widget _content(bool isDark) {
    if (_loading && _items.isEmpty) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_error != null && _items.isEmpty) {
      return _buildErrorState(_error!, _load, isDark);
    }
    if (_items.isEmpty) {
      return _buildEmptyState(
        '暂无治理记录',
        '完成课程合并、教师合并或别名收敛后，审计记录将呈现在这里。',
        _load,
        isDark,
      );
    }

    // 按 batch_id 分组
    final batchMap = <String, List<TeacherMergeRecordItem>>{};
    for (final r in _items) {
      batchMap.putIfAbsent(r.batchId, () => []).add(r);
    }

    final batchKeys = batchMap.keys.toList();
    return RefreshIndicator(
      onRefresh: () => _load(),
      child: ListView.builder(
        controller: _scroll,
        padding: const EdgeInsets.all(AppSpacing.md),
        itemCount: batchKeys.length + (_hasMore || _loadingMore ? 1 : 0),
        itemBuilder: (ctx, index) {
          if (index == batchKeys.length) {
            return Padding(
              padding: const EdgeInsets.symmetric(vertical: 16),
              child: Center(
                child: _loadingMore
                    ? const SizedBox(
                        width: 20,
                        height: 20,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : TextButton(
                        onPressed: () => _load(loadMore: true),
                        child: const Text('加载更多记录'),
                      ),
              ),
            );
          }
          final batchId = batchKeys[index];
          final batchRecords = batchMap[batchId]!;
          final first = batchRecords.first;
          final isCourseAction = batchRecords.any(
              (r) => r.action == 'course' || r.action.startsWith('course_'));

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
                  Wrap(
                    spacing: 8,
                    runSpacing: 4,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      Icon(
                        isCourseAction
                            ? Icons.school_rounded
                            : Icons.history_edu_rounded,
                        size: 18,
                        color: isCourseAction
                            ? Colors.blue
                            : AppColors.brandPrimary,
                      ),
                      Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 6, vertical: 2),
                        decoration: BoxDecoration(
                          color: (isCourseAction ? Colors.blue : Colors.purple)
                              .withValues(alpha: 0.15),
                          borderRadius: BorderRadius.circular(4),
                        ),
                        child: Text(
                          isCourseAction ? '课程合并' : '教师合并',
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.bold,
                            color: isCourseAction ? Colors.blue : Colors.purple,
                          ),
                        ),
                      ),
                      Text(
                        first.createdAt != null
                            ? '${first.createdAt!.year}-${first.createdAt!.month.toString().padLeft(2, '0')}-${first.createdAt!.day.toString().padLeft(2, '0')} ${first.createdAt!.hour.toString().padLeft(2, '0')}:${first.createdAt!.minute.toString().padLeft(2, '0')}'
                            : '历史记录',
                        style: const TextStyle(fontWeight: FontWeight.bold),
                      ),
                      Text(
                        '管理员: ${first.adminName.isNotEmpty ? first.adminName : '#${first.adminId}'}',
                        style: TextStyle(
                          fontSize: 12,
                          color: isDark ? Colors.white60 : Colors.black54,
                        ),
                      ),
                    ],
                  ),
                  if (first.reason.isNotEmpty) ...[
                    const SizedBox(height: 6),
                    Text(
                      '原因说明: ${first.reason}',
                      style: TextStyle(
                        fontSize: 12,
                        color: isDark ? Colors.white70 : Colors.black87,
                      ),
                    ),
                  ],
                  const SizedBox(height: 8),
                  const AppCardDivider(height: 1),
                  const SizedBox(height: 8),
                  // 合并条目
                  ...batchRecords.map((r) {
                    return Padding(
                      padding: const EdgeInsets.symmetric(vertical: 4),
                      child: Row(
                        children: [
                          Expanded(
                            child: Text(
                              _recordLabel(r.loserName, r.loserSubject),
                              style: const TextStyle(
                                decoration: TextDecoration.lineThrough,
                                color: Colors.grey,
                              ),
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          const SizedBox(width: 6),
                          const Icon(Icons.arrow_forward,
                              size: 12, color: Colors.grey),
                          const SizedBox(width: 6),
                          Expanded(
                            child: Text(
                              _recordLabel(r.keeperName, r.keeperSubject),
                              style: const TextStyle(
                                fontWeight: FontWeight.bold,
                                color: AppColors.brandPrimary,
                              ),
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        ],
                      ),
                    );
                  }),
                  const SizedBox(height: 8),
                  // 统计数据
                  Wrap(
                    spacing: 12,
                    runSpacing: 4,
                    children: [
                      _buildRecordStatChip(
                          '评价迁移: ${batchRecords.fold<int>(0, (sum, r) => sum + r.migratedRatings)}'),
                      _buildRecordStatChip(
                          '冲突归档: ${batchRecords.fold<int>(0, (sum, r) => sum + r.softDeletedRatings)}'),
                      _buildRecordStatChip(
                          '投票重挂: ${batchRecords.fold<int>(0, (sum, r) => sum + r.migratedVotes)}'),
                      _buildRecordStatChip(
                          '提交归并: ${batchRecords.fold<int>(0, (sum, r) => sum + r.supersededSubmissions)}'),
                      _buildRecordStatChip(
                          '教师别名: ${batchRecords.fold<int>(0, (sum, r) => sum + r.teacherAliasesAdded)}'),
                      if (isCourseAction)
                        _buildRecordStatChip(
                            '课程别名: ${batchRecords.fold<int>(0, (sum, r) => sum + r.courseAliasesAdded)}'),
                    ],
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  String _recordLabel(String name, String course) =>
      course.isEmpty || course == name ? name : '$name ($course)';

  Widget _buildRecordStatChip(String label) {
    return Text(
      label,
      style: const TextStyle(fontSize: 11, color: Colors.grey),
    );
  }
}
