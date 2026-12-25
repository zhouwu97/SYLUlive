import 'package:flutter/material.dart';

import '../../../timetable_theme.dart';
import '../../core/schedule_periods.dart';
import '../../theme/app_haptics.dart';
import '../week_header.dart';
import '../week_view.dart';
import 'schedule_color_option.dart';

class CourseScheduleSettingsSnapshot {
  const CourseScheduleSettingsSnapshot({
    required this.courseCount,
    required this.semesterStartText,
    required this.reminderEnabled,
    required this.reminderAdvanceMinutes,
    required this.reminderBusy,
    required this.scheduledReminderCount,
    required this.backgroundKeepAliveSubtitle,
    required this.backgroundKeepAliveReady,
    required this.backgroundKeepAliveSupported,
    required this.backgroundKeepAliveBusy,
    required this.scheduleCardOpacity,
    required this.scheduleSlotHeight,
    required this.defaultSlotHeight,
    this.scheduleFontScale = 1,
    this.scheduleTextColor = ScheduleColorOption.theme,
    this.scheduleCourseColor = ScheduleColorOption.theme,
    this.minimumSlotHeight = 55,
    this.maximumSlotHeight = 120,
  });

  final int courseCount;
  final String semesterStartText;
  final bool reminderEnabled;
  final int reminderAdvanceMinutes;
  final bool reminderBusy;
  final int scheduledReminderCount;
  final String backgroundKeepAliveSubtitle;
  final bool backgroundKeepAliveReady;
  final bool backgroundKeepAliveSupported;
  final bool backgroundKeepAliveBusy;
  final double scheduleCardOpacity;
  final double scheduleSlotHeight;
  final double defaultSlotHeight;
  final double scheduleFontScale;
  final ScheduleColorOption scheduleTextColor;
  final ScheduleColorOption scheduleCourseColor;
  final double minimumSlotHeight;
  final double maximumSlotHeight;
}

class CourseScheduleSettingsCallbacks {
  const CourseScheduleSettingsCallbacks({
    required this.reloadSnapshot,
    this.refreshCourses,
    required this.openArchive,
    required this.pickSemesterStart,
    required this.shareSchedule,
    required this.toggleReminder,
    required this.changeReminderAdvanceMinutes,
    this.requestBackgroundKeepAlive,
    this.openHomeWidgets,
    required this.updateScheduleOpacity,
    required this.updateScheduleSlotHeight,
    required this.updateScheduleFontScale,
    required this.updateScheduleTextColor,
    required this.updateScheduleCourseColor,
    required this.resetScheduleDisplay,
    this.scanToWeb,
  });

  final Future<CourseScheduleSettingsSnapshot> Function() reloadSnapshot;
  final Future<void> Function()? refreshCourses;
  final Future<void> Function() openArchive;
  final Future<void> Function() pickSemesterStart;
  final Future<void> Function() shareSchedule;
  final Future<void> Function(bool enabled) toggleReminder;
  final Future<void> Function(int minutes) changeReminderAdvanceMinutes;
  final Future<void> Function()? requestBackgroundKeepAlive;
  final Future<void> Function()? openHomeWidgets;
  final Future<void> Function(double value) updateScheduleOpacity;
  final Future<void> Function(double value) updateScheduleSlotHeight;
  final Future<void> Function(double value) updateScheduleFontScale;
  final Future<void> Function(ScheduleColorOption value)
      updateScheduleTextColor;
  final Future<void> Function(ScheduleColorOption value)
      updateScheduleCourseColor;
  final Future<void> Function() resetScheduleDisplay;

  /// 宿主支持加密同步到网页时提供此入口。
  final Future<void> Function()? scanToWeb;
}

