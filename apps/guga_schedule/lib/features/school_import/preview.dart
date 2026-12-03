import 'package:flutter/material.dart';
import 'package:timetable/timetable.dart';

import '../../ios.dart';
import '../../periods_page.dart';
import '../workspaces/workspace.dart';
import 'import_draft.dart';

class ImportPreview extends StatefulWidget {
  const ImportPreview(this.draft, this.store, this.revision, {super.key});
  final ImportDraft draft;
  final WorkspaceStore store;
  final int revision;
  @override
  State<ImportPreview> createState() => _PreviewState();
}

class _PreviewState extends State<ImportPreview> {
  late bool newTable = widget.draft.restored != null;
  late DateTime start = widget.draft.start ?? widget.store.book.active.start;
  bool busy = false, acknowledged = false;
  String? error;
  Future<void> save() async {
    if (busy) return;
    setState(() {
      busy = true;
      error = null;
    });
    try {
      await widget.draft.commit(
        widget.store,
        widget.revision,
        newTable: newTable,
        startDate: start,
      );
      if (mounted) Navigator.pop(context, true);
    } catch (_) {
      if (mounted) {
        setState(() {
          busy = false;
          error = widget.store.revision == widget.revision
              ? '保存失败，原表已保留，可再次确认'
              : '目标课表已变化，请返回重新采集';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final d = widget.draft, t = widget.store.book.active;
    final ios = IosColors.of(context), scheme = Theme.of(context).colorScheme;
    final notices = <String>[];
    final review = !newTable && d.restored == null
        ? d.reconcileInto(LocalTerm.read(t.toJson()), notices: notices).length
        : 0;
    final count = d.courses.length;
    final blocked = !newTable && d.hasUnexpectedEmptySchedule;
    final warn =
        count == 0 || d.issues.isNotEmpty || review > 0 || notices.isNotEmpty;
    String meeting(Meeting m) => [
      '周${timetableWeekdayNames[(m.weekday - 1).clamp(0, 6)]}',
      m.periodLabel ?? '第 ${m.startSection}–${m.endSection} 节',
      if (m.room?.trim().isNotEmpty ?? false) m.room!.trim(),
    ].join(' ');
    final periods = (starts: d.starts ?? t.starts, ends: d.ends ?? t.ends);
    return PopScope(
      canPop: !busy,
      child: Scaffold(
        backgroundColor: ios.page,
        appBar: AppBar(
          title: const Text('导入预览'),
          backgroundColor: ios.page,
          scrolledUnderElevation: 0,
        ),
        body: ListView(
          padding: const EdgeInsets.only(bottom: 16),
          children: [
            IosGroup(
              header: d.source,
              children: [
                IosRow(
                  icon: Icons.view_week_rounded,
                  tint: const Color(0xFF3478F6),
                  title: '$count 门课程 · ${d.meetingCount} 个安排',
                  subtitle:
                      '${d.sourceTerm ?? t.term} · ${d.weeks ?? t.weeks} 个教学周',
                ),
                if (d.restored == null)
                  IosRow(
                    icon: Icons.layers_rounded,
                    tint: const Color(0xFF5E5CE6),
                    title: '保存为新课表',
                    subtitle: newTable
                        ? '新建「${d.source}」'
                        : '更新「${t.title}」，保留手动课程',
                    trailing: IosSwitch(
                      value: newTable,
                      onChanged: busy
                          ? null
                          : (v) => setState(() {
                              newTable = v;
                              acknowledged = false;
                            }),
                    ),
                  )
                else
                  const IosRow(
                    icon: Icons.restore_rounded,
                    tint: Color(0xFF8E8E93),
                    title: '恢复为新课表',
                  ),
                IosRow(
                  icon: Icons.event_rounded,
                  tint: const Color(0xFFFF453A),
                  title: '开学日期',
                  value: '${start.year}年${start.month}月${start.day}日',
                  chevron: true,
                  enabled: !busy,
                  onTap: () async {
                    final day = await showIosDatePicker(
                      context,
                      initial: start,
                      title: '开学日期',
                    );
                    if (day != null && mounted) setState(() => start = day);
                  },
                ),
              ],
            ),
            IosGroup(
              header: d.starts == null
                  ? '作息 · 沿用本表'
                  : d.school == null
                  ? '作息 · 文件提供'
                  : '作息 · 学校提供',
              footer: d.starts == null
                  ? '教务没有提供上下课时间。导入后可在「设置 → 教学周与作息」按学校时间调整。'
                  : '导入后可在「设置 → 教学周与作息」微调。',
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 14, 16, 12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '${periods.starts.first} 上课 · ${periods.ends.last} 放学 · 共 ${periods.starts.length} 节',
                        style: const TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(height: 12),
                      DayTimeline(
                        starts: periods.starts.map(clockMinutes).toList(),
                        ends: periods.ends.map(clockMinutes).toList(),
                      ),
                    ],
                  ),
                ),
                for (final template in d.datedPeriods)
                  IosRow(
                    title: template.name,
                    subtitle: '${template.first} 至 ${template.last}',
                  ),
              ],
            ),
            if (warn)
              IosGroup(
                header: '导入前核对',
                children: [
                  if (blocked)
                    const IosRow(title: '来源空表存在解析问题，原课表已保留。')
                  else if (count == 0)
                    IosRow(title: newTable ? '来源返回空表。' : '来源返回空表，更新后将清空原来源课程。'),
                  if (review > 0) IosRow(title: '刷新后有 $review 条调课需重新核对。'),
                  for (final note in notices.toSet()) IosRow(title: note),
                  for (final s in d.issues) IosRow(title: s),
                  if (!blocked)
                    IosRow(
                      key: const ValueKey('guga-import-ack'),
                      title: '我知道了，继续导入',
                      titleColor: scheme.primary,
                      enabled: !busy,
                      trailing: Icon(
                        acknowledged
                            ? Icons.check_circle_rounded
                            : Icons.circle_outlined,
                        color: acknowledged ? scheme.primary : ios.secondary,
                      ),
                      onTap: () => setState(() => acknowledged = !acknowledged),
                    ),
                ],
              ),
            if (d.courses.isNotEmpty)
              IosGroup(
                header: '课程明细',
                children: [
                  for (final c in d.courses)
                    IosRow(
                      title: c.name,
                      subtitle: c.meetings.map(meeting).join('、'),
                    ),
                ],
              ),
            if (error != null)
              Padding(
                padding: const EdgeInsets.fromLTRB(32, 12, 32, 0),
                child: Text(error!, style: TextStyle(color: scheme.error)),
              ),
          ],
        ),
        bottomNavigationBar: SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
            child: FilledButton(
              style: FilledButton.styleFrom(
                minimumSize: const Size.fromHeight(50),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(14),
                ),
                textStyle: const TextStyle(
                  fontSize: 17,
                  fontWeight: FontWeight.w600,
                ),
              ),
              onPressed: busy || blocked || (warn && !acknowledged)
                  ? null
                  : save,
              child: Text(busy ? '保存中…' : '确认导入'),
            ),
          ),
        ),
      ),
    );
  }
}
