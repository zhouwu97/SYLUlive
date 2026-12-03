import 'dart:math' as math;

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';

import 'features/workspaces/workspace.dart';
import 'glass_dock.dart';
import 'ios.dart';

int clockMinutes(String clock) =>
    int.parse(clock.substring(0, 2)) * 60 + int.parse(clock.substring(3));
String minutesClock(int m) =>
    '${(m ~/ 60).toString().padLeft(2, '0')}:${(m % 60).toString().padLeft(2, '0')}';

/// 一天分三段，按每节的开始时间归段。
const dayParts = ['上午', '下午', '晚上'];
int dayPartOf(int start) => start < 12 * 60
    ? 0
    : start < 18 * 60
    ? 1
    : 2;
const _partColors = [Color(0xFF0A84FF), Color(0xFFFF9F0A), Color(0xFF5E5CE6)];

/// 快速排课：每节时长、课间、上午第 2 节后的大课间，以及三段各自的开始时间和节数。
class PeriodPlan {
  PeriodPlan({
    required this.length,
    required this.gap,
    required this.bigGap,
    required this.firsts,
    required this.counts,
  });

  int length, gap;

  /// 0 表示和普通课间相同。
  int bigGap;
  final List<int> firsts, counts;

  /// 从现有节次反推参数：时长取第一节，课间取同段相邻节次最常见的间隔。
  factory PeriodPlan.from(List<int> starts, List<int> ends) {
    final gaps = <int, int>{};
    for (var i = 1; i < starts.length; i++) {
      if (dayPartOf(starts[i]) == dayPartOf(starts[i - 1])) {
        gaps.update(starts[i] - ends[i - 1], (n) => n + 1, ifAbsent: () => 1);
      }
    }
    final gap = gaps.isEmpty
        ? 10
        : gaps.entries.reduce((a, b) => b.value > a.value ? b : a).key;
    final parts = [for (final s in starts) dayPartOf(s)];
    final counts = [
      for (var p = 0; p < 3; p++) parts.where((x) => x == p).length,
    ];
    final firsts = [
      for (var p = 0; p < 3; p++)
        counts[p] > 0 ? starts[parts.indexOf(p)] : const [480, 840, 1140][p],
    ];
    final big = counts[0] >= 3 ? starts[2] - ends[1] : 0;
    return PeriodPlan(
      length: starts.isEmpty ? 45 : ends[0] - starts[0],
      gap: gap,
      bigGap: big == gap ? 0 : big,
      firsts: firsts,
      counts: counts,
    );
  }

  List<(int, int)> build() {
    final out = <(int, int)>[];
    for (var p = 0; p < 3; p++) {
      var t = firsts[p];
      for (var i = 0; i < counts[p]; i++) {
        out.add((t, t + length));
        t += length + (p == 0 && i == 1 && bigGap > 0 ? bigGap : gap);
      }
    }
    return out;
  }
}

List<(int, int)> _minuteSlots(List<String> starts, List<String> ends) => [
  for (var i = 0; i < starts.length; i++)
    (clockMinutes(starts[i]), clockMinutes(ends[i])),
];

SchoolPeriods _clockSlots(List<(int, int)> slots) => (
  starts: [for (final (start, _) in slots) minutesClock(start)],
  ends: [for (final (_, end) in slots) minutesClock(end)],
);

class _SeasonDraft {
  _SeasonDraft(this.name, this.first, this.last, this.slots);

  factory _SeasonDraft.from(DatedPeriods periods) => _SeasonDraft(
    periods.name,
    DateTime.parse(periods.first),
    DateTime.parse(periods.last),
    _minuteSlots(periods.periods.starts, periods.periods.ends),
  );

  String name;
  DateTime first, last;
  final List<(int, int)> slots;

  DatedPeriods freeze() {
    final clocks = _clockSlots(slots);
    return DatedPeriods.create(name, first, last, clocks.starts, clocks.ends);
  }
}

/// 「教学周与作息」：一天概览、快速排课和逐节微调。保存前只改页面里的草稿。
class PeriodsPage extends StatefulWidget {
  const PeriodsPage({super.key, required this.store});
  final WorkspaceStore store;
  @override
  State<PeriodsPage> createState() => _PeriodsPageState();
}