/// 课表设置每一行的图标，由宿主决定画法。
enum TimetableSettingsIcon {
  sync(Icons.cloud_download_outlined),
  archive(Icons.collections_bookmark_outlined),
  semester(Icons.event_outlined),
  scan(Icons.qr_code_scanner_outlined),
  share(Icons.ios_share_outlined),
  notify(Icons.notifications_none_outlined),
  timer(Icons.timer_outlined),
  battery(Icons.battery_charging_full_outlined),
  fontsize(Icons.format_size),
  textcolor(Icons.format_color_text),
  swatch(Icons.palette_outlined),
  opacity(Icons.opacity),
  height(Icons.height),
  reset(Icons.restart_alt_outlined),
  widget(Icons.widgets_outlined),
  reload(Icons.refresh_outlined);

  const TimetableSettingsIcon(this.fallback);
  final IconData fallback;
}

class CourseScheduleSettingsScreen extends StatefulWidget {
  const CourseScheduleSettingsScreen({
    super.key,
    required this.initialSnapshot,
    required this.callbacks,
    this.scaffoldBackgroundColor,
    this.readDisplayColor,
    this.syncSettings,
    this.refreshCoursesSubtitle = '获取最新课程',
    this.displayHeader,
    this.iconBuilder,
    this.switchBuilder,
    this.wrapAppBar,
  });

  final CourseScheduleSettingsSnapshot initialSnapshot;
  final CourseScheduleSettingsCallbacks callbacks;
  final Color? scaffoldBackgroundColor;
  final ScheduleColorOption? Function(BuildContext context,
      {required bool forText})? readDisplayColor;
  final Widget? syncSettings;
  final String refreshCoursesSubtitle;

  /// 插在“显示”分组最前面的宿主专属设置（如独立 App 的界面主色）。
  final Widget? displayHeader;

  /// 宿主自己的图标；不提供时用默认线性图标。
  final Widget Function(TimetableSettingsIcon icon)? iconBuilder;

  /// 宿主自己的开关；不提供时用系统开关。
  final Widget Function(bool value, ValueChanged<bool>? onChanged)?
      switchBuilder;

  /// 宿主统一的顶栏外壳。
  final PreferredSizeWidget Function(PreferredSizeWidget appBar)? wrapAppBar;

  @override
  State<CourseScheduleSettingsScreen> createState() =>
      _CourseScheduleSettingsScreenState();
}

