import 'dart:async';

import 'package:flutter/material.dart';

import '../../../timetable_theme.dart';
import 'schedule_color_option.dart';

class CourseScheduleSettingsSnapshot {
  const CourseScheduleSettingsSnapshot({
    required this.courseCount,
    required this.semesterStartText,
    required this.reminderEnabled,
    required this.reminderAdvanceMinutes,
    required this.reminderBusy,
    required this.scheduledReminderCount,
    required this.reminderSummary,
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
  final String reminderSummary;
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

class CourseScheduleSettingsScreen extends StatefulWidget {
  const CourseScheduleSettingsScreen({
    super.key,
    required this.initialSnapshot,
    required this.callbacks,
    this.scaffoldBackgroundColor,
    this.readDisplayColor,
    this.refreshCoursesSubtitle = '获取最新课程',
    this.homeWidgetsSubtitle = '课表、样式与尺寸',
    this.displayHeader,
  });

  final CourseScheduleSettingsSnapshot initialSnapshot;
  final CourseScheduleSettingsCallbacks callbacks;
  final Color? scaffoldBackgroundColor;
  final ScheduleColorOption? Function(BuildContext context,
      {required bool forText})? readDisplayColor;
  final String refreshCoursesSubtitle;
  final String homeWidgetsSubtitle;

  /// 插在“课表显示”分组最前面的宿主专属设置（如独立 App 的界面主色）。
  final Widget? displayHeader;

  @override
  State<CourseScheduleSettingsScreen> createState() =>
      _CourseScheduleSettingsScreenState();
}

class _CourseScheduleSettingsScreenState
    extends State<CourseScheduleSettingsScreen> {
  late CourseScheduleSettingsSnapshot _snapshot;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _snapshot = widget.initialSnapshot;
  }

  Future<void> _refreshSnapshot() async {
    if (_busy) return;
    if (mounted) setState(() => _busy = true);
    try {
      final next = await widget.callbacks.reloadSnapshot();
      if (!mounted) return;
      setState(() => _snapshot = next);
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('设置状态已重新读取')),
      );
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('读取设置状态失败：$error')),
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _runAndRefresh(Future<void> Function() action) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await action();
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('操作失败，请重试')),
        );
      }
    } finally {
      try {
        final next = await widget.callbacks.reloadSnapshot();
        if (mounted) setState(() => _snapshot = next);
      } catch (error) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('读取设置状态失败：$error')),
          );
        }
      }
      if (mounted) setState(() => _busy = false);
    }
  }

  ScheduleColorOption _displayColor(
    BuildContext context, {
    required bool forText,
  }) =>
      widget.readDisplayColor?.call(context, forText: forText) ??
      (forText ? _snapshot.scheduleTextColor : _snapshot.scheduleCourseColor);

  Future<void> _pickDisplayColor({required bool forText}) async {
    final sheetTheme =
        TimetableColors.of(context).withAccent(Theme.of(context));
    final selected = await showModalBottomSheet<ScheduleColorOption>(
      context: context,
      showDragHandle: true,
      builder: (context) {
        final currentColor = _displayColor(context, forText: forText);
        return Theme(
          data: sheetTheme,
          child: SafeArea(
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: Text(
                        forText ? '课表文字颜色' : '课程块颜色',
                        style: const TextStyle(
                          fontSize: 18,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ),
                  ),
                  for (final option in ScheduleColorOption.values)
                    ListTile(
                      leading: option.color == null
                          ? const Icon(Icons.palette_outlined)
                          : Container(
                              width: 24,
                              height: 24,
                              decoration: BoxDecoration(
                                color: option.color,
                                shape: BoxShape.circle,
                                border: Border.all(
                                  color: Theme.of(context).colorScheme.outline,
                                ),
                              ),
                            ),
                      title: Text(option == ScheduleColorOption.theme
                          ? (forText ? '默认（跟随主题）' : '默认（按课程配色）')
                          : option.label),
                      trailing: option == currentColor
                          ? const Icon(Icons.check)
                          : null,
                      onTap: () => Navigator.of(context).pop(option),
                    ),
                ],
              ),
            ),
          ),
        );
      },
    );
    if (!mounted || selected == null) return;
    await _runAndRefresh(() => forText
        ? widget.callbacks.updateScheduleTextColor(selected)
        : widget.callbacks.updateScheduleCourseColor(selected));
  }

  Future<void> _pickReminderMinutes() async {
    final sheetTheme =
        TimetableColors.of(context).withAccent(Theme.of(context));
    final selected = await showModalBottomSheet<int>(
      context: context,
      showDragHandle: true,
      builder: (context) => Theme(
        data: sheetTheme,
        child: SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Padding(
                padding: EdgeInsets.fromLTRB(20, 0, 20, 8),
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: Text(
                    '提醒时间',
                    style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800),
                  ),
                ),
              ),
              for (final minutes in const [5, 10, 15, 20, 30])
                ListTile(
                  title: Text('提前 $minutes 分钟'),
                  trailing: minutes == _snapshot.reminderAdvanceMinutes
                      ? const Icon(Icons.check)
                      : null,
                  onTap: () => Navigator.of(context).pop(minutes),
                ),
            ],
          ),
        ),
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

    return Theme(
      data: colors.withAccent(baseTheme),
      child: Scaffold(
        backgroundColor: pageBackground,
        appBar: AppBar(
          title: const Text('课表设置'),
          backgroundColor: pageBackground,
          foregroundColor: baseTheme.colorScheme.onSurface,
          surfaceTintColor: Colors.transparent,
          elevation: 0,
          scrolledUnderElevation: 0,
          actions: [
            IconButton(
              tooltip: '刷新状态',
              onPressed: _busy ? null : _refreshSnapshot,
              icon: _busy
                  ? const SizedBox(
                      width: 20,
                      height: 20,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.refresh_outlined),
            ),
          ],
        ),
        body: Align(
          alignment: Alignment.topCenter,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 840),
            child: ListView(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 28),
              physics: const BouncingScrollPhysics(),
              children: [
                _CourseSettingsHeaderCard(
                  snapshot: _snapshot,
                  showBackgroundStatus: keepAlive != null,
                ),
                const SizedBox(height: 18),
                _CourseSettingsSection(
                  title: '课表数据',
                  children: [
                    if (widget.callbacks.refreshCourses
                        case final refreshCourses?)
                      _CourseSettingsTile(
                        icon: Icons.cloud_download_outlined,
                        title: '从教务刷新课表',
                        subtitle: widget.refreshCoursesSubtitle,
                        onTap: () => _runAndRefresh(refreshCourses),
                      ),
                    _CourseSettingsTile(
                      icon: Icons.collections_bookmark_outlined,
                      title: '课表存档',
                      subtitle: '保存、切换、导入本地课表存档',
                      onTap: () => _runAndRefresh(widget.callbacks.openArchive),
                    ),
                    _CourseSettingsTile(
                      icon: Icons.event_outlined,
                      title: '设置开学第一周',
                      subtitle: _snapshot.semesterStartText,
                      onTap: () =>
                          _runAndRefresh(widget.callbacks.pickSemesterStart),
                    ),
                    if (widget.callbacks.scanToWeb case final scanToWeb?)
                      _CourseSettingsTile(
                        icon: Icons.qr_code_scanner_outlined,
                        title: '扫码同步到网页',
                        subtitle: '扫描电脑网页上的二维码，同步课表、成绩、二课、体测',
                        onTap: () => _runAndRefresh(scanToWeb),
                      ),
                    _CourseSettingsTile(
                      icon: Icons.ios_share_outlined,
                      title: '分享本周课表',
                      subtitle: '生成文字版课表并分享',
                      onTap: () =>
                          _runAndRefresh(widget.callbacks.shareSchedule),
                    ),
                  ],
                ),
                _CourseSettingsSection(
                  title: '课程提醒',
                  children: [
                    SwitchListTile(
                      secondary: Icon(
                        _snapshot.reminderEnabled
                            ? Icons.notifications_active_outlined
                            : Icons.notifications_none_outlined,
                        color: _snapshot.reminderEnabled
                            ? TimetableColors.of(context).primary
                            : TimetableColors.of(context).textSecondary,
                      ),
                      title: const Text('课程提醒'),
                      subtitle: Text(
                        _snapshot.reminderEnabled
                            ? _snapshot.reminderSummary
                            : '已关闭课程提醒',
                      ),
                      value: _snapshot.reminderEnabled,
                      onChanged: _snapshot.reminderBusy
                          ? null
                          : (value) => _runAndRefresh(
                                () => widget.callbacks.toggleReminder(value),
                              ),
                    ),
                    _CourseSettingsTile(
                      icon: Icons.timer_outlined,
                      title: '提醒时间',
                      subtitle: '提前 ${_snapshot.reminderAdvanceMinutes} 分钟',
                      enabled: !_snapshot.reminderBusy,
                      onTap: _pickReminderMinutes,
                    ),
                    if (keepAlive != null)
                      _CourseSettingsTile(
                        icon: _snapshot.backgroundKeepAliveReady
                            ? Icons.verified_user_outlined
                            : Icons.battery_alert_outlined,
                        title: '后台保活授权',
                        subtitle: _snapshot.backgroundKeepAliveSubtitle,
                        enabled: _snapshot.backgroundKeepAliveSupported &&
                            !_snapshot.backgroundKeepAliveBusy,
                        onTap: () => _runAndRefresh(keepAlive),
                      ),
                  ],
                ),
                _CourseSettingsSection(
                  title: '课表显示',
                  children: [
                    if (widget.displayHeader != null) widget.displayHeader!,
                    _CourseDisplaySliderTile(
                      title: '课表字体大小',
                      value: _snapshot.scheduleFontScale,
                      min: 0.8,
                      max: 1.5,
                      divisions: 14,
                      valueLabel: _snapshot.scheduleFontScale == 1
                          ? '100%（默认）'
                          : '${(_snapshot.scheduleFontScale * 100).round()}%',
                      enabled: !_busy,
                      onChanged: (value) => setState(() {
                        _snapshot = _copySnapshot(scheduleFontScale: value);
                      }),
                      onChangeEnd: (value) => _runAndRefresh(
                        () => widget.callbacks.updateScheduleFontScale(value),
                      ),
                    ),
                    _CourseSettingsTile(
                      icon: Icons.format_color_text,
                      title: '课表文字颜色',
                      subtitle: textColor == ScheduleColorOption.theme
                          ? '默认，跟随当前主题'
                          : textColor.label,
                      enabled: !_busy,
                      onTap: () => _pickDisplayColor(forText: true),
                    ),
                    _CourseSettingsTile(
                      icon: Icons.palette_outlined,
                      title: '课程块颜色',
                      subtitle: courseColor == ScheduleColorOption.theme
                          ? '默认，按课程配色'
                          : '${courseColor.label}，统一用于本周课程',
                      enabled: !_busy,
                      onTap: () => _pickDisplayColor(forText: false),
                    ),
                    _CourseDisplaySliderTile(
                      title: '课程块透明度',
                      value: _snapshot.scheduleCardOpacity,
                      min: 0.1,
                      max: 1,
                      divisions: 18,
                      valueLabel:
                          '${(_snapshot.scheduleCardOpacity * 100).round()}%',
                      onChanged: (value) {
                        setState(() {
                          _snapshot = _copySnapshot(
                            scheduleCardOpacity: value,
                          );
                        });
                        unawaited(
                            widget.callbacks.updateScheduleOpacity(value));
                      },
                    ),
                    _CourseDisplaySliderTile(
                      title: '每节课高度',
                      value: _snapshot.scheduleSlotHeight,
                      min: _snapshot.minimumSlotHeight,
                      max: _snapshot.maximumSlotHeight,
                      divisions: (_snapshot.maximumSlotHeight -
                              _snapshot.minimumSlotHeight)
                          .round(),
                      valueLabel: '${_snapshot.scheduleSlotHeight.round()} dp',
                      onChanged: (value) {
                        setState(() {
                          _snapshot = _copySnapshot(scheduleSlotHeight: value);
                        });
                        unawaited(
                          widget.callbacks.updateScheduleSlotHeight(value),
                        );
                      },
                    ),
                    _CourseSettingsTile(
                      icon: Icons.restart_alt_outlined,
                      title: '恢复课表显示默认值',
                      subtitle: '重置字号、颜色、课程块透明度和每节课高度',
                      enabled: !_busy,
                      onTap: () => _runAndRefresh(
                        widget.callbacks.resetScheduleDisplay,
                      ),
                    ),
                  ],
                ),
                if (widget.callbacks.openHomeWidgets
                    case final openHomeWidgets?)
                  _CourseSettingsSection(
                    title: '桌面小组件',
                    children: [
                      _CourseSettingsTile(
                        icon: Icons.widgets_outlined,
                        title: '管理桌面小组件',
                        subtitle: widget.homeWidgetsSubtitle,
                        onTap: () => _runAndRefresh(openHomeWidgets),
                      ),
                    ],
                  ),
                _CourseSettingsSection(
                  title: '高级维护',
                  children: [
                    _CourseSettingsTile(
                      icon: Icons.refresh_outlined,
                      title: '重新读取设置状态',
                      subtitle: '检查本地设置、提醒和后台权限状态',
                      onTap: _refreshSnapshot,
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
      reminderSummary: _snapshot.reminderSummary,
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

class _CourseSettingsHeaderCard extends StatelessWidget {
  const _CourseSettingsHeaderCard({
    required this.snapshot,
    required this.showBackgroundStatus,
  });

  final CourseScheduleSettingsSnapshot snapshot;
  final bool showBackgroundStatus;

  @override
  Widget build(BuildContext context) {
    final tokens = TimetableColors.of(context);
    final shape = TimetableShape.of(context);
    final primary = tokens.primary;
    return TimetableSurface(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: primary.withValues(alpha: tokens.isDark ? 0.16 : 0.08),
        borderRadius: BorderRadius.circular(shape.lg),
        border: Border.all(color: primary.withValues(alpha: 0.18)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '课表管理与显示',
            style: TextStyle(
              color: primary,
              fontWeight: FontWeight.w800,
              fontSize: 18,
            ),
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              _StatusChip(label: '当前 ${snapshot.courseCount} 门课程'),
              _StatusChip(
                label: snapshot.reminderEnabled ? '课程提醒 已开启' : '课程提醒 未开启',
              ),
              if (showBackgroundStatus)
                _StatusChip(
                  label: snapshot.backgroundKeepAliveReady
                      ? '后台权限 已授权'
                      : '后台权限 待检查',
                ),
            ],
          ),
        ],
      ),
    );
  }
}

class _StatusChip extends StatelessWidget {
  const _StatusChip({required this.label});

  final String label;

  @override
  Widget build(BuildContext context) {
    final tokens = TimetableColors.of(context);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
      decoration: BoxDecoration(
        color: tokens.card,
        borderRadius: BorderRadius.circular(TimetableShape.of(context).md),
      ),
      child: Text(
        label,
        style: TextStyle(fontSize: 13, color: tokens.textPrimary),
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
      padding: const EdgeInsets.only(bottom: 18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 0, 4, 8),
            child: Text(
              title,
              style: TextStyle(
                fontSize: 15,
                fontWeight: FontWeight.w800,
                color: tokens.textPrimary,
              ),
            ),
          ),
          TimetableSurface(
            decoration: BoxDecoration(
              color: tokens.card,
              borderRadius:
                  BorderRadius.circular(TimetableShape.of(context).lg),
              border: Border.all(
                color: tokens.cardBorder,
              ),
            ),
            child: Column(children: children),
          ),
        ],
      ),
    );
  }
}

