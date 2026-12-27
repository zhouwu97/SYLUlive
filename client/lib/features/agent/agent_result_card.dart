import 'package:flutter/material.dart';

import '../../models/campus_timeline.dart';
import '../../theme/app_motion.dart';
import '../../theme/app_theme_tokens.dart';
import '../../utils/app_navigation.dart';
import '../../widgets/app_card.dart';
import 'agent_surface.dart';
import 'agent_turn.dart' show weekday;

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

String _date(DateTime d) => '${d.month} 月 ${d.day} 日';

class _ResultState extends State<AgentResultCard> {
  bool expanded = false;
  @override
  Widget build(BuildContext context) {
    final name = widget.name, result = widget.result;
    final t = AppThemeTokens.of(context);
    final motion = AppMotion.duration(context, AppMotion.overlay);
    final free = name == 'find_free_slots';
    final exam = name == 'get_exams';
    final title = free
        ? '空闲时段'
        : exam
            ? '考试安排'
            : '课程安排';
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
    final secondary = TextStyle(
        fontSize: 12.5,
        height: 1.45,
        color: appContentSecondaryColor(context, t.textSecondary));
    String range() {
      if (days.isEmpty) return '';
      final first = days.keys.first, last = days.keys.last;
      final date = first == last
          ? '${weekday(first)} ${_date(first)}'
          : first.month == last.month
              ? '${first.month} 月 ${first.day}–${last.day} 日'
              : '${_date(first)}–${_date(last)}';
      return '$date · ${rows.length} ${free ? '段' : exam ? '场' : '节'}';
    }

    final spans = [
      for (final slots in days.values)
        for (final slot in slots) slot.end.difference(slot.start)
    ]..sort();
    // 只有一段明显更长时才标出来。
    final longest =
        free && spans.length > 1 && spans.last > spans[spans.length - 2]
            ? spans.last
            : null;
    final link = TextButton.styleFrom(
        foregroundColor: t.primary,
        padding: EdgeInsets.zero,
        minimumSize: const Size(0, 44),
        textStyle: Theme.of(context)
            .textTheme
            .labelLarge
            ?.copyWith(fontSize: 14.5, fontWeight: FontWeight.w500));
    return Padding(
        padding: const EdgeInsets.only(top: 14),
        child: AgentPanel(
            padding: EdgeInsets.fromLTRB(
                16, 13, 16, free && days.length <= 2 ? 8 : 4),
            child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Wrap(
                      alignment: WrapAlignment.spaceBetween,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      spacing: 12,
                      children: [
                        Text(title,
                            style: TextStyle(
                                fontSize: 16.5,
                                height: 1.4,
                                fontWeight: FontWeight.w600,
                                color: t.textPrimary)),
                        Text(range(), style: secondary)
                      ]),
                  if (rows.isEmpty)
                    Padding(
                        padding: const EdgeInsets.symmetric(vertical: 10),
                        child: Text(free ? '查询范围内没有符合时长的空档' : '查询范围内没有$title',
                            style: secondary.copyWith(fontSize: 14))),
                  AnimatedSize(
                      duration: motion,
                      curve: AppMotion.standard,
                      alignment: Alignment.topCenter,
                      child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            for (final day in days.entries
                                .take(expanded ? days.length : 2)) ...[
                              if (days.length > 1)
                                Padding(
                                    padding: const EdgeInsets.only(top: 10),
                                    child: Text(
                                        '${weekday(day.key)} ${_date(day.key)}',
                                        style: secondary.copyWith(
                                            fontSize: 13,
                                            fontWeight: FontWeight.w500))),
                              if (free)
                                _Availability(
                                    day.key, day.value, widget.busy, longest)
                              else
                                for (final item in day.value)
                                  _Lesson(
                                      item,
                                      exam
                                          ? t.warning
                                          : courseAccent(context, item.title!),
                                      secondary)
                            ]
                          ])),
                  if (!free || days.length > 2) ...[
                    AppCardDivider(
                        height: 9,
                        thickness: .6,
                        color: t.textPrimary.withValues(alpha: .08)),
                    Wrap(
                        alignment: days.length > 2
                            ? WrapAlignment.spaceBetween
                            : WrapAlignment.end,
                        children: [
                          if (days.length > 2)
                            TextButton.icon(
                                onPressed: () =>
                                    setState(() => expanded = !expanded),
                                style: link,
                                iconAlignment: IconAlignment.end,
                                icon: AnimatedRotation(
                                    turns: expanded ? .5 : 0,
                                    duration: motion,
                                    curve: AppMotion.standard,
                                    child: const Icon(
                                        Icons.keyboard_arrow_down_rounded,
                                        size: 18)),
                                label: Text(expanded
                                    ? '收起'
                                    : '展开其余 ${days.length - 2} 天')),
                          if (!free)
                            TextButton.icon(
                                onPressed: () =>
                                    AppNavigation.openTimetable(context),
                                style: link,
                                iconAlignment: IconAlignment.end,
                                icon: const Icon(Icons.chevron_right_rounded,
                                    size: 18),
                                label: const Text('跳到课表'))
                        ])
                  ]
                ])));
  }
}

