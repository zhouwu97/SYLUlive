import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:share_plus/share_plus.dart';
import 'package:timetable/timetable.dart';

import 'features/school_import/preview.dart';
import 'features/school_import/school_import.dart';
import 'features/workspaces/transfer.dart';
import 'features/workspaces/workspace.dart';
import 'platform/projection.dart';

class SchedulePage extends StatefulWidget {
  const SchedulePage(this.store, {super.key});
  final WorkspaceStore store;
  @override
  State<SchedulePage> createState() => _SchedulePageState();
}

class _SchedulePageState extends State<SchedulePage>
    with WidgetsBindingObserver {
  LocalTerm get term => widget.store.book.active;
  int get revision => widget.store.revision;
  int get currentWeek {
    final d = schoolToday(), start = timetableWeekStartForPage(term.start, 0);
    return ((DateTime.utc(d.year, d.month, d.day)
                        .difference(
                          DateTime.utc(start.year, start.month, start.day),
                        )
                        .inDays /
                    7)
                .floor() +
            1)
        .clamp(1, term.weeks);
  }

  late int week = currentWeek;
  late final pages = PageController(initialPage: week - 1);
  late String selected = term.id;
  late DateTime firstDay = term.start;
  final picture = GlobalKey();
  int reminderCount = 0;
  Future<void> platformWrite = Future.value();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    widget.store.addListener(changed);
    sync();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    widget.store.removeListener(changed);
    pages.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) sync();
  }

  void sync() {
    final stamp = revision;
    platformWrite = platformWrite.then((_) async {
      if (!mounted || stamp != revision) return;
      try {
        final count = await projectSchedule(term);
        if (mounted && stamp == revision) setState(() => reminderCount = count);
      } on PlatformException {
        if (mounted) message('系统提醒或小组件更新失败，返回课表可重试');
      } on MissingPluginException {
        /* Widget 测试无原生引擎。 */
      }
    });
  }

  void changed() {
    if (selected != term.id || firstDay != term.start || week > term.weeks) {
      selected = term.id;
      firstDay = term.start;
      week = currentWeek;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && pages.hasClients) pages.jumpToPage(week - 1);
      });
    }
    setState(() {});
    sync();
  }

  void message(String value) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(value)));
  }

  Future<void> guarded(Future<void> Function() action) async {
    try {
      await action();
    } on FormatException catch (e) {
      if (mounted) message(e.message);
    } catch (_) {
      if (mounted) message('操作未完成，原课表已保留，请重试');
    }
  }

  Future<void> edit(void Function(LocalTerm) change, {int? expected}) =>
      widget.store.change((book) => change(book.active), expected: expected);
  Future<String?> choose(String title, List<String> choices) =>
      showModalBottomSheet<String>(
        context: context,
        isScrollControlled: true,
        useSafeArea: true,
        builder: (ctx) => ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.sizeOf(ctx).height * .82,
          ),
          child: ListView(
            shrinkWrap: true,
            padding: const EdgeInsets.all(12),
            children: [
              Padding(
                padding: const EdgeInsets.all(12),
                child: Text(title, style: Theme.of(ctx).textTheme.titleLarge),
              ),
              for (final value in choices)
                ListTile(
                  title: Text(value),
                  onTap: () => Navigator.pop(ctx, value),
                ),
            ],
          ),
        ),
      );
  Future<String?> input(String label, {String value = ''}) {
    String answer = value;
    return showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(label),
        content: TextFormField(
          autofocus: true,
          initialValue: value,
          maxLength: 60,
          onChanged: (v) => answer = v,
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () {
              if (answer.trim().isNotEmpty) Navigator.pop(ctx, answer.trim());
            },
            child: const Text('保存'),
          ),
        ],
      ),
    );
  }

  Future<void> school() async {
    await Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => SchoolDirectory(widget.store)),
    );
  }

  Future<void> startDate() async {
    final stamp = revision;
    final date = await showDatePicker(
      context: context,
      initialDate: term.start,
      firstDate: DateTime(2000),
      lastDate: DateTime(2100),
    );
    if (date != null) await edit((t) => t.start = date, expected: stamp);
  }

  Future<void> editor([CourseBlock? course]) {
    final stamp = revision, target = term.id;
    return showTimetableCourseEditor(
      context,
      editCourse: course,
      currentWeek: week,
      maxWeek: term.weeks,
      maxSection: term.starts.length,
      isCurrent: () => mounted && target == term.id,
      onSave: (d) => edit(
        (t) => t.saveManual(
          d,
          courseKey: course?.courseKey,
          meetingKey: course?.meetingKey,
        ),
        expected: stamp,
      ),
    );
  }

  Future<void> add() async {
    final selected = await choose('添加课程', ['手动添加', '学校与教务', '从文件导入']);
    if (!mounted) return;
    if (selected == '手动添加') await editor();
    if (selected == '学校与教务') await school();
    if (selected == '从文件导入') await importFile();
  }

  Future<void> importFile() async {
    final stamp = revision;
    final pick = await FilePicker.platform.pickFiles(withData: false);
    if (!mounted || pick == null || stamp != revision) return;
    final p = pick.files.single;
    if (p.size > 8 * 1024 * 1024 || p.path == null) {
      throw const FormatException('请选择 8 MB 以内的课表文件');
    }
    final draft = parseScheduleFile(
      p.name,
      await File(p.path!).readAsString(),
      term,
    );
    if (mounted && stamp == revision) {
      await Navigator.push(
        context,
        MaterialPageRoute(
          builder: (_) => ImportPreview(draft, widget.store, stamp),
        ),
      );
    }
  }

  Future<void> periods(int stamp) async {
    var count = term.weeks.toString();
    var hours = [
      for (var i = 0; i < term.starts.length; i++)
        '${term.starts[i]}-${term.ends[i]}',
    ].join('\n');
    String? error;
    await showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, updateDialog) => AlertDialog(
          title: const Text('教学周与作息'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextFormField(
                  initialValue: count,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(labelText: '教学周数'),
                  onChanged: (v) => count = v,
                ),
                TextFormField(
                  initialValue: hours,
                  minLines: 4,
                  maxLines: 9,
                  decoration: const InputDecoration(
                    labelText: '每行一节，格式 08:00-08:45',
                  ),
                  onChanged: (v) => hours = v,
                ),
                if (error != null)
                  Text(
                    error!,
                    style: TextStyle(color: Theme.of(ctx).colorScheme.error),
                  ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: () async {
                final weeks = int.tryParse(count.trim()),
                    slots = hours
                        .trim()
                        .split('\n')
                        .map((s) => s.trim().split('-'))
                        .toList();
                if (weeks == null ||
                    weeks < 1 ||
                    weeks > 60 ||
                    slots.any((s) => s.length != 2)) {
                  updateDialog(() => error = '请输入 1–60 周以及每节的起止时间');
                  return;
                }
                final starts = slots.map((s) => s.first.trim()).toList(),
                    ends = slots.map((s) => s.last.trim()).toList();
                if (!validPeriods(starts, ends)) {
                  updateDialog(() => error = '请检查时间格式、先后顺序和节次重叠');
                  return;
                }
                try {
                  await edit((t) {
                    t.weeks = weeks;
                    t.starts = starts;
                    t.ends = ends;
                    t.datedPeriods = [];
                    t.periodPlanName = '';
                  }, expected: stamp);
                  if (ctx.mounted) Navigator.pop(ctx);
                } catch (_) {
                  if (ctx.mounted) {
                    updateDialog(() => error = '课表已变化或保存失败，请重新打开');
                  }
                }
              },
              child: const Text('保存'),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> manage() async {
    final list = widget.store.book.tables, stamp = revision;
    final action = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (ctx) => SizedBox(
        height: MediaQuery.sizeOf(ctx).height * .67,
        child: ListView(
          padding: const EdgeInsets.all(12),
          children: [
            Text('课表与学期', style: Theme.of(ctx).textTheme.titleLarge),
            for (final t in list)
              ListTile(
                title: Text(t.name),
                subtitle: Text(t.term),
                selected: t.id == term.id,
                trailing: t.id == term.id ? const Icon(Icons.check) : null,
                onTap: () => Navigator.pop(ctx, t.id),
              ),
            for (final a in [
              '新建课表',
              '为当前课表新建学期',
              '存档当前课表',
              '删除当前学期',
              '教学周与作息',
              '背景颜色',
              '断开学校连接',
              '第三方许可',
            ])
              ListTile(title: Text(a), onTap: () => Navigator.pop(ctx, a)),
          ],
        ),
      ),
    );
    if (!mounted || action == null || stamp != revision) return;
    if (list.any((t) => t.id == action)) {
      await widget.store.change((b) => b.activeId = action, expected: stamp);
      return;
    }
    if (action == '教学周与作息') {
      await periods(stamp);
      return;
    }
    if (action == '背景颜色') {
      final color = await choose(action, ['跟随系统', '米白', '薄荷', '浅蓝']);
      if (color != null) {
        await edit((t) => t.appearance['background'] = color, expected: stamp);
      }
      return;
    }
    if (action == '断开学校连接') {
      await forgetSchool(term);
      await edit((t) => t.school = null, expected: stamp);
      if (mounted) message('本课表的学校会话已清除');
      return;
    }
    if (action == '第三方许可') {
      final texts = await Future.wait(
        [
          'warehouse-MIT.txt',
          'nju-Apache-2.0.txt',
          'icon.txt',
        ].map((p) => rootBundle.loadString('assets/licenses/$p')),
      );
      if (mounted) {
        await Navigator.push(
          context,
          MaterialPageRoute(
            builder: (_) => Scaffold(
              appBar: AppBar(title: const Text('第三方许可')),
              body: ListView(
                padding: const EdgeInsets.all(16),
                children: [SelectableText(texts.join('\n\n'))],
              ),
            ),
          ),
        );
      }
      return;
    }
    if (action == '删除当前学期') {
      final answer = await choose('删除「${term.title}」及其本地提醒？', ['取消', '确认删除']);
      if (answer != '确认删除') return;
      await forgetSchool(term);
      await widget.store.change((b) {
        b.tables.removeWhere((t) => t.id == b.activeId);
        if (b.tables.isEmpty) b.tables.add(LocalTerm.create('我的课表'));
        b.activeId = b.tables.first.id;
      }, expected: stamp);
      return;
    }
    final name = await input(
      action,
      value: action == '存档当前课表' ? '${term.name} 存档' : '',
    );
    if (name == null) return;
    if (action == '存档当前课表') {
      final data = jsonDecode(backupSchedule(term)) as Json;
      (data['table'] as Json)['name'] = name;
      final draft = parseScheduleFile('存档.json', jsonEncode(data), term);
      await draft.commit(
        widget.store,
        stamp,
        newTable: true,
        startDate: term.start,
      );
      return;
    }
    await widget.store.change((b) {
      final t = action == '新建课表'
          ? LocalTerm.create(name)
          : LocalTerm.create(
              b.active.name,
              workspace: b.active.workspace,
              term: name,
            );
      b.tables.add(t);
      b.activeId = t.id;
    }, expected: stamp);
  }

  Future<void> share() async {
    final kind = await choose('分享课表', [
      '课表备份 JSON',
      '课程明细 JSON',
      '课程明细 CSV',
      '日历 ICS',
      '本周课表图片',
    ]);
    if (!mounted || kind == null) return;
    late Uint8List bytes;
    late String ext, mime;
    if (kind == '本周课表图片') {
      await WidgetsBinding.instance.endOfFrame;
      final render =
          picture.currentContext!.findRenderObject() as RenderRepaintBoundary;
      final image = await render.toImage(pixelRatio: 2);
      try {
        bytes = (await image.toByteData(
          format: ui.ImageByteFormat.png,
        ))!.buffer.asUint8List();
      } finally {
        image.dispose();
      }
      ext = 'png';
      mime = 'image/png';
    } else {
      final String content;
      if (kind.endsWith('JSON')) {
        content = kind == '课表备份 JSON'
            ? backupSchedule(term)
            : scheduleRowsJson(term);
        ext = 'json';
        mime = 'application/json';
      } else if (kind.endsWith('CSV')) {
        content = csvSchedule(term);
        ext = 'csv';
        mime = 'text/csv';
      } else {
        content = icsSchedule(term);
        ext = 'ics';
        mime = 'text/calendar';
      }
      bytes = Uint8List.fromList(utf8.encode(content));
    }
    if (!mounted) return;
    final box = context.findRenderObject() as RenderBox;
    await Share.shareXFiles(
      [XFile.fromData(bytes, mimeType: mime)],
      fileNameOverrides: ['咕嘎课表.$ext'],
      sharePositionOrigin: box.localToGlobal(Offset.zero) & box.size,
    );
  }

  Future<void> removed() async {
    final rules = term.overrides
        .where(
          (o) =>
              o.type == ScheduleOverrideType.cancel ||
              o.status == ScheduleOverrideStatus.orphaned ||
              o.status == ScheduleOverrideStatus.needsReview,
        )
        .toList();
    if (rules.isEmpty) {
      message('没有已删除或待核对的课程');
      return;
    }
    final stamp = revision;
    final id = await showModalBottomSheet<String>(
      context: context,
      builder: (ctx) => ListView(
        shrinkWrap: true,
        children: [
          for (final o in rules)
            ListTile(
              title: Text(
                term.courses
                        .where((c) => c.courseKey == o.courseKey)
                        .firstOrNull
                        ?.name ??
                    '来源已移除',
              ),
              subtitle: Text(
                '周次 ${(o.affectedWeeks.toList()..sort()).join(",")}',
              ),
              trailing: Text(
                o.type == ScheduleOverrideType.cancel ? '恢复' : '移除调整',
              ),
              onTap: () => Navigator.pop(ctx, o.id),
            ),
        ],
      ),
    );
    if (id != null) {
      await edit(
        (t) => t.overrides.removeWhere((o) => o.id == id),
        expected: stamp,
      );
    }
  }

  Future<void> detail(CourseBlock c) async {
    final stamp = revision,
        base = term.meeting(c.meetingKey!),
        target = term.id;
    Future<bool?> cancel(BuildContext ctx, ScheduleOverride? old) =>
        CourseCancellationSheet.show(
          ctx,
          course: c,
          baseMeeting: base,
          totalTeachingWeeks: term.weeks,
          currentAcademicWeek: week,
          isCurrent: () => mounted && target == term.id,
          onDelete: (weeks) => edit(
            (t) => t.adjust(
              c,
              ScheduleOverrideType.cancel,
              weeks,
              editing: old?.id,
            ),
            expected: stamp,
          ),
        );
    await CourseDetailSheet.show(
      context,
      course: c,
      currentAcademicWeek: week,
      overrides: term.overrides,
      onEditCustomCourse: () => guarded(() => editor(c)),
      onDeleteCustomCourse: () => guarded(() async {
        await cancel(context, null);
      }),
      onCancel: cancel,
      onRestoreOverride: (id) => edit(
        (t) => t.overrides.removeWhere((o) => o.id == id),
        expected: stamp,
      ),
      onAdjust: (ctx, old) => CourseAdjustmentSheet.show(
        ctx,
        course: c,
        baseMeeting: base,
        totalTeachingWeeks: term.weeks,
        isCurrent: () => mounted && target == term.id,
        currentAcademicWeek: week,
        existingOverride: old,
        preview: (d) => const ScheduleConflictService().check(
          currentResolved: term.resolved,
          targetCourseKey: c.courseKey!,
          targetMeetingKey: c.meetingKey!,
          targetWeekday: d.target.weekday,
          targetStartSection: d.target.startSection,
          targetEndSection: d.target.endSection,
          targetWeeks: d.affectedWeeks.map((w) => w + d.weekOffset).toSet(),
          sourceWeeks: d.affectedWeeks,
          editingOverrideId: old?.id,
        ),
        onSave: (d, time, room, replace, allow) => edit(
          (t) => t.adjust(
            c,
            time
                ? ScheduleOverrideType.reschedule
                : ScheduleOverrideType.changeRoom,
            d.affectedWeeks,
            target: d.target,
            offset: d.weekOffset,
            editing: old?.id,
            replace: replace,
          ),
          expected: stamp,
        ),
      ),
    );
  }

  double value(String key, double fallback) =>
      (term.appearance[key] as num?)?.toDouble() ?? fallback;
  ScheduleColorOption color(String key) =>
      ScheduleColorOption.fromStorage(term.appearance[key] as String?);
  CourseScheduleSettingsSnapshot snapshot() => CourseScheduleSettingsSnapshot(
    courseCount: term.courses.length,
    semesterStartText: calendarDate(term.start),
    reminderEnabled: term.reminders,
    reminderAdvanceMinutes: term.advance,
    reminderBusy: false,
    scheduledReminderCount: reminderCount,
    reminderSummary: term.reminders
        ? '提前 ${term.advance} 分钟 · 已安排 $reminderCount 个提醒'
        : '关闭',
    backgroundKeepAliveSubtitle: '系统可按精确闹钟或节电策略调度',
    backgroundKeepAliveReady: false,
    backgroundKeepAliveSupported: false,
    backgroundKeepAliveBusy: false,
    scheduleCardOpacity: value('opacity', .4),
    scheduleSlotHeight: value('height', defaultSlotHeight),
    defaultSlotHeight: defaultSlotHeight,
    scheduleFontScale: value('font', 1),
    scheduleTextColor: color('text'),
    scheduleCourseColor: color('color'),
  );
  Future<void> toggle(bool enabled) async {
    if (enabled &&
        await schedulePlatform.invokeMethod<bool>('requestPermission') !=
            true) {
      if (!mounted) return;
      final action = await choose('系统通知权限已关闭', ['返回课表', '打开系统设置']);
      if (action == '打开系统设置') {
        await schedulePlatform.invokeMethod('notificationSettings');
      }
      return;
    }
    await edit((t) => t.reminders = enabled);
    await platformWrite;
    if (enabled &&
        Platform.isAndroid &&
        await schedulePlatform.invokeMethod<bool>('exact') == false &&
        mounted) {
      final action = await choose('允许精确闹钟可准点提醒', ['使用系统弹性提醒', '设置精确闹钟']);
      if (action == '设置精确闹钟') {
        await schedulePlatform.invokeMethod('requestExact');
      }
    }
  }

  Future<void> settings() async {
    final callbacks = CourseScheduleSettingsCallbacks(
      reloadSnapshot: () async {
        await platformWrite;
        return snapshot();
      },
      refreshCourses: school,
      openArchive: manage,
      pickSemesterStart: startDate,
      shareSchedule: share,
      toggleReminder: toggle,
      changeReminderAdvanceMinutes: (v) => edit((t) => t.advance = v),
      openHomeWidgets: () async {
        if (Platform.isAndroid &&
            await schedulePlatform.invokeMethod<bool>('pinWidget') == true) {
          return;
        }
        if (mounted) message('长按主屏幕，在小组件列表中选择咕嘎课程表');
      },
      updateScheduleOpacity: (v) => edit((t) => t.appearance['opacity'] = v),
      updateScheduleSlotHeight: (v) => edit((t) => t.appearance['height'] = v),
      updateScheduleFontScale: (v) => edit((t) => t.appearance['font'] = v),
      updateScheduleTextColor: (v) =>
          edit((t) => t.appearance['text'] = v.name),
      updateScheduleCourseColor: (v) =>
          edit((t) => t.appearance['color'] = v.name),
      resetScheduleDisplay: () => edit((t) => t.appearance.clear()),
    );
    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => CourseScheduleSettingsScreen(
          initialSnapshot: snapshot(),
          callbacks: callbacks,
          refreshCoursesSubtitle: '学校与教务 · 采集并预览',
        ),
      ),
    );
  }

  Future<void> menu(CourseMenuAction action) async {
    switch (action) {
      case CourseMenuAction.syncFromEdu:
        await school();
        break;
      case CourseMenuAction.switchTerm:
      case CourseMenuAction.archives:
        await manage();
        break;
      case CourseMenuAction.setSemesterStart:
        await startDate();
        break;
      case CourseMenuAction.cancelledCourses:
        await removed();
        break;
      case CourseMenuAction.addCustomCourse:
        await add();
        break;
      case CourseMenuAction.share:
        await share();
        break;
      case CourseMenuAction.settings:
        await settings();
        break;
    }
  }

  @override
  Widget build(BuildContext context) {
    final d = timetableWeekStartForPage(term.start, week - 1),
        blocks = term.blocks;
    final bg = {
      '米白': const Color(0xfffbf6ed),
      '薄荷': const Color(0xffe6f1e9),
      '浅蓝': const Color(0xffe9f1fc),
    }[term.appearance['background']];
    final background = Theme.of(context).brightness == Brightness.dark
        ? null
        : bg;
    final slots = blocks.fold(
      term.starts.length,
      (v, c) => v > c.endSection ? v : c.endSection,
    );
    return Scaffold(
      backgroundColor: background,
      body: SafeArea(
        child: RepaintBoundary(
          key: picture,
          child: ColoredBox(
            color: background ?? Theme.of(context).scaffoldBackgroundColor,
            child: TimetableWeekView(
              header: TimetableDateHeader(
                weekStart: d,
                academicWeek: week,
                termTitle: term.title,
                menu: CourseActionMenu(
                  onSelected: (a) => guarded(() => menu(a)),
                ),
                onPickSemesterStart: () => guarded(startDate),
                onSelectTerm: () => guarded(manage),
                onAdd: () => guarded(add),
                onBackToCurrentWeek: week == currentWeek
                    ? null
                    : () => pages.jumpToPage(currentWeek - 1),
              ),
              courses: blocks,
              weekStart: d,
              academicWeek: week,
              semesterStart: term.start,
              maxWeek: term.weeks,
              slotCount: slots,
              controller: pages,
              onWeekSettled: () {
                if (pages.hasClients) {
                  final page = (pages.page ?? 0).round() + 1;
                  if (week != page) setState(() => week = page);
                }
              },
              canDragWeek: true,
              onCourseTap: (c) => guarded(() => detail(c)),
              starts: term.periodsOn(d).starts,
              ends: term.periodsOn(d).ends,
              fontScale: value('font', 1),
              cardOpacity: value('opacity', .4),
              slotHeight: value('height', defaultSlotHeight),
              textColor: color('text').color,
              courseColor: color('color').color,
            ),
          ),
        ),
      ),
    );
  }
}
