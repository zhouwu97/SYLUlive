import 'package:flutter/material.dart';
import 'package:timetable/campus_theme.dart';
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
    final review = !newTable && d.restored == null
        ? d.reconcileInto(LocalTerm.read(t.toJson())).length
        : 0;
    final count = d.courses.length;
    final warn = count == 0 || d.issues.isNotEmpty || review > 0;
    return PopScope(
      canPop: !busy,
      child: Scaffold(
        appBar: AppBar(title: const Text('导入预览')),
        body: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            CampusPanel(
              title: d.source,
              child: Column(
                children: [
                  CampusRow(
                    title: '$count 门课程 · ${d.meetingCount} 个安排',
                    subtitle: '学期 · ${d.sourceTerm ?? t.term}',
                    icon: Icons.view_week_outlined,
                    tags: [
                      CampusTag('${d.weeks ?? t.weeks} 个教学周'),
                      CampusTag('${(d.starts ?? t.starts).length} 节作息'),
                    ],
                  ),
                  if (d.restored == null)
                    CampusRow(
                      title: '保存为新课表',
                      icon: Icons.layers_outlined,
                      subtitle: newTable
                          ? '新建「${d.source}」'
                          : '更新「${t.title}」，保留手动课程',
                      trailing: Switch(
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
                    const CampusRow(
                      title: '恢复为新课表',
                      icon: Icons.restore_rounded,
                    ),
                  CampusRow(
                    title: '开学日期',
                    subtitle: calendarDate(start),
                    icon: Icons.event_outlined,
                    onTap: busy
                        ? null
                        : () async {
                            final day = await showDatePicker(
                              context: context,
                              initialDate: start,
                              firstDate: DateTime(2000),
                              lastDate: DateTime(2100),
                            );
                            if (day != null && mounted) {
                              setState(() => start = day);
                            }
                          },
                  ),
                  for (final template in d.datedPeriods)
                    CampusRow(
                      title: template.name,
                      subtitle: '${template.first} 至 ${template.last}',
                    ),
                ],
              ),
            ),
            if (warn) ...[
              const SizedBox(height: AppSpacing.xl),
              CampusPanel(
                title: '导入前核对',
                child: Column(
                  children: [
                    if (count == 0)
                      const CampusRow(title: '来源返回空表，更新后将清空原来源课程。'),
                    if (review > 0) CampusRow(title: '刷新后有 $review 条调课需重新核对。'),
                    ...d.issues.map((s) => CampusRow(title: s)),
                    CheckboxListTile(
                      title: const Text('已核对以上差异'),
                      value: acknowledged,
                      onChanged: busy
                          ? null
                          : (v) => setState(() => acknowledged = v == true),
                    ),
                  ],
                ),
              ),
            ],
            if (d.courses.isNotEmpty) ...[
              const SizedBox(height: AppSpacing.xl),
              CampusPanel(
                title: '课程明细',
                child: Column(
                  children: d.courses
                      .map(
                        (c) => CampusRow(
                          title: c.name,
                          subtitle: c.meetings
                              .map(
                                (m) =>
                                    '周${m.weekday} ${m.periodLabel ?? '第${m.startSection}–${m.endSection}节'} ${m.room ?? ""}',
                              )
                              .join('、'),
                        ),
                      )
                      .toList(),
                ),
              ),
            ],
            if (error != null)
              Text(
                error!,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
          ],
        ),
        bottomNavigationBar: SafeArea(
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: FilledButton(
              onPressed: busy || (warn && !acknowledged) ? null : save,
              child: Text(busy ? '保存中…' : '确认导入'),
            ),
          ),
        ),
      ),
    );
  }
}