class _PeriodsPageState extends State<PeriodsPage> {
  // 打开时的课表与版本；期间课表被别处改过时保存会被拒绝。
  late final LocalTerm term;
  late final int stamp;
  @override
  void initState() {
    super.initState();
    term = widget.store.book.active;
    stamp = widget.store.revision;
  }

  late int weeks = term.weeks;
  late List<(int, int)> base = _minuteSlots(term.starts, term.ends);
  late List<_SeasonDraft> seasons = term.datedPeriods
      .map(_SeasonDraft.from)
      .toList();
  late String planName = term.periodPlanName;
  int selected = 0;
  List<(int, int)> get slots =>
      selected == 0 ? base : seasons[selected - 1].slots;
  List<int> get starts => [for (final (start, _) in slots) start];
  List<int> get ends => [for (final (_, end) in slots) end];
  late PeriodPlan plan = PeriodPlan.from(starts, ends);
  bool saving = false;
  bool edited = false;

  /// 课程排到的最后一节；节数不能少于它。
  late final int used = term.courses
      .expand((c) => c.meetings)
      .fold(0, (m, x) => math.max(m, x.endSection));

  bool get dirty => weeks != term.weeks || edited;

  /// 与上一节重叠或越过午夜的节次。
  Set<int> conflicts(List<int> starts, List<int> ends) => {
    for (var i = 0; i < starts.length; i++)
      if (ends[i] <= starts[i] ||
          ends[i] >= 24 * 60 ||
          (i > 0 && starts[i] < ends[i - 1]))
        i,
  };

  String? get problem {
    if (base.length < used) return '课程排到了第 $used 节，至少保留 $used 节';
    for (final (index, entries) in [
      base,
      ...seasons.map((s) => s.slots),
    ].indexed) {
      final clocks = _clockSlots(entries);
      if (!validPeriods(clocks.starts, clocks.ends)) {
        return '${index == 0 ? '基础作息' : seasonLabel(index - 1)}的节次时间无效或重叠，请调整';
      }
    }
    final byDate = [...seasons]..sort((a, b) => a.first.compareTo(b.first));
    for (final (i, season) in byDate.indexed) {
      if (season.last.isBefore(season.first)) return '分季作息的结束日期不能早于开始日期';
      if (i > 0 && !season.first.isAfter(byDate[i - 1].last)) {
        return '分季作息日期范围重叠，请调整';
      }
    }
    return null;
  }

  String seasonLabel(int i) =>
      seasons[i].name.isEmpty ? '方案 ${i + 1}' : seasons[i].name;

  void select(int index) {
    setState(() {
      selected = index;
      plan = PeriodPlan.from(starts, ends);
    });
  }

  void setPeriods(List<(int, int)> next, {bool syncPlan = true}) {
    final current = slots;
    final changesSize = current.length != next.length;
    if (changesSize && next.length < used) {
      showDockToast(context, '课程排到了第 $used 节，至少保留 $used 节');
      setState(() => plan = PeriodPlan.from(starts, ends));
      return;
    }
    setState(() {
      if (changesSize) {
        for (final other in [base, ...seasons.map((s) => s.slots)]) {
          if (identical(other, current)) continue;
          if (other.length > next.length) {
            other.removeRange(next.length, other.length);
          } else {
            final otherPlan = PeriodPlan.from(
              [for (final slot in other) slot.$1],
              [for (final slot in other) slot.$2],
            );
            while (other.length < next.length) {
              final start = other.last.$2 + otherPlan.gap;
              other.add((start, start + otherPlan.length));
            }
          }
        }
      }
      current
        ..clear()
        ..addAll(next);
      edited = true;
      if (syncPlan) plan = PeriodPlan.from(starts, ends);
    });
  }

  void changePlan(void Function(PeriodPlan) change) {
    change(plan);
    final built = plan.build();
    if (built.isEmpty) {
      showDockToast(context, '至少要有一节课');
      setState(() => plan = PeriodPlan.from(starts, ends));
      return;
    }
    setPeriods(built, syncPlan: false);
  }

  Future<void> save() async {
    final error = problem;
    if (error != null) {
      showDockToast(context, error);
      return;
    }
    setState(() => saving = true);
    try {
      await widget.store.change((book) {
        final t = book.active;
        t.weeks = weeks;
        if (edited) {
          final clocks = _clockSlots(base);
          t.starts = clocks.starts;
          t.ends = clocks.ends;
          t.datedPeriods = seasons.map((s) => s.freeze()).toList();
          t.periodPlanName = planName;
        }
      }, expected: stamp);
      if (mounted) Navigator.pop(context);
    } catch (_) {
      if (mounted) {
        setState(() => saving = false);
        showDockToast(context, '课表已变化或保存失败，请重新打开');
      }
    }
  }

