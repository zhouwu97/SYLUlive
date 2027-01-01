import 'package:flutter/material.dart';

import '../../timetable_theme.dart';
import '../theme/app_icons.dart';

/// 左侧时间轴宽度（必须与表头左侧留空一致）
const double timeColumnWidth = 35.0;

/// 星期标签
const timetableWeekdayNames = ['一', '二', '三', '四', '五', '六', '日'];

TextStyle timetableTitleStyle(TextStyle style) => style;

class TimetableDateHeader extends StatelessWidget {
  const TimetableDateHeader({
    super.key,
    required this.weekStart,
    required this.academicWeek,
    required this.termTitle,
    required this.menu,
    required this.onPickSemesterStart,
    required this.onSelectTerm,
    required this.onAdd,
    this.addKey,
    this.addTooltip = '添加课程',
    this.onBackToCurrentWeek,
    this.titleStyle = timetableTitleStyle,
  });

  final DateTime weekStart;
  final int? academicWeek;
  final String termTitle;
  final Widget menu;
  final VoidCallback onPickSemesterStart;
  final VoidCallback onSelectTerm;
  final VoidCallback? onAdd;
  final Key? addKey;
  final String addTooltip;
  final VoidCallback? onBackToCurrentWeek;
  final TextStyle Function(TextStyle) titleStyle;

  @override
  Widget build(BuildContext context) {
    final tokens = TimetableColors.of(context);
    final titleColor = tokens.textPrimary;
    final secondaryColor = tokens.contentSecondary;
    final weekEnd = weekStart.add(const Duration(days: 6));

    return Container(
      color: Colors.transparent,
      padding: const EdgeInsets.fromLTRB(20, 4, 20, 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: GestureDetector(
                    onTap: onPickSemesterStart,
                    child: Text(
                      academicWeek != null ? '第 $academicWeek 周' : '课表',
                      style: titleStyle(
                        TextStyle(
                          color: titleColor,
                          fontSize: 26,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
              if (onBackToCurrentWeek != null)
                Tooltip(
                  message: '回到本周',
                  child: IconButton(
                    key: const ValueKey('schedule-back-to-current-week'),
                    tooltip: '回到本周',
                    onPressed: onBackToCurrentWeek,
                    color: tokens.primary,
                    icon: const Icon(AppIcons.cal),
                  ),
                ),
              SizedBox.square(
                dimension: 48,
                child: IconButton(
                  key: addKey,
                  tooltip: addTooltip,
                  onPressed: onAdd,
                  icon: const Icon(AppIcons.plus, size: 20),
                  color: titleColor,
                ),
              ),
              SizedBox.square(
                dimension: 48,
                child: menu,
              ),
            ],
          ),
          Wrap(
            spacing: 10,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              TextButton(
                onPressed: onSelectTerm,
                style: TextButton.styleFrom(
                  backgroundColor: tokens.tagBackground,
                  foregroundColor: tokens.tagText,
                  padding: const EdgeInsets.symmetric(horizontal: 10),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Flexible(child: Text(termTitle)),
                    const Icon(AppIcons.down, size: 16),
                  ],
                ),
              ),
              Text(
                '${weekStart.month}/${weekStart.day} – ${weekEnd.month}/${weekEnd.day}',
                style: TextStyle(fontSize: 13, color: secondaryColor),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// 表头高度随系统字号缩放，保证大字体下不溢出。日期用 FittedBox 防换行，
/// 内容高度因此有上界；时间轴顶部留出同高空位即可与网格行对齐。
double weekHeaderHeight(BuildContext context, {bool tappable = false}) {
  final scale = MediaQuery.textScalerOf(context).scale(1.0);
  return (16 * scale) * 1.5 + 4 + (12 * scale) * 1.5 + 14 + (tappable ? 7 : 0);
}

class TimetableWeekdayHeader extends StatelessWidget {
  const TimetableWeekdayHeader(this.weekStart,
      {super.key, this.withTimeGutter = false, this.onDayTap, this.today});
  final DateTime weekStart;
  final bool withTimeGutter;
  final ValueChanged<DateTime>? onDayTap;
  final DateTime? today;

  @override
  Widget build(BuildContext context) {
    final today = this.today ?? DateTime.now();
    final todayDate = DateTime(today.year, today.month, today.day);
    final tokens = TimetableColors.of(context);
    final todayFill = tokens.todayFill;
    final todayText = tokens.todayText;
    final titleColor = tokens.textPrimary;
    final secondaryColor = tokens.contentSecondary;

    return SizedBox(
      height: weekHeaderHeight(context, tappable: onDayTap != null),
      child: Column(
        children: [
          Row(
            children: [
              if (withTimeGutter) const SizedBox(width: timeColumnWidth),
              ...List.generate(7, (i) {
                final d = DateTime(
                    weekStart.year, weekStart.month, weekStart.day + i);
                final isToday = d == todayDate;
                final cell = Container(
                  margin: const EdgeInsets.symmetric(horizontal: 2),
                  padding: const EdgeInsets.symmetric(vertical: 3),
                  decoration: isToday
                      ? BoxDecoration(
                          color: todayFill,
                          borderRadius: BorderRadius.circular(
                            TimetableShape.of(context).sm,
                          ),
                        )
                      : null,
                  child: Column(
                    children: [
                      Text(
                        timetableWeekdayNames[i],
                        style: TextStyle(
                          color: isToday ? todayText : titleColor,
                          fontSize: 16,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      const SizedBox(height: 4),
                      FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Text(
                          '${d.month}/${d.day}',
                          style: TextStyle(
                            color: isToday ? todayText : secondaryColor,
                            fontSize: 12,
                            fontWeight:
                                isToday ? FontWeight.w600 : FontWeight.w500,
                          ),
                        ),
                      ),
                      if (onDayTap != null)
                        SizedBox(
                          height: 7,
                          child: isToday
                              ? Center(
                                  child: DecoratedBox(
                                  decoration: BoxDecoration(
                                      color: todayText, shape: BoxShape.circle),
                                  child: const SizedBox.square(dimension: 4),
                                ))
                              : null,
                        ),
                    ],
                  ),
                );
                return Expanded(
                  child: Semantics(
                    selected: isToday,
                    button: onDayTap != null,
                    child: onDayTap == null
                        ? cell
                        : InkWell(
                            onTap: () => onDayTap!(d),
                            child: cell,
                          ),
                  ),
                );
              }),
            ],
          ),
          const SizedBox(height: 8),
        ],
      ),
    );
  }
}
