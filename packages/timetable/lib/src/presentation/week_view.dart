import '../theme/sheet_handle.dart';
import 'package:flutter/material.dart';

import '../../timetable_core.dart';
import '../../timetable_theme.dart';
import 'course_colors.dart';
import 'week_header.dart';

/// 每节课槽的默认高度
const double defaultSlotHeight = 75.0;

/// 宿主提供的单周事项，按 [slot] 盖在课程之上；平板当日概览用 [summary]。
/// 不参与课程编辑或非本周课程预览。
class TimetableWeekEvent {
  const TimetableWeekEvent({
    required this.week,
    required this.weekday,
    required this.summary,
    required this.slot,
  });

  final int week, weekday;
  final Widget summary;
  final ({int first, int last, Widget child}) slot;
}

/// 周分页由宿主持有，以便切换学期、重设开学日和前台恢复时定位到同一周。
class TimetableWeekView extends StatelessWidget {
  const TimetableWeekView({
    super.key,
    required this.header,
    required this.courses,
    required this.weekStart,
    required this.academicWeek,
    required this.semesterStart,
    required this.maxWeek,
    required this.slotCount,
    required this.controller,
    required this.onWeekSettled,
    required this.canDragWeek,
    required this.onCourseTap,
    this.events = const [],
    this.onDayTap,
    this.today,
    this.starts = scheduleSectionStarts,
    this.ends = scheduleSectionEnds,
    this.fontScale = 1,
    this.cardOpacity = .4,
    this.slotHeight = defaultSlotHeight,
    this.textColor,
    this.tintedText = false,
    this.readableText,
    this.uniformInactive = false,
    this.locationPrefix = '',
    this.courseColor,
    this.titleStyle = timetableTitleStyle,
    this.emptyArt,
  }) : assert(starts.length == ends.length);

  final Widget header;
  final List<CourseBlock> courses;
  final List<TimetableWeekEvent> events;
  final DateTime weekStart;
  final int academicWeek;
  final DateTime semesterStart;
  final int maxWeek;
  final int slotCount;
  final PageController controller;
  final VoidCallback onWeekSettled;
  final bool canDragWeek;
  final ValueChanged<CourseBlock> onCourseTap;
  final ValueChanged<DateTime>? onDayTap;
  final DateTime? today;
  final List<String> starts;
  final List<String> ends;
  final double fontScale;
  final double cardOpacity;
  final double slotHeight;
  final Color? textColor;

  /// 每门课的文字用它自己块颜色的深色版（同色深字）；[textColor] 优先。
  final bool tintedText;

  /// 宿主按课程块实际颜色和透明度挑字色（如咕嘎跟随壁纸时在白字和同色深字里选对比度高的）；
  /// [textColor] 优先，非本周课程不用。
  final Color Function(Color card, double opacity)? readableText;

  /// 非本周课程的字色与本周课程同一规则，灰底用较深的灰色和同样的透明度。
  final bool uniformInactive;

  /// 网格课程块里地点前的前缀，咕嘎用「@」。
  final String locationPrefix;
  final Color? courseColor;
  final TextStyle Function(TextStyle) titleStyle;
  final Widget? emptyArt;

