part of 'competition_center_screen.dart';

class CompetitionCalendarScreen extends StatefulWidget {
  const CompetitionCalendarScreen({super.key});

  @override
  State<CompetitionCalendarScreen> createState() =>
      _CompetitionCalendarScreenState();
}

class _CompetitionCalendarScreenState extends State<CompetitionCalendarScreen> {
  late final _CalendarController _model;
  @override
  void initState() {
    super.initState();
    _model = _CalendarController(_repository(context))..addListener(_refresh);
    _load();
  }

  void _refresh() => setState(() {});
  @override
  void dispose() {
    _model.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final error = await _model.load();
    if (mounted && error != null) {
      AppFeedback.showSnackBar(context, error, isError: true);
    }
  }

  Future<void> _share() async {
    try {
      if (!mounted) return;
      final resp = await _model.repository.shareCalendar();
      if (!mounted) return;
      final code = '${resp.data['share_code'] ?? ''}';
      await Clipboard.setData(ClipboardData(text: code));
      if (!mounted) return;
      AppFeedback.showSnackBar(context, '分享码已复制：$code');
    } on DioException catch (e) {
      if (!mounted) return;
      AppFeedback.showSnackBar(
        context,
        AppFeedback.dioErrorMessage(e, fallback: '生成分享码失败'),
        isError: true,
      );
    }
  }

  Future<void> _openEditor({Map<String, dynamic>? item}) async {
    if (_model._categories.isEmpty) {
      AppFeedback.showSnackBar(context, '分类加载失败，暂时无法编辑比赛', isError: true);
      return;
    }
    final changed = await Navigator.push<bool>(
      context,
      MaterialPageRoute(
        builder: (_) => CompetitionCalendarItemEditorScreen(
          categories: _model._categories,
          item: item,
        ),
      ),
    );
    if (changed == true) {
      await _load();
    }
  }

  Future<void> _openCalendarItemDetail(Map<String, dynamic> item) async {
    final changed = await Navigator.push<bool>(
      context,
      MaterialPageRoute(
        builder: (_) => CompetitionCalendarItemDetailScreen(
          item: item,
          categories: _model._categories,
        ),
      ),
    );

    if (changed == true) {
      await _load();
    }
  }