class _Lesson extends StatelessWidget {
  const _Lesson(this.item, this.accent, this.secondary);
  final _Item item;
  final Color accent;
  final TextStyle secondary;

  @override
  Widget build(BuildContext context) {
    final t = AppThemeTokens.of(context);
    final main = TextStyle(fontSize: 15.5, height: 1.4, color: t.textPrimary);
    return Padding(
        padding: const EdgeInsets.symmetric(vertical: 5),
        child: IntrinsicHeight(
            child:
                Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          SizedBox(
              width: MediaQuery.textScalerOf(context).scale(52),
              child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(_time(item.start),
                        style: main.copyWith(
                            fontSize: 15, fontWeight: FontWeight.w600)),
                    Text(_time(item.end), style: secondary)
                  ])),
          Padding(
              padding: const EdgeInsets.symmetric(vertical: 2),
              child: DecoratedBox(
                  decoration: BoxDecoration(
                      color: accent, borderRadius: BorderRadius.circular(2)),
                  child: const SizedBox(width: 3.5))),
          const SizedBox(width: 12),
          Expanded(
              child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                Text(item.title!,
                    style: main.copyWith(fontWeight: FontWeight.w500)),
                Text(item.location!.isEmpty ? '地点未注明' : item.location!,
                    style: secondary)
              ]))
        ])));
  }
}

String _duration(Duration d) => [
      if (d.inHours > 0) '${d.inHours} 小时',
      if (d.inMinutes % 60 > 0) '${d.inMinutes % 60} 分'
    ].join(' ');

/// 一天的空档：上面是 8 点到 22 点的时间条，下面逐段列出。
class _Availability extends StatelessWidget {
  const _Availability(this.day, this.slots, this.busy, this.longest);
  final DateTime day;
  final List<_Item> slots;
  final List<CampusTimelineItem> busy;
  final Duration? longest;

  @override
  Widget build(BuildContext context) {
    final t = AppThemeTokens.of(context);
    final secondary = TextStyle(
        fontSize: 11.5,
        height: 1.4,
        color: appContentSecondaryColor(context, t.textSecondary));
    final start = day.add(const Duration(hours: 8));
    final end = day.add(const Duration(hours: 22));
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      const SizedBox(height: 10),
      LayoutBuilder(builder: (_, c) {
        double x(DateTime time) =>
            time.difference(start).inMinutes.clamp(0, 840) * c.maxWidth / 840;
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
                      borderRadius: BorderRadius.circular(8),
                      color: title == null
                          ? t.primary
                          : t.textPrimary.withValues(alpha: .08)),
                  child: label != null && width >= 20
                      ? Tooltip(
                          message: title!,
                          child: FittedBox(
                              fit: BoxFit.scaleDown,
                              child: Text(label.characters.take(2).toString(),
                                  style: secondary)))
                      : null));
        }

        return Column(children: [
          SizedBox(
              height: 30,
              child: Stack(children: [
                for (final b in busy)
                  if (b.startAt.isBefore(end) && b.endAt.isAfter(start))
                    bar(b.startAt, b.endAt, b.title),
                for (final s in slots) bar(s.start, s.end, null)
              ])),
          const SizedBox(height: 4),
          SizedBox(
              height: MediaQuery.textScalerOf(context).scale(17),
              child: Stack(children: [
                Positioned(left: 0, child: Text('08:00', style: secondary)),
                for (final hour in [12, 16])
                  Positioned(
                      left: x(day.add(Duration(hours: hour))) - 40,
                      width: 80,
                      child: Text('$hour:00',
                          textAlign: TextAlign.center, style: secondary)),
                Positioned(right: 0, child: Text('22:00', style: secondary))
              ]))
        ]);
      }),
      for (final (i, slot) in slots.indexed) ...[
        if (i > 0)
          AppCardDivider(
              height: 1,
              thickness: .6,
              color: t.textPrimary.withValues(alpha: .08)),
        ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 50),
            child: Row(children: [
              Expanded(
                  child: Wrap(
                      spacing: 10,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                    Text(_range(slot),
                        style: TextStyle(
                            fontSize: 16.5,
                            height: 1.4,
                            fontWeight: FontWeight.w600,
                            color: t.textPrimary)),
                    if (slot.end.difference(slot.start) == longest)
                      Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 8, vertical: 2),
                          decoration: BoxDecoration(
                              color: t.primaryContainer,
                              borderRadius: BorderRadius.circular(11)),
                          child: Text('最长',
                              style: TextStyle(
                                  fontSize: 12,
                                  height: 1.4,
                                  fontWeight: FontWeight.w600,
                                  color: t.onPrimaryContainer)))
                  ])),
              Text(_duration(slot.end.difference(slot.start)),
                  style: secondary.copyWith(fontSize: 14.5))
            ]))
      ]
    ]);
  }
}
