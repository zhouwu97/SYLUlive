import 'package:flutter/material.dart';

import '../../theme/app_theme_tokens.dart';
import '../../models/campus_timeline.dart';

typedef _Item = ({
  DateTime start,
  DateTime end,
  String? section,
  String? title,
  String? location
});

String _date(DateTime d) =>
    '${d.month}月${d.day}日  周${'一二三四五六日'[d.weekday - 1]}';
String _time(DateTime d) => d.toString().substring(11, 16);
String _range(_Item item) => '${_time(item.start)}–${_time(item.end)}';

class AgentResultCard extends StatelessWidget {
  const AgentResultCard(this.name, this.result,
      {super.key, required this.busy});
  final List<CampusTimelineItem> busy;
  final String name;
  final Object result;

  @override
  Widget build(BuildContext context) {
    final t = AppThemeTokens.of(context);
    final styles = Theme.of(context).textTheme;
    final free = name == 'find_free_slots';
    final exam = name == 'get_exams';
    final (icon, title) = free
        ? (Icons.schedule, '空闲时段')
        : exam
            ? (Icons.assignment_outlined, '考试安排')
            : (Icons.calendar_view_day_outlined, '课程安排');
    final rows = (free ? (result as Map)['slots'] : result) as List;
    final days = <DateTime, List<_Item>>{};
    for (final row in rows) {
      final start = DateTime.parse(row[free ? 'start' : 'from']);
      (days[DateUtils.dateOnly(start)] ??= []).add((
        start: start,
        end: DateTime.parse(row[free ? 'end' : 'to']),
        section: row['section'],
        title: row['title'],
        location: row['location']
      ));
    }
    return Container(
        margin: const EdgeInsets.only(top: 14),
        padding: const EdgeInsets.fromLTRB(14, 14, 14, 18),
        decoration: BoxDecoration(
            color: t.surfaceMuted, borderRadius: BorderRadius.circular(16)),
        child:
            Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          if (rows.isEmpty) Text(free ? '查询范围内没有符合时长的空档' : '查询范围内没有$title'),
          for (final day in days.entries) ...[
            if (day.key != days.keys.first)
              Divider(height: 24, color: t.divider),
            Wrap(
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Row(mainAxisSize: MainAxisSize.min, children: [
                    Icon(icon, size: 18, color: t.primary),
                    const SizedBox(width: 8),
                    Text(title,
                        style: TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w600,
                            color: t.textPrimary))
                  ]),
                  Text(_date(day.key),
                      style: TextStyle(
                          fontSize: 12.5,
                          color: t.primary,
                          fontWeight: FontWeight.w600))
                ]),
            if (free)
              _AvailabilityBar(day.key, day.value, busy)
            else
              for (final item in day.value)
                Padding(
                    padding: const EdgeInsets.only(top: 10),
                    child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Flexible(
                              flex: 4,
                              fit: FlexFit.tight,
                              child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    if (item.section != null)
                                      Text(item.section!,
                                          style: styles.labelLarge),
                                    Text(_range(item),
                                        style: styles.labelMedium
                                            ?.copyWith(color: t.textSecondary)),
                                  ])),
                          const SizedBox(width: 8),
                          Expanded(
                              flex: 6,
                              child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(item.title!,
                                        style: styles.bodyMedium?.copyWith(
                                            fontWeight: FontWeight.w600)),
                                    Text(
                                        item.location!.isEmpty
                                            ? '地点未注明'
                                            : item.location!,
                                        style: styles.bodySmall
                                            ?.copyWith(color: t.textSecondary)),
                                  ])),
                        ])),
          ],
        ]));
  }
}

String _duration(Duration d) => [
      if (d.inHours > 0) '${d.inHours}小时',
      if (d.inMinutes % 60 > 0) '${d.inMinutes % 60}分'
    ].join();

class _AvailabilityBar extends StatelessWidget {
  const _AvailabilityBar(this.day, this.slots, this.busy);
  final DateTime day;
  final List<_Item> slots;
  final List<CampusTimelineItem> busy;
  @override
  Widget build(BuildContext context) {
    final t = AppThemeTokens.of(context);
    final start = day.add(const Duration(hours: 8));
    final end = day.add(const Duration(hours: 22));
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      const SizedBox(height: 16),
      SizedBox(
          height: 26,
          child: LayoutBuilder(builder: (_, c) {
            double x(DateTime time) =>
                time.difference(start).inMinutes.clamp(0, 840) *
                c.maxWidth /
                840;
            Widget bar(DateTime from, DateTime to, String? title) {
              final width = (x(to) - x(from) - 2).clamp(0.0, c.maxWidth);
              final label =
                  title?.replaceFirst('高等数学', '高数').replaceFirst('大学物理', '物理');
              return Positioned(
                  left: x(from) + 1,
                  width: width,
                  top: 0,
                  bottom: 0,
                  child: Container(
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(7),
                          color: title == null
                              ? t.primary.withValues(alpha: .88)
                              : Color.alphaBlend(
                                  t.textSecondary.withValues(alpha: .25),
                                  t.surfaceMuted)),
                      child: label != null && width >= 20
                          ? Tooltip(
                              message: title!,
                              child: FittedBox(
                                  fit: BoxFit.scaleDown,
                                  child: Text(
                                      label.characters.take(2).toString(),
                                      style: TextStyle(
                                          fontSize: 11, color: t.textPrimary))))
                          : null));
            }

            return Stack(children: [
              for (final b in busy)
                if (b.startAt.isBefore(end) && b.endAt.isAfter(start))
                  bar(b.startAt, b.endAt, b.title),
              for (final s in slots) bar(s.start, s.end, null)
            ]);
          })),
      const SizedBox(height: 6),
      Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
        for (final tick in ['08:00', '15:00', '22:00'])
          Text(tick, style: TextStyle(fontSize: 10.5, color: t.textSecondary))
      ]),
      const SizedBox(height: 12),
      Wrap(spacing: 8, runSpacing: 8, children: [
        for (final s in slots)
          Container(
              padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 6),
              decoration: BoxDecoration(
                  color: t.surface, borderRadius: BorderRadius.circular(18)),
              child: Wrap(
                  spacing: 7,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text(_range(s),
                        style: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                            color: t.primary)),
                    Text(_duration(s.end.difference(s.start)),
                        style: TextStyle(fontSize: 11, color: t.textSecondary))
                  ]))
      ])
    ]);
  }
}