  Future<void> editSection(int i) async {
    final picked = await showIosClockRange(
      context,
      title: '第 ${i + 1} 节',
      start: starts[i],
      end: ends[i],
    );
    if (picked == null || !mounted) return;
    final (s, e) = picked;
    if (e <= s) {
      showDockToast(context, '下课时间要晚于上课时间');
      return;
    }
    final shift = e - ends[i], after = starts.length - i - 1;
    var follow = false;
    if (shift != 0 && after > 0) {
      final choice = await showIosActions(
        context,
        title: '第 ${i + 1} 节下课${shift > 0 ? '推后' : '提前'}了 ${shift.abs()} 分钟',
        message: '后面的节次要一起${shift > 0 ? '推后' : '提前'}吗？',
        actions: ['后面 $after 节一起平移', '只改这一节'],
      );
      if (choice == null || !mounted) return;
      follow = choice != '只改这一节';
    }
    final next = [...slots];
    next[i] = (s, e);
    if (follow) {
      for (var j = i + 1; j < next.length; j++) {
        next[j] = (next[j].$1 + shift, next[j].$2 + shift);
      }
    }
    setPeriods(next);
  }

  Future<void> pickPart(int p) async {
    final picked = await showIosClockCount(
      context,
      title: dayParts[p],
      start: plan.firsts[p],
      count: plan.counts[p],
    );
    if (picked == null || !mounted) return;
    changePlan((plan) {
      plan.firsts[p] = picked.$1;
      plan.counts[p] = picked.$2;
    });
  }

  Future<bool> pickDates(_SeasonDraft season, String label) async {
    final first = await showIosDatePicker(
      context,
      title: '$label · 开始日期',
      initial: season.first,
    );
    if (!mounted || first == null) return false;
    final last = await showIosDatePicker(
      context,
      title: '$label · 结束日期',
      initial: season.last.isBefore(first) ? first : season.last,
    );
    if (!mounted || last == null) return false;
    season.first = first;
    season.last = last;
    return true;
  }

  Future<void> applyFrom(List<LocalTerm> others) async {
    final labels = [
      for (final (index, source) in others.indexed)
        '${index + 1}. ${source.name}',
    ];
    final choice = await showIosActions(
      context,
      title: '从其他课表套用',
      actions: labels,
    );
    if (!mounted || choice == null) return;
    final source = others[labels.indexOf(choice)];
    if (source.starts.length < used) {
      showDockToast(context, '课程排到了第 $used 节，至少保留 $used 节');
      return;
    }
    final next = source.datedPeriods.map(_SeasonDraft.from).toList();
    for (final (index, season) in next.indexed) {
      if (!mounted ||
          !await pickDates(
            season,
            season.name.isEmpty ? '方案 ${index + 1}' : season.name,
            )) {
        return;
      }
    }
    if (!mounted) return;
    base = _minuteSlots(source.starts, source.ends);
    seasons = next;
    planName = source.periodPlanName;
    edited = true;
    select(0);
  }

  Future<void> addSeason() async {
    final season = _SeasonDraft(
      '',
      term.start,
      term.start.add(Duration(days: weeks * 7 - 1)),
      [...base],
    );
    if (!await pickDates(season, '新作息') || !mounted) return;
    seasons.add(season);
    edited = true;
    select(seasons.length);
  }

