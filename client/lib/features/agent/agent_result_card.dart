import 'package:flutter/material.dart';

import '../../theme/app_theme_tokens.dart';
import '../../models/campus_timeline.dart';
import '../../utils/app_navigation.dart';
import 'agent_motion.dart';
import 'agent_surface.dart';

typedef _Item = ({
  DateTime start,
  DateTime end,
  String? title,
  String? location
});

String _time(DateTime d) => d.toString().substring(11, 16);
String _range(_Item item) => '${_time(item.start)}–${_time(item.end)}';

class AgentResultCard extends StatefulWidget {
  const AgentResultCard(this.name, this.result,
      {super.key, required this.busy});
  final List<CampusTimelineItem> busy;
  final String name;
  final Object result;

  @override
  State<AgentResultCard> createState() => _ResultState();
}

class _ResultState extends State<AgentResultCard> {
  bool expanded = false;
  @override
  Widget build(BuildContext context) {
    final name = widget.name, result = widget.result;
    final t = AppThemeTokens.of(context);
    final wall = AgentStyle.wall(context);
    final motion = MediaQuery.disableAnimationsOf(context)
        ? const Duration(milliseconds: 1)
        : const Duration(milliseconds: 240);
    final free = name == 'find_free_slots';
    final exam = name == 'get_exams';
    final (icon, title) = free
        ? (Icons.schedule, '空闲时段')
        : exam
            ? (Icons.assignment_outlined, '考试安排')
            : (Icons.calendar_today_outlined, '课程安排');
    final rows = (free ? (result as Map)['slots'] : result) as List;
    final days = <DateTime, List<_Item>>{};
    for (final row in rows) {
      final start = DateTime.parse(row[free ? 'start' : 'from']);
      (days[DateUtils.dateOnly(start)] ??= []).add((
        start: start,
        end: DateTime.parse(row[free ? 'end' : 'to']),
        title: row['title'],
        location: row['location']
      ));
    }
    final accent = exam ? Color(t.isDark ? 0xffffb340 : 0xffc96f00) : t.primary;
    final secondary = TextStyle(color: t.textSecondary, fontSize: 12);
    String range() {
      if (days.isEmpty) return '';
      final first = days.keys.first, last = days.keys.last;
      final tail = first == last
          ? ''
          : '–${first.month == last.month ? '' : '${last.month}月'}${last.day}日';
      return '${first.month} 月 ${first.day} 日$tail · ${rows.length} ${free ? '段' : exam ? '场' : '节'}';
    }

    return Container(
        margin: const EdgeInsets.only(top: 14),
        padding: const EdgeInsets.fromLTRB(14, 12, 14, 8),
        decoration: BoxDecoration(
            color: t.isDark ? t.card : Colors.white,
            borderRadius: BorderRadius.circular(20),
            border:
                Border.all(color: wall ? t.divider : t.cardBorder, width: .6)),
        child:
            Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Wrap(
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Row(mainAxisSize: MainAxisSize.min, children: [
                  Icon(icon, size: 17, color: t.textPrimary),
                  const SizedBox(width: 7),
                  Text(title,
                      style: TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w600,
                          color: t.textPrimary))
                ]),
                Text(range(), style: secondary)
              ]),
          if (rows.isEmpty)
            Padding(
                padding: const EdgeInsets.symmetric(vertical: 12),
                child: Text(free ? '查询范围内没有符合时长的空档' : '查询范围内没有$title',
                    style: secondary)),
          AnimatedSize(
              duration: motion,
              curve: Curves.easeOutCubic,
              alignment: Alignment.topCenter,
              child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (final day in days.entries
                        .take(expanded || free ? days.length : 2)) ...[
                      Padding(
                          padding: const EdgeInsets.only(top: 10, bottom: 4),
                          child: Text(
                              '周${'一二三四五六日'[day.key.weekday - 1]} ${day.key.month} 月 ${day.key.day} 日',
                              style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w600,
                                  color: wall ? t.primary : t.textSecondary))),
                      if (free)
                        _AvailabilityBar(day.key, day.value, widget.busy)
                      else
                        for (final (i, item) in day.value.indexed) ...[
                          if (i > 0)
                            Divider(
                                height: .6, thickness: .6, color: t.divider),
                          Padding(
                              padding: const EdgeInsets.symmetric(vertical: 7),
                              child: Row(children: [
                                SizedBox(
                                    width: MediaQuery.textScalerOf(context)
                                        .scale(48),
                                    child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          Text(_time(item.start),
                                              style: TextStyle(
                                                  fontSize: 13.5,
                                                  fontWeight: FontWeight.w600,
                                                  color: t.textPrimary)),
                                          Text(_time(item.end),
                                              style: secondary)
                                        ])),
                                Container(
                                    width: 3,
                                    height: 30,
                                    decoration: BoxDecoration(
                                        color: accent,
                                        borderRadius:
                                            BorderRadius.circular(2))),
                                const SizedBox(width: 10),
                                Expanded(
                                    child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                      Text(item.title!,
                                          style: TextStyle(
                                              fontSize: 14,
                                              fontWeight: FontWeight.w600,
                                              color: t.textPrimary)),
                                      Text(
                                          item.location!.isEmpty
                                              ? '地点未注明'
                                              : item.location!,
                                          style: secondary)
                                    ]))
                              ]))
                        ]
                    ]
                  ])),
          if (!free) ...[
            Divider(height: 12, color: t.divider),
            DefaultTextStyle(
                style: Theme.of(context)
                    .textTheme
                    .labelLarge!
                    .copyWith(color: t.primary, fontWeight: FontWeight.w600),
                child: Wrap(
                    alignment: days.length > 2
                        ? WrapAlignment.spaceBetween
                        : WrapAlignment.end,
                    children: [
                      if (days.length > 2)
                        AiPressable(
                            onTap: () => setState(() => expanded = !expanded),
                            child: Padding(
                                padding:
                                    const EdgeInsets.symmetric(vertical: 7),
                                child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Text(expanded
                                          ? '收起'
                                          : '展开其余 ${days.length - 2} 天'),
                                      AnimatedRotation(
                                          turns: expanded ? .5 : 0,
                                          duration: motion,
                                          curve: Curves.easeOutCubic,
                                          child: Icon(
                                              Icons.keyboard_arrow_down_rounded,
                                              color: t.primary,
                                              size: 18))
                                    ]))),
                      AiPressable(
                          onTap: () => AppNavigation.openTimetable(context),
                          child: Padding(
                              padding: const EdgeInsets.symmetric(vertical: 7),
                              child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    const Text('跳到课表'),
                                    Icon(Icons.chevron_right,
                                        color: t.primary, size: 17)
                                  ])))
                    ]))
          ]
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
