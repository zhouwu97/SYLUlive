import 'package:flutter/material.dart';

import '../../services/course_merge.dart';
import '../../theme/app_colors.dart';
import '../../theme/app_radius.dart';
import '../../theme/app_spacing.dart';
import '../../widgets/app_card.dart';

class CourseTeacherEditor extends StatefulWidget {
  const CourseTeacherEditor({super.key, required this.selection});

  final CourseTeacherSelection selection;

  @override
  State<CourseTeacherEditor> createState() => _CourseTeacherEditorState();
}

class _CourseTeacherEditorState extends State<CourseTeacherEditor> {
  @override
  Widget build(BuildContext context) {
    final selection = widget.selection;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // 2. 授课教师迁移与合并方案
        Row(
          children: [
            Text(
              '2. 授课教师迁移与合并规划',
              style: TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.bold,
                color: isDark ? Colors.white : AppColors.textPrimaryLight,
              ),
            ),
            const SizedBox(width: 8),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
              decoration: BoxDecoration(
                color: AppColors.brandPrimary.withValues(alpha: 0.15),
                borderRadius: BorderRadius.circular(10),
              ),
              child: Text(
                '${selection.sources.length} 位源教师',
                style: const TextStyle(
                  fontSize: 11,
                  color: AppColors.brandPrimary,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 4),
        Text(
          '源课程下的不同教师迁入目标后将独立保留；若确认为同一位教师，请选择合并目标并去重评价：',
          style: TextStyle(
            fontSize: 12,
            color: isDark ? Colors.white60 : Colors.black54,
          ),
        ),
        const SizedBox(height: 12),

        if (selection.sources.isEmpty) ...[
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(AppSpacing.md),
            decoration: BoxDecoration(
              color: isDark ? const Color(0xFF1E293B) : const Color(0xFFF1F5F9),
              borderRadius: BorderRadius.circular(AppRadius.md),
            ),
            child: const Text(
              '原课程下暂无活动授课教师，合并将直接归并课程实体元数据并重定向旧 ID。',
              style: TextStyle(fontSize: 12.5),
            ),
          ),
        ] else ...[
          ...selection.sources.map((st) {
            final pairedTargetId = selection[st.id]?.keeperTeacherId;
            final isPaired = pairedTargetId != null;

            return AppCard(
              margin: const EdgeInsets.only(bottom: 10),
              color: isDark ? AppColors.surfaceSecondaryDark : Colors.white,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(AppRadius.md),
                side: BorderSide(
                  color: isPaired
                      ? AppColors.brandPrimary.withValues(alpha: 0.5)
                      : (isDark ? Colors.white12 : AppColors.borderNormalLight),
                  width: isPaired ? 1.5 : 1,
                ),
              ),
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        CircleAvatar(
                          radius: 12,
                          child: Text(st.name.isNotEmpty ? st.name[0] : '?',
                              style: const TextStyle(fontSize: 11)),
                        ),
                        const SizedBox(width: 8),
                        Text(
                          st.name,
                          style: const TextStyle(
                              fontWeight: FontWeight.bold, fontSize: 14),
                        ),
                        const SizedBox(width: 6),
                        Text(
                          '#${st.id} · ${st.ratingCount} 条评价',
                          style: TextStyle(
                            fontSize: 12,
                            color: isDark ? Colors.white60 : Colors.black54,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    // 单选：独立迁入 vs 合并
                    Row(
                      children: [
                        ChoiceChip(
                          label: const Text('独立迁入目标课程 (推荐)'),
                          selected: !isPaired,
                          onSelected: (val) {
                            if (val) {
                              setState(() => selection.select(st.id, null));
                            }
                          },
                        ),
                        const SizedBox(width: 8),
                        ChoiceChip(
                          label: const Text('与目标教师合并'),
                          selected: isPaired,
                          onSelected: (val) {
                            if (val && selection.targets.isNotEmpty) {
                              setState(() => selection.select(
                                  st.id, selection.targets.first));
                            }
                          },
                        ),
                      ],
                    ),
                    if (isPaired) ...[
                      const SizedBox(height: 10),
                      Container(
                        padding: const EdgeInsets.all(10),
                        decoration: BoxDecoration(
                          color: isDark
                              ? const Color(0xFF1E293B)
                              : const Color(0xFFF1F5F9),
                          borderRadius: BorderRadius.circular(AppRadius.sm),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            DropdownButtonFormField<int>(
                              initialValue: pairedTargetId,
                              decoration: const InputDecoration(
                                labelText: '选择目标保留教师',
                                isDense: true,
                                border: OutlineInputBorder(),
                              ),
                              items: selection.targets.map((tt) {
                                return DropdownMenuItem<int>(
                                  value: tt.id,
                                  child: Text(
                                      '${tt.name} (#${tt.id}, ${tt.ratingCount} 评价)'),
                                );
                              }).toList(),
                              onChanged: (val) {
                                if (val != null) {
                                  setState(() => selection.select(
                                      st.id,
                                      selection.targets
                                          .firstWhere((t) => t.id == val)));
                                }
                              },
                            ),
                            const SizedBox(height: 8),
                            TextFormField(
                              key: ValueKey((st.id, pairedTargetId)),
                              initialValue: selection[st.id]!.finalTeacherName,
                              decoration: const InputDecoration(
                                labelText: '合并后教师规范姓名',
                                isDense: true,
                                border: OutlineInputBorder(),
                              ),
                              onChanged: (val) => selection.rename(st.id, val),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            );
          }),
        ],
      ],
    );
  }
}
