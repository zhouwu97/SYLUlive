import 'package:flutter/material.dart';

import 'package:timetable/timetable_week.dart'
    show CourseColorSlots, getCourseColor;

import '../../theme/app_icon_tints.dart';
import '../../theme/app_palette.dart';
import '../../theme/app_theme_tokens.dart';
import '../../utils/campus_today.dart';
import '../app_card.dart';
import 'package:shenliyuan/theme/app_icons.dart';

/// 校园首页的「今天」：正在上或下一节课一张卡，最近考试一行。
///
/// 数据必须来自已有 Provider / 本地缓存 / 异步 freshness 刷新，
/// 禁止在 build 中触发请求风暴；任何一项不可用都不影响另一项。
class CampusTodayCard extends StatelessWidget {
  const CampusTodayCard({
    super.key,
    required this.entries,
    required this.now,
    required this.onCourseTap,
    required this.onExamTap,
  });

  final List<CampusTodayEntry> entries;
  final DateTime now;
  final VoidCallback onCourseTap;
  final VoidCallback onExamTap;

  @override
  Widget build(BuildContext context) => Column(
        children: [
          for (final (index, entry) in entries.indexed) ...[
            if (index > 0) const SizedBox(height: 10),
            entry.kind == CampusTodayEntryKind.course
                ? _buildCourse(context, entry)
                : _buildExam(context, entry),
          ],
        ],
      );