class _CourseScheduleSettingsScreenState
    extends State<CourseScheduleSettingsScreen> {
  late CourseScheduleSettingsSnapshot _snapshot;
  bool _busy = false;

  static String _percent(double value) => '${(value * 100).round()}%';

  Widget _switch(bool value, ValueChanged<bool>? onChanged) =>
      widget.switchBuilder?.call(value, onChanged) ??
      Switch(value: value, onChanged: AppHaptics.ticked(onChanged));

  Widget _icon(TimetableSettingsIcon icon) =>
      widget.iconBuilder?.call(icon) ?? _DefaultIcon(icon);

  /// 切换后立刻显示的提醒开关状态，操作结束以实际结果为准。
  bool? _pendingReminder;
  late final AppLifecycleListener _lifecycle;

  @override
  void initState() {
    super.initState();
    _snapshot = widget.initialSnapshot;
    // 从系统授权页回来时，权限状态要自己更新。
    _lifecycle = AppLifecycleListener(onResume: () {
      if (!_busy) _reload();
    });
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    super.dispose();
  }

  void _showMessage(String text) => ScaffoldMessenger.of(context)
      .showSnackBar(SnackBar(content: Text(text)));

  Future<void> _reload() async {
    try {
      final next = await widget.callbacks.reloadSnapshot();
      if (mounted) setState(() => _snapshot = next);
    } catch (_) {
      if (mounted) _showMessage('没能读取最新设置，请重试');
    }
  }

  Future<void> _runAndRefresh(Future<void> Function() action) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await action();
    } catch (_) {
      if (mounted) _showMessage('操作失败，请重试');
    }
    await _reload();
    if (mounted) setState(() => _busy = false);
  }

  Future<void> _toggleReminder(bool value) async {
    if (_busy) return;
    _pendingReminder = value;
    await _runAndRefresh(() => widget.callbacks.toggleReminder(value));
    if (mounted) setState(() => _pendingReminder = null);
  }

  /// 滑条松手后保存。不占用 [_busy]，连着调几项都能存上。
  Future<void> _saveDisplay(Future<void> Function() save) async {
    try {
      await save();
    } catch (_) {
      if (!mounted) return;
      _showMessage('没有保存成功，请重试');
      await _reload();
    }
  }

  ScheduleColorOption _displayColor(
    BuildContext context, {
    required bool forText,
  }) =>
      widget.readDisplayColor?.call(context, forText: forText) ??
      (forText ? _snapshot.scheduleTextColor : _snapshot.scheduleCourseColor);

  Future<void> _pickDisplayColor({required bool forText}) async {
    final selected = await showTimetableSheet<ScheduleColorOption>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (context) {
        final currentColor = _displayColor(context, forText: forText);
        final tokens = TimetableColors.of(context);
        return _OptionSheet(
          title: forText ? '文字颜色' : '课程块颜色',
          children: [
            for (final option in ScheduleColorOption.values)
              _OptionRow(
                leading: option.color == null
                    ? Icon(Icons.palette_rounded,
                        size: 24, color: tokens.textSecondary)
                    : Container(
                        width: 24,
                        height: 24,
                        decoration: BoxDecoration(
                          color: option.color,
                          shape: BoxShape.circle,
                          border: Border.all(color: tokens.outline),
                        ),
                      ),
                label: option == ScheduleColorOption.theme
                    ? (forText ? '跟随主题' : '按课程配色')
                    : option.label,
                selected: option == currentColor,
                onTap: () => Navigator.of(context).pop(option),
              ),
          ],
        );
      },
    );
    if (!mounted || selected == null) return;
    await _runAndRefresh(() => forText
        ? widget.callbacks.updateScheduleTextColor(selected)
        : widget.callbacks.updateScheduleCourseColor(selected));
  }

  Future<void> _pickReminderMinutes() async {
    final selected = await showTimetableSheet<int>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (context) => _OptionSheet(
        title: '提醒时间',
        children: [
          for (final minutes in const [5, 10, 15, 20, 30])
            _OptionRow(
              label: '提前 $minutes 分钟',
              selected: minutes == _snapshot.reminderAdvanceMinutes,
              onTap: () => Navigator.of(context).pop(minutes),
            ),
        ],
      ),
    );
    if (mounted && selected != null) {
      await _runAndRefresh(
        () => widget.callbacks.changeReminderAdvanceMinutes(selected),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final baseTheme = Theme.of(context);
    final colors = TimetableColors.of(context);
    final pageBackground = widget.scaffoldBackgroundColor ?? colors.background;
    final textColor = _displayColor(context, forText: true);
    final courseColor = _displayColor(context, forText: false);
    final keepAlive = widget.callbacks.requestBackgroundKeepAlive;

    final appBar = AppBar(
      title: const Text('课表设置'),
      backgroundColor: pageBackground,
      foregroundColor: baseTheme.colorScheme.onSurface,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      scrolledUnderElevation: 0,
    );

    return Theme(
      data: colors.withAccent(baseTheme),
      child: Scaffold(
        backgroundColor: pageBackground,
        appBar: widget.wrapAppBar?.call(appBar) ?? appBar,
        body: Align(
          alignment: Alignment.topCenter,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 840),
            child: ListView(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 28),
              physics: const BouncingScrollPhysics(),
              children: [
                _CourseSettingsSection(
                  title: '课表数据',
                  children: [
                    if (widget.syncSettings case final settings?) settings,
                    if (widget.callbacks.refreshCourses
                        case final refreshCourses?)
                      _CourseSettingsTile(
                        icon: _icon(TimetableSettingsIcon.sync),
                        title: '从教务刷新课表',
                        subtitle: widget.refreshCoursesSubtitle,
                        onTap: () => _runAndRefresh(refreshCourses),
                      ),
                    _CourseSettingsTile(
                      icon: _icon(TimetableSettingsIcon.semester),
                      title: '开学第一周',
                      value: _snapshot.semesterStartText,
                      onTap: () =>
                          _runAndRefresh(widget.callbacks.pickSemesterStart),
                    ),
                    _CourseSettingsTile(
                      icon: _icon(TimetableSettingsIcon.archive),
                      title: '课表存档',
                      value: '当前 ${_snapshot.courseCount} 门课',
                      onTap: () => _runAndRefresh(widget.callbacks.openArchive),
                    ),
                  ],
                ),
                _CourseSettingsSection(
                  title: '提醒',
                  children: [
                    _CourseSettingsTile(
                      icon: _icon(TimetableSettingsIcon.notify),
                      title: '课程提醒',
                      subtitle: _snapshot.reminderEnabled
                          ? '已安排 ${_snapshot.scheduledReminderCount} 个提醒'
                          : '上课前发一条静音通知',
                      trailing: _switch(
                        _pendingReminder ?? _snapshot.reminderEnabled,
                        _snapshot.reminderBusy ? null : _toggleReminder,
                      ),
                    ),
                    _CourseSettingsTile(
                      icon: _icon(TimetableSettingsIcon.timer),
                      title: '提醒时间',
                      value: '提前 ${_snapshot.reminderAdvanceMinutes} 分钟',
                      enabled: !_snapshot.reminderBusy,
                      onTap: _pickReminderMinutes,
                    ),
                    // 没开提醒或系统不需要授权时，不拿权限打扰人。
                    if (keepAlive != null &&
                        _snapshot.reminderEnabled &&
                        _snapshot.backgroundKeepAliveSupported)
                      _CourseSettingsTile(
                        icon: _icon(TimetableSettingsIcon.battery),
                        title: '准时提醒权限',
                        subtitle: _snapshot.backgroundKeepAliveReady
                            ? null
                            : _snapshot.backgroundKeepAliveSubtitle,
                        value: _snapshot.backgroundKeepAliveReady
                            ? '已开启'
                            : '去开启',
                        valueColor: _snapshot.backgroundKeepAliveReady
                            ? null
                            : colors.warning,
                        enabled: !_snapshot.backgroundKeepAliveBusy,
                        onTap: () => _runAndRefresh(keepAlive),
                      ),
                  ],
                ),
                _CourseSettingsSection(
                  title: '显示',
                  children: [
                    if (widget.displayHeader != null) widget.displayHeader!,
                    _SchedulePreview(
                      slotHeight: _snapshot.scheduleSlotHeight,
                      fontScale: _snapshot.scheduleFontScale,
                      opacity: _snapshot.scheduleCardOpacity,
                      textColor: textColor.color,
                      courseColor: courseColor.color,
                    ),
                    _CourseDisplaySliderTile(
                      icon: _icon(TimetableSettingsIcon.fontsize),
                      title: '字体大小',
                      value: _snapshot.scheduleFontScale,
                      min: 0.8,
                      max: 1.5,
                      divisions: 14,
                      format: _percent,
                      onChanged: (value) => setState(() {
                        _snapshot = _copySnapshot(scheduleFontScale: value);
                      }),
                      onChangeEnd: (value) => _saveDisplay(
                        () => widget.callbacks.updateScheduleFontScale(value),
                      ),
                    ),
                    _CourseDisplaySliderTile(
                      icon: _icon(TimetableSettingsIcon.height),
                      title: '每节课高度',
                      value: _snapshot.scheduleSlotHeight,
                      min: _snapshot.minimumSlotHeight,
                      max: _snapshot.maximumSlotHeight,
                      divisions: (_snapshot.maximumSlotHeight -
                              _snapshot.minimumSlotHeight)
                          .round(),
                      format: (value) =>
                          _percent(value / _snapshot.defaultSlotHeight),
                      onChanged: (value) => setState(() {
                        _snapshot = _copySnapshot(scheduleSlotHeight: value);
                      }),
                      onChangeEnd: (value) => _saveDisplay(
                        () => widget.callbacks.updateScheduleSlotHeight(value),
                      ),
                    ),
                    _CourseDisplaySliderTile(
                      icon: _icon(TimetableSettingsIcon.opacity),
                      title: '课程块不透明度',
                      value: _snapshot.scheduleCardOpacity,
                      min: 0.1,
                      max: 1,
                      divisions: 18,
                      format: _percent,
                      onChanged: (value) => setState(() {
                        _snapshot = _copySnapshot(scheduleCardOpacity: value);
                      }),
                      onChangeEnd: (value) => _saveDisplay(
                        () => widget.callbacks.updateScheduleOpacity(value),
                      ),
                    ),
                    _CourseSettingsTile(
                      icon: _icon(TimetableSettingsIcon.swatch),
                      title: '课程块颜色',
                      value: courseColor == ScheduleColorOption.theme
                          ? '按课程配色'
                          : courseColor.label,
                      valueSwatch: courseColor.color,
                      onTap: () => _pickDisplayColor(forText: false),
                    ),
                    _CourseSettingsTile(
                      icon: _icon(TimetableSettingsIcon.textcolor),
                      title: '文字颜色',
                      value: textColor == ScheduleColorOption.theme
                          ? '跟随主题'
                          : textColor.label,
                      valueSwatch: textColor.color,
                      onTap: () => _pickDisplayColor(forText: true),
                    ),
                    _CourseSettingsTile(
                      icon: _icon(TimetableSettingsIcon.reset),
                      title: '恢复默认显示',
                      showChevron: false,
                      onTap: () => _runAndRefresh(
                        widget.callbacks.resetScheduleDisplay,
                      ),
                    ),
                  ],
                ),
                _CourseSettingsSection(
                  title: '更多',
                  children: [
                    if (widget.callbacks.openHomeWidgets
                        case final openHomeWidgets?)
                      _CourseSettingsTile(
                        icon: _icon(TimetableSettingsIcon.widget),
                        title: '桌面小组件',
                        onTap: () => _runAndRefresh(openHomeWidgets),
                      ),
                    if (widget.callbacks.scanToWeb case final scanToWeb?)
                      _CourseSettingsTile(
                        icon: _icon(TimetableSettingsIcon.scan),
                        title: '扫码同步到网页',
                        subtitle: '同步课表、成绩、二课和体测',
                        onTap: () => _runAndRefresh(scanToWeb),
                      ),
                    _CourseSettingsTile(
                      icon: _icon(TimetableSettingsIcon.share),
                      title: '分享本周课表',
                      value: '文字版',
                      onTap: () =>
                          _runAndRefresh(widget.callbacks.shareSchedule),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  CourseScheduleSettingsSnapshot _copySnapshot({
    double? scheduleCardOpacity,
    double? scheduleSlotHeight,
    double? scheduleFontScale,
  }) {
    return CourseScheduleSettingsSnapshot(
      courseCount: _snapshot.courseCount,
      semesterStartText: _snapshot.semesterStartText,
      reminderEnabled: _snapshot.reminderEnabled,
      reminderAdvanceMinutes: _snapshot.reminderAdvanceMinutes,
      reminderBusy: _snapshot.reminderBusy,
      scheduledReminderCount: _snapshot.scheduledReminderCount,
      backgroundKeepAliveSubtitle: _snapshot.backgroundKeepAliveSubtitle,
      backgroundKeepAliveReady: _snapshot.backgroundKeepAliveReady,
      backgroundKeepAliveSupported: _snapshot.backgroundKeepAliveSupported,
      backgroundKeepAliveBusy: _snapshot.backgroundKeepAliveBusy,
      scheduleCardOpacity: scheduleCardOpacity ?? _snapshot.scheduleCardOpacity,
      scheduleSlotHeight: scheduleSlotHeight ?? _snapshot.scheduleSlotHeight,
      scheduleFontScale: scheduleFontScale ?? _snapshot.scheduleFontScale,
      scheduleTextColor: _snapshot.scheduleTextColor,
      scheduleCourseColor: _snapshot.scheduleCourseColor,
      defaultSlotHeight: _snapshot.defaultSlotHeight,
      minimumSlotHeight: _snapshot.minimumSlotHeight,
      maximumSlotHeight: _snapshot.maximumSlotHeight,
    );
  }
}

class _CourseSettingsSection extends StatelessWidget {
  const _CourseSettingsSection({
    required this.title,
    required this.children,
  });

  final String title;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final tokens = TimetableColors.of(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 7),
            child: Text(
              title,
              style: TextStyle(fontSize: 13, color: tokens.textSecondary),
            ),
          ),
          TimetableSurface(
            decoration: BoxDecoration(
              color: tokens.card,
              borderRadius:
                  BorderRadius.circular(TimetableShape.of(context).lg),
            ),
            child: Material(
              type: MaterialType.transparency,
              clipBehavior: Clip.antiAlias,
              borderRadius:
                  BorderRadius.circular(TimetableShape.of(context).lg),
              child: Column(
                children: [
                  for (final (index, child) in children.indexed) ...[
                    if (index > 0)
                      Divider(
                        height: 1,
                        thickness: .5,
                        // 预览占满整行，下面的线也通到头。
                        indent: children[index - 1] is _SchedulePreview
                            ? 0
                            : _titleInset,
                        color: tokens.divider,
                      ),
                    child,
                  ],
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// 图标右侧文字的起点：16 边距 + 30 图标 + 12 间隔。
const double _titleInset = 58;

/// 一行设置：图标、标题、可选说明，右侧是当前值加箭头，或自定义控件。
class _CourseSettingsTile extends StatelessWidget {
  const _CourseSettingsTile({
    required this.icon,
    required this.title,
    this.subtitle,
    this.value,
    this.valueColor,
    this.valueSwatch,
    this.onTap,
    this.trailing,
    this.enabled = true,
    this.showChevron = true,
  });

  final Widget icon;
  final String title;
  final String? subtitle;
  final String? value;
  final Color? valueColor;

  /// 当前值前面的小色点。
  final Color? valueSwatch;
  final VoidCallback? onTap;
  final Widget? trailing;
  final bool enabled;
  final bool showChevron;

  @override
  Widget build(BuildContext context) {
    final tokens = TimetableColors.of(context);
    return MergeSemantics(
      child: Semantics(
        button: onTap != null,
        enabled: enabled,
        child: InkWell(
          onTap: enabled ? onTap : null,
          child: Opacity(
            opacity: enabled ? 1 : .5,
            child: Container(
              constraints: const BoxConstraints(minHeight: 54),
              padding: const EdgeInsets.fromLTRB(16, 3, 12, 3),
              child: Row(
                children: [
                  SizedBox.square(dimension: 30, child: icon),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 6),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            title,
                            style: TextStyle(
                                fontSize: 16,
                                height: 1.35,
                                color: tokens.textPrimary),
                          ),
                          if (subtitle != null)
                            Text(
                              subtitle!,
                              style: TextStyle(
                                  fontSize: 13,
                                  height: 1.4,
                                  color: tokens.contentSecondary),
                            ),
                        ],
                      ),
                    ),
                  ),
                  if (valueSwatch != null) ...[
                    const SizedBox(width: 12),
                    Container(
                      width: 14,
                      height: 14,
                      decoration: BoxDecoration(
                        color: valueSwatch,
                        shape: BoxShape.circle,
                        border: Border.all(color: tokens.outline, width: .5),
                      ),
                    ),
                  ],
                  if (value != null) ...[
                    SizedBox(width: valueSwatch == null ? 12 : 6),
                    ConstrainedBox(
                      constraints: BoxConstraints(
                        maxWidth: MediaQuery.sizeOf(context).width * .42,
                      ),
                      child: Text(
                        value!,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                            fontSize: 15,
                            color: valueColor ?? tokens.contentSecondary),
                      ),
                    ),
                  ],
                  if (trailing != null) ...[
                    const SizedBox(width: 8),
                    trailing!,
                  ] else if (showChevron) ...[
                    const SizedBox(width: 3),
                    Icon(Icons.chevron_right_rounded,
                        size: 21, color: tokens.chevron),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _CourseDisplaySliderTile extends StatelessWidget {
  const _CourseDisplaySliderTile({
    required this.icon,
    required this.title,
    required this.value,
    required this.min,
    required this.max,
    required this.divisions,
    required this.format,
    required this.onChanged,
    required this.onChangeEnd,
  });

  static const double _thumbRadius = 11;

  final Widget icon;
  final String title;
  final double value;
  final double min;
  final double max;
  final int divisions;
  final String Function(double value) format;
  final ValueChanged<double> onChanged;
  final ValueChanged<double> onChangeEnd;

  @override
  Widget build(BuildContext context) {
    final tokens = TimetableColors.of(context);
    return Padding(
      padding: const EdgeInsets.only(top: 11, bottom: 5),
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Row(
              children: [
                SizedBox.square(dimension: 30, child: icon),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(title,
                      style: TextStyle(
                          fontSize: 16,
                          height: 1.35,
                          color: tokens.textPrimary)),
                ),
                const SizedBox(width: 12),
                Text(
                  format(value),
                  style: TextStyle(
                    fontSize: 15,
                    color: tokens.contentSecondary,
                    // 等宽数字，拖动时不左右跳。
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ],
            ),
          ),
          // 轨道两端各内缩一个圆钮半径，往外让出来后正好对齐标题和数值。
          Padding(
            padding: const EdgeInsets.only(
              left: _titleInset - _thumbRadius,
              right: 16 - _thumbRadius,
            ),
            child: SliderTheme(
              data: SliderTheme.of(context).copyWith(
                trackHeight: 4,
                activeTrackColor: tokens.primary,
                inactiveTrackColor: tokens.surfaceMuted,
                activeTickMarkColor: Colors.transparent,
                inactiveTickMarkColor: Colors.transparent,
                thumbColor: Colors.white,
                thumbShape: const RoundSliderThumbShape(
                    enabledThumbRadius: _thumbRadius, elevation: 3),
                overlayColor: Colors.transparent,
                overlayShape:
                    const RoundSliderOverlayShape(overlayRadius: _thumbRadius),
              ),
              child: SizedBox(
                height: 36,
                child: Slider(
                  value: value,
                  min: min,
                  max: max,
                  divisions: divisions,
                  semanticFormatterCallback: (value) =>
                      '$title ${format(value)}',
                  onChanged: onChanged,
                  onChangeEnd: onChangeEnd,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// 课表前两节的缩影，按真实大小画，拖滑条、换颜色时立刻看到效果。
class _SchedulePreview extends StatelessWidget {
  const _SchedulePreview({
    required this.slotHeight,
    required this.fontScale,
    required this.opacity,
    required this.textColor,
    required this.courseColor,
  });

  /// 高度固定，调「每节课高度」时下面的滑条不会跟着跑。
  static const double _height = 164;
  static const double _top = 10;

  static const _samples = [
    (day: 0, start: 0, span: 2, name: '高等数学', location: 'A-310', color: 0),
    (day: 1, start: 0, span: 1, name: '大学英语', location: 'B-204', color: 1),
    (day: 2, start: 1, span: 1, name: '体育', location: '体育馆', color: 4),
    (day: 3, start: 0, span: 2, name: '程序设计', location: 'C-105', color: 2),
    (day: 5, start: 0, span: 2, name: '大学物理', location: 'A-118', color: 5),
  ];

  final double slotHeight;
  final double fontScale;
  final double opacity;
  final Color? textColor;
  final Color? courseColor;

  @override
  Widget build(BuildContext context) {
    final tokens = TimetableColors.of(context);
    return Semantics(
      label: '课表预览',
      child: ExcludeSemantics(
        child: RepaintBoundary(
          child: ClipRect(
            child: SizedBox(
              height: _height,
              child: LayoutBuilder(builder: (context, constraints) {
                final column = (constraints.maxWidth - timeColumnWidth) / 7;
                return Stack(
                  children: [
                    for (var i = 0; _top + i * slotHeight < _height; i++) ...[
                      Positioned(
                        left: 0,
                        top: _top + i * slotHeight,
                        width: timeColumnWidth,
                        height: slotHeight,
                        child: Center(
                          child: Text(
                            '${i + 1}\n${scheduleSectionStarts[i]}\n${scheduleSectionEnds[i]}',
                            textAlign: TextAlign.center,
                            style: TextStyle(
                                fontSize: 11,
                                height: 1.3,
                                color: tokens.textSecondary),
                          ),
                        ),
                      ),
                      if (i > 0)
                        Positioned(
                          left: timeColumnWidth,
                          right: 0,
                          top: _top + i * slotHeight - .5,
                          height: .5,
                          child: ColoredBox(color: tokens.timetableGrid),
                        ),
                    ],
                    for (final sample in _samples)
                      Positioned(
                        left: timeColumnWidth + sample.day * column + 1.5,
                        width: column - 3,
                        top: _top + sample.start * slotHeight,
                        height: sample.span * slotHeight - 2,
                        child: _card(tokens, sample, column),
                      ),
                  ],
                );
              }),
            ),
          ),
        ),
      ),
    );
  }

  Widget _card(
    TimetableColors tokens,
    ({int day, int start, int span, String name, String location, int color})
        sample,
    double column,
  ) {
    final palette = tokens.coursePalette;
    final color = courseColor ?? palette[sample.color % palette.length];
    return TimetableCourseCard(
      columnWidth: column,
      height: sample.span * slotHeight - 2,
      name: sample.name,
      location: sample.location,
      color: color,
      opacity: opacity,
      textColor: textColor == null
          ? tokens.courseCardText
          : readableCourseText(tokens, textColor!, color, opacity),
      fontScale: fontScale,
    );
  }
}

class _DefaultIcon extends StatelessWidget {
  const _DefaultIcon(this.icon);

  final TimetableSettingsIcon icon;

  @override
  Widget build(BuildContext context) {
    final tokens = TimetableColors.of(context);
    return DecoratedBox(
      decoration: BoxDecoration(
        color: tokens.surfaceMuted,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Icon(icon.fallback, size: 19, color: tokens.textPrimary),
    );
  }
}

/// 底部单选面板：居中标题，下面一张卡里逐行列出选项。
class _OptionSheet extends StatelessWidget {
  const _OptionSheet({required this.title, required this.children});

  final String title;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final tokens = TimetableColors.of(context);
    return SafeArea(
      top: false,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            title,
            style: TextStyle(
              fontSize: 17,
              fontWeight: FontWeight.w600,
              color: tokens.textPrimary,
            ),
          ),
          Flexible(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(16),
              child: Material(
                color: tokens.card,
                borderRadius:
                    BorderRadius.circular(TimetableShape.of(context).lg),
                clipBehavior: Clip.antiAlias,
                child: Column(
                  children: [
                    for (final (index, child) in children.indexed) ...[
                      if (index > 0)
                        Divider(
                            height: 1,
                            thickness: .5,
                            indent: 18,
                            color: tokens.divider),
                      child,
                    ],
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _OptionRow extends StatelessWidget {
  const _OptionRow({
    required this.label,
    required this.selected,
    required this.onTap,
    this.leading,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;
  final Widget? leading;

  @override
  Widget build(BuildContext context) {
    final tokens = TimetableColors.of(context);
    return ListTile(
      selected: selected,
      contentPadding: const EdgeInsets.symmetric(horizontal: 18),
      minLeadingWidth: 24,
      leading: leading,
      title: Text(label),
      titleTextStyle: Theme.of(context).textTheme.bodyLarge?.copyWith(
          fontSize: 16,
          color: selected ? tokens.primary : tokens.textPrimary),
      trailing: selected
          ? Icon(Icons.check_rounded, size: 22, color: tokens.primary)
          : null,
      onTap: onTap,
    );
  }
}