  Future<void> confirmLeave() async {
    final choice = await showIosActions(
      context,
      title: '作息还没有保存',
      actions: ['放弃修改'],
      destructive: const {'放弃修改'},
    );
    if (choice != null && mounted) Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    final ios = IosColors.of(context), scheme = Theme.of(context).colorScheme;
    final starts = this.starts, ends = this.ends;
    final bad = conflicts(starts, ends), problem = this.problem;
    final others = widget.store.book.tables
        .where((t) => t.id != term.id)
        .toList();
    final season = selected == 0 ? null : seasons[selected - 1];
    final last = starts.length - 1;
    final addStart = ends[last] + plan.gap, addEnd = addStart + plan.length;
    String part(int p) => plan.counts[p] == 0
        ? '不上课'
        : '${minutesClock(plan.firsts[p])} 起 · ${plan.counts[p]} 节';
    return PopScope(
      canPop: !dirty || saving,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) confirmLeave();
      },
      child: Scaffold(
        backgroundColor: ios.page,
        appBar: AppBar(
          title: const Text('教学周与作息'),
          backgroundColor: ios.page,
          scrolledUnderElevation: 0,
          actions: [
            IosTextButton(
              '保存',
              bold: true,
              onPressed: dirty && problem == null && !saving ? save : null,
            ),
          ],
        ),
        body: ListView(
          padding: EdgeInsets.only(
            bottom: MediaQuery.paddingOf(context).bottom + 24,
          ),
          children: [
            if (seasons.isNotEmpty)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
                child: LayoutBuilder(
                  builder: (_, constraints) => SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: SizedBox(
                      width: math.max(
                        constraints.maxWidth,
                        (seasons.length + 1) * 90.0,
                      ),
                      child: CupertinoSlidingSegmentedControl<int>(
                        groupValue: selected,
                        onValueChanged: (index) {
                          if (index != null) select(index);
                        },
                        children: {
                          0: const Text('基础作息'),
                          for (var i = 0; i < seasons.length; i++)
                            i + 1: Text(
                              seasonLabel(i),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                        },
                      ),
                    ),
                  ),
                ),
              ),
            if (season != null)
              IosGroup(
                header: '分季作息',
                children: [
                  IosRow(
                    title: '方案名称',
                    value: seasonLabel(selected - 1),
                    chevron: true,
                    onTap: () async {
                      final name = await showIosInput(
                        context,
                        title: '方案名称',
                        value: season.name,
                      );
                      if (mounted && name != null) {
                        setState(() {
                          season.name = name;
                          edited = true;
                        });
                      }
                    },
                  ),
                  IosRow(
                    title: '生效日期',
                    subtitle:
                        '${calendarDate(season.first)} 至 ${calendarDate(season.last)}',
                    chevron: true,
                    onTap: () async {
                      if (await pickDates(season, seasonLabel(selected - 1)) &&
                          mounted) {
                        setState(() => edited = true);
                      }
                    },
                  ),
                  IosRow(
                    title: '删除此方案',
                    titleColor: scheme.error,
                    chevron: false,
                    onTap: () async {
                      final choice = await showIosActions(
                        context,
                        title: '删除${seasonLabel(selected - 1)}？',
                        message: '该时段将改用基础作息',
                        actions: ['删除'],
                        destructive: const {'删除'},
                      );
                      if (!mounted || choice != '删除') return;
                      seasons.remove(season);
                      edited = true;
                      select(0);
                    },
                  ),
                ],
              ),
            const IosHeader('一天概览'),
            Container(
              margin: const EdgeInsets.symmetric(horizontal: 16),
              padding: const EdgeInsets.fromLTRB(16, 14, 16, 12),
              decoration: BoxDecoration(
                color: ios.cell,
                borderRadius: BorderRadius.circular(iosCellRadius),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '${minutesClock(starts.first)} 上课 · ${minutesClock(ends.last)} 放学 · 共 ${starts.length} 节',
                    style: const TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 12),
                  DayTimeline(starts: starts, ends: ends, conflicts: bad),
                  const SizedBox(height: 10),
                  Wrap(
                    spacing: 14,
                    runSpacing: 4,
                    children: [
                      for (var p = 0; p < 3; p++)
                        if (plan.counts[p] > 0 ||
                            starts.any((s) => dayPartOf(s) == p))
                          Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Container(
                                width: 8,
                                height: 8,
                                decoration: BoxDecoration(
                                  color: _partColors[p],
                                  borderRadius: BorderRadius.circular(2),
                                ),
                              ),
                              const SizedBox(width: 5),
                              Text(
                                '${dayParts[p]} ${starts.where((s) => dayPartOf(s) == p).length} 节',
                                style: TextStyle(
                                  fontSize: 12.5,
                                  color: ios.secondary,
                                ),
                              ),
                            ],
                          ),
                    ],
                  ),
                ],
              ),
            ),
            if (problem != null)
              Padding(
                padding: const EdgeInsets.fromLTRB(36, 8, 36, 0),
                child: Text(
                  problem,
                  style: TextStyle(fontSize: 12.5, color: scheme.error),
                ),
              ),
            if (season == null)
              IosGroup(
                header: '教学周',
                children: [
                  IosRow(
                    title: '教学周数',
                    value: '$weeks 周',
                    chevron: true,
                    onTap: () async {
                      final v = await showIosWheel(
                        context,
                        title: '教学周数',
                        values: [for (var i = 1; i <= 60; i++) i],
                        value: weeks,
                        label: (v) => '$v 周',
                      );
                      if (mounted && v != null) setState(() => weeks = v);
                    },
                  ),
                ],
              ),
            IosGroup(
              header: '快速排课',
              children: [
                IosRow(
                  icon: Icons.timer_rounded,
                  tint: const Color(0xFF0A84FF),
                  title: '每节课时长',
                  value: '${plan.length} 分钟',
                  chevron: true,
                  onTap: () async {
                    final v = await showIosWheel(
                      context,
                      title: '每节课时长',
                      values: [for (var i = 20; i <= 180; i += 5) i],
                      value: plan.length,
                      label: (v) => '$v 分钟',
                    );
                    if (mounted && v != null) changePlan((p) => p.length = v);
                  },
                ),
                IosRow(
                  icon: Icons.free_breakfast_rounded,
                  tint: const Color(0xFF30C15B),
                  title: '课间休息',
                  value: '${plan.gap} 分钟',
                  chevron: true,
                  onTap: () async {
                    final v = await showIosWheel(
                      context,
                      title: '课间休息',
                      values: [for (var i = 0; i <= 60; i += 5) i],
                      value: plan.gap,
                      label: (v) => '$v 分钟',
                    );
                    if (mounted && v != null) changePlan((p) => p.gap = v);
                  },
                ),
                IosRow(
                  icon: Icons.directions_run_rounded,
                  tint: const Color(0xFFFF2D55),
                  title: '大课间',
                  subtitle: '上午第 2 节后',
                  value: plan.bigGap == 0 ? '无' : '${plan.bigGap} 分钟',
                  chevron: true,
                  onTap: () async {
                    final v = await showIosWheel(
                      context,
                      title: '大课间',
                      values: [for (var i = 0; i <= 60; i += 5) i],
                      value: plan.bigGap,
                      label: (v) => v == 0 ? '无' : '$v 分钟',
                    );
                    if (mounted && v != null) changePlan((p) => p.bigGap = v);
                  },
                ),
              ],
            ),
            IosGroup(
              header: '各时段',
              footer: '改动快速排课或各时段，会按每节时长和课间重新排出全天节次；排好后仍可在下面逐节微调。',
              children: [
                for (var p = 0; p < 3; p++)
                  IosRow(
                    icon: const [
                      Icons.wb_twilight_rounded,
                      Icons.wb_sunny_rounded,
                      Icons.nightlight_round,
                    ][p],
                    tint: _partColors[p],
                    title: dayParts[p],
                    value: part(p),
                    chevron: true,
                    onTap: () => pickPart(p),
                  ),
              ],
            ),
            for (var p = 0; p < 3; p++)
              if (starts.any((s) => dayPartOf(s) == p))
                IosGroup(
                  header:
                      '${dayParts[p]} · ${starts.where((s) => dayPartOf(s) == p).length} 节',
                  children: [
                    for (var i = 0; i < starts.length; i++)
                      if (dayPartOf(starts[i]) == p)
                        IosRow(
                          key: ValueKey('guga-period-$i'),
                          leading: _SectionBadge(i + 1, p, bad.contains(i)),
                          title:
                              '${minutesClock(starts[i])} – ${minutesClock(ends[i])}',
                          titleColor: bad.contains(i) ? scheme.error : null,
                          subtitleWidget: Text(
                            bad.contains(i)
                                ? '与上一节重叠或超过 24 点'
                                : [
                                    '${ends[i] - starts[i]} 分钟',
                                    if (i < last &&
                                        dayPartOf(starts[i + 1]) == p)
                                      '课间 ${starts[i + 1] - ends[i]} 分钟',
                                  ].join(' · '),
                            style: bad.contains(i)
                                ? TextStyle(color: scheme.error)
                                : null,
                          ),
                          chevron: true,
                          onTap: () => editSection(i),
                        ),
                  ],
                ),
            IosGroup(
              header: '节次',
              children: [
                IosRow(
                  icon: Icons.add_rounded,
                  tint: const Color(0xFF30C15B),
                  title: '在最后添加一节',
                  subtitle: addEnd < 24 * 60
                      ? '${minutesClock(addStart)} – ${minutesClock(addEnd)}'
                      : '已排到深夜，不能再添加',
                  enabled: addEnd < 24 * 60 && starts.length < 48,
                  onTap: () => setPeriods([...slots, (addStart, addEnd)]),
                ),
                IosRow(
                  icon: Icons.remove_rounded,
                  tint: const Color(0xFFFF3B30),
                  title: '删除最后一节',
                  subtitle: starts.length <= math.max(1, used)
                      ? (starts.length <= 1
                            ? '至少保留一节'
                            : '第 ${starts.length} 节排着课，先调整课程再删除')
                      : '第 ${starts.length} 节 ${minutesClock(starts[last])} – ${minutesClock(ends[last])}',
                  enabled: starts.length > math.max(1, used),
                  onTap: () => setPeriods(slots.sublist(0, last)),
                ),
              ],
            ),
            IosGroup(
              header: '作息方案',
              children: [
                IosRow(
                  title: '从其他课表套用',
                  enabled: others.isNotEmpty,
                  chevron: true,
                  onTap: () => applyFrom(others),
                ),
                IosRow(
                  title: '添加分季作息',
                  icon: Icons.add_rounded,
                  tint: const Color(0xFF30C15B),
                  onTap: addSeason,
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _SectionBadge extends StatelessWidget {
  const _SectionBadge(this.number, this.part, this.bad);
  final int number, part;
  final bool bad;
  @override
  Widget build(BuildContext context) {
    final color = bad ? Theme.of(context).colorScheme.error : _partColors[part];
    return Center(
      child: Container(
        width: 30,
        height: 30,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: color.withValues(alpha: .14),
          shape: BoxShape.circle,
        ),
        child: Text(
          '$number',
          style: TextStyle(
            fontSize: 14,
            fontWeight: FontWeight.w700,
            color: color,
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
        ),
      ),
    );
  }
}

/// 一天的时间轴：每节一块，按上午、下午、晚上着色，块之间的空隙就是课间。
class DayTimeline extends StatelessWidget {
  const DayTimeline({
    super.key,
    required this.starts,
    required this.ends,
    this.conflicts = const {},
  });
  final List<int> starts, ends;
  final Set<int> conflicts;

  @override
  Widget build(BuildContext context) => SizedBox(
    height: 52,
    width: double.infinity,
    child: CustomPaint(
      painter: _TimelinePainter(
        starts: starts,
        ends: ends,
        conflicts: conflicts,
        error: Theme.of(context).colorScheme.error,
        track: IosColors.of(context).fill,
        label: IosColors.of(context).secondary,
      ),
    ),
  );
}

class _TimelinePainter extends CustomPainter {
  _TimelinePainter({
    required this.starts,
    required this.ends,
    required this.conflicts,
    required this.error,
    required this.track,
    required this.label,
  });
  final List<int> starts, ends;
  final Set<int> conflicts;
  final Color error, track, label;

  @override
  void paint(Canvas canvas, Size size) {
    final from = (starts.reduce(math.min) ~/ 60) * 60;
    final to = math.max(from + 60, ((ends.reduce(math.max) + 59) ~/ 60) * 60);
    double x(int m) => (m - from) / (to - from) * size.width;
    const barTop = 0.0, barHeight = 30.0;
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        const Offset(0, barTop) & Size(size.width, barHeight),
        const Radius.circular(8),
      ),
      Paint()..color = track,
    );
    for (var i = 0; i < starts.length; i++) {
      final left = x(starts[i]).clamp(0.0, size.width);
      final right = x(ends[i]).clamp(left, size.width);
      final rect = Rect.fromLTRB(left, barTop, right, barTop + barHeight);
      final color = conflicts.contains(i)
          ? error
          : _partColors[dayPartOf(starts[i])];
      canvas.drawRRect(
        RRect.fromRectAndRadius(rect.deflate(.5), const Radius.circular(6)),
        Paint()..color = color.withValues(alpha: .88),
      );
      final number = TextPainter(
        text: TextSpan(
          text: '${i + 1}',
          style: const TextStyle(
            fontSize: 11,
            fontWeight: FontWeight.w700,
            color: Colors.white,
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      if (number.width + 4 <= rect.width) {
        number.paint(
          canvas,
          rect.center - Offset(number.width / 2, number.height / 2),
        );
      }
    }
    // 刻度：时长超过 12 小时每 3 小时一格，否则每 2 小时。
    final step = (to - from) > 12 * 60 ? 180 : 120;
    for (var m = from; m <= to; m += step) {
      final tick = TextPainter(
        text: TextSpan(
          text: '${m ~/ 60}:00',
          style: TextStyle(fontSize: 11, color: label),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      final dx = (x(m) - tick.width / 2).clamp(0.0, size.width - tick.width);
      tick.paint(canvas, Offset(dx, barTop + barHeight + 6));
    }
  }

  @override
  bool shouldRepaint(_TimelinePainter old) =>
      old.starts != starts ||
      old.ends != ends ||
      old.conflicts.length != conflicts.length ||
      old.error != error ||
      old.track != track;
}

CupertinoThemeData _wheelTheme(BuildContext context) => CupertinoThemeData(
  brightness: Theme.of(context).brightness,
  textTheme: CupertinoTextThemeData(
    dateTimePickerTextStyle: TextStyle(
      fontSize: 21,
      color: Theme.of(context).colorScheme.onSurface,
    ),
    pickerTextStyle: TextStyle(
      fontSize: 21,
      color: Theme.of(context).colorScheme.onSurface,
    ),
  ),
);

Widget _clockWheel(int minutes, ValueChanged<int> changed) =>
    CupertinoDatePicker(
      mode: CupertinoDatePickerMode.time,
      use24hFormat: true,
      initialDateTime: DateTime(2000, 1, 1, minutes ~/ 60, minutes % 60),
      onDateTimeChanged: (d) => changed(d.hour * 60 + d.minute),
    );

/// 单列滚轮，值取 [values] 中最接近当前值的一项。
Future<int?> showIosWheel(
  BuildContext context, {
  required String title,
  required List<int> values,
  required int value,
  required String Function(int) label,
}) {
  var index = 0;
  for (var i = 0; i < values.length; i++) {
    if ((values[i] - value).abs() < (values[index] - value).abs()) index = i;
  }
  return showCupertinoModalPopup<int>(
    context: context,
    builder: (ctx) => IosPickerSheet(
      title: title,
      onDone: () => Navigator.pop(ctx, values[index]),
      child: CupertinoTheme(
        data: _wheelTheme(ctx),
        child: CupertinoPicker(
          itemExtent: 38,
          scrollController: FixedExtentScrollController(initialItem: index),
          onSelectedItemChanged: (i) => index = i,
          children: [for (final v in values) Center(child: Text(label(v)))],
        ),
      ),
    ),
  );
}

/// 上课、下课两列时间滚轮。
Future<(int, int)?> showIosClockRange(
  BuildContext context, {
  required String title,
  required int start,
  required int end,
}) {
  var s = start, e = end;
  return showCupertinoModalPopup<(int, int)>(
    context: context,
    builder: (ctx) => IosPickerSheet(
      title: title,
      labels: const ['上课', '下课'],
      onDone: () => Navigator.pop(ctx, (s, e)),
      child: CupertinoTheme(
        data: _wheelTheme(ctx),
        child: Row(
          children: [
            Expanded(child: _clockWheel(start, (v) => s = v)),
            Expanded(child: _clockWheel(end, (v) => e = v)),
          ],
        ),
      ),
    ),
  );
}

/// 一段的开始时间和节数（0 表示这段不上课）。
Future<(int, int)?> showIosClockCount(
  BuildContext context, {
  required String title,
  required int start,
  required int count,
}) {
  var s = start, n = count;
  return showCupertinoModalPopup<(int, int)>(
    context: context,
    builder: (ctx) => IosPickerSheet(
      title: title,
      labels: const ['第一节开始', '节数'],
      onDone: () => Navigator.pop(ctx, (s, n)),
      child: CupertinoTheme(
        data: _wheelTheme(ctx),
        child: Row(
          children: [
            Expanded(child: _clockWheel(start, (v) => s = v)),
            Expanded(
              child: CupertinoPicker(
                itemExtent: 38,
                scrollController: FixedExtentScrollController(
                  initialItem: count,
                ),
                onSelectedItemChanged: (i) => n = i,
                children: [
                  for (var i = 0; i <= math.max(12, count); i++)
                    Center(child: Text(i == 0 ? '不上课' : '$i 节')),
                ],
              ),
            ),
          ],
        ),
      ),
    ),
  );
}
