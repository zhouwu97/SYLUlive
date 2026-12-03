import 'package:flutter/material.dart';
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
            Text(d.source, style: Theme.of(context).textTheme.titleLarge),
            ListTile(
              title: Text('$count 门课程 · ${d.meetingCount} 个安排'),
              subtitle: Text('学期 · ${d.sourceTerm ?? t.term}'),
            ),
            if (d.restored == null)
              SwitchListTile(
                title: const Text('保存为新课表'),
                subtitle: Text(
                  newTable ? '新建「${d.source}」' : '更新「${t.title}」，保留手动课程',
                ),
                value: newTable,
                onChanged: busy
                    ? null
                    : (v) => setState(() {
                        newTable = v;
                        acknowledged = false;
                      }),
              )
            else
              const ListTile(title: Text('恢复为新课表')),
            ListTile(
              title: const Text('开学日期'),
              subtitle: Text(calendarDate(start)),
              onTap: busy
                  ? null
                  : () async {
                      final day = await showDatePicker(
                        context: context,
                        initialDate: start,
                        firstDate: DateTime(2000),
                        lastDate: DateTime(2100),
                      );
                      if (day != null && mounted) setState(() => start = day);
                    },
            ),
            Text(
              '${d.weeks ?? t.weeks} 个教学周 · ${(d.starts ?? t.starts).length} 节作息',
            ),
            for (final template in d.datedPeriods)
              Text('${template.name} · ${template.first} 至 ${template.last}'),
            if (count == 0) const Text('来源返回空表，更新后将清空原来源课程。'),
            if (review > 0) Text('刷新后有 $review 条调课需重新核对。'),
            ...d.issues.map((s) => Text(s)),
            if (warn)
              CheckboxListTile(
                title: const Text('已核对以上差异'),
                value: acknowledged,
                onChanged: busy
                    ? null
                    : (v) => setState(() => acknowledged = v == true),
              ),
            ...d.courses.map(
              (c) => ListTile(
                title: Text(c.name),
                subtitle: Text(
                  c.meetings
                      .map(
                        (m) =>
                            '周${m.weekday} ${m.periodLabel ?? '第${m.startSection}–${m.endSection}节'} ${m.room ?? ""}',
                      )
                      .join('、'),
                ),
              ),
            ),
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
