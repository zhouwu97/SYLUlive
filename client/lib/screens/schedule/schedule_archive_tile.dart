part of '../course_schedule_screen.dart';

class _ScheduleArchiveTile extends StatelessWidget {
  const _ScheduleArchiveTile(
      {required this.archive,
      required this.busy,
      required this.loading,
      required this.onLoad,
      required this.onDelete,
      required this.onExport});
  final CourseArchive archive;
  final bool busy;
  final bool loading;
  final VoidCallback onLoad;
  final Future<void> Function() onDelete;
  final VoidCallback onExport;

  @override
  Widget build(BuildContext context) {
    final time = archive.createdAt;
    final dateStr = '${time.month} 月 ${time.day} 日 '
        '${time.hour.toString().padLeft(2, '0')}:${time.minute.toString().padLeft(2, '0')}';
    return Dismissible(
      key: Key(archive.id),
      direction: busy ? DismissDirection.none : DismissDirection.endToStart,
      background: Container(
        alignment: Alignment.centerRight,
        padding: const EdgeInsets.only(right: 20),
        color: Colors.red.withValues(alpha: 0.15),
        child: const Icon(Icons.delete_outline, color: Colors.red),
      ),
      confirmDismiss: (_) async {
        // 删除成功由存档列表移除这一行，失败时保留原位。
        await onDelete();
        return false;
      },
      child: SettingsTile(
        art: AppArt.archive,
        title: archive.name,
        subtitle: '${archive.courseCount} 门课 · $dateStr',
        onTap: busy ? null : onLoad,
        trailing: loading
            ? const SizedBox.square(
                dimension: 20,
                child: CircularProgressIndicator(strokeWidth: 2),
              )
            : IconButton(
                icon: const Icon(Icons.ios_share_rounded, size: 20),
                tooltip: '导出此存档',
                onPressed: busy ? null : onExport,
              ),
      ),
    );
  }
}
