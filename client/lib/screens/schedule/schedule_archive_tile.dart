part of '../course_schedule_screen.dart';

class _ScheduleArchiveTile extends StatelessWidget {
  const _ScheduleArchiveTile(
      {required this.archive,
      required this.busy,
      required this.loading,
      required this.onLoad,
      required this.onDelete,
      required this.onExport,
      required this.decoration});
  final CourseArchive archive;
  final bool busy;
  final bool loading;
  final VoidCallback onLoad;
  final Future<void> Function() onDelete;
  final VoidCallback onExport;
  final BoxDecoration decoration;

  @override
  Widget build(BuildContext context) {
    final primary = Theme.of(context).primaryColor;

    final dateStr =
        '${archive.createdAt.month}/${archive.createdAt.day} ${archive.createdAt.hour.toString().padLeft(2, '0')}:${archive.createdAt.minute.toString().padLeft(2, '0')}';
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Dismissible(
        key: Key(archive.id),
        direction: busy ? DismissDirection.none : DismissDirection.endToStart,
        background: Container(
          alignment: Alignment.centerRight,
          padding: const EdgeInsets.only(right: 20),
          decoration: BoxDecoration(
            color: Colors.red.withValues(alpha: 0.15),
            borderRadius: BorderRadius.circular(16),
          ),
          child: const Icon(
            Icons.delete_outline,
            color: Colors.red,
          ),
        ),
        confirmDismiss: (_) async {
          // 删除成功由存档列表移除这一行，失败时保留原位。
          await onDelete();
          return false;
        },
        child: AppCardSurface(
          decoration: decoration,
          child: Material(
            color: Colors.transparent,
            child: InkWell(
              borderRadius: BorderRadius.circular(16),
              onTap: busy ? null : onLoad,
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 12,
                ),
                child: Row(
                  children: [
                    Container(
                      width: 40,
                      height: 40,
                      decoration: BoxDecoration(
                        color: primary.withValues(
                          alpha: 0.1,
                        ),
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: loading
                          ? Padding(
                              padding: const EdgeInsets.all(
                                10,
                              ),
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: primary,
                              ),
                            )
                          : Icon(
                              Icons.bookmark,
                              color: primary,
                              size: 20,
                            ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            archive.name,
                            style: TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.w600,
                              color: AppThemeTokens.of(context).textPrimary,
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          const SizedBox(height: 2),
                          Text(
                            '${archive.courseCount} 门课 · $dateStr',
                            style: TextStyle(
                              fontSize: 12,
                              color: AppThemeTokens.of(context).textSecondary,
                            ),
                          ),
                        ],
                      ),
                    ),
                    IconButton(
                      icon: const Icon(
                        Icons.ios_share,
                        size: 18,
                      ),
                      color: primary,
                      tooltip: '导出此存档',
                      onPressed: busy ? null : onExport,
                    ),
                    Text(
                      '← 滑动删除',
                      style: TextStyle(
                        fontSize: 10,
                        color: AppThemeTokens.of(context).textTertiary,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