  Future<void> _deleteItem(Map<String, dynamic> item) async {
    final confirmed = await showAppDialog<bool>(
      context: context,
      builder: (context) => AppAlertDialog(
        title: const Text('删除比赛'),
        content: Text('确定从我的计划删除「${item['title'] ?? '未命名比赛'}」吗？'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('删除'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    try {
      await _model.repository.deleteItem(item['id']);
      if (!mounted) return;
      AppFeedback.showSnackBar(context, '已删除比赛');
      await _load();
    } on DioException catch (e) {
      if (!mounted) return;
      AppFeedback.showSnackBar(
        context,
        AppFeedback.dioErrorMessage(e, fallback: '删除失败'),
        isError: true,
      );
    }
  }

  Future<void> _archiveItem(Map<String, dynamic> item) async {
    final data = _model._calendarItemUpdatePayload(item)
      ..['plan_status'] = 'archived';
    try {
      await _model.repository.updateItem(item['id'], data);
      if (!mounted) return;
      AppFeedback.showSnackBar(context, '已归档比赛');
      await _load();
    } on DioException catch (e) {
      if (!mounted) return;
      AppFeedback.showSnackBar(
        context,
        AppFeedback.dioErrorMessage(e, fallback: '归档失败'),
        isError: true,
      );
    }
  }

  @override
  Widget build(BuildContext context) =>
      AppPageBackground(builder: _buildPageWithBackground);

  Widget _buildPageWithBackground(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final pageBg = CompetitionUiTokens.pageBg(isDark);
    final titleColor = CompetitionUiTokens.titleColor(isDark);

    final items = _model._calendarItems;
    final grouped = _model._groupCalendarItems(items);
    final flattenedRows = _model._flattenedList(grouped);
    return Scaffold(
      backgroundColor: AppPageBackground.color(context, pageBg),
      appBar: FadingAppBar(child: AppBar(
        backgroundColor: AppPageBackground.color(context, pageBg),
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        scrolledUnderElevation: 0,
        foregroundColor: titleColor,
        centerTitle: true,
        title: Text(
          '我的竞赛计划',
          style: TextStyle(
            fontSize: 17,
            fontWeight: FontWeight.w600,
            color: titleColor,
          ),
        ),
        actions: [GlassCapsuleActions(children: [
          if (_model._selectionMode)
            IconButton(
              tooltip: '退出批量管理',
              onPressed: _toggleSelectionMode,
              icon: const Icon(Icons.close_rounded),
            )
          else ...[
            IconButton(
              tooltip: '新增比赛',
              onPressed: () => _openEditor(),
              icon: const Icon(Icons.add_rounded),
            ),
            AppPopupMenuButton<VoidCallback>(
              tooltip: '更多',
              icon: const Icon(Icons.more_horiz_rounded),
              onSelected: (action) => action(),
              itemBuilder: (_) => [
                PopupMenuItem(
                  value: _toggleSelectionMode,
                  child: const Text('批量管理'),
                ),
                PopupMenuItem(value: _share, child: const Text('分享计划')),
                PopupMenuItem(
                  value: () => Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (_) => const CompetitionShareImportScreen(),
                    ),
                  ).then((_) => _load()),
                  child: const Text('导入计划'),
                ),
              ],
            ),
          ],
        ])],
      )),
      body: _model._loading
          ? Center(
              child: CircularProgressIndicator(
                color: CompetitionUiTokens.accent(isDark),
              ),
            )
          : Column(
              children: [
                if (_model._selectionMode)
                  CompetitionBatchSelectionBar(
                    selectedCount: _model._selectedEventIds.length,
                    allItemsSelected:
                        _model._selectedEventIds.length == items.length &&
                            items.isNotEmpty,
                    allItemsLabel: '全选 (${items.length})',
                    onToggleSelectAll: () {
                      _model._change(() {
                        if (_model._selectedEventIds.length == items.length) {
                          _model._selectedEventIds.clear();
                        } else {
                          _model._selectedEventIds.addAll(
                            items.map((e) => _model._calendarInt(e['id'])),
                          );
                        }
                      });
                    },
                    onActionClick: _openBatchActionSheet,
                    onCancel: () {
                      _model._change(() {
                        _model._selectionMode = false;
                        _model._selectedEventIds.clear();
                      });
                    },
                  ),
                Expanded(
                  child: CustomScrollView(
                    slivers: [
                      SliverPadding(
                        padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
                        sliver: SliverToBoxAdapter(
                          child: _buildSearchBox(isDark),
                        ),
                      ),
                      if (items.isEmpty)
                        SliverPadding(
                          padding: const EdgeInsets.symmetric(vertical: 4),
                          sliver: SliverToBoxAdapter(
                            child: CompetitionEmptyState(
                              title: '还没有加入竞赛计划',
                              message: '时间不确定也可以先关注比赛，后续看到学校通知后再补充准确时间。',
                              primaryText: '去发现比赛',
                              onPrimaryTap: () => Navigator.maybePop(context),
                              secondaryText: '手动添加',
                              onSecondaryTap: () => _openEditor(),
                            ),
                          ),
                        ),
                      if (items.isNotEmpty)
                        SliverPadding(
                          padding: const EdgeInsets.fromLTRB(16, 0, 16, 32),
                          sliver: SliverList.builder(
                            itemCount: flattenedRows.length,
                            itemBuilder: (context, index) {
                              final row = flattenedRows[index];
                              if (row['isHeader'] == true) {
                                return _buildGroupHeader(
                                  row['title'],
                                  row['count'],
                                  isDark,
                                );
                              }
                              return _buildPlanCard(row);
                            },
                          ),
                        ),
                    ],
                  ),
                ),
              ],
            ),
    );
  }

  void _toggleSelectionMode() => _model._change(() {
        _model._selectionMode = !_model._selectionMode;
        if (!_model._selectionMode) _model._selectedEventIds.clear();
      });

  Widget _buildSearchBox(bool isDark) {
    return Container(
      height: 42,
      padding: const EdgeInsets.symmetric(horizontal: 14),
      decoration: BoxDecoration(
        color: CompetitionUiTokens.cardBg(isDark),
        borderRadius: BorderRadius.circular(21),
      ),
      child: Row(
        children: [
          Icon(
            Icons.search_rounded,
            color: CompetitionUiTokens.subColor(isDark),
            size: 18,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: TextField(
              controller: _model._searchController,
              decoration: InputDecoration(
                hintText: '搜索比赛名称 / 备注 / 来源',
                hintStyle: TextStyle(
                  color: CompetitionUiTokens.subColor(isDark),
                  fontSize: 14,
                ),
                filled: false, border: InputBorder.none,
                isCollapsed: true,
              ),
              style: TextStyle(
                fontSize: 14,
                color: CompetitionUiTokens.titleColor(isDark),
              ),
            ),
          ),
          if (_model._searchController.text.isNotEmpty)
            IconButton(
              visualDensity: VisualDensity.compact,
              padding: EdgeInsets.zero,
              icon: Icon(
                Icons.close_rounded,
                size: 16,
                color: CompetitionUiTokens.subColor(isDark),
              ),
              onPressed: () => _model._searchController.clear(),
            ),
        ],
      ),
    );
  }

  Widget _buildGroupHeader(String title, int count, bool isDark) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(2, 16, 2, 6),
      child: Row(
        children: [
          Text(
            title,
            style: TextStyle(
              color: CompetitionUiTokens.titleColor(isDark),
              fontSize: 17,
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(width: 6),
          Text(
            '$count',
            style: TextStyle(
              color: CompetitionUiTokens.subColor(isDark),
              fontSize: 12,
              fontWeight: FontWeight.w700,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildPlanCard(Map<String, dynamic> item) {
    final deadline = _calendarItemTimeText(
      item,
      'registration_end',
      'registration_time_text',
    );
    final source = competitionSourceLabel('${item['source_type'] ?? ''}');
    final planStatus = _model._calendarPlanStatus(item);
    final timeStatus = _model._calendarTimeStatus(item);

    final id = _model._calendarInt(item['id']);
    return MyCompetitionPlanCard(
      item: item,
      planStatusLabel: _model._planStatusLabel(planStatus),
      timeStatusLabel: _timeStatusLabel(timeStatus),
      sourceLabel: source,
      deadlineText: deadline,
      selectionMode: _model._selectionMode,
      isSelected: _model._selectedEventIds.contains(id),
      onSelect: () {
        _model._change(() {
          if (_model._selectedEventIds.contains(id)) {
            _model._selectedEventIds.remove(id);
          } else {
            _model._selectedEventIds.add(id);
          }
        });
      },
      onTap: () {
        if (_model._selectionMode) {
          _model._change(() {
            if (_model._selectedEventIds.contains(id)) {
              _model._selectedEventIds.remove(id);
            } else {
              _model._selectedEventIds.add(id);
            }
          });
        } else {
          _openCalendarItemDetail(item);
        }
      },
      onEdit: () => _openEditor(item: item),
      onDelete: () => _deleteItem(item),
      onArchive: () => _archiveItem(item),
    );
  }

  void _openBatchActionSheet() {
    if (_model._selectedEventIds.isEmpty) return;

    showAppModalBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (_) => CompetitionBatchActionSheet(
        selectedCount: _model._selectedEventIds.length,
        actions: const [
          CompetitionBatchAction(
            value: 'watching',
            label: '恢复关注',
            icon: Icons.visibility_outlined,
          ),
          CompetitionBatchAction(
            value: 'preparing',
            label: '设为准备中',
            icon: Icons.model_training_rounded,
          ),
          CompetitionBatchAction(
            value: 'registered',
            label: '设为已报名',
            icon: Icons.how_to_reg_rounded,
          ),
          CompetitionBatchAction(
            value: 'submitted',
            label: '设为已提交',
            icon: Icons.upload_file_rounded,
          ),
          CompetitionBatchAction(
            value: 'finished',
            label: '标记已结束',
            icon: Icons.emoji_events_outlined,
          ),
          CompetitionBatchAction(
            value: 'archived',
            label: '归档',
            icon: Icons.inventory_2_outlined,
          ),
          CompetitionBatchAction(
            value: 'delete',
            label: '删除',
            icon: Icons.delete_outline_rounded,
            danger: true,
          ),
        ],
        onActionSelected: (value) {
          final labels = {
            'watching': '恢复关注',
            'preparing': '设为准备中',
            'registered': '设为已报名',
            'submitted': '设为已提交',
            'finished': '标记已结束',
            'archived': '归档',
            'delete': '删除',
          };
          _batchAction(value, labels[value]!);
        },
      ),
    );
  }

  Future<void> _batchAction(String action, String actionLabel) async {
    final ids = _model._selectedEventIds.toList();
    if (ids.isEmpty) return;

    final isDelete = action == 'delete';

    final confirmed = await showAppDialog<bool>(
      context: context,
      builder: (ctx) => CompetitionBatchConfirmDialog(
        title: '确认批量$actionLabel',
        content: '即将对选中的 ${ids.length} 项比赛执行$actionLabel。'
            '${isDelete ? '\n\n注意：这些项目只会从“我的竞赛计划”移除，不会删除官方竞赛库中的比赛。' : ''}',
        confirmLabel: '确认',
        isDanger: isDelete,
      ),
    );
    if (confirmed != true) return;

    try {
      final response = await _model.repository.batch(ids, action);
      if (!mounted) return;
      final data = response.data as Map<String, dynamic>?;
      final success = (data?['success_count'] as num?)?.toInt() ?? 0;
      final skipped = (data?['skipped_count'] as num?)?.toInt() ?? 0;
      AppFeedback.showSnackBar(
        context,
        '批量$actionLabel完成：成功 $success，跳过 $skipped',
      );
      _model._change(() {
        _model._selectionMode = false;
        _model._selectedEventIds.clear();
      });
      await _load();
    } catch (_) {
      if (!mounted) return;
      AppFeedback.showSnackBar(context, '批量$actionLabel部分或全部失败', isError: true);
      await _load();
    }
  }
}
