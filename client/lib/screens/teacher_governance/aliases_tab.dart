part of '../admin_teacher_governance_screen.dart';

class _AliasesTab extends _GovernanceListTab {
  const _AliasesTab({required super.revision, required this.onChanged});
  final VoidCallback onChanged;
  @override
  State<_AliasesTab> createState() => _AliasesTabState();
}

class _AliasesTabState
    extends _GovernanceListState<_AliasesTab, GovernanceAliasItem> {
  String _aliasType = 'teacher';
  String _aliasSearchQuery = '';
  @override
  String get _failure => '加载别名列表失败';
  @override
  Future<GovernancePageResult<GovernanceAliasItem>> _fetch(
      Dio dio, CancelToken token, int page, int? cursor) {
    final type = _aliasType;
    return _readGovernancePage(dio, 'aliases', 'aliases',
        (json) => GovernanceAliasItem.fromJson(json, defaultType: type),
        token: token,
        params: {
          'page': page,
          'type': type,
          if (_aliasSearchQuery.trim().isNotEmpty)
            'q': _aliasSearchQuery.trim(),
        });
  }

  Future<void> _showAddAliasDialog() async {
    var aliasText = '';
    AliasTargetItem? selectedTeacher;
    AliasTargetItem? selectedSubject;

    await showAppDialog(
      context: context,
      builder: _governanceDialog(
          context,
          (ctx) => StatefulBuilder(
                builder: (ctx, setDialogState) => AppAlertDialog(
                  title: Text(_aliasType == 'teacher' ? '添加教师别名' : '添加课程别名'),
                  content: SingleChildScrollView(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        if (_aliasType == 'teacher') ...[
                          _AliasTargetPicker(
                            label: '目标教师（必选）',
                            hint: '按姓名或课程搜索',
                            targetType: 'teacher',
                            selected: selectedTeacher,
                            onSelected: (item) => setDialogState(() =>
                                selectedTeacher = item.id == 0 ? null : item),
                          ),
                          const SizedBox(height: 12),
                        ] else ...[
                          _AliasTargetPicker(
                            label: '目标学科（必选）',
                            hint: '按课程名搜索',
                            targetType: 'course',
                            selected: selectedSubject,
                            onSelected: (item) => setDialogState(() =>
                                selectedSubject = item.id == 0 ? null : item),
                          ),
                          const SizedBox(height: 12),
                        ],
                        TextField(
                          onChanged: (value) => aliasText = value,
                          decoration: InputDecoration(
                            labelText: '别名内容 (必填)',
                            hintText: _aliasType == 'teacher'
                                ? '如：张三老师'
                                : '如：高数上、高等数学A1',
                            border: const OutlineInputBorder(),
                          ),
                        ),
                      ],
                    ),
                  ),
                  actions: [
                    TextButton(
                      onPressed: () => Navigator.pop(ctx),
                      child: const Text('取消'),
                    ),
                    FilledButton(
                      onPressed: () async {
                        final alias = aliasText.trim();
                        if (alias.isEmpty) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            const SnackBar(content: Text('请填写别名内容')),
                          );
                          return;
                        }
                        if (_aliasType == 'teacher') {
                          if (selectedTeacher == null) {
                            ScaffoldMessenger.of(context).showSnackBar(
                              const SnackBar(content: Text('请选择目标教师')),
                            );
                            return;
                          }
                        } else {
                          if (selectedSubject == null) {
                            ScaffoldMessenger.of(context).showSnackBar(
                              const SnackBar(content: Text('请选择目标学科')),
                            );
                            return;
                          }
                        }

                        Navigator.pop(ctx);
                        try {
                          final dio = context.read<AuthProvider>().dio;
                          final payload = <String, dynamic>{
                            'type': _aliasType,
                            'alias': alias,
                          };
                          if (_aliasType == 'teacher') {
                            payload['teacher_id'] = selectedTeacher!.id;
                          } else {
                            payload['course_subject_id'] = selectedSubject!.id;
                          }
                          await dio.post(
                            '/admin/teacher-governance/aliases',
                            data: payload,
                          );
                          if (mounted) {
                            ScaffoldMessenger.of(context).showSnackBar(
                              const SnackBar(
                                content: Text('别名添加成功'),
                                backgroundColor: Colors.green,
                              ),
                            );
                            widget.onChanged();
                            _load();
                          }
                        } on DioException catch (e) {
                          if (mounted) {
                            final err = e.response?.data is Map
                                ? e.response?.data['error']
                                : null;
                            ScaffoldMessenger.of(context).showSnackBar(
                              SnackBar(
                                content: Text(err?.toString() ?? '添加失败'),
                                backgroundColor: Colors.red,
                              ),
                            );
                          }
                        } catch (_) {
                          if (mounted) {
                            ScaffoldMessenger.of(context).showSnackBar(
                              const SnackBar(
                                content: Text('添加失败'),
                                backgroundColor: Colors.red,
                              ),
                            );
                          }
                        }
                      },
                      child: const Text('确认添加'),
                    ),
                  ],
                ),
              )),
    );
  }

  Future<void> _confirmDeleteAlias(GovernanceAliasItem item) async {
    final confirmed = await showAppDialog<bool>(
      context: context,
      builder: _governanceDialog(
          context,
          (ctx) => AppAlertDialog(
                title: const Text('确认删除别名'),
                content: Text('确定删除别名「${item.alias}」吗？\n删除后该名称将不再被自动解析至对应目标。'),
                actions: [
                  TextButton(
                    onPressed: () => Navigator.pop(ctx, false),
                    child: const Text('取消'),
                  ),
                  FilledButton(
                    style: appGlassButtonStyle(context,
                        FilledButton.styleFrom(backgroundColor: Colors.red),
                        fallbackBackground:
                            Theme.of(context).colorScheme.primary),
                    onPressed: () => Navigator.pop(ctx, true),
                    child: const Text('确认删除'),
                  ),
                ],
              )),
    );
    if (confirmed != true || !mounted) return;

    try {
      final dio = context.read<AuthProvider>().dio;
      await dio.delete(
        '/admin/teacher-governance/aliases/${item.id}',
        queryParameters: {'type': item.type},
      );
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('别名已删除'),
            backgroundColor: Colors.green,
          ),
        );
        widget.onChanged();
        setState(() => _items.removeWhere((a) => a.id == item.id));
      }
    } on DioException catch (e) {
      if (mounted) {
        final err = e.response?.data is Map ? e.response?.data['error'] : null;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(err?.toString() ?? '删除失败'),
            backgroundColor: Colors.red,
          ),
        );
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('删除失败'), backgroundColor: Colors.red),
        );
      }
    }
  }

  @override
  Widget _content(bool isDark) {
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(
              AppSpacing.md, AppSpacing.sm, AppSpacing.md, AppSpacing.xs),
          child: Row(
            children: [
              SegmentedButton<String>(
                segments: const [
                  ButtonSegment(value: 'teacher', label: Text('教师别名')),
                  ButtonSegment(value: 'course', label: Text('课程别名')),
                ],
                selected: {_aliasType},
                onSelectionChanged: (set) {
                  setState(() {
                    _aliasType = set.first;
                    _items.clear();
                  });
                  _load();
                },
              ),
              const Spacer(),
              FilledButton.icon(
                style: appGlassButtonStyle(
                    context,
                    FilledButton.styleFrom(
                      backgroundColor: AppColors.brandPrimary,
                      padding: const EdgeInsets.symmetric(
                          horizontal: 12, vertical: 8),
                    ),
                    fallbackBackground: Theme.of(context).colorScheme.primary),
                onPressed: _showAddAliasDialog,
                icon: const Icon(Icons.add, size: 16),
                label: const Text('添加别名'),
              ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(
              AppSpacing.md, AppSpacing.xs, AppSpacing.md, AppSpacing.xs),
          child: TextField(
            decoration: InputDecoration(
              hintText: '搜索别名或目标名称...',
              prefixIcon: const Icon(Icons.search, size: 20),
              isDense: true,
              contentPadding:
                  const EdgeInsets.symmetric(vertical: 10, horizontal: 12),
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(AppRadius.md),
              ),
            ),
            onChanged: (val) {
              _aliasSearchQuery = val;
              _scheduleSearch();
            },
          ),
        ),
        Expanded(
          child: _loading && _items.isEmpty
              ? const Center(child: CircularProgressIndicator())
              : _error != null && _items.isEmpty
                  ? _buildErrorState(_error!, _load, isDark)
                  : _items.isEmpty
                      ? _buildEmptyState(
                          '暂无别名记录',
                          '添加别名后，模糊检索与提评提交将自动收敛至标准目标。',
                          _load,
                          isDark,
                        )
                      : RefreshIndicator(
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
                                            child: const Text('加载更多别名'),
                                          ),
                                  ),
                                );
                              }
                              final item = _items[index];
                              return _buildAliasListItem(item, isDark);
                            },
                          ),
                        ),
        ),
      ],
    );
  }

  Widget _buildAliasListItem(GovernanceAliasItem item, bool isDark) {
    return AppCard(
      margin: EdgeInsets.zero,
      color: isDark ? AppColors.surfaceSecondaryDark : Colors.white,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppRadius.md),
        side: BorderSide(
          color: isDark ? Colors.white12 : AppColors.borderNormalLight,
        ),
      ),
      child: ListTile(
        title: Row(
          children: [
            Text(
              item.alias,
              style: const TextStyle(fontWeight: FontWeight.bold),
            ),
            const SizedBox(width: 8),
            const Icon(Icons.arrow_forward_rounded,
                size: 14, color: Colors.grey),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                '${item.targetName} (${item.type == 'teacher' ? '教师' : '学科'} #${item.targetId})',
                style: const TextStyle(
                  color: AppColors.brandPrimary,
                  fontWeight: FontWeight.w600,
                ),
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ],
        ),
        subtitle: Text(
          '来源: ${item.source} · 学科: ${item.subjectName.isNotEmpty ? item.subjectName : '#${item.subjectId}'}',
          style: TextStyle(
            fontSize: 12,
            color: isDark ? Colors.white60 : Colors.black54,
          ),
        ),
        trailing: IconButton(
          tooltip: '删除别名',
          icon: const Icon(Icons.delete_outline, color: Colors.red, size: 20),
          onPressed: () => _confirmDeleteAlias(item),
        ),
      ),
    );
  }
}