class _CourseSettingsTile extends StatelessWidget {
  const _CourseSettingsTile({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.onTap,
    this.enabled = true,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final VoidCallback onTap;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    return ListTile(
      enabled: enabled,
      leading: Icon(icon),
      title: Text(title),
      subtitle: Text(subtitle),
      trailing: const Icon(Icons.chevron_right),
      onTap: enabled ? onTap : null,
    );
  }
}

class _CourseDisplaySliderTile extends StatelessWidget {
  const _CourseDisplaySliderTile({
    required this.title,
    required this.value,
    required this.min,
    required this.max,
    required this.divisions,
    required this.valueLabel,
    required this.onChanged,
    this.onChangeEnd,
    this.enabled = true,
  });

  final String title;
  final double value;
  final double min;
  final double max;
  final int divisions;
  final String valueLabel;
  final ValueChanged<double> onChanged;
  final ValueChanged<double>? onChangeEnd;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
      child: Column(
        children: [
          Row(
            children: [
              Expanded(
                child: Text(title,
                    style: const TextStyle(fontWeight: FontWeight.w600)),
              ),
              Text(valueLabel),
            ],
          ),
          Slider(
            value: value,
            min: min,
            max: max,
            divisions: divisions,
            label: valueLabel,
            onChanged: enabled ? onChanged : null,
            onChangeEnd: enabled ? onChangeEnd : null,
          ),
        ],
      ),
    );
  }
}
