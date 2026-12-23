import 'package:flutter/material.dart';

import '../models/exam_schedule.dart';
import '../providers/auth_provider.dart';
import '../services/schedule/exam_notice_import.dart';
import '../theme/app_theme_tokens.dart';
import 'notice_import_sheet.dart';

class ExamNoticeImportSheet extends StatelessWidget {
  const ExamNoticeImportSheet(
      {super.key,
      required this.auth,
      required this.semester,
      required this.isCurrent,
      required this.save});

  final AuthProvider auth;
  final String semester;
  final bool Function() isCurrent;
  final Future<int> Function(List<ExamModel>) save;

  @override
  Widget build(BuildContext context) => NoticeImportSheet<ExamModel, int>(
        auth: auth,
        title: 'AI 导入考试',
        subtitle: semester,
        itemLabel: '考试',
        isCurrent: isCurrent,
        recognize: (input) =>
            ExamNoticeImportService(auth.dio).recognize(input, semester),
        save: save,
        preview: (exam) {
          final theme = Theme.of(context);
          final tokens = AppThemeTokens.of(context);
          String clock(DateTime value) =>
              '${value.hour.toString().padLeft(2, '0')}:${value.minute.toString().padLeft(2, '0')}';
          final date = exam.startTime;
          return Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: DecoratedBox(
              decoration: BoxDecoration(
                  color: tokens.card,
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(color: tokens.cardBorder)),
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(exam.name,
                          style: theme.textTheme.titleMedium
                              ?.copyWith(fontWeight: FontWeight.w700)),
                      const SizedBox(height: 8),
                      Text('${date.year}年${date.month}月${date.day}日'),
                      Text('${clock(exam.startTime)}–${clock(exam.endTime)}'),
                      const SizedBox(height: 4),
                      Text(exam.location.isEmpty ? '地点未提供' : exam.location,
                          style: theme.textTheme.bodyMedium
                              ?.copyWith(color: tokens.textSecondary)),
                    ]),
              ),
            ),
          );
        },
      );
}
