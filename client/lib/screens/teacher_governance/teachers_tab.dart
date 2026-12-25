part of '../admin_teacher_governance_screen.dart';

class _TeachersTab extends _GovernanceListTab {
  const _TeachersTab(
      {required super.revision,
      required this.initialTeacherId,
      required this.initialTeacherName,
      required this.onMerge});
  final int? initialTeacherId;
  final String? initialTeacherName;
  final _OpenTeacherMerge onMerge;
  @override
  State<_TeachersTab> createState() => _TeachersTabState();
}

class _TeachersTabState
    extends _GovernanceListState<_TeachersTab, TeacherGovernanceTeacherItem> {
  late String _teacherSearchQuery = widget.initialTeacherName ?? '';
  bool _includeMerged = false;
  bool _initialSelectionApplied = false;
  final Map<int, TeacherGovernanceTeacherItem> _selectedTeachers = {};
  @override
  String get _failure => '加载教师列表失败';
  @override
  Future<GovernancePageResult<TeacherGovernanceTeacherItem>> _fetch(
          Dio dio, CancelToken token, int page, int? cursor) =>
      readGovernanceTeachers(dio, token,
          cursor: cursor,
          query: _teacherSearchQuery,
          includeMerged: _includeMerged);

  @override
  void _received(List<TeacherGovernanceTeacherItem> rows) {
    if (_initialSelectionApplied || widget.initialTeacherId == null) return;
    for (final t in rows) {
      if (t.id == widget.initialTeacherId && !t.isMerged) {
        _selectedTeachers[t.id] = t;
        _initialSelectionApplied = true;
        break;
      }
    }
  }

  @override
  void didUpdateWidget(covariant _TeachersTab oldWidget) {
    if (oldWidget.revision != widget.revision) {
      _selectedTeachers.clear();
      _initialSelectionApplied = true;
    }
    super.didUpdateWidget(oldWidget);
  }

  @override
  Widget _content(bool isDark) {
    return Column(
      children: [
        // 搜索栏与过滤开关
        Padding(
          padding: const EdgeInsets.fromLTRB(
              AppSpacing.md, AppSpacing.sm, AppSpacing.md, AppSpacing.xs),
          child: Row(
            children: [
              Expanded(
                child: TextField(
                  decoration: InputDecoration(
                    hintText: '搜索教师姓名或课程学科...',
                    prefixIcon: const Icon(Icons.search, size: 20),
                    isDense: true,
                    contentPadding: const EdgeInsets.symmetric(
                        vertical: 10, horizontal: 12),
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(AppRadius.md),
                    ),
                  ),
                  onChanged: (val) {
                    _teacherSearchQuery = val;
                    _scheduleSearch();
                  },
                ),
              ),
              const SizedBox(width: 8),
              FilterChip(
                label: Text(
                  _includeMerged ? '含已合并' : '仅活动',
                  style: const TextStyle(fontSize: 12),
                ),
                selected: _includeMerged,
                onSelected: (val) {
                  setState(() {
                    _includeMerged = val;
                  });
                  _load();
                },
              ),
            ],
          ),
        ),
        // 教师列表
        Expanded(
          child: _loading && _items.isEmpty
              ? const Center(child: CircularProgressIndicator())
              : _error != null && _items.isEmpty
                  ? _buildErrorState(_error!, _load, isDark)
                  : _items.isEmpty
                      ? _buildEmptyState(
                          '未找到符合条件的教师',
                          '可尝试修改搜索关键词或开启"含已合并"筛选。',
                          _load,
                          isDark,
                        )
                      : AppRefreshIndicator(
                          onRefresh: () => _load(),
                          child: ListView.separated(
                            controller: _scroll,
                            padding: const EdgeInsets.all(AppSpacing.md),
                            itemCount: _items.length +
                                (_hasMore || _loadingMore ? 1 : 0),
                            separatorBuilder: (_, __) =>
                                const SizedBox(height: 8),
                            itemBuilder: (ctx, index) {
                              if (index == _items.length) {
                                return Padding(
                                  padding:
                                      const EdgeInsets.symmetric(vertical: 16),
                                  child: Center(
                                    child: _loadingMore
                                        ? const SizedBox(
                                            width: 20,
                                            height: 20,
                                            child: CircularProgressIndicator(
                                                strokeWidth: 2),
                                          )
                                        : TextButton(
                                            onPressed: () =>
                                                _load(loadMore: true),
                                            child: const Text('加载更多教师'),
                                          ),
                                  ),
                                );
                              }
                              final t = _items[index];
                              final isSelected =
                                  _selectedTeachers.containsKey(t.id);
                              return _buildTeacherListItem(
                                  t, isSelected, isDark);
                            },
                          ),
                        ),
        ),
        // 底部多选治理浮动栏 (跨搜索选择保留)
        if (_selectedTeachers.length >= 2) ...[
          AppCardSurface(
            padding: const EdgeInsets.symmetric(
                horizontal: AppSpacing.md, vertical: 10),
            decoration: BoxDecoration(
              color: isDark ? AppColors.surfaceSecondaryDark : Colors.white,
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.1),
                  offset: const Offset(0, -2),
                  blurRadius: 8,
                ),
              ],
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Text(
                      '已跨搜索选中 ${_selectedTeachers.length} 位教师',
                      style: const TextStyle(
                          fontWeight: FontWeight.bold, fontSize: 13),
                    ),
                    const Spacer(),
                    TextButton(
                      onPressed: () {
                        setState(() {
                          _selectedTeachers.clear();
                        });
                      },
                      child: const Text('清空选择'),
                    ),
                    const SizedBox(width: 8),
                    FilledButton.icon(
                      style: appGlassButtonStyle(
                          context,
                          FilledButton.styleFrom(
                            backgroundColor: AppColors.brandPrimary,
                          ),
                          fallbackBackground:
                              Theme.of(context).colorScheme.primary),
                      onPressed: () {
                        widget.onMerge(
                            context, _selectedTeachers.values.toList());
                      },
                      icon: const Icon(Icons.merge_type_rounded, size: 16),
                      label: const Text('发起合并治理'),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                // 已选教师 Chips (支持跨搜索查看并移除)
                SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    children: _selectedTeachers.values.map((t) {
                      return Padding(
                        padding: const EdgeInsets.only(right: 6),
                        child: Chip(
                          padding: EdgeInsets.zero,
                          labelPadding:
                              const EdgeInsets.symmetric(horizontal: 6),
                          avatar: CircleAvatar(
                            radius: 10,
                            child: Text(
                              t.name.isNotEmpty ? t.name[0] : '?',
                              style: const TextStyle(fontSize: 10),
                            ),
                          ),
                          label: Text(
                            '${t.name} (${t.subjectName.isNotEmpty ? t.subjectName : t.course})',
                            style: const TextStyle(fontSize: 12),
                          ),
                          deleteIcon: const Icon(Icons.close, size: 14),
                          onDeleted: () {
                            setState(() {
                              _selectedTeachers.remove(t.id);
                            });
                          },
                        ),
                      );
                    }).toList(),
                  ),
                ),
              ],
            ),
          ),
        ],
      ],
    );
  }

  Widget _buildTeacherListItem(
      TeacherGovernanceTeacherItem t, bool isSelected, bool isDark) {
    return AppCard(
      preserveBorder: isSelected,
      margin: EdgeInsets.zero,
      color: isDark ? AppColors.surfaceSecondaryDark : Colors.white,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppRadius.md),
        side: BorderSide(
          color: isSelected
              ? AppColors.brandPrimary
              : (isDark ? Colors.white12 : AppColors.borderNormalLight),
          width: isSelected ? 1.5 : 1,
        ),
      ),
      child: ListTile(
        contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
        leading: Checkbox(
          value: isSelected,
          activeColor: AppColors.brandPrimary,
          onChanged: t.isMerged
              ? null
              : (val) {
                  setState(() {
                    if (val == true) {
                      _selectedTeachers[t.id] = t;
                    } else {
                      _selectedTeachers.remove(t.id);
                    }
                  });
                },
        ),
        title: Row(
          children: [
            Text(
              t.name,
              style: TextStyle(
                fontWeight: FontWeight.bold,
                decoration: t.isMerged ? TextDecoration.lineThrough : null,
                color: isDark ? Colors.white : AppColors.textPrimaryLight,
              ),
            ),
            const SizedBox(width: 6),
            _buildSourceBadge(t.canonicalSource, isDark),
            if (t.verified) ...[
              const SizedBox(width: 4),
              _buildVerifiedBadge(isDark),
            ],
            if (t.isMerged) ...[
              const SizedBox(width: 6),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                decoration: BoxDecoration(
                  color: Colors.red.withValues(alpha: 0.15),
                  borderRadius: BorderRadius.circular(4),
                ),
                child: Text(
                  '已合并至 #${t.mergedIntoId}',
                  style: const TextStyle(fontSize: 10, color: Colors.red),
                ),
              ),
            ],
          ],
        ),
        subtitle: Text(
          '${t.subjectName.isNotEmpty ? t.subjectName : t.course} · ${t.ratingCount} 条评价 · ${t.pendingCount} 待审 · ID: #${t.id}',
          style: TextStyle(
            fontSize: 12,
            color: isDark ? Colors.white60 : Colors.black54,
          ),
        ),
      ),
    );
  }
}
