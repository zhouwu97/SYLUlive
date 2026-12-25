import 'package:flutter/material.dart';

import '../../timetable_core.dart';
import 'week_header.dart';

typedef CourseEditorDialogBuilder = Widget Function({
  Widget? title,
  Widget? content,
  List<Widget>? actions,
});

Future<void> showTimetableCourseEditor(
  BuildContext context, {
  CourseBlock? editCourse,
  required int maxSection,
  required int currentWeek,
  required int maxWeek,
  required bool Function() isCurrent,
  required Future<void> Function(CustomCourseDraft draft) onSave,
  VoidCallback? onSaved,
  ({Widget content, WidgetBuilder action})? importTab,
  String scopeChangedMessage = '课表已切换，请关闭后重新打开',
  CourseEditorDialogBuilder dialogBuilder = AlertDialog.new,
}) {
  final nameCtrl = TextEditingController(text: editCourse?.name ?? '');
  final teacherCtrl = TextEditingController(text: editCourse?.teacher ?? '');
  final locationCtrl = TextEditingController(
    text: editCourse?.location ?? '',
  );
  final noteCtrl = TextEditingController(text: editCourse?.note ?? '');
  int weekday = editCourse?.weekday ?? DateTime.now().weekday;
  int startSection = editCourse?.startSection ?? 1;
  int endSection = editCourse?.endSection ?? 2;
  bool manualSaving = false;
  String? manualError;
  int startWeek = (editCourse?.weeks.isNotEmpty == true
          ? editCourse!.weeks.first
          : currentWeek)
      .clamp(1, maxWeek);
  int endWeek = editCourse?.weeks.isNotEmpty == true
      ? editCourse!.weeks.last
      : (startWeek + 15).clamp(startWeek, maxWeek);

  bool importing = false;

  final courseDialog = DialogRoute<void>(
    context: context,
    barrierDismissible: false,
    builder: (dialogCtx) => StatefulBuilder(
      builder: (ctx, setDialogState) {
        return PopScope(
            canPop: !manualSaving,
            child: dialogBuilder(
              title: Text(editCourse == null ? '添加自定义课程' : '编辑自定义课程'),
              content: AbsorbPointer(
                  absorbing: manualSaving,
                  child: SingleChildScrollView(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        if (editCourse == null && importTab != null) ...[
                          SegmentedButton<bool>(
                            showSelectedIcon: false,
                            segments: const [
                              ButtonSegment(value: false, label: Text('手动添加')),
                              ButtonSegment(
                                  value: true, label: Text('粘贴 JSON')),
                            ],
                            selected: {importing},
                            onSelectionChanged: (Set<bool> newSelection) {
                              setDialogState(() {
                                importing = newSelection.first;
                              });
                            },
                          ),
                          const SizedBox(height: 20),
                        ],
                        if (!importing) ...[
                          // 手动添加视图
                          TextField(
                            controller: nameCtrl,
                            decoration: const InputDecoration(
                              labelText: '课程名称',
                              hintText: '如：高等数学',
                            ),
                          ),
                          const SizedBox(height: 12),
                          // 星期几
                          DropdownButtonFormField<int>(
                            initialValue: weekday,
                            decoration: const InputDecoration(labelText: '星期'),
                            items: List.generate(7, (i) => i + 1)
                                .map(
                                  (d) => DropdownMenuItem(
                                    value: d,
                                    child: Text(
                                        '周${timetableWeekdayNames[d - 1]}'),
                                  ),
                                )
                                .toList(),
                            onChanged: (v) =>
                                setDialogState(() => weekday = v ?? 1),
                          ),
                          const SizedBox(height: 12),
                          // 节次
                          Row(
                            children: [
                              Expanded(
                                child: DropdownButtonFormField<int>(
                                  initialValue: startSection,
                                  decoration:
                                      const InputDecoration(labelText: '开始节次'),
                                  items: List.generate(maxSection, (i) => i + 1)
                                      .map(
                                        (s) => DropdownMenuItem(
                                          value: s,
                                          child: Text('第$s节'),
                                        ),
                                      )
                                      .toList(),
                                  onChanged: (v) {
                                    setDialogState(() {
                                      startSection = v ?? 1;
                                      if (endSection < startSection) {
                                        endSection = startSection;
                                      }
                                    });
                                  },
                                ),
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: DropdownButtonFormField<int>(
                                  initialValue: endSection,
                                  decoration:
                                      const InputDecoration(labelText: '结束节次'),
                                  items: List.generate(maxSection, (i) => i + 1)
                                      .where((s) => s >= startSection)
                                      .map(
                                        (s) => DropdownMenuItem(
                                          value: s,
                                          child: Text('第$s节'),
                                        ),
                                      )
                                      .toList(),
                                  onChanged: (v) => setDialogState(
                                    () => endSection = v ?? startSection,
                                  ),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 12),
                          // 周次范围
                          Row(
                            children: [
                              Expanded(
                                child: DropdownButtonFormField<int>(
                                  initialValue: startWeek.clamp(1, maxWeek),
                                  decoration:
                                      const InputDecoration(labelText: '开始周'),
                                  items: List.generate(maxWeek, (i) => i + 1)
                                      .map((w) {
                                    return DropdownMenuItem(
                                      value: w,
                                      child: Text('第$w周'),
                                    );
                                  }).toList(),
                                  onChanged: (v) {
                                    setDialogState(() {
                                      startWeek = v ?? 1;
                                      if (endWeek < startWeek) {
                                        endWeek = startWeek;
                                      }
                                    });
                                  },
                                ),
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: DropdownButtonFormField<int>(
                                  initialValue:
                                      endWeek.clamp(startWeek, maxWeek),
                                  decoration:
                                      const InputDecoration(labelText: '结束周'),
                                  items: List.generate(maxWeek, (i) => i + 1)
                                      .where((w) => w >= startWeek)
                                      .map(
                                        (w) => DropdownMenuItem(
                                          value: w,
                                          child: Text('第$w周'),
                                        ),
                                      )
                                      .toList(),
                                  onChanged: (v) => setDialogState(
                                      () => endWeek = v ?? startWeek),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 12),
                          TextField(
                            controller: teacherCtrl,
                            decoration: const InputDecoration(
                              labelText: '教师（可选）',
                              hintText: '如：张老师',
                            ),
                          ),
                          const SizedBox(height: 12),
                          TextField(
                            controller: locationCtrl,
                            decoration: const InputDecoration(
                              labelText: '教室（可选）',
                              hintText: '如：综A101',
                            ),
                          ),
                          if (editCourse != null) ...[
                            const SizedBox(height: 12),
                            TextField(
                              controller: noteCtrl,
                              maxLines: 3,
                              decoration:
                                  const InputDecoration(labelText: '备注'),
                            ),
                          ],
                        ] else
                          importTab!.content,
                      ],
                    ),
                  )),
              actions: [
                if (manualError != null)
                  SizedBox(
                      width: double.infinity,
                      child: Semantics(
                          liveRegion: true,
                          child: Text(manualError!,
                              style: Theme.of(ctx)
                                  .textTheme
                                  .bodyMedium
                                  ?.copyWith(
                                      color:
                                          Theme.of(ctx).colorScheme.error)))),
                TextButton(
                  onPressed:
                      manualSaving ? null : () => Navigator.pop(dialogCtx),
                  child: const Text('取消'),
                ),
                if (!importing)
                  FilledButton(
                    onPressed: manualSaving
                        ? null
                        : () async {
                            if (!isCurrent()) {
                              setDialogState(
                                  () => manualError = scopeChangedMessage);
                              return;
                            }
                            if (nameCtrl.text.trim().isEmpty) {
                              setDialogState(() => manualError = '请输入课程名称');
                              return;
                            }
                            setDialogState(() {
                              manualSaving = true;
                              manualError = null;
                            });
                            try {
                              await onSave((
                                name: nameCtrl.text.trim(),
                                weekday: weekday,
                                startSection: startSection,
                                endSection: endSection,
                                weeks: [
                                  for (var w = startWeek; w <= endWeek; w++) w
                                ],
                                teacher: teacherCtrl.text.trim().isEmpty
                                    ? null
                                    : teacherCtrl.text.trim(),
                                location: locationCtrl.text.trim().isEmpty
                                    ? null
                                    : locationCtrl.text.trim(),
                                note: noteCtrl.text.trim(),
                              ));
                              if (!dialogCtx.mounted) return;
                              if (!isCurrent()) {
                                throw StateError(scopeChangedMessage);
                              }
                              Navigator.pop(dialogCtx);
                              if (context.mounted) {
                                ScaffoldMessenger.of(context).showSnackBar(
                                  SnackBar(
                                    content: Text(
                                        editCourse == null ? '课程已添加' : '课程已更新'),
                                  ),
                                );
                                onSaved?.call();
                              }
                            } catch (e) {
                              if (dialogCtx.mounted) {
                                setDialogState(() => manualError =
                                    '保存失败，请重试：${e.toString().replaceAll('Bad state: ', '')}');
                              }
                            } finally {
                              if (dialogCtx.mounted) {
                                setDialogState(() => manualSaving = false);
                              }
                            }
                          },
                    child: Text(manualSaving
                        ? '正在保存…'
                        : editCourse == null
                            ? '添加'
                            : '保存'),
                  ),
                if (importing) importTab!.action(dialogCtx),
              ],
            ));
      },
    ),
  );
  Navigator.of(context, rootNavigator: true).push(courseDialog);
  // popped 早于退出动画结束；等 Route 移除后才释放输入控制器。
  return courseDialog.completed.then((_) {
    nameCtrl.dispose();
    teacherCtrl.dispose();
    locationCtrl.dispose();
    noteCtrl.dispose();
  });
}
