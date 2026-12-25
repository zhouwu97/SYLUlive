import 'package:flutter/material.dart';

import '../../../timetable_theme.dart';
import '../../core/schedule_periods.dart';
import '../../theme/app_haptics.dart';
import '../../theme/oklch.dart';
import '../week_header.dart';
import '../week_view.dart';
import 'schedule_color_option.dart';
import 'schedule_color_picker.dart';

part 'schedule_appearance_screen.dart';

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

/// 课表外观的一组取值，预览按它实时渲染。
typedef ScheduleAppearance = ({
  double fontScale,
  double slotHeight,
  double opacity,
  ScheduleColorOption textColor,
  ScheduleColorOption courseColor,
});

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
    this.wrapPage,
    this.previewBuilder,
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

  /// 宿主统一的页面外壳（背景、课表主题），用于从这里打开的下一级页面。
  final Widget Function(WidgetBuilder page)? wrapPage;

  /// 用宿主里真实的课表做外观预览；没有课时返回 null，改用示例课程。
  final Widget? Function(BuildContext context, ScheduleAppearance appearance)?
      previewBuilder;

  @override
  State<CourseScheduleSettingsScreen> createState() =>
      _CourseScheduleSettingsScreenState();
}

class _CourseScheduleSettingsScreenState
    extends State<CourseScheduleSettingsScreen> {
  late CourseScheduleSettingsSnapshot _snapshot;
  bool _busy = false;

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

  Future<void> _openAppearance() async {
    final settings = widget;
    final snapshot = _snapshot;
    Widget page(BuildContext context) => _ScheduleAppearanceScreen(
          settings: settings,
          initialSnapshot: snapshot,
        );
    await Navigator.of(context).push(MaterialPageRoute<void>(
      builder: (context) =>
          settings.wrapPage?.call(page) ?? Builder(builder: page),
    ));
    if (mounted) await _reload();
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
                    _CourseSettingsTile(
                      icon: _icon(TimetableSettingsIcon.swatch),
                      title: '课表外观',
                      subtitle: '颜色、字体大小和每节课高度',
                      onTap: _openAppearance,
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
                        indent: _titleInset,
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
                  if (value != null) ...[
                    const SizedBox(width: 12),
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
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final tokens = TimetableColors.of(context);
    return ListTile(
      selected: selected,
      contentPadding: const EdgeInsets.symmetric(horizontal: 18),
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
