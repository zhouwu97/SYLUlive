import 'package:flutter/material.dart';

import '../models/exam_paper.dart';
import '../theme/app_theme_tokens.dart';
import 'exam_papers/exam_paper_status_badge.dart';

/// 试卷列表的一行，外面套 GroupedListRow。
class ExamPaperCard extends StatelessWidget {
  final ExamPaper paper;
  final VoidCallback onTap;
  final Widget? footer;
  final bool showStatus;

  const ExamPaperCard({
    super.key,
    required this.paper,
    required this.onTap,
    this.footer,
    this.showStatus = true,
  });

  @override
  Widget build(BuildContext context) {
    final tokens = AppThemeTokens.of(context);
    final published = paper.publishedAt?.toLocal() ?? paper.createdAt.toLocal();
    final secondary = TextStyle(fontSize: 13.5, color: tokens.textSecondary);

    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 13, 16, 13),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Text(
                    paper.courseName,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 16,
                      height: 1.4,
                      fontWeight: FontWeight.w500,
                      color: tokens.textPrimary,
                    ),
                  ),
                ),
                if (showStatus) ...[
                  const SizedBox(width: 10),
                  ExamPaperStatusBadge(status: paper.status),
                ],
              ],
            ),
            const SizedBox(height: 2),
            Text(
              '${paper.academicYear} ${paper.semesterLabel} · ${paper.examTypeLabel}',
              style: secondary,
            ),
            const SizedBox(height: 2),
            Text(
              '${paper.contributor.nickname} · Lv.${paper.contributor.level}'
              ' · ${paper.downloadCount} 次下载'
              ' · ${published.month} 月 ${published.day} 日',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: secondary,
            ),
            if (footer != null) ...[const SizedBox(height: 6), footer!],
          ],
        ),
      ),
    );
  }
}
