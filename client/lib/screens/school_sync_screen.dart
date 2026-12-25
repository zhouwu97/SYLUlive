import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../services/school_sync.dart';
import '../services/course_reminder_service.dart';
import '../providers/course_schedule_provider.dart';
import '../theme/app_theme_tokens.dart';
import '../widgets/app_dialog.dart';
import '../widgets/motion/busy_label.dart';
import '../widgets/settings/settings_page_scaffold.dart';
import '../widgets/settings/settings_section.dart';
import '../widgets/settings/settings_switch.dart';
import '../widgets/settings/settings_tile.dart';

class SchoolSyncScreen extends StatelessWidget {
  const SchoolSyncScreen({super.key});
  static Future<void> open(BuildContext context) => Navigator.push(
      context, MaterialPageRoute(builder: (_) => const SchoolSyncScreen()));

  @override
  Widget build(BuildContext context) {
    final sync = context.watch<SchoolSync>();
    final sc = context.watch<CourseScheduleProvider>();
    final active = sync.ready && !sync.busy;
    if (sync.ready && sync.unread) {
      WidgetsBinding.instance.addPostFrameCallback((_) => sync.markRead());
    }
    SettingsTile option(String key, String title) => SettingsTile(
        title: title,
        trailing: SettingsSwitch(
            value: sync.enabled(key),
            onChanged: sync.ready ? (v) => sync.setOption(key, v) : null));
    final conflicts = sc.courses.where((c) => c.hasConflict).toList();
    final status = !sync.ready && !sync.busy && sync.status.isEmpty
        ? '请先连接本科教务，并开启本机资料保存'
        : sync.status;

    return SettingsPageScaffold(title: '教务同步', children: [
      SettingsSection(children: [
        SettingsTile(
            title: '上次更新',
            value: sync.last,
            subtitle: status,
            maxSubtitleLines: 4),
      ]),
      FilledButton(
          style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(50)),
          onPressed: sync.busy
              ? null
              : () async {
                  if (!sync.ready) await sync.restore();
                  if (sync.ready) await sync.run(force: true);
                },
          child: BusyLabel(label: sync.ready ? '立即同步' : '重试', busy: sync.busy)),
      const SizedBox(height: 18),
      SettingsSection(
          title: '自动更新',
          footer: '每天第一次打开，或距上次满 6 小时，会检查当前学期。',
          children: [
            option('courses', '课表'),
            option('tests', '考试安排'),
            option('background', '允许后台更新'),
          ]),
      SettingsSection(title: '变动提醒', children: [
        option('courseAlert', '课程变动'),
        option('examAlert', '考试变动'),
        option('conflictAlert', '时间冲突'),
      ]),
      if (conflicts.isNotEmpty)
        SettingsSection(
            title: '课程冲突',
            footer: '默认两门都保留，点开可以单独处理冲突的那一周。',
            children: [
              for (final c in conflicts)
                _expansion(
                    context,
                    '${c.source == "manual" ? "手动" : "教务"} · ${c.name}',
                    '周${c.weekday} 第${c.startSection}–${c.endSection}节 ${c.location ?? ""}',
                    [
                      for (final week in c.conflictWeeks)
                        SettingsTile(
                            title: '第$week周',
                            trailing: c.isOverridden
                                ? const Text('请从调课详情处理')
                                : TextButton(
                                    onPressed: active
                                        ? () => _remove(context, sc, c, week)
                                        : null,
                                    child: Text(c.source == 'manual'
                                        ? '删除这一次'
                                        : '隐藏这一次')))
                    ]),
            ]),
      SettingsSection(title: '更新记录', children: [
        if (sync.history.isEmpty) const SettingsTile(title: '暂无变动'),
        for (final log in sync.history)
          _expansion(context, log.substring(0, 16),
              log.substring(18).split('\n').first, [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 14),
              child: Align(
                  alignment: Alignment.centerLeft,
                  child: Text(log.substring(18),
                      style: const TextStyle(fontSize: 14, height: 1.5))),
            )
          ]),
      ]),
    ]);
  }

  Widget _expansion(BuildContext context, String title, String subtitle,
          List<Widget> children) =>
      Material(
        color: Colors.transparent,
        child: ExpansionTile(
          shape: const Border(),
          collapsedShape: const Border(),
          tilePadding: const EdgeInsets.symmetric(horizontal: 16),
          title: Text(title, style: const TextStyle(fontSize: 16)),
          subtitle: Text(subtitle,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                  fontSize: 13,
                  height: 1.4,
                  color: AppThemeTokens.of(context).textSecondary)),
          children: children,
        ),
      );

  Future<void> _remove(BuildContext context, CourseScheduleProvider sc,
      CourseBlock c, int week) async {
    final generation = sc.contextGeneration;
    final yes = await showAppDialog<bool>(
        context: context,
        builder: (ctx) => AppAlertDialog(
                title: Text('仅移除第$week周的${c.name}？'),
                content: const Text('其他周次和冲突的另一门课将保留。'),
                actions: [
                  TextButton(
                      onPressed: () => Navigator.pop(ctx),
                      child: const Text('保留两门')),
                  FilledButton(
                      onPressed: () => Navigator.pop(ctx, true),
                      child: const Text('确认移除'))
                ]));
    if (yes != true ||
        !context.mounted ||
        generation != sc.contextGeneration ||
        !sc.courses.contains(c)) {
      return;
    }
    try {
      if (c.source == 'manual') {
        await sc.removeManualWeek(c, week);
      } else {
        final m = sc.baseSchedule
            .firstWhere((item) => item.courseKey == c.courseKey)
            .meetings
            .firstWhere((item) => item.meetingKey == c.meetingKey);
        await sc.createCancelOverride(
            courseKey: c.courseKey!,
            meetingKey: c.meetingKey!,
            affectedWeeks: {week},
            sourceSnapshotHash: m.computeSnapshotHash());
      }
      final reminders = CourseReminderService.instance;
      if (await reminders.isEnabled() && generation == sc.contextGeneration) {
        await reminders.reschedule(
            courses: sc.courses,
            semesterStart: sc.semesterStart,
            identity: sc.academicIdentity);
      }
    } catch (_) {
      if (context.mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('操作未完成，请核对课表和提醒后重试')));
      }
    }
  }
}
