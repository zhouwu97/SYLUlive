import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../services/school_sync.dart';
import '../services/course_reminder_service.dart';
import '../providers/course_schedule_provider.dart';
import '../widgets/app_dialog.dart';
import '../widgets/app_page_background.dart';

class SchoolSyncScreen extends StatelessWidget {
  const SchoolSyncScreen({super.key});
  static Future<void> open(BuildContext context) => Navigator.push(
      context, MaterialPageRoute(builder: (_) => const SchoolSyncScreen()));
  @override
  Widget build(BuildContext context) {
    final sync = context.watch<SchoolSync>();
    final sc = context.watch<CourseScheduleProvider>();
    final active = sync.ready && !sync.busy;
    return AppPageBackground(
        builder: (context) => Scaffold(
            backgroundColor: AppPageBackground.color(
                context, Theme.of(context).scaffoldBackgroundColor),
            appBar: AppBar(title: const Text('教务同步')),
            body: SafeArea(
                child: ListView(padding: const EdgeInsets.all(16), children: [
              Text('上次更新 · ${sync.last}',
                  style: Theme.of(context).textTheme.titleMedium),
              const SizedBox(height: 8),
              if (sync.status.isNotEmpty) Text(sync.status),
              if (!sync.ready && !sync.busy) const Text('请先连接本科教务并开启本机资料保存。'),
              if (sync.busy) const LinearProgressIndicator(),
              const SizedBox(height: 12),
              FilledButton.icon(
                  onPressed: sync.busy
                      ? null
                      : () async {
                          if (!sync.ready) await sync.restore();
                          if (sync.ready) await sync.run(force: true);
                        },
                  icon: const Icon(Icons.sync),
                  label: Text(sync.ready ? '立即同步' : '重试')),
              const SizedBox(height: 12),
              const Text(
                  '自动更新当前学期，每日首次打开或间隔 6 小时检查。手动同步更新所选课表和当期考试，查看存档时跳过课表。'),
              for (final entry in const {
                'courses': '自动更新课表',
                'tests': '自动更新考试安排',
                'background': '允许系统后台更新',
                'courseAlert': '课程变更提醒',
                'examAlert': '考试变更提醒',
                'conflictAlert': '冲突提醒'
              }.entries)
                SwitchListTile.adaptive(
                    contentPadding: EdgeInsets.zero,
                    title: Text(entry.value),
                    value: sync.enabled(entry.key),
                    onChanged:
                        active ? (v) => sync.setOption(entry.key, v) : null),
              if (sc.courses.any((c) => c.hasConflict)) ...[
                const Divider(),
                Text('课程冲突', style: Theme.of(context).textTheme.titleMedium),
                const Text('默认保留全部安排。点开课程可单独处理冲突周，编辑请进入课表中的课程详情。'),
                for (final c in sc.courses.where((c) => c.hasConflict))
                  ExpansionTile(
                      tilePadding: EdgeInsets.zero,
                      title: Text(
                          '${c.source == "manual" ? "手动" : "教务"} · ${c.name}'),
                      subtitle: Text(
                          '周${c.weekday} 第${c.startSection}–${c.endSection}节 ${c.location ?? ""}'),
                      children: [
                        for (final week in c.conflictWeeks)
                          ListTile(
                              title: Text('第$week周'),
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
              ],
              const Divider(),
              Row(children: [
                Expanded(
                    child: Text('更新记录',
                        style: Theme.of(context).textTheme.titleMedium)),
                if (sync.unread)
                  TextButton(
                      onPressed:
                          active ? () => sync.setOption('unread', false) : null,
                      child: const Text('标为已读'))
              ]),
              if (sync.history.isEmpty) const Text('暂无变更'),
              for (final log in sync.history)
                ExpansionTile(
                    tilePadding: EdgeInsets.zero,
                    title: Text(log.substring(0, 16)),
                    subtitle: Text(log.substring(18).split('\n').first,
                        maxLines: 2, overflow: TextOverflow.ellipsis),
                    children: [
                      Align(
                          alignment: Alignment.centerLeft,
                          child: Text(log.substring(18)))
                    ]),
            ]))));
  }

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