  @override
  Widget build(BuildContext context) {
    final mainContent = Column(
      children: [
        header,
        Expanded(child: _buildCourseGrid(context)),
      ],
    );
    return LayoutBuilder(
      builder: (context, constraints) {
        // 扣除侧栏后按实际可用宽度决定是否双栏，避免 840–940px 窗口挤扁周网格。
        if (constraints.maxWidth >= 840) {
          return Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _buildTodayOverview(context),
              Expanded(
                child: TimetableSurface(
                  key: const ValueKey('schedule-tablet-grid'),
                  margin: const EdgeInsets.fromLTRB(8, 28, 32, 28),
                  decoration: BoxDecoration(
                    borderRadius:
                        BorderRadius.circular(TimetableShape.of(context).sheet),
                    border: Border.all(
                        color: TimetableColors.of(context).cardBorder),
                  ),
                  child: mainContent,
                ),
              ),
            ],
          );
        }
        return mainContent;
      },
    );
  }

  Widget _buildTodayOverview(BuildContext context) {
    final tokens = TimetableColors.of(context);
    final shape = TimetableShape.of(context);
    final today = this.today ?? DateTime.now();
    final targetDate = weekStart.add(Duration(days: today.weekday - 1));
    final isRealToday = targetDate.year == today.year &&
        targetDate.month == today.month &&
        targetDate.day == today.day;

    final todayCourses = courses.where((c) {
      if (c.weekday != today.weekday) return false;
      if (c.weeks.isNotEmpty && !c.weeks.contains(academicWeek)) return false;
      return true;
    }).toList()
      ..sort((a, b) => a.startSection.compareTo(b.startSection));

    final todayEvents = events
        .where((e) => e.week == academicWeek && e.weekday == today.weekday)
        .toList();

    final textColor0 = textColor ?? tokens.courseCardText;

    return TimetableSurface(
      key: const ValueKey('schedule-tablet-overview'),
      width: 320,
      margin: const EdgeInsets.fromLTRB(32, 28, 24, 28),
      decoration: BoxDecoration(
        color: tokens.card,
        borderRadius: BorderRadius.circular(shape.sheet),
        border: Border.all(
          color: tokens.cardBorder,
          width: 1,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(24, 24, 24, 16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  isRealToday
                      ? '今日概览'
                      : '周${timetableWeekdayNames[today.weekday - 1]}概览',
                  style: titleStyle(
                    TextStyle(
                      fontSize: 24,
                      fontWeight: FontWeight.w700,
                      color: tokens.textPrimary,
                    ),
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  '${targetDate.month}月${targetDate.day}日 周${timetableWeekdayNames[today.weekday - 1]}',
                  style: TextStyle(
                    fontSize: 14,
                    color: tokens.textSecondary,
                  ),
                ),
              ],
            ),
          ),
          Expanded(
            child: todayCourses.isEmpty && todayEvents.isEmpty
                ? Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        emptyArt ??
                            Icon(
                              Icons.coffee,
                              size: 48,
                              color: tokens.textTertiary,
                            ),
                        const SizedBox(height: 16),
                        Text(
                          '今日无课，好好休息',
                          style: TextStyle(
                            color: tokens.textSecondary,
                          ),
                        ),
                      ],
                    ),
                  )
                : ListView.builder(
                    padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                    itemCount: todayEvents.length + todayCourses.length,
                    itemBuilder: (context, index) {
                      if (index < todayEvents.length) {
                        return todayEvents[index].summary;
                      }
                      final c = todayCourses[index - todayEvents.length];

                      final providerPeriodLabel = coursePeriodLabel(c);
                      final color = courseColor ??
                          getCourseColor(
                            c.name,
                            palette: tokens.coursePalette,
                            slots: CourseColorSlots.of(context),
                            courseCode: c.courseCode,
                            location: c.location,
                          ).withValues(alpha: 1.0);
                      final textColor = this.textColor == null && tintedText
                          ? tintedTextColor(color)
                          : textColor0;

                      return GestureDetector(
                        onTap: () => onCourseTap(c),
                        child: Container(
                          margin: const EdgeInsets.only(bottom: 12),
                          padding: const EdgeInsets.all(16),
                          decoration: BoxDecoration(
                            color: color,
                            borderRadius: BorderRadius.circular(shape.lg),
                            border:
                                Border.all(color: color.withValues(alpha: 0.3)),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 8,
                                      vertical: 4,
                                    ),
                                    decoration: BoxDecoration(
                                      color: textColor.withValues(alpha: 0.16),
                                      borderRadius:
                                          BorderRadius.circular(shape.sm),
                                    ),
                                    child: Text(
                                      providerPeriodLabel ??
                                          periodTimeLabel(c.startSection,
                                              c.endSection, starts, ends),
                                      style: TextStyle(
                                        color: textColor,
                                        fontWeight: FontWeight.bold,
                                        fontSize: 12 * fontScale,
                                      ),
                                    ),
                                  ),
                                  const Spacer(),
                                  if (providerPeriodLabel == null)
                                    Text(
                                      '第${c.startSection}-${c.endSection}节',
                                      style: TextStyle(
                                        color: textColor,
                                        fontSize: 12 * fontScale,
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                ],
                              ),
                              const SizedBox(height: 12),
                              Text(
                                c.name,
                                style: TextStyle(
                                  color: textColor,
                                  fontWeight: FontWeight.bold,
                                  fontSize: 16 * fontScale,
                                  height: 1.2,
                                ),
                              ),
                              const SizedBox(height: 12),
                              if (c.location != null &&
                                  c.location!.isNotEmpty) ...[
                                Row(
                                  children: [
                                    Icon(
                                      Icons.location_on,
                                      size: 14,
                                      color: textColor,
                                    ),
                                    const SizedBox(width: 4),
                                    Expanded(
                                      child: Text(
                                        c.location!,
                                        style: TextStyle(
                                          color: textColor,
                                          fontSize: 13 * fontScale,
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              ],
                              if (c.teacher != null &&
                                  c.teacher!.isNotEmpty) ...[
                                const SizedBox(height: 4),
                                Row(
                                  children: [
                                    Icon(
                                      Icons.person,
                                      size: 14,
                                      color: textColor,
                                    ),
                                    const SizedBox(width: 4),
                                    Expanded(
                                      child: Text(
                                        c.teacher!,
                                        style: TextStyle(
                                          color: textColor,
                                          fontSize: 13 * fontScale,
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              ],
                            ],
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

  Widget _buildWeekEmptyPlaceholder(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 56, 24, 24),
      child: Column(
        children: [
          Icon(
            Icons.free_breakfast_rounded,
            size: 42,
            color: TimetableColors.of(context).textTertiary,
          ),
          const SizedBox(height: 12),
          Text(
            '本周暂无课程',
            style: TextStyle(
              fontSize: 16,
              fontWeight: FontWeight.w700,
              color: TimetableColors.of(context).textPrimary,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            '可以切换周次，或检查开学周设置是否正确',
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 12.5,
              color: TimetableColors.of(context).textTertiary,
            ),
          ),
        ],
      ),
    );
  }

  // ====== 课程网格 ======
  Widget _buildCourseGrid(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final totalH = slotCount * slotHeight;
        // 在平板模式下，主课表区域不是全屏宽度，必须使用 LayoutBuilder 获取实际可用宽度
        final screenW = constraints.maxWidth;
        final exactW = (screenW - timeColumnWidth) / 7;
        final headerH = weekHeaderHeight(context, tappable: onDayTap != null);

        return SingleChildScrollView(
          padding: EdgeInsets.only(
            bottom: MediaQuery.of(context).padding.bottom + 100,
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // 左侧固定时间轴（顶部留出与星期表头同高的空位，使时间标签与网格行对齐）
              Column(
                children: [
                  SizedBox(height: headerH),
                  SizedBox(
                    height: totalH,
                    child: _buildTimeColumn(context),
                  ),
                ],
              ),
              // 有限周次分页器：星期表头 + 网格（网格线 + 课程卡片）整页随动，
              // 只有时间轴固定在左侧，避免拖动时卡片与星期列错位。
              Expanded(
                child: SizedBox(
                  height: headerH + totalH,
                  child: NotificationListener<ScrollNotification>(
                    onNotification: (notification) {
                      if (notification is ScrollEndNotification &&
                          notification.metrics.axis == Axis.horizontal) {
                        onWeekSettled();
                      }
                      return false;
                    },
                    child: PageView.builder(
                      controller: controller,
                      physics: canDragWeek
                          ? const PageScrollPhysics()
                          : const NeverScrollableScrollPhysics(),
                      itemCount: maxWeek,
                      itemBuilder: (context, page) {
                        final weekStart =
                            timetableWeekStartForPage(semesterStart, page);
                        return Column(
                          children: [
                            TimetableWeekdayHeader(weekStart,
                                onDayTap: onDayTap, today: today),
                            SizedBox(
                              height: totalH,
                              child: Stack(
                                clipBehavior: Clip.none,
                                children: [
                                  _buildGridLines(
                                    context,
                                    exactW,
                                    slotCount,
                                    slotHeight,
                                  ),
                                  Positioned.fill(
                                    child: _buildCourseCardsOnly(
                                      context,
                                      teachingWeekFor(weekStart,
                                          semesterStart: semesterStart),
                                      exactW,
                                      slotHeight,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        );
                      },
                    ),
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildTimeColumn(
    BuildContext context,
  ) {
    final timeTextColor = TimetableColors.of(context).textSecondary;

    return Column(
      children: List.generate(
        slotCount,
        (i) => Container(
          height: slotHeight,
          alignment: Alignment.center,
          child: Text(
            i < starts.length
                ? '${i + 1}\n${starts[i]}\n${ends[i]}'
                : '${i + 1}',
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 11,
              color: timeTextColor,
              height: 1.3,
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildGridLines(
    BuildContext context,
    double exactW,
    int slotCount,
    double slotHeight,
  ) {
    final lineColor = TimetableColors.of(context).timetableGrid;

    return Stack(
      clipBehavior: Clip.none,
      children: [
        // 网格线（7 天 × 当前课表行数），随分页页一起移动。
        for (int d = 0; d < 7; d++)
          Positioned(
            left: d * exactW,
            top: 0,
            bottom: 0,
            width: exactW,
            child: Column(
              children: List.generate(
                slotCount,
                (i) => Container(
                  height: slotHeight,
                  decoration: BoxDecoration(
                    border: Border(
                      left: BorderSide(
                        color: lineColor,
                        width: 0.5,
                      ),
                      bottom: BorderSide(
                        color: lineColor,
                        width: 0.5,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }

  Widget _buildCourseCardsOnly(
    BuildContext context,
    int? wn,
    double exactW,
    double slotHeight,
  ) {
    if (wn == null) return Center(child: _buildWeekEmptyPlaceholder(context));
    final weekEvents = events.where((e) => e.week == wn).toList();
    final activeGroups = <List<CourseBlock>>[];
    final activeSlots = <String>{};

    for (int day = 1; day <= 7; day++) {
      final dayCourses = courses
          .where((c) =>
              c.weekday == day && (c.weeks.isEmpty || c.weeks.contains(wn)))
          .toList()
        ..sort((a, b) => a.startSection.compareTo(b.startSection));

      if (dayCourses.isEmpty) continue;

      var currentGroup = <CourseBlock>[dayCourses.first];
      int currentEnd = dayCourses.first.endSection;

      for (int i = 1; i < dayCourses.length; i++) {
        final c = dayCourses[i];
        if (c.startSection <= currentEnd) {
          currentGroup.add(c);
          if (c.endSection > currentEnd) currentEnd = c.endSection;
        } else {
          activeGroups.add(currentGroup);
          currentGroup = [c];
          currentEnd = c.endSection;
        }
      }
      activeGroups.add(currentGroup);
    }

    for (final grp in activeGroups) {
      for (final c in grp) {
        activeSlots.addAll(_slotKeys(c));
      }
    }

    for (final event in weekEvents) {
      for (var i = event.slot.first; i <= event.slot.last; i++) {
        activeSlots.add('${event.weekday}_$i');
      }
    }

    final allInactive = <CourseBlock>[];
    final inactiveSeen = <String>{};
    for (final c in courses) {
      if (c.weekday < 1 || c.weekday > 7) continue;
      final keys = _slotKeys(c);
      if (c.weeks.isNotEmpty && !c.weeks.contains(wn)) {
        if (c.weeks.every((w) => w < wn)) continue;
        if (!keys.any(activeSlots.contains) &&
            !keys.any(inactiveSeen.contains)) {
          allInactive.add(c);
          inactiveSeen.addAll(keys);
        }
      }
    }

    if (activeGroups.isEmpty &&
        allInactive.isEmpty &&
        weekEvents.isEmpty &&
        (courses.isNotEmpty || events.isNotEmpty)) {
      return Center(
        child: _buildWeekEmptyPlaceholder(context),
      );
    }

    return Stack(
      clipBehavior: Clip.none,
      children: [
        for (final c in allInactive)
          _buildCard(context, c, false, exactW, wn, slotHeight),
        for (final grp in activeGroups)
          if (grp.length == 1)
            _buildCard(context, grp.first, true, exactW, wn, slotHeight)
          else
            _buildConflictCard(context, grp, exactW, slotHeight),
        for (final event in weekEvents)
          Positioned(
            left: (event.weekday - 1) * exactW + 1.5,
            width: exactW - 3,
            top: (event.slot.first - 1) * slotHeight,
            height: (event.slot.last - event.slot.first + 1) * slotHeight - 2,
            child: event.slot.child,
          ),
      ],
    );
  }

  Widget _buildConflictCard(
    BuildContext context,
    List<CourseBlock> courses,
    double exactW,
    double slotHeight,
  ) {
    final first = courses.first;
    final minStart =
        courses.map((c) => c.startSection).reduce((a, b) => a < b ? a : b);
    final maxEnd =
        courses.map((c) => c.endSection).reduce((a, b) => a > b ? a : b);
    final top = (minStart - 1) * slotHeight;
    final h = (maxEnd - minStart + 1) * slotHeight - 2;

    final double scale = (exactW / 45.0).clamp(1.0, 1.35);
    final double paddingVal = exactW > 80 ? 6.0 : 3.0;

    return Positioned(
      key: ValueKey('conflict_${first.weekday}_${minStart}_${courses.length}'),
      left: (first.weekday - 1) * exactW + 1.5,
      width: exactW - 3,
      top: top,
      height: h,
      child: GestureDetector(
        onTap: () => _showConflictCoursesSheet(context, courses),
        child: TimetableSurface(
          surfaceOpacity: 0.90,
          applyCardStyle: false,
          themeArt: false,
          alignment: Alignment.topLeft,
          padding: EdgeInsets.all(paddingVal),
          clipBehavior: Clip.hardEdge,
          decoration: BoxDecoration(
            color: const Color(0xFFE65100), // theme: fixed 调课状态识别色
            borderRadius: BorderRadius.circular(TimetableShape.of(context).sm),
            border: Border.all(
              color: Colors.white.withValues(alpha: 0.6),
              width: 0.8,
            ),
          ),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.start,
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(Icons.warning_amber_rounded,
                      color: Colors.white, size: 12),
                  const SizedBox(width: 2),
                  Flexible(
                    child: Text(
                      '${courses.length}门课程冲突',
                      style: TextStyle(
                        color: Colors.white,
                        fontSize: 9.5 * scale * fontScale,
                        fontWeight: FontWeight.bold,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 2),
              Expanded(
                child: Text(
                  courses.map((c) => c.name).join(' / '),
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: 10 * scale * fontScale,
                    fontWeight: FontWeight.w600,
                    height: 1.15,
                  ),
                  maxLines: 3,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Iterable<String> _slotKeys(CourseBlock course) sync* {
    for (var section = course.startSection;
        section <= course.endSection;
        section++) {
      yield '${course.weekday}_$section';
    }
  }

  // ====== 课程卡片 ======
  Widget _buildCard(
    BuildContext context,
    CourseBlock c,
    bool isActive,
    double exactW,
    int wn,
    double slotHeight,
  ) {
    final tokens = TimetableColors.of(context);
    final cardOpacity = isActive || uniformInactive ? this.cardOpacity : 0.2;
    final top = (c.startSection - 1) * slotHeight;
    final h = c.span * slotHeight - 2;
    String? inactiveLabel;
    if (!isActive && c.weeks.isNotEmpty) {
      inactiveLabel = c.weeks.first > wn ? '后期' : '前期';
    }
    final base = (isActive ? courseColor : null) ??
        getCourseColor(
          c.name,
          palette: tokens.coursePalette,
          slots: CourseColorSlots.of(context),
          isActive: isActive,
          courseCode: c.courseCode,
          location: c.location,
        ).withValues(alpha: 1);
    final cardColor =
        uniformInactive && !isActive ? const Color(0xFF8E8E93) : base;
    // 自选字色保留在设置中，渲染时按每个课程块与页面叠加后的底色检查可读性。
    final Color textColor;
    if (this.textColor != null) {
      textColor =
          readableCourseText(tokens, this.textColor!, cardColor, cardOpacity);
    } else if (!isActive && !uniformInactive) {
      textColor = tokens.textPrimary;
    } else if (readableText != null && isActive) {
      textColor = readableText!(cardColor, cardOpacity);
    } else {
      textColor =
          tintedText ? tintedTextColor(cardColor) : tokens.courseCardText;
    }

    return Positioned(
      key: ValueKey('${c.id}_${c.weekday}_${c.startSection}'),
      left: (c.weekday - 1) * exactW + 1.5,
      width: exactW - 3,
      top: top,
      height: h,
      child: GestureDetector(
        onTap: () => onCourseTap(c),
        child: TimetableCourseCard(
          columnWidth: exactW,
          height: h,
          name: c.name.isNotEmpty ? c.name : '未知课名',
          location: c.location == null || c.location!.isEmpty
              ? null
              : '$locationPrefix${c.location}',
          teacher: c.periodOrder != null &&
                  MediaQuery.sizeOf(context).shortestSide < 600
              ? null
              : c.teacher,
          badge: inactiveLabel,
          color: cardColor,
          opacity: cardOpacity,
          textColor: textColor,
          fontScale: fontScale,
        ),
      ),
    );
  }

  void _showConflictCoursesSheet(
      BuildContext context, List<CourseBlock> courses) {
    showTimetableSheet(
      context: context,
      useRootNavigator: true,
      isScrollControlled: true,
      builder: (ctx) {
        final tokens = TimetableColors.of(ctx);
        return SafeArea(
          top: false,
          child: TimetableSurface(
            padding: const EdgeInsets.fromLTRB(20, 16, 20, 24),
            decoration: BoxDecoration(
              color: tokens.surface,
              borderRadius:
                  const BorderRadius.vertical(top: Radius.circular(28)),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Center(
                  child: AppSheetHandle(),
                ),
                const SizedBox(height: 16),
                Row(
                  children: [
                    Icon(Icons.warning_amber_rounded,
                        color: tokens.warning, size: 22),
                    const SizedBox(width: 8),
                    Text(
                      '${courses.length}门课程冲突',
                      style: TextStyle(
                        fontSize: 17,
                        fontWeight: FontWeight.bold,
                        color: tokens.textPrimary,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                Text(
                  '当前时间段同时存在以下课程，点击可查看详情：',
                  style: TextStyle(fontSize: 12, color: tokens.textSecondary),
                ),
                const SizedBox(height: 14),
                ...courses.map((c) {
                  return Container(
                    margin: const EdgeInsets.only(bottom: 10),
                    decoration: BoxDecoration(
                      color: tokens.inputBackground,
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: tokens.outline),
                    ),
                    child: ListTile(
                      title: Text(
                        c.name,
                        style: TextStyle(
                          fontWeight: FontWeight.bold,
                          color: tokens.textPrimary,
                        ),
                      ),
                      subtitle: Text(
                        '${c.teacher ?? '未知教师'} · ${c.location ?? '未知教室'} · 第${c.startSection}-${c.endSection}节',
                        style: TextStyle(
                            fontSize: 12, color: tokens.textSecondary),
                      ),
                      trailing: Icon(Icons.chevron_right,
                          color: tokens.textSecondary),
                      onTap: () {
                        Navigator.pop(ctx);
                        onCourseTap(c);
                      },
                    ),
                  );
                }),
              ],
            ),
          ),
        );
      },
    );
  }
}

/// 用户自选的字色照用，只在和课程块底色难以分辨时改用黑白字。
Color readableCourseText(
        TimetableColors tokens, Color text, Color card, double opacity) =>
    TimetableColors.readableOn(
      text,
      Color.alphaBlend(card.withValues(alpha: opacity), tokens.background),
      minContrast: 3,
    );

/// 网格里的一个课程块；课表设置的预览也用它，两处样子始终一致。
class TimetableCourseCard extends StatelessWidget {
  const TimetableCourseCard({
    super.key,
    required this.columnWidth,
    required this.height,
    required this.name,
    this.location,
    this.teacher,
    this.badge,
    required this.color,
    required this.opacity,
    required this.textColor,
    this.fontScale = 1,
  });

  /// 所在星期列的宽度，决定字号和内边距。
  final double columnWidth;
  final double height;
  final String name;
  final String? location;
  final String? teacher;

  /// 非本周课程的「前期」「后期」。
  final String? badge;
  final Color color;
  final double opacity;
  final Color textColor;
  final double fontScale;

  @override
  Widget build(BuildContext context) {
    // 独立透明度由 TimetableSurface 应用；底色再次设 alpha 会使简洁模式变成平方。

    // 根据可用宽度动态放大字体和内边距，解决大屏下太空的问题
    final double scale = (columnWidth / 45.0).clamp(1.0, 1.35);
    // 根据可用高度决定显示内容（优先课名+地点）
    final bool isCompact = height < 70;

    return TimetableSurface(
      surfaceOpacity: opacity,
      applyCardStyle: false,
      themeArt: false,
      alignment: Alignment.topLeft,
      padding: EdgeInsets.all(columnWidth > 80 ? 6.0 : 3.0),
      clipBehavior: Clip.hardEdge,
      decoration: BoxDecoration(
        color: color,
        borderRadius: BorderRadius.circular(TimetableShape.of(context).sm),
        border: Border.all(
          color: Colors.white.withValues(alpha: 0.35),
          width: 0.5,
        ),
      ),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.start,
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          if (badge != null)
            Text(
              badge!,
              style: TextStyle(
                fontSize: 8 * scale * fontScale,
                fontWeight: FontWeight.w700,
                color: textColor.withValues(alpha: Colors.white54.a),
              ),
            ),
          Flexible(
            child: Text(
              name,
              style: TextStyle(
                color: textColor,
                fontSize: (isCompact ? 11 : 13) * scale * fontScale,
                fontWeight: FontWeight.bold,
                height: 1.15,
              ),
              textAlign: TextAlign.left,
              maxLines: isCompact ? 2 : 4,
              overflow: TextOverflow.ellipsis,
            ),
          ),
          if (location != null) ...[
            SizedBox(height: 1 * scale),
            Text(
              location!,
              style: TextStyle(
                color: textColor,
                fontSize: (isCompact ? 9 : 11) * scale * fontScale,
                fontWeight: FontWeight.w600,
                height: 1.15,
              ),
              textAlign: TextAlign.left,
              maxLines: isCompact ? 1 : 2,
              overflow: TextOverflow.ellipsis,
            ),
          ],
          if (!isCompact && teacher != null && teacher!.isNotEmpty) ...[
            SizedBox(height: 1 * scale),
            Text(
              teacher!,
              style: TextStyle(
                  color: textColor.withValues(alpha: 0.6),
                  fontSize: 10 * scale * fontScale),
              textAlign: TextAlign.left,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ],
        ],
      ),
    );
  }
}

String? coursePeriodLabel(CourseBlock course) {
  final label = course.periodLabel?.trim();
  return label == null || label.isEmpty ? null : label;
}

String periodTimeLabel(
    int first, int last, List<String> starts, List<String> ends) {
  if (starts.isEmpty) return '第$first-$last节';
  return '${starts[(first - 1).clamp(0, starts.length - 1)]} - ${ends[(last - 1).clamp(0, ends.length - 1)]}';
}

DateTime timetableWeekStartForPage(DateTime semesterStart, int page) {
  final start = DateUtils.dateOnly(semesterStart);
  return start
      .subtract(Duration(days: start.weekday - 1))
      .add(Duration(days: page * 7));
}

/// 同色深字：课程块颜色压暗到能在半透明块上读清的深色。
Color tintedTextColor(Color base) =>
    Color.lerp(base.withValues(alpha: 1), const Color(0xFF000000), .58)!;
