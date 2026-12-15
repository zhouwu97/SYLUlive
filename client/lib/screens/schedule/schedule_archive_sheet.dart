part of '../course_schedule_screen.dart';

enum _ArchiveResult { refresh, loaded }

class _ScheduleArchiveSheet extends StatefulWidget {
  const _ScheduleArchiveSheet(
      {required this.schedule, required this.generation});
  final CourseScheduleProvider schedule;
  final int generation;
  @override
  State<_ScheduleArchiveSheet> createState() => _ScheduleArchiveSheetState();
}

class _ScheduleArchiveSheetState extends State<_ScheduleArchiveSheet> {
  String? _loadingId;
  CourseScheduleProvider get sc => widget.schedule;
  bool get _current => mounted && widget.generation == sc.contextGeneration;
  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
        listenable: sc,
        builder: (context, _) {
          if (!_current) {
            final route = ModalRoute.of(context);
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (route != null && route.isActive) {
                route.navigator?.removeRoute(route);
              }
            });
            return const SizedBox.shrink();
          }
          return _buildPanel(context);
        });
  }

  Widget _buildPanel(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final primary = Theme.of(context).primaryColor;
    final panelColor = AppThemeTokens.of(context).surfaceElevated;
    final tileColor = AppThemeTokens.of(context).inputFill;
    final borderColor = AppThemeTokens.of(context).outline;

    BoxDecoration tileDecoration() => BoxDecoration(
          color: tileColor,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: borderColor),
        );

    return SafeArea(
      top: false,
      child: AppCardSurface(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.of(context).size.height * 0.7,
        ),
        decoration: BoxDecoration(
          color: panelColor,
          borderRadius: const BorderRadius.vertical(
            top: Radius.circular(24),
          ),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: 0.18),
              blurRadius: 24,
              offset: const Offset(0, -8),
            ),
          ],
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            // 顶部拖拽条
            Padding(
              padding: const EdgeInsets.only(top: 12, bottom: 6),
              child: Center(
                child: Container(
                  width: 42,
                  height: 4,
                  decoration: BoxDecoration(
                    color: AppThemeTokens.of(context).textTertiary,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),
            ),
            // 标题栏
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 6, 20, 14),
              child: Row(
                children: [
                  Container(
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: primary.withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(14),
                    ),
                    child: Icon(Icons.collections_bookmark, color: primary),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '课表存档',
                          style: TextStyle(
                            fontSize: 20,
                            fontWeight: FontWeight.w800,
                            color: AppThemeTokens.of(context).textPrimary,
                          ),
                        ),
                        const SizedBox(height: 6),
                        Text(
                          '管理存档、刷新课表',
                          style: TextStyle(
                            fontSize: 13,
                            color: AppThemeTokens.of(context).textSecondary,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            // 可滚动内容
            Flexible(
              child: SingleChildScrollView(
                padding: EdgeInsets.fromLTRB(
                  20,
                  0,
                  20,
                  24 + MediaQuery.of(context).viewInsets.bottom,
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _buildRefresh(context, isDark),
                    const SizedBox(height: 16),
                    _buildSave(context, primary, isDark),

                    const SizedBox(height: 20),

                    // 存档列表标题
                    Row(
                      children: [
                        Text(
                          '我的存档',
                          style: TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w700,
                            color: AppThemeTokens.of(context).textPrimary,
                          ),
                        ),
                        const SizedBox(width: 8),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 9,
                            vertical: 3,
                          ),
                          decoration: BoxDecoration(
                            color: isDark
                                ? primary.withValues(alpha: 0.22)
                                : primary.withValues(alpha: 0.12),
                            borderRadius: BorderRadius.circular(10),
                          ),
                          child: Text(
                            '${sc.archives.length}',
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w700,
                              color: isDark
                                  ? AppThemeTokens.of(context)
                                      .textPrimary
                                      .withValues(alpha: 0.9)
                                  : primary,
                            ),
                          ),
                        ),
                        const Spacer(),
                        TextButton.icon(
                          onPressed:
                              _loadingId == null ? _importFromFile : null,
                          icon: const Icon(
                            Icons.file_upload_outlined,
                            size: 16,
                          ),
                          label: const Text('从文件导入'),
                          style: TextButton.styleFrom(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 12,
                            ),
                            minimumSize: Size.zero,
                            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),

                    // 存档列表
                    if (sc.archives.isEmpty)
                      AppCardSurface(
                        width: double.infinity,
                        padding: const EdgeInsets.symmetric(vertical: 36),
                        decoration: tileDecoration(),
                        child: Column(
                          children: [
                            Icon(
                              Icons.folder_open_rounded,
                              size: 64,
                              color: isDark
                                  ? primary.withValues(alpha: 0.18)
                                  : primary.withValues(alpha: 0.15),
                            ),
                            const SizedBox(height: 14),
                            Text(
                              '暂无存档',
                              style: TextStyle(
                                fontSize: 15,
                                fontWeight: FontWeight.w500,
                                color: AppThemeTokens.of(context).textTertiary,
                              ),
                            ),
                            const SizedBox(height: 6),
                            Text(
                              '点击上方按钮保存当前课表',
                              style: TextStyle(
                                fontSize: 12,
                                color: AppThemeTokens.of(context).textTertiary,
                              ),
                            ),
                          ],
                        ),
                      )
                    else
                      for (final archive in sc.archives)
                        _ScheduleArchiveTile(
                          archive: archive,
                          decoration: tileDecoration(),
                          busy: _loadingId != null,
                          loading: _loadingId == archive.id,
                          onLoad: () => _loadArchive(archive),
                          onDelete: () => _deleteArchive(archive),
                          onExport: () => _exportArchive(archive),
                        ),

                    const SizedBox(height: 10),
                    Text(
                      '存档数据保存在本地，导出按钮会保存 JSON 文件并显示实际路径。',
                      style: TextStyle(
                        fontSize: 12,
                        color: AppThemeTokens.of(context).textTertiary,
                      ),
                    ),
                    const SizedBox(height: 24),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildRefresh(BuildContext context, bool isDark) {
    return AppCardSurface(
      width: double.infinity,
      decoration: BoxDecoration(
        gradient: context.watch<ThemeProvider>().frostedGlass
            ? null
            : LinearGradient(
                colors: [
                  AppThemeTokens.of(context)
                      .primary
                      .withValues(alpha: isDark ? 0.25 : 0.12),
                  AppThemeTokens.of(context)
                      .primary
                      .withValues(alpha: isDark ? 0.18 : 0.08),
                ],
              ),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: AppThemeTokens.of(context).primary.withValues(alpha: 0.2),
        ),
      ),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          borderRadius: BorderRadius.circular(16),
          onTap: _loadingId != null
              ? null
              : () => Navigator.pop(context, _ArchiveResult.refresh),
          child: Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: 16,
              vertical: 14,
            ),
            child: Row(
              children: [
                Container(
                  padding: const EdgeInsets.all(6),
                  decoration: BoxDecoration(
                    color: AppThemeTokens.of(context)
                        .primary
                        .withValues(alpha: 0.2),
                    shape: BoxShape.circle,
                  ),
                  child: Icon(
                    Icons.cloud_download_outlined,
                    color: AppThemeTokens.of(context).primary,
                    size: 20,
                  ),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '从教务系统刷新课表',
                        style: TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w600,
                          color: AppThemeTokens.of(context).textPrimary,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        '拉取最新数据并覆盖当前课表',
                        style: TextStyle(
                          fontSize: 12,
                          color: AppThemeTokens.of(context).textSecondary,
                        ),
                      ),
                    ],
                  ),
                ),
                Icon(
                  Icons.chevron_right,
                  color: AppThemeTokens.of(context).textTertiary,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildSave(BuildContext context, Color primary, bool isDark) {
    return AppCardSurface(
      width: double.infinity,
      decoration: BoxDecoration(
        color: isDark
            ? primary.withValues(alpha: 0.08)
            : primary.withValues(alpha: 0.04),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: primary.withValues(
            alpha: isDark ? 0.16 : 0.10,
          ),
        ),
      ),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          borderRadius: BorderRadius.circular(16),
          onTap: sc.courses.isEmpty || _loadingId != null
              ? null
              : () => showAppDialog(
                    context: context,
                    builder: (_) => _SaveArchiveDialog(
                        sc: sc, generation: widget.generation),
                  ),
          child: Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: 16,
              vertical: 14,
            ),
            child: Row(
              children: [
                Container(
                  padding: const EdgeInsets.all(6),
                  decoration: BoxDecoration(
                    color: AppThemeTokens.of(context)
                        .primary
                        .withValues(alpha: 0.15),
                    shape: BoxShape.circle,
                  ),
                  child: Icon(
                    Icons.save_outlined,
                    color: AppThemeTokens.of(context).primary,
                    size: 20,
                  ),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '保存当前课表为新存档',
                        style: TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w600,
                          color: AppThemeTokens.of(context).textPrimary,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        sc.courses.isEmpty
                            ? '当前无课程可保存'
                            : '当前 ${sc.courses.length} 门课',
                        style: TextStyle(
                          fontSize: 12,
                          color: AppThemeTokens.of(context).textSecondary,
                        ),
                      ),
                    ],
                  ),
                ),
                Icon(
                  Icons.chevron_right,
                  color: AppThemeTokens.of(context).textTertiary,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _loadArchive(CourseArchive archive) async {
    if (!_current || _loadingId != null) return;
    setState(() => _loadingId = archive.id);
    try {
      await sc.loadArchive(archive.id);
      if (!_current || !mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('已载入「${archive.name}」')));
      Navigator.pop(context, _ArchiveResult.loaded);
    } catch (_) {
      if (_current && mounted) {
        AppFeedback.showSnackBar(context, '载入存档失败，请重试', isError: true);
      }
    } finally {
      if (mounted) setState(() => _loadingId = null);
    }
  }

  Future<void> _deleteArchive(CourseArchive archive) async {
    final confirmed = await showAppDialog<bool>(
      context: context,
      builder: (dialogCtx) => AppAlertDialog(
        title: const Text('删除存档'),
        content: Text('确定删除"${archive.name}"吗？'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogCtx, false),
            child: const Text('取消'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: Colors.red,
            ),
            onPressed: () => Navigator.pop(dialogCtx, true),
            child: const Text(
              '删除',
              style: TextStyle(
                color: Colors.white,
              ),
            ),
          ),
        ],
      ),
    );

    if (confirmed != true || !_current) return;
    try {
      await sc.deleteArchive(archive.id);
    } catch (_) {
      if (_current && mounted) {
        AppFeedback.showSnackBar(context, '删除存档失败，请重试', isError: true);
      }
    }
  }
}
