import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:timetable/timetable.dart';

import 'features/workspaces/workspace.dart';
import 'glass_dock.dart';
import 'ios.dart';
import 'periods_page.dart';

DateTime _dayOnly(DateTime date) =>
    DateTime.utc(date.year, date.month, date.day);
DateTime _firstDay(LocalTerm term) =>
    _dayOnly(timetableWeekStartForPage(term.start, 0));
int termDayIndex(LocalTerm term, DateTime day) =>
    _dayOnly(day).difference(_firstDay(term)).inDays;
int? _teachingWeek(LocalTerm term, int index) =>
    index < 0 || index >= term.weeks * 7 ? null : index ~/ 7 + 1;

/// 某天所在的教学周，不在学期内为空；添加课程按它预选周次。
int? teachingWeekOf(LocalTerm term, DateTime day) =>
    _teachingWeek(term, termDayIndex(term, day));

typedef _DailyCourse = ({CourseBlock course, String? start, String? end});

List<_DailyCourse> _coursesOn(LocalTerm term, DateTime day) {
  final week = teachingWeekOf(term, day);
  if (week == null) return const [];
  final periods = term.periodsOn(day);
  final result = <_DailyCourse>[];
  for (final course in term.blocks) {
    if (course.weekday != day.weekday || !course.isActiveInWeek(week)) {
      continue;
    }
    final custom = term.customClock(course);
    result.add((
      course: course,
      start:
          custom?.$1 ?? periods.starts.elementAtOrNull(course.startSection - 1),
      end: custom?.$2 ?? periods.ends.elementAtOrNull(course.endSection - 1),
    ));
  }
  return result..sort((a, b) {
    final clock = (a.start ?? '23:59').compareTo(b.start ?? '23:59');
    return clock == 0
        ? a.course.startSection.compareTo(b.course.startSection)
        : clock;
  });
}

int _schoolMinute(DateTime now) {
  final local = now.toUtc().add(const Duration(hours: 8));
  return local.hour * 60 + local.minute;
}

int _start(_DailyCourse course) =>
    course.start == null ? 1440 : clockMinutes(course.start!);
int _end(_DailyCourse course) =>
    course.end == null ? 1440 : clockMinutes(course.end!);
bool _timed(_DailyCourse c) => c.start != null && c.end != null;
bool _isOngoing(_DailyCourse course, int minute) =>
    _timed(course) && _start(course) <= minute && minute < _end(course);
String _remainingToday(int remaining) =>
    remaining == 0 ? '今天的课已上完' : '今天还有 $remaining 节课';

String todayScheduleStatus(LocalTerm term, DateTime now) {
  final today = schoolToday(now);
  if (teachingWeekOf(term, today) == null) return '';
  final courses = _coursesOn(term, today);
  if (courses.isEmpty) return '今天没课';
  final minute = _schoolMinute(now);
  return _remainingToday(courses.where((c) => _end(c) > minute).length);
}

String _weekday(DateTime day) => '周${timetableWeekdayNames[day.weekday - 1]}';

/// 「49」「分钟后上课」：一小时以内只说分钟，再久换成小时。
(String, String) _countdown(int minutes, String verb) {
  if (minutes < 60) return ('$minutes', '分钟后$verb');
  final rest = minutes % 60;
  return ('${minutes ~/ 60}', rest == 0 ? '小时后$verb' : '小时 $rest 分后$verb');
}

String _duration(int minutes) {
  final rest = minutes % 60;
  if (minutes < 60) return '$minutes 分钟';
  return rest == 0
      ? '${minutes ~/ 60} 小时'
      : '${minutes ~/ 60}h${rest.toString().padLeft(2, '0')}';
}

/// 底栏上方「下一节」小条的内容：正在上的课，或两周内最近的一节。
typedef NextClass = ({CourseBlock course, String time, String when});

NextClass? nextClassOf(LocalTerm term, DateTime now) {
  final today = schoolToday(now), minute = _schoolMinute(now);
  for (var i = 0; i <= 14; i++) {
    final day = _dayOnly(today).add(Duration(days: i));
    for (final c in _coursesOn(term, day)) {
      final start = c.start ?? '第 ${c.course.startSection} 节';
      if (i > 0) {
        final when = i == 1 ? '明天' : (i < 7 ? _weekday(day) : '$i 天后');
        return (course: c.course, time: start, when: when);
      }
      // 今天只看有钟点、还没下课的。
      if (!_timed(c) || _end(c) <= minute) continue;
      if (_start(c) <= minute) {
        final left = _end(c) - minute;
        return (course: c.course, time: '正在上课', when: '还剩 $left 分钟');
      }
      final (n, unit) = _countdown(_start(c) - minute, '');
      return (course: c.course, time: start, when: '$n $unit');
    }
  }
  return null;
}

/// 课表、导入、设置页底栏上方的「下一节」小条，点它回到今天。
/// [compact] 是底栏随滚动收起后嵌在底栏中间的样式：和底栏同高，只留课名和倒计时。
class NextClassBar extends StatelessWidget {
  const NextClassBar(
    this.term,
    this.next, {
    super.key,
    required this.onTap,
    this.compact = false,
  });
  final LocalTerm term;
  final NextClass next;
  final VoidCallback onTap;
  final bool compact;
  static const height = 50.0;