  Widget _card(
    BuildContext context, {
    required CampusTodayEntry entry,
    required VoidCallback onTap,
    required EdgeInsets padding,
    required Widget child,
  }) =>
      AppCardSurface(
        clipBehavior: Clip.antiAlias,
        decoration: BoxDecoration(
          color: AppThemeTokens.of(context).card,
          borderRadius: BorderRadius.circular(AppShape.of(context).lg),
        ),
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(
            key: ValueKey('campus-today-${entry.id}'),
            onTap: onTap,
            child: Padding(padding: padding, child: child),
          ),
        ),
      );

  Widget _buildCourse(BuildContext context, CampusTodayEntry entry) {
    final tokens = AppThemeTokens.of(context);
    final active = entry.courseState == CampusTodayCourseState.active;
    // 和课表里同一门课同色。
    final color = getCourseColor(
      entry.name,
      palette: tokens.coursePalette,
      slots: CourseColorSlots.of(context),
    ).withValues(alpha: 1);
    final (softColor, deepColor) = AppIconTints.tone(color, tokens.isDark);
    final minutes =
        (active ? entry.end : entry.start).difference(now).inMinutes +
            1; // 不足一分钟按一分钟显示
    final place = [entry.location, entry.teacher]
        .where((text) => text.isNotEmpty)
        .join(' · ');
    final body = TextStyle(
      fontSize: 14.5,
      fontWeight: FontWeight.w600,
      color: tokens.textPrimary,
    );

    return _card(
      context,
      entry: entry,
      onTap: onCourseTap,
      padding: EdgeInsets.zero,
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.fromLTRB(14, 14, 16, 14),
        decoration: BoxDecoration(
          border: Border(left: BorderSide(color: color, width: 4)),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
              decoration: BoxDecoration(
                color: softColor,
                borderRadius: BorderRadius.circular(999),
              ),
              child: Text(
                '${active ? '上课中' : '下一节'} · ${entry.sections}',
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: deepColor,
                ),
              ),
            ),
            const SizedBox(height: 9),
            Text(
              entry.name,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 22,
                height: 1.25,
                fontWeight: FontWeight.w700,
                color: tokens.textPrimary,
              ),
            ),
            if (place.isNotEmpty)
              Text(
                place,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 14.5, color: tokens.textSecondary),
              ),
            const SizedBox(height: 14),
            if (active) ...[
              ClipRRect(
                borderRadius: BorderRadius.circular(3),
                child: LinearProgressIndicator(
                  minHeight: 5,
                  value: now.difference(entry.start).inSeconds /
                      entry.end.difference(entry.start).inSeconds,
                  backgroundColor: tokens.surfaceMuted,
                  valueColor: AlwaysStoppedAnimation(color),
                ),
              ),
              const SizedBox(height: 10),
            ],
            Row(
              children: [
                Expanded(
                  child: Text(
                    '${formatClock(entry.start)} – ${formatClock(entry.end)}',
                    style: body,
                  ),
                ),
                if (minutes <= 120)
                  Text.rich(
                    TextSpan(
                      text: active ? '距下课 ' : '距上课 ',
                      children: [
                        TextSpan(
                          text: '$minutes',
                          style: TextStyle(
                            fontSize: 18,
                            fontWeight: FontWeight.w700,
                            color: deepColor,
                          ),
                        ),
                        const TextSpan(text: ' 分钟'),
                      ],
                    ),
                    style: body,
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildExam(BuildContext context, CampusTodayEntry entry) {
    final tokens = AppThemeTokens.of(context);
    final ongoing = !entry.start.isAfter(now);
    final days = DateUtils.dateOnly(entry.start)
        .difference(DateUtils.dateOnly(now))
        .inDays;

    return _card(
      context,
      entry: entry,
      onTap: onExamTap,
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
      child: Row(
        children: [
          Container(
            constraints: const BoxConstraints(minWidth: 46, minHeight: 46),
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: tokens.primaryContainer,
              borderRadius: BorderRadius.circular(14),
            ),
            child: Text.rich(
              ongoing || days <= 0
                  ? TextSpan(text: ongoing ? '考试\n进行中' : '今天')
                  : TextSpan(
                      text: '$days',
                      style: const TextStyle(
                          fontSize: 19, fontWeight: FontWeight.w700),
                      children: const [
                        TextSpan(
                          text: '\n天后',
                          style: TextStyle(
                              fontSize: 11, fontWeight: FontWeight.w600),
                        ),
                      ],
                    ),
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: ongoing ? 11 : 14,
                height: 1.12,
                fontWeight: FontWeight.w700,
                color: tokens.onPrimaryContainer,
              ),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '最近考试 · ${entry.name}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 16,
                    height: 1.35,
                    fontWeight: FontWeight.w600,
                    color: tokens.textPrimary,
                  ),
                ),
                Text(
                  entry.subtitle,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 13.5, color: tokens.textSecondary),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          Text(
            '${entry.count} 场',
            style: TextStyle(fontSize: 15, color: tokens.primary),
          ),
          Icon(AppIcons.right,
                    size: 20,
                    color: AppThemeTokens.of(context).chevron),
        ],
      ),
    );
  }
}

/// 本机还没有课表时的入口。
class CampusScheduleHint extends StatelessWidget {
  const CampusScheduleHint({super.key, required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final tokens = AppThemeTokens.of(context);
    return AppCardSurface(
      padding: const EdgeInsets.fromLTRB(16, 12, 12, 12),
      decoration: BoxDecoration(
        color: tokens.card,
        borderRadius: BorderRadius.circular(AppShape.of(context).lg),
      ),
      child: Row(
        children: [
          Icon(AppIcons.table, color: tokens.textSecondary),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '还没有课表',
                  style: TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w600,
                    color: tokens.textPrimary,
                  ),
                ),
                Text(
                  '连接教务后，这里显示正在上的课和下一节课',
                  style: TextStyle(fontSize: 13, color: tokens.textSecondary),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          FilledButton(
            onPressed: onTap,
            style: FilledButton.styleFrom(
              backgroundColor: tokens.primaryContainer,
              foregroundColor: tokens.onPrimaryContainer,
              minimumSize: const Size(0, 36),
              padding: const EdgeInsets.symmetric(horizontal: 16),
              shape: const StadiumBorder(),
            ),
            child: const Text('去连接'),
          ),
        ],
      ),
    );
  }
}
