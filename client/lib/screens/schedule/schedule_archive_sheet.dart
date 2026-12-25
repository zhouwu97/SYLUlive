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
    final tokens = AppThemeTokens.of(context);
    final busy = _loadingId != null;
    return Container(
      constraints: BoxConstraints(
        maxHeight: MediaQuery.sizeOf(context).height * 0.8,
      ),
      decoration: BoxDecoration(
        color: tokens.background,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
      ),
      child: SafeArea(
        top: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Center(
              child: AppSheetHandle(margin: EdgeInsets.only(top: 12, bottom: 6)),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 8, 20, 14),
              child: Text(
                '课表存档',
                style: TextStyle(
                  fontSize: 20,
                  fontWeight: FontWeight.w700,
                  color: tokens.textPrimary,
                ),
              ),
            ),
            Flexible(
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                child: Column(
                  children: [
                    SettingsSection(children: [
                      SettingsTile(
                        art: AppArt.sync,
                        title: '从教务系统刷新课表',
                        subtitle: '拉取最新数据并覆盖当前课表',
                        enabled: !busy,
                        onTap: () =>
                            Navigator.pop(context, _ArchiveResult.refresh),
                      ),
                      SettingsTile(
                        art: AppArt.save,
                        title: '保存当前课表为新存档',
                        subtitle: sc.courses.isEmpty
                            ? '当前无课程可保存'
                            : '当前 ${sc.courses.length} 门课',
                        enabled: sc.courses.isNotEmpty && !busy,
                        onTap: () => showAppDialog(
                          context: context,
                          builder: (_) => _SaveArchiveDialog(
                              sc: sc, generation: widget.generation),
                        ),
                      ),
                      SettingsTile(
                        art: AppArt.importfile,
                        title: '从文件导入',
                        enabled: !busy,
                        onTap: _importFromFile,
                      ),
                    ]),
                    SettingsSection(title: '我的存档', children: [
                      if (sc.archives.isEmpty) const SettingsTile(title: '暂无存档'),
                      for (final archive in sc.archives)
                        _ScheduleArchiveTile(
                          archive: archive,
                          busy: busy,
                          loading: _loadingId == archive.id,
                          onLoad: () => _loadArchive(archive),
                          onDelete: () => _deleteArchive(archive),
                          onExport: () => _exportArchive(archive),
                        ),
                    ]),
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 16),
                      child: Text(
                        '存档只保存在本机，左滑可以删除。导出会存成 JSON 文件并显示实际路径。',
                        style: TextStyle(
                            fontSize: 13, color: tokens.textSecondary),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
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
      AppFeedback.success('已载入「${archive.name}」', context: context);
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
              backgroundColor: AppColors.dangerFill,
              foregroundColor: Colors.white,
            ),
            onPressed: () => Navigator.pop(dialogCtx, true),
            child: const Text('删除'),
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