  @override
  Widget build(BuildContext context) {
    final ios = IosColors.of(context);
    final scheme = Theme.of(context).colorScheme;
    final course = next.course;
    final ongoing = next.time == '正在上课';
    final color = _colorOf(context, term, course);
    final detail = [
      next.time,
      if (course.location case final room? when room.isNotEmpty) room,
    ].join(' · ');
    final h = compact ? GugaDock.height : height;
    final still = MediaQuery.disableAnimationsOf(context);
    return Semantics(
      button: true,
      label: '下一节：${course.name}，$detail，${next.when}',
      excludeSemantics: true,
      child: IosPressable(
        pressedScale: .97,
        onTap: onTap,
        child: SizedBox(
          height: h,
          child: GlassSurface(
            radius: h / 2,
            child: Padding(
              padding: EdgeInsets.fromLTRB(compact ? 16 : 14, 0, 16, 0),
              child: Row(
                children: [
                  // 上课中用会呼吸的点，和今天页的进行中卡片一致；状态同时写在文字里。
                  SizedBox.square(
                    dimension: 8,
                    child: Center(
                      child: _LiveDot(
                        key: ValueKey(ongoing),
                        color: color,
                        live: ongoing,
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  // 换到另一节课时整行往上推出，新课从下面推上来，对应 iOS 的 push 转场。
                  Expanded(
                    child: ClipRect(
                      child: AnimatedSwitcher(
                        duration: still
                            ? Duration.zero
                            : IosSpring.smooth.settle,
                        switchInCurve: IosSpring.smooth.curve,
                        switchOutCurve: IosSpring.smooth.curve,
                        layoutBuilder: (current, previous) => Stack(
                          alignment: Alignment.centerLeft,
                          children: [...previous, ?current],
                        ),
                        transitionBuilder: (child, animation) {
                          final entering =
                              child.key == ValueKey((course.name, next.time));
                          return SlideTransition(
                            position: Tween(
                              begin: Offset(0, entering ? .9 : -.9),
                              end: Offset.zero,
                            ).animate(animation),
                            child: FadeTransition(
                              opacity: animation,
                              child: child,
                            ),
                          );
                        },
                        // 课名和详情排成一行，放不下时从末尾截断，课名优先完整。
                        child: Text.rich(
                          key: ValueKey((course.name, next.time)),
                          TextSpan(
                            text: course.name,
                            style: TextStyle(
                              fontSize: compact ? 15 : 14.5,
                              fontWeight: FontWeight.w700,
                              color: scheme.onSurface,
                            ),
                            children: [
                              if (!compact)
                                TextSpan(
                                  text: '  $detail',
                                  style: TextStyle(
                                    fontSize: 13,
                                    fontWeight: FontWeight.w400,
                                    color: ios.secondary,
                                  ),
                                ),
                            ],
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  IosRollingText(
                    next.when,
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                      color: scheme.primary,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// 「今天」标签：大标题、本周日期条和按天左右滑动的单日课表。
/// 今天突出正在上或下一节课；其他日期列出当天课程。
class TodayPage extends StatefulWidget {
  const TodayPage({
    super.key,
    required this.store,
    required this.day,
    required this.onCourseTap,
    required this.onImport,
    required this.bottomInset,
  });

  final WorkspaceStore store;

  /// 选中的日期：课表页点星期栏、底栏重点「今天」都改它，右下角 ＋ 按它预选星期与周次。
  final ValueNotifier<DateTime> day;
  final void Function(CourseBlock course, int week) onCourseTap;
  final VoidCallback onImport;
  final double bottomInset;

  @override
  State<TodayPage> createState() => _TodayPageState();
}

class _TodayPageState extends State<TodayPage> {
  /// 学期前后各多留一周，滑到边上能看到「不在教学周内」。
  static const _adjacentDays = 7;

  LocalTerm get term => widget.store.book.active;
  late final Timer clock;
  PageController? controller;
  Object? controllerTerm;

  int pageOf(DateTime day) =>
      termDayIndex(
        term,
        day,
      ).clamp(-_adjacentDays, term.weeks * 7 + _adjacentDays - 1) +
      _adjacentDays;
  DateTime dayAt(int page) =>
      _firstDay(term).add(Duration(days: page - _adjacentDays));

  @override
  void initState() {
    super.initState();
    clock = Timer.periodic(const Duration(minutes: 1), (_) => setState(() {}));
    widget.day.addListener(follow);
  }

  @override
  void dispose() {
    clock.cancel();
    widget.day.removeListener(follow);
    controller?.dispose();
    super.dispose();
  }

  /// 外部改了日期（星期栏、日期条、回到今天）时把单日页翻过去；滑动引起的改动不再回推。
  void follow() {
    final c = controller;
    if (c == null || !c.hasClients) return;
    final target = pageOf(widget.day.value);
    final current = c.page?.round() ?? c.initialPage;
    if (target == current) return;
    if ((target - current).abs() <= 7) {
      c.animateToPage(
        target,
        duration: const Duration(milliseconds: 320),
        curve: Curves.easeOutCubic,
      );
    } else {
      c.jumpToPage(target);
    }
  }

  /// 切换课表或改开学日期后页码对应的日期变了，按选中日期重建翻页位置。
  PageController pages() {
    final key = (term.id, term.start, term.weeks);
    if (key != controllerTerm) {
      final old = controller;
      if (old != null) {
        WidgetsBinding.instance.addPostFrameCallback((_) => old.dispose());
      }
      controller = PageController(initialPage: pageOf(widget.day.value));
      controllerTerm = key;
    }
    return controller!;
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([widget.store, widget.day]),
      builder: (context, _) {
        final now = DateTime.now();
        final day = widget.day.value, today = schoolToday(now);
        final week = teachingWeekOf(term, day);
        final ios = IosColors.of(context);
        final scheme = Theme.of(context).colorScheme;
        final offset = _dayOnly(day).difference(_dayOnly(today)).inDays;
        final title = switch (offset) {
          0 => '今天',
          1 => '明天',
          -1 => '昨天',
          _ => _weekday(day),
        };
        final controller = pages();
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 12, 16, 0),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text.rich(
                          TextSpan(
                            children: [
                              TextSpan(
                                text: week == null ? '不在教学周内' : '第 $week 周',
                                style: TextStyle(color: scheme.primary),
                              ),
                              TextSpan(
                                text:
                                    ' · ${day.month}月${day.day}日 ${_weekday(day)}',
                              ),
                            ],
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                            color: ios.secondary,
                          ),
                        ),
                        Text(
                          title,
                          style: TextStyle(
                            fontSize: 32,
                            fontWeight: FontWeight.w800,
                            height: 1.2,
                            color: scheme.onSurface,
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (offset != 0)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 6),
                      child: IosPressable(
                        key: const ValueKey('guga-today-back'),
                        pressedScale: .92,
                        onTap: () => widget.day.value = today,
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 6,
                          ),
                          decoration: BoxDecoration(
                            color: scheme.primary.withValues(alpha: .12),
                            borderRadius: BorderRadius.circular(99),
                          ),
                          child: Text(
                            '回到今天',
                            style: TextStyle(
                              fontSize: 14,
                              fontWeight: FontWeight.w600,
                              color: scheme.primary,
                            ),
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
            _WeekStrip(
              term: term,
              selected: day,
              today: today,
              onSelect: (d) => widget.day.value = d,
            ),
            Expanded(
              child: PageView.builder(
                key: ValueKey(controllerTerm),
                controller: controller,
                itemCount: term.weeks * 7 + 2 * _adjacentDays,
                onPageChanged: (page) => widget.day.value = dayAt(page),
                itemBuilder: (context, page) =>
                    _dayBody(context, dayAt(page), now),
              ),
            ),
          ],
        );
      },
    );
  }

  Widget _dayBody(BuildContext context, DateTime day, DateTime now) {
    final week = teachingWeekOf(term, day);
    final courses = _coursesOn(term, day);
    final today = schoolToday(now);
    final isToday = calendarDate(day) == calendarDate(today);
    final past = _dayOnly(day).isBefore(_dayOnly(today));
    final minute = isToday ? _schoolMinute(now) : null;
    final children = <Widget>[];
    void section(String title, [String? subtitle]) =>
        children.add(_Section(title, subtitle));

    if (term.blocks.isEmpty) {
      children
        ..add(const SizedBox(height: 18))
        ..add(
          _Calm(
            title: '还没有课程',
            subtitle: '到「导入」选择学校或文件，或点右下角 ＋ 手动添加',
            child: Align(
              alignment: Alignment.centerLeft,
              child: FilledButton.tonal(
                key: const ValueKey('guga-today-import'),
                onPressed: widget.onImport,
                child: const Text('去导入'),
              ),
            ),
          ),
        );
    } else if (week == null || courses.isEmpty) {
      final next = isToday ? _nextAfter(day) : null;
      children
        ..add(const SizedBox(height: 18))
        ..add(
          _Calm(
            kicker: week != null && day.weekday >= 6 ? '周末' : null,
            title: isToday ? '今天没课' : '这天没课',
            subtitle: !isToday
                ? null
                : next == null
                ? '近两周都没有课'
                : '好好休息，下一节课在 ${next.$2} 天后',
            child: next == null
                ? null
                : _NextUp(
                    lesson: next.$1,
                    color: _courseColor(context, next.$1.course),
                    when:
                        '${_weekday(next.$3)} ${next.$1.start ?? '第 ${next.$1.course.startSection} 节'}',
                    after: next.$2 == 1 ? '明天' : '${next.$2} 天后',
                    onTap: () => widget.onCourseTap(
                      next.$1.course,
                      teachingWeekOf(term, next.$3)!,
                    ),
                  ),
          ),
        );
    } else if (minute != null) {
      final ongoing = courses.indexWhere((c) => _isOngoing(c, minute));
      final next = courses.indexWhere((c) => _timed(c) && _start(c) > minute);
      final remaining = courses.where((c) => _end(c) > minute).length;
      final last = courses.lastWhere(_timed, orElse: () => courses.last);
      if (ongoing >= 0 || next >= 0) {
        final focus = courses[ongoing >= 0 ? ongoing : next];
        section(ongoing >= 0 ? '正在上课' : '下一节');
        children.add(
          _Hero(
            lesson: focus,
            color: _courseColor(context, focus.course),
            minute: minute,
            ongoing: ongoing >= 0,
            onTap: () => widget.onCourseTap(focus.course, week),
          ),
        );
      } else {
        final total = courses
            .where(_timed)
            .fold(0, (sum, c) => sum + _end(c) - _start(c));
        final tomorrow = _dayOnly(day).add(const Duration(days: 1));
        final upcoming = _coursesOn(term, tomorrow);
        children
          ..add(const SizedBox(height: 18))
          ..add(
            _Calm(
              kicker: '今日已完成',
              title: '今天的课上完了',
              subtitle: upcoming.isEmpty
                  ? '辛苦了，明天没课'
                  : '明天 ${upcoming.length} 节课，第一节 ${upcoming.first.start ?? '第 ${upcoming.first.course.startSection} 节'}',
              child: _Stats([
                ('${courses.length}', '节课'),
                (_duration(total), '上课时长'),
                (last.end ?? '—', '放学'),
              ]),
            ),
          );
      }
      section(
        '今日课程',
        remaining == 0
            ? _remainingToday(0)
            : '还有 $remaining 节${last.end == null ? '' : ' · ${last.end} 放学'}',
      );
      children.add(
        _Timeline(
          courses: courses,
          minute: minute,
          ongoing: ongoing,
          next: next,
          colorOf: (c) => _courseColor(context, c),
          onTap: (c) => widget.onCourseTap(c, week),
        ),
      );
    } else {
      section('这天的课', '共 ${courses.length} 节${past ? ' · 已过去' : ''}');
      children.add(
        _Timeline(
          courses: courses,
          ended: past,
          colorOf: (c) => _courseColor(context, c),
          onTap: (c) => widget.onCourseTap(c, week),
        ),
      );
    }

    final ahead = [
      for (var i = 1; i <= 6; i++) _dayOnly(day).add(Duration(days: i)),
    ].where((d) => teachingWeekOf(term, d) != null).toList();
    if (term.blocks.isNotEmpty && ahead.isNotEmpty) {
      section('接下来');
      children.add(
        _Upcoming(
          days: ahead,
          today: today,
          coursesOn: (d) => _coursesOn(term, d),
          colorOf: (c) => _courseColor(context, c),
          onSelect: (d) => widget.day.value = d,
        ),
      );
    }
    return ListView(
      padding: EdgeInsets.only(top: 4, bottom: widget.bottomInset + 24),
      children: children,
    );
  }

  /// 今天之后最近一节课：（课程，几天后，日期）；只看两周内。
  (_DailyCourse, int, DateTime)? _nextAfter(DateTime day) {
    for (var i = 1; i <= 14; i++) {
      final d = _dayOnly(day).add(Duration(days: i));
      final list = _coursesOn(term, d);
      if (list.isNotEmpty) return (list.first, i, d);
    }
    return null;
  }

  Color _courseColor(BuildContext context, CourseBlock course) =>
      _colorOf(context, term, course);
}

/// 课程配色跟周视图一致：课表外观指定了单色就用它，否则按课名取色。
Color _colorOf(BuildContext context, LocalTerm term, CourseBlock course) =>
    ScheduleColorOption.fromStorage(
      term.appearance['color'] as String?,
    ).color ??
    getCourseColor(
      course.name,
      palette: TimetableColors.of(context).coursePalette,
      slots: CourseColorSlots.of(context),
      courseCode: course.courseCode,
      location: course.location,
    ).withValues(alpha: 1);

/// 日期条：选中填实心圆，今天用主色字，圆点数是当天课数（最多 3 个）。
class _WeekStrip extends StatelessWidget {
  const _WeekStrip({
    required this.term,
    required this.selected,
    required this.today,
    required this.onSelect,
  });
  final LocalTerm term;
  final DateTime selected, today;
  final ValueChanged<DateTime> onSelect;

  @override
  Widget build(BuildContext context) {
    final ios = IosColors.of(context);
    final scheme = Theme.of(context).colorScheme;
    final dark = Theme.of(context).brightness == Brightness.dark;
    final monday = _dayOnly(
      selected,
    ).subtract(Duration(days: selected.weekday - 1));
    final todayKey = calendarDate(today);
    final still = MediaQuery.disableAnimationsOf(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(10, 12, 10, 4),
      child: Row(
        children: [
          for (var i = 0; i < 7; i++)
            Expanded(
              child: Builder(
                builder: (context) {
                  final d = monday.add(Duration(days: i));
                  final isSelected = calendarDate(d) == calendarDate(selected);
                  final isToday = calendarDate(d) == todayKey;
                  final past = calendarDate(d).compareTo(todayKey) < 0;
                  final count = _coursesOn(term, d).length;
                  // 没选中时圆仍按这一格的颜色画着，只是透明，淡出时不会先变色。
                  final ring = isToday ? scheme.primary : scheme.onSurface;
                  final text = isSelected
                      ? isToday
                            ? scheme.onPrimary
                            : (dark ? Colors.black : Colors.white)
                      : isToday
                      ? scheme.primary
                      : past
                      ? ios.chevron
                      : scheme.onSurface;
                  return Semantics(
                    button: true,
                    selected: isSelected,
                    label:
                        '${d.month}月${d.day}日 ${_weekday(d)}，${count == 0 ? '没课' : '$count 节课'}',
                    child: GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      // 换日期时给一下选择震动，和系统日历、滚轮一致；点已选中的那天不震。
                      onTap: () {
                        if (!isSelected) HapticFeedback.selectionClick();
                        onSelect(d);
                      },
                      child: ExcludeSemantics(
                        child: Column(
                          children: [
                            Text(
                              timetableWeekdayNames[i],
                              style: TextStyle(
                                fontSize: 11.5,
                                fontWeight: FontWeight.w600,
                                color: ios.secondary,
                              ),
                            ),
                            const SizedBox(height: 5),
                            // 选中圆从小弹到满尺寸，取消时淡出；数字颜色跟着过渡。
                            SizedBox.square(
                              dimension: 36,
                              child: Stack(
                                alignment: Alignment.center,
                                children: [
                                  AnimatedOpacity(
                                    opacity: isSelected ? 1 : 0,
                                    duration: still
                                        ? Duration.zero
                                        : const Duration(milliseconds: 160),
                                    child: AnimatedScale(
                                      scale: isSelected ? 1 : .5,
                                      duration: still
                                          ? Duration.zero
                                          : IosSpring.bouncy.settle,
                                      curve: IosSpring.bouncy.curve,
                                      child: DecoratedBox(
                                        decoration: BoxDecoration(
                                          color: ring,
                                          shape: BoxShape.circle,
                                        ),
                                        child: const SizedBox.expand(),
                                      ),
                                    ),
                                  ),
                                  AnimatedDefaultTextStyle(
                                    duration: still
                                        ? Duration.zero
                                        : const Duration(milliseconds: 160),
                                    style: TextStyle(
                                      fontSize: 17,
                                      fontWeight: FontWeight.w600,
                                      color: text,
                                    ),
                                    child: Text('${d.day}'),
                                  ),
                                ],
                              ),
                            ),
                            const SizedBox(height: 4),
                            SizedBox(
                              height: 4,
                              child: Row(
                                mainAxisAlignment: MainAxisAlignment.center,
                                children: [
                                  for (var k = 0; k < count.clamp(0, 3); k++)
                                    Container(
                                      width: 4,
                                      height: 4,
                                      margin: const EdgeInsets.symmetric(
                                        horizontal: 1,
                                      ),
                                      decoration: BoxDecoration(
                                        color: ios.chevron,
                                        shape: BoxShape.circle,
                                      ),
                                    ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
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

class _Section extends StatelessWidget {
  const _Section(this.title, this.subtitle);
  final String title;
  final String? subtitle;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(20, 22, 20, 10),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          title,
          style: TextStyle(
            fontSize: 22,
            fontWeight: FontWeight.w800,
            color: Theme.of(context).colorScheme.onSurface,
          ),
        ),
        if (subtitle != null)
          Padding(
            padding: const EdgeInsets.only(top: 2),
            child: Text(
              subtitle!,
              style: TextStyle(
                fontSize: 13.5,
                color: IosColors.of(context).secondary,
              ),
            ),
          ),
      ],
    ),
  );
}

/// 白底卡片：课程色只用在左侧细条、状态标签和进度条上。
class _Card extends StatelessWidget {
  const _Card({required this.child, this.onTap, this.stripe});
  final Widget child;
  final VoidCallback? onTap;
  final Color? stripe;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 16),
    child: IosPressable(
      pressedScale: onTap == null ? null : .98,
      onTap: onTap,
      child: Container(
        clipBehavior: Clip.antiAlias,
        decoration: BoxDecoration(
          color: IosColors.of(context).cell,
          borderRadius: BorderRadius.circular(24),
        ),
        child: Stack(
          children: [
            Padding(padding: const EdgeInsets.all(16), child: child),
            if (stripe != null)
              PositionedDirectional(
                start: 0,
                top: 18,
                bottom: 18,
                width: 4,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: stripe,
                    borderRadius: const BorderRadius.horizontal(
                      right: Radius.circular(3),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    ),
  );
}

Color _chipText(BuildContext context, Color color) =>
    Theme.of(context).brightness == Brightness.dark
    ? Color.lerp(color, Colors.white, .35)!
    : Color.lerp(color, Colors.black, .38)!;

class _Hero extends StatelessWidget {
  const _Hero({
    required this.lesson,
    required this.color,
    required this.minute,
    required this.ongoing,
    required this.onTap,
  });
  final _DailyCourse lesson;
  final Color color;
  final int minute;
  final bool ongoing;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final ios = IosColors.of(context);
    final scheme = Theme.of(context).colorScheme;
    final course = lesson.course;
    final start = _start(lesson), end = _end(lesson), length = end - start;
    final (big, unit) = ongoing
        ? _countdown(end - minute, '下课')
        : _countdown(start - minute, '上课');
    final meta = [
      if (course.location case final room? when room.isNotEmpty)
        (Icons.place_outlined, room),
      if (course.teacher case final t? when t.isNotEmpty)
        (Icons.person_outline_rounded, t),
    ];
    return _Card(
      stripe: color,
      onTap: onTap,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.fromLTRB(8, 4, 10, 4),
                decoration: BoxDecoration(
                  color: color.withValues(alpha: .14),
                  borderRadius: BorderRadius.circular(99),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    _LiveDot(color: color, live: ongoing),
                    const SizedBox(width: 6),
                    Text(
                      '${ongoing ? '上课中 · ' : ''}第 ${course.startSection}–${course.endSection} 节',
                      style: TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w700,
                        color: _chipText(context, color),
                      ),
                    ),
                  ],
                ),
              ),
              const Spacer(),
              const IosChevron(),
            ],
          ),
          const SizedBox(height: 12),
          Text(
            course.name,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 22,
              fontWeight: FontWeight.w800,
              height: 1.25,
              color: scheme.onSurface,
            ),
          ),
          if (meta.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 5),
              child: Wrap(
                spacing: 14,
                runSpacing: 2,
                children: [
                  for (final (icon, text) in meta)
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(icon, size: 15, color: ios.secondary),
                        const SizedBox(width: 3),
                        Text(
                          text,
                          style: TextStyle(
                            fontSize: 13.5,
                            color: ios.secondary,
                          ),
                        ),
                      ],
                    ),
                ],
              ),
            ),
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 13),
            child: Divider(height: .5, thickness: .5, color: ios.separator),
          ),
          Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Expanded(
                child: Text.rich(
                  TextSpan(
                    children: [
                      TextSpan(
                        text: big,
                        style: TextStyle(
                          fontSize: 34,
                          fontWeight: FontWeight.w800,
                          height: 1,
                          letterSpacing: -1,
                          color: scheme.onSurface,
                        ),
                      ),
                      TextSpan(
                        text: ' $unit',
                        style: TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                          color: ios.secondary,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Text(
                    '${lesson.start} – ${lesson.end}',
                    style: TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w700,
                      color: scheme.onSurface,
                    ),
                  ),
                  Text(
                    ongoing
                        ? '已上 ${minute - start} / $length 分钟'
                        : '共 $length 分钟',
                    style: TextStyle(fontSize: 12.5, color: ios.secondary),
                  ),
                ],
              ),
            ],
          ),
          if (ongoing)
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(2),
                child: LinearProgressIndicator(
                  value: (minute - start) / length,
                  minHeight: 4,
                  color: color,
                  backgroundColor: ios.fill,
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// 上课中时呼吸的小圆点：每次出现呼吸三下后静止，不在首页常驻动画；系统减少动态效果时不动。
class _LiveDot extends StatefulWidget {
  const _LiveDot({super.key, required this.color, required this.live});
  final Color color;
  final bool live;
  @override
  State<_LiveDot> createState() => _LiveDotState();
}

class _LiveDotState extends State<_LiveDot>
    with SingleTickerProviderStateMixin {
  late final pulse = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1600),
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (widget.live && !MediaQuery.disableAnimationsOf(context)) {
      pulse.repeat(count: 3);
    } else {
      pulse.stop();
    }
  }

  @override
  void dispose() {
    pulse.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: pulse,
    builder: (context, _) => Container(
      width: 7,
      height: 7,
      decoration: BoxDecoration(
        color: widget.color,
        shape: BoxShape.circle,
        boxShadow: [
          if (pulse.isAnimating)
            BoxShadow(
              color: widget.color.withValues(alpha: 1 - pulse.value),
              spreadRadius: 6 * pulse.value,
            ),
        ],
      ),
    ),
  );
}

class _Calm extends StatelessWidget {
  const _Calm({required this.title, this.kicker, this.subtitle, this.child});
  final String title;
  final String? kicker, subtitle;
  final Widget? child;
  @override
  Widget build(BuildContext context) {
    final ios = IosColors.of(context);
    return _Card(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (kicker != null)
            Padding(
              padding: const EdgeInsets.only(bottom: 4),
              child: Text(
                kicker!,
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w700,
                  color: ios.secondary,
                ),
              ),
            ),
          Text(
            title,
            style: TextStyle(
              fontSize: 22,
              fontWeight: FontWeight.w800,
              color: Theme.of(context).colorScheme.onSurface,
            ),
          ),
          if (subtitle != null)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(
                subtitle!,
                style: TextStyle(fontSize: 14, color: ios.secondary),
              ),
            ),
          if (child != null)
            Padding(padding: const EdgeInsets.only(top: 16), child: child),
        ],
      ),
    );
  }
}

class _Stats extends StatelessWidget {
  const _Stats(this.items);
  final List<(String, String)> items;
  @override
  Widget build(BuildContext context) {
    final ios = IosColors.of(context);
    return Row(
      children: [
        for (final (i, (value, label)) in items.indexed) ...[
          if (i > 0) const SizedBox(width: 10),
          Expanded(
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              decoration: BoxDecoration(
                color: ios.page,
                borderRadius: BorderRadius.circular(16),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    value,
                    maxLines: 1,
                    style: TextStyle(
                      fontSize: 20,
                      fontWeight: FontWeight.w800,
                      color: Theme.of(context).colorScheme.onSurface,
                    ),
                  ),
                  Text(
                    label,
                    style: TextStyle(fontSize: 12, color: ios.secondary),
                  ),
                ],
              ),
            ),
          ),
        ],
      ],
    );
  }
}

class _NextUp extends StatelessWidget {
  const _NextUp({
    required this.lesson,
    required this.color,
    required this.when,
    required this.after,
    required this.onTap,
  });
  final _DailyCourse lesson;
  final Color color;
  final String when, after;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) {
    final ios = IosColors.of(context);
    final scheme = Theme.of(context).colorScheme;
    final course = lesson.course;
    final details = [
      if (course.location case final room? when room.isNotEmpty) room,
      if (course.teacher case final t? when t.isNotEmpty) t,
    ].join(' · ');
    return IosPressable(
      pressedScale: .97,
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: ios.page,
          borderRadius: BorderRadius.circular(18),
        ),
        child: IntrinsicHeight(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Container(
                width: 5,
                decoration: BoxDecoration(
                  color: color,
                  borderRadius: BorderRadius.circular(3),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Text(
                      course.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w700,
                        color: scheme.onSurface,
                      ),
                    ),
                    if (details.isNotEmpty)
                      Text(
                        details,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 13, color: ios.secondary),
                      ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Text(
                    when,
                    style: TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w700,
                      color: scheme.onSurface,
                    ),
                  ),
                  Text(
                    after,
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                      color: scheme.primary,
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 竖向时间轴：节点表示状态（实心＝上课中，灰＝已结束），
/// 今天在当前时刻插一条「现在」线，空档超过半小时标出来。
class _Timeline extends StatelessWidget {
  const _Timeline({
    required this.courses,
    required this.colorOf,
    required this.onTap,
    this.minute,
    this.ongoing = -1,
    this.next = -1,
    this.ended = false,
  });
  final List<_DailyCourse> courses;
  final Color Function(CourseBlock) colorOf;
  final ValueChanged<CourseBlock> onTap;
  final int? minute;
  final int ongoing, next;

  /// 已过去的日期：全部按结束样式画。
  final bool ended;

  @override
  Widget build(BuildContext context) {
    final ios = IosColors.of(context);
    final scheme = Theme.of(context).colorScheme;
    final rows = <Widget>[];
    // 没有正在上的课时，「现在」线插在下一节前面。
    final nowBefore = minute != null && ongoing < 0 ? next : -1;
    for (final (i, lesson) in courses.indexed) {
      if (i > 0 && _timed(courses[i - 1]) && _timed(lesson)) {
        final gap = _start(lesson) - _end(courses[i - 1]);
        if (gap >= 30) {
          final lunch =
              _end(courses[i - 1]) <= 12 * 60 && _start(lesson) >= 13 * 60;
          rows.add(_GapRow('${lunch ? '午休' : '空档'} $gap 分钟'));
        }
      }
      if (i == nowBefore) rows.add(_NowRow(minute!, first: i == 0));
      final done = ended || (minute != null && _end(lesson) <= minute!);
      final isOngoing = i == ongoing;
      String? tag;
      Color? tagColor;
      if (isOngoing) {
        tag = '上课中';
        tagColor = colorOf(lesson.course);
      } else if (i == next && minute != null) {
        if (ongoing >= 0) {
          tag = '下一节';
          tagColor = ios.secondary;
        } else {
          final wait = _start(lesson) - minute!;
          tag = wait < 60 ? '$wait 分钟后' : '${wait ~/ 60} 小时后';
          tagColor = scheme.primary;
        }
      }
      rows.add(
        _LessonRow(
          lesson: lesson,
          color: colorOf(lesson.course),
          first: i == 0 && nowBefore != 0,
          last: i == courses.length - 1,
          done: done,
          ongoing: isOngoing,
          tag: tag,
          tagColor: tagColor,
          onTap: () => onTap(lesson.course),
        ),
      );
    }
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: Container(
        clipBehavior: Clip.antiAlias,
        padding: const EdgeInsets.symmetric(vertical: 6),
        decoration: BoxDecoration(
          color: ios.cell,
          borderRadius: BorderRadius.circular(iosCellRadius),
        ),
        child: Column(children: rows),
      ),
    );
  }
}

const _timeColumn = 52.0, _nodeColumn = 22.0;

/// 时间轴的竖线：[top] 为假时从节点处（距顶 [offset]）往下画，[bottom] 为假时只画到节点。
class _Rail extends StatelessWidget {
  const _Rail({
    this.top = true,
    this.bottom = true,
    this.dashed = false,
    this.offset = 18,
  });
  final bool top, bottom, dashed;
  final double offset;
  @override
  Widget build(BuildContext context) => Positioned(
    left: 14 + _timeColumn + _nodeColumn / 2 - 1,
    width: 2,
    top: top ? 0 : offset,
    bottom: bottom ? 0 : null,
    height: bottom ? null : offset,
    child: CustomPaint(
      painter: _RailPainter(IosColors.of(context).separator, dashed),
    ),
  );
}

class _RailPainter extends CustomPainter {
  const _RailPainter(this.color, this.dashed);
  final Color color;
  final bool dashed;
  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()..color = color;
    if (!dashed) return canvas.drawRect(Offset.zero & size, paint);
    for (var y = 0.0; y < size.height; y += 6) {
      canvas.drawRect(Rect.fromLTWH(0, y, size.width, 3), paint);
    }
  }

  @override
  bool shouldRepaint(_RailPainter old) =>
      old.color != color || old.dashed != dashed;
}

class _LessonRow extends StatelessWidget {
  const _LessonRow({
    required this.lesson,
    required this.color,
    required this.first,
    required this.last,
    required this.done,
    required this.ongoing,
    required this.onTap,
    this.tag,
    this.tagColor,
  });
  final _DailyCourse lesson;
  final Color color;
  final bool first, last, done, ongoing;
  final String? tag;
  final Color? tagColor;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final ios = IosColors.of(context);
    final scheme = Theme.of(context).colorScheme;
    final course = lesson.course;
    final details = [
      if (course.location case final room? when room.isNotEmpty) room,
      if (course.teacher case final t? when t.isNotEmpty) t,
    ].join(' · ');
    final strong = done ? ios.secondary : scheme.onSurface;
    return IosPressable(
      onTap: onTap,
      child: Stack(
        children: [
          if (!(first && last))
            first
                ? const _Rail(top: false)
                : last
                ? const _Rail(bottom: false)
                : const _Rail(),
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 10, 16, 10),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SizedBox(
                  width: _timeColumn,
                  child: _timed(lesson)
                      ? Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              lesson.start!,
                              style: TextStyle(
                                fontSize: 15,
                                fontWeight: FontWeight.w700,
                                color: strong,
                              ),
                            ),
                            Text(
                              lesson.end!,
                              style: TextStyle(
                                fontSize: 12.5,
                                color: ios.secondary,
                              ),
                            ),
                          ],
                        )
                      : Text(
                          '第 ${course.startSection}–${course.endSection} 节',
                          style: TextStyle(fontSize: 12.5, color: strong),
                        ),
                ),
                SizedBox(
                  width: _nodeColumn,
                  child: Padding(
                    padding: const EdgeInsets.only(top: 5),
                    child: Center(
                      child: Container(
                        width: 12,
                        height: 12,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: done
                              ? ios.chevron
                              : ongoing
                              ? color
                              : ios.cell,
                          border: done
                              ? null
                              : Border.all(color: color, width: 2.5),
                          boxShadow: [
                            if (ongoing)
                              BoxShadow(
                                color: color.withValues(alpha: .22),
                                spreadRadius: 4,
                              ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        course.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w700,
                          color: strong,
                        ),
                      ),
                      if (details.isNotEmpty)
                        Text(
                          details,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontSize: 13, color: ios.secondary),
                        ),
                    ],
                  ),
                ),
                if (tag != null)
                  Container(
                    margin: const EdgeInsets.only(left: 8, top: 1),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 3,
                    ),
                    decoration: BoxDecoration(
                      color: tagColor!.withValues(alpha: .13),
                      borderRadius: BorderRadius.circular(99),
                    ),
                    child: Text(
                      tag!,
                      style: TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w700,
                        color: _chipText(context, tagColor!),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _GapRow extends StatelessWidget {
  const _GapRow(this.text);
  final String text;
  @override
  Widget build(BuildContext context) => Stack(
    children: [
      const _Rail(dashed: true),
      Padding(
        padding: const EdgeInsets.fromLTRB(
          14 + _timeColumn + _nodeColumn + 6,
          4,
          16,
          4,
        ),
        child: Text(
          text,
          style: TextStyle(
            fontSize: 12,
            color: IosColors.of(context).secondary,
          ),
        ),
      ),
    ],
  );
}

/// 当前时刻的红线，和系统日历一致。
class _NowRow extends StatelessWidget {
  const _NowRow(this.minute, {required this.first});
  final int minute;

  /// 排在第一行时竖线只从红点往下画。
  final bool first;
  @override
  Widget build(BuildContext context) {
    final red = Theme.of(context).brightness == Brightness.dark
        ? const Color(0xFFFF6961)
        : const Color(0xFFFF3B30);
    final clock = '${minute ~/ 60}:${(minute % 60).toString().padLeft(2, '0')}';
    return Semantics(
      label: '现在 $clock',
      child: ExcludeSemantics(
        child: Stack(
          children: [
            _Rail(top: !first, offset: 10),
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 2, 16, 2),
              child: Row(
                children: [
                  SizedBox(
                    width: _timeColumn,
                    child: Text(
                      clock,
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w800,
                        color: red,
                      ),
                    ),
                  ),
                  SizedBox(
                    width: _nodeColumn,
                    child: Center(
                      child: Container(
                        width: 8,
                        height: 8,
                        decoration: BoxDecoration(
                          color: red,
                          shape: BoxShape.circle,
                        ),
                      ),
                    ),
                  ),
                  Expanded(child: Container(height: 1.5, color: red)),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 接下来几天：横向卡片按时间列出每门课，点卡片切到那天。
class _Upcoming extends StatelessWidget {
  const _Upcoming({
    required this.days,
    required this.today,
    required this.coursesOn,
    required this.colorOf,
    required this.onSelect,
  });
  final List<DateTime> days;
  final DateTime today;
  final List<_DailyCourse> Function(DateTime) coursesOn;
  final Color Function(CourseBlock) colorOf;
  final ValueChanged<DateTime> onSelect;

  @override
  Widget build(BuildContext context) {
    final ios = IosColors.of(context);
    final scheme = Theme.of(context).colorScheme;
    final scale = MediaQuery.textScalerOf(context).scale(1).clamp(1.0, 1.6);
    return SizedBox(
      height: 204 * scale,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 16),
        itemCount: days.length,
        separatorBuilder: (_, _) => const SizedBox(width: 12),
        itemBuilder: (context, i) {
          final d = days[i];
          final list = coursesOn(d);
          final gap = _dayOnly(d).difference(_dayOnly(today)).inDays;
          return IosPressable(
            pressedScale: .96,
            onTap: () => onSelect(d),
            child: Container(
              width: 156,
              padding: const EdgeInsets.fromLTRB(14, 14, 14, 12),
              decoration: BoxDecoration(
                color: ios.cell,
                borderRadius: BorderRadius.circular(22),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    switch (gap) {
                      1 => '明天',
                      2 => '后天',
                      _ => '${d.month}/${d.day}',
                    },
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                      color: ios.secondary,
                    ),
                  ),
                  Text(
                    _weekday(d),
                    style: TextStyle(
                      fontSize: 20,
                      fontWeight: FontWeight.w800,
                      color: scheme.onSurface,
                    ),
                  ),
                  const Spacer(),
                  if (list.isEmpty)
                    Text(
                      '没课',
                      style: TextStyle(fontSize: 14, color: ios.secondary),
                    )
                  else
                    for (final lesson in list.take(3))
                      Padding(
                        padding: const EdgeInsets.only(top: 6),
                        child: Row(
                          children: [
                            Container(
                              width: 4,
                              height: 26 * scale,
                              decoration: BoxDecoration(
                                color: colorOf(lesson.course),
                                borderRadius: BorderRadius.circular(2),
                              ),
                            ),
                            const SizedBox(width: 7),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    lesson.start ??
                                        '第 ${lesson.course.startSection} 节',
                                    style: TextStyle(
                                      fontSize: 11,
                                      color: ios.secondary,
                                    ),
                                  ),
                                  Text(
                                    lesson.course.name,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontSize: 12.5,
                                      fontWeight: FontWeight.w600,
                                      color: scheme.onSurface,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                  if (list.length > 3)
                    Padding(
                      padding: const EdgeInsets.only(top: 4),
                      child: Text(
                        '还有 ${list.length - 3} 节',
                        style: TextStyle(fontSize: 11, color: ios.secondary),
                      ),
                    ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}
