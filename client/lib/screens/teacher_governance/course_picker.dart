part of '../admin_teacher_governance_screen.dart';

class _GovernanceCoursePickerModal extends StatefulWidget {
  final String title;
  final ValueChanged<GovernanceCourseItem> onSelected;

  const _GovernanceCoursePickerModal({
    required this.title,
    required this.onSelected,
  });

  @override
  State<_GovernanceCoursePickerModal> createState() =>
      _GovernanceCoursePickerModalState();
}

class _GovernanceCoursePickerModalState extends _GovernancePickerState<
    _GovernanceCoursePickerModal, GovernanceCourseItem> {
  @override
  String get _resource => 'courses';

  @override
  GovernanceCourseItem _decode(Map<String, dynamic> data) =>
      GovernanceCourseItem.fromJson(data);

  @override
  void initState() {
    super.initState();
    _search();
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return AppCardSurface(
      constraints: BoxConstraints(
        maxHeight: MediaQuery.of(context).size.height * 0.85,
      ),
      decoration: BoxDecoration(
        color: isDark ? AppColors.surfaceSecondaryDark : Colors.white,
        borderRadius: const BorderRadius.vertical(
          top: Radius.circular(AppRadius.sheet),
        ),
      ),
      child: Column(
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
                Expanded(
                    child: Text(
                  widget.title,
                  style: const TextStyle(
                      fontSize: 16, fontWeight: FontWeight.bold),
                )),
                IconButton(
                  icon: const Icon(Icons.close),
                  onPressed: () => Navigator.pop(context),
                ),
              ],
            ),
          ),
          const AppCardDivider(height: 1),
          Padding(
            padding: const EdgeInsets.all(AppSpacing.md),
            child: TextField(
              controller: _controller,
              decoration: InputDecoration(
                hintText: '输入课程名称或关键字搜索...',
                prefixIcon: const Icon(Icons.search, size: 20),
                isDense: true,
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(AppRadius.md),
                ),
              ),
              onChanged: (_) => _search(debounce: true),
            ),
          ),
          Expanded(
            child: _isLoading
                ? const Center(child: CircularProgressIndicator())
                : _error != null
                    ? SingleChildScrollView(
                        child: _buildErrorState(_error!, _search, isDark))
                    : _options.isEmpty
                        ? const Center(child: Text('未找到匹配的标准学科/课程'))
                        : ListView.separated(
                            padding: const EdgeInsets.symmetric(
                                horizontal: AppSpacing.md, vertical: 4),
                            itemCount: _options.length,
                            separatorBuilder: (_, __) =>
                                const SizedBox(height: 6),
                            itemBuilder: (ctx, idx) {
                              final c = _options[idx];
                              return AppCard(
                                margin: EdgeInsets.zero,
                                color: isDark
                                    ? const Color(0xFF1E293B)
                                    : Colors.white,
                                shape: RoundedRectangleBorder(
                                  borderRadius:
                                      BorderRadius.circular(AppRadius.md),
                                  side: BorderSide(
                                    color: isDark
                                        ? Colors.white12
                                        : AppColors.borderNormalLight,
                                  ),
                                ),
                                child: ListTile(
                                  title: Text(
                                    c.name,
                                    style: TextStyle(
                                      fontWeight: FontWeight.bold,
                                      decoration: c.isMerged
                                          ? TextDecoration.lineThrough
                                          : null,
                                    ),
                                  ),
                                  subtitle: Text(
                                    '#${c.id} · ${c.teacherCount} 位授课教师 · ${c.ratingCount} 条评价',
                                    style: TextStyle(
                                      fontSize: 12,
                                      color: isDark
                                          ? Colors.white60
                                          : Colors.black54,
                                    ),
                                  ),
                                  trailing: c.isMerged
                                      ? Container(
                                          padding: const EdgeInsets.symmetric(
                                              horizontal: 6, vertical: 2),
                                          decoration: BoxDecoration(
                                            color: Colors.red
                                                .withValues(alpha: 0.15),
                                            borderRadius:
                                                BorderRadius.circular(4),
                                          ),
                                          child: Text(
                                            '已归并至 #${c.mergedIntoId}',
                                            style: const TextStyle(
                                                fontSize: 11,
                                                color: Colors.red),
                                          ),
                                        )
                                      : const Icon(Icons.chevron_right),
                                  onTap: c.isMerged
                                      ? () {
                                          ScaffoldMessenger.of(context)
                                              .showSnackBar(
                                            SnackBar(
                                              content: Text(
                                                  '该课程已合并至 #${c.mergedIntoId}，不能再作为合并目标'),
                                            ),
                                          );
                                        }
                                      : () {
                                          Navigator.pop(context);
                                          widget.onSelected(c);
                                        },
                                ),
                              );
                            },
                          ),
          ),
        ],
      ),
    );
  }
}
