import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:share_plus/share_plus.dart';
import 'package:timetable/campus_theme.dart';
import 'package:timetable/timetable.dart';

import 'background_page.dart';
import 'course_sheet.dart';
import 'features/school_import/preview.dart';
import 'features/school_import/school_import.dart';
import 'features/workspaces/transfer.dart';
import 'features/workspaces/workspace.dart';
import 'glass/scene.dart';
import 'glass_dock.dart';
import 'ios.dart';
import 'platform/projection.dart';
import 'settings_tab.dart';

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

  /// 底栏标签：0 课表、1 导入、2 设置。
  int tab = 0;

  /// 导入、设置首次切到时才构建，之后保留滚动位置。
  final visited = {0};
  Future<void> platformWrite = Future.value();
  Timer? clock;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    widget.store.addListener(changed);
    sync();
    // 表头“今天还有几节课”随时间变化。
    clock = Timer.periodic(const Duration(minutes: 1), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    widget.store.removeListener(changed);
    clock?.cancel();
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
        if (mounted && stamp == revision) reminderCount = count;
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

  void message(String value) => showDockToast(context, value);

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
  Future<String?> choose(String title, List<String> choices) => showIosActions(
    context,
    title: title,
    actions: choices.where((c) => c != '取消').toList(),
    destructive: const {'确认删除'},
  );
  Future<String?> input(String label, {String value = ''}) =>
      showIosInput(context, title: label, value: value);

  Future<void> startDate() async {
    final stamp = revision;
    final date = await showIosDatePicker(
      context,
      initial: term.start,
      title: '开学第一周',
    );
    if (date != null) await edit((t) => t.start = date, expected: stamp);
  }

  Future<void> editor([CourseBlock? course]) {
    final stamp = revision, target = term.id, d = DateTime.now();
    return showCourseSheet(
      context,
      course: course,
      currentWeek: week,
      maxWeek: term.weeks,
      starts: term.periodsOn(d).starts,
      ends: term.periodsOn(d).ends,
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
      final saved = await Navigator.push<bool>(
        context,
        MaterialPageRoute(
          builder: (_) => ImportPreview(draft, widget.store, stamp),
        ),
      );
      if (mounted && saved == true) select(0);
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
    final ios = IosColors.of(context);
    Widget icon(bool current) => Container(
      width: 38,
      height: 38,
      decoration: BoxDecoration(
        color: current
            ? Theme.of(context).colorScheme.primary.withValues(alpha: .12)
            : ios.separator.withValues(alpha: .35),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Icon(
        current ? Icons.calendar_view_week_rounded : Icons.inventory_2_rounded,
        size: 21,
        color: current ? Theme.of(context).colorScheme.primary : ios.secondary,
      ),
    );
    final action = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: ios.page,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(14)),
      ),
      builder: (ctx) => SizedBox(
        height: MediaQuery.sizeOf(ctx).height * .75,
        child: ListView(
          padding: const EdgeInsets.only(bottom: 24),
          children: [
            Row(
              children: [
                const Expanded(child: IosLargeTitle('课表存档')),
                Padding(
                  padding: const EdgeInsets.only(right: 8, top: 6),
                  child: TextButton(
                    onPressed: () => Navigator.pop(ctx),
                    child: const Text(
                      '完成',
                      style: TextStyle(
                        fontSize: 16.5,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ),
              ],
            ),
            IosGroup(
              header: '课表',
              children: [
                for (final t in list)
                  IosRow(
                    leading: icon(t.id == term.id),
                    title: t.name,
                    subtitle:
                        '${t.fullTerm.replaceFirst(' 学年 ·', '')} · '
                        '${t.courses.length} 门课',
                    trailing: t.id == term.id
                        ? Icon(
                            Icons.check_rounded,
                            color: Theme.of(ctx).colorScheme.primary,
                          )
                        : null,
                    onTap: () => Navigator.pop(ctx, t.id),
                  ),
              ],
            ),
            IosGroup(
              header: '新建',
              children: [
                for (final (a, i, c) in const [
                  ('新建课表', Icons.add_rounded, Color(0xFF3478F6)),
                  ('为当前课表新建学期', Icons.event_rounded, Color(0xFF30C15B)),
                  ('存档当前课表', Icons.inventory_2_rounded, Color(0xFFFF9F0A)),
                ])
                  IosRow(
                    icon: i,
                    tint: c,
                    title: a,
                    chevron: true,
                    onTap: () => Navigator.pop(ctx, a),
                  ),
              ],
            ),
            const SizedBox(height: 8),
            IosGroup(
              children: [
                IosPressable(
                  onTap: () => Navigator.pop(ctx, '删除当前学期'),
                  child: SizedBox(
                    height: 50,
                    child: Center(
                      child: Text(
                        '删除当前学期',
                        style: TextStyle(
                          fontSize: 16.5,
                          color: Theme.of(ctx).colorScheme.error,
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
    if (!mounted || action == null || stamp != revision) return;
    if (list.any((t) => t.id == action)) {
      await widget.store.change((b) => b.activeId = action, expected: stamp);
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

  Future<void> disconnect() async {
    final stamp = revision;
    await forgetSchool(term);
    await edit((t) => t.school = null, expected: stamp);
    if (mounted) message('本课表的学校会话已清除');
  }

  Future<void> licenses() async {
    final texts = await Future.wait(
      [
        'warehouse-MIT.txt',
        'nju-Apache-2.0.txt',
        'icon.txt',
        'AndroidLiquidGlass-Apache-2.0.txt',
        'design-systems-MIT.txt',
      ].map((p) => rootBundle.loadString('assets/licenses/$p')),
    );
    if (!mounted) return;
    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (context) {
          final ios = IosColors.of(context);
          return Scaffold(
            backgroundColor: ios.page,
            appBar: AppBar(
              title: const Text('第三方许可'),
              backgroundColor: ios.page,
              scrolledUnderElevation: 0,
            ),
            body: ListView(
              padding: EdgeInsets.fromLTRB(
                16,
                8,
                16,
                MediaQuery.paddingOf(context).bottom + 24,
              ),
              children: [
                for (final text in texts)
                  Container(
                    margin: const EdgeInsets.only(bottom: 16),
                    padding: const EdgeInsets.all(16),
                    decoration: BoxDecoration(
                      color: ios.cell,
                      borderRadius: BorderRadius.circular(iosCellRadius),
                    ),
                    child: SelectableText(
                      // 英文许可证按 80 列硬换行，在手机上会断得参差不齐；
                      // 只合并段内换行，缩进行、列表和中文保持原样。
                      text.trim().replaceAll(
                        RegExp(r'(?<=[\x21-\x7E])\n(?=[A-Za-z0-9"(])'),
                        ' ',
                      ),
                      style: TextStyle(
                        fontSize: 13,
                        height: 1.5,
                        color: ios.secondary,
                      ),
                    ),
                  ),
              ],
            ),
          );
        },
      ),
    );
  }

  Future<void> background() => Navigator.push(
    context,
    MaterialPageRoute(
      builder: (_) => BackgroundPage(
        store: widget.store,
        guard: guarded,
        timetable: (controller, opacity) =>
            timetable(controller, opacity: opacity, preview: true),
      ),
    ),
  );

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
      // 截图要求课表标签正在绘制；截完回到原来的标签。
      final back = tab;
      if (tab != 0) setState(() => tab = 0);
      try {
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
      } finally {
        if (mounted && back != tab) setState(() => tab = back);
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
    String name(ScheduleOverride o) =>
        term.courses
            .where((c) => c.courseKey == o.courseKey)
            .firstOrNull
            ?.name ??
        '来源已移除';
    final id = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: IosColors.of(context).page,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(14)),
      ),
      builder: (ctx) => ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(ctx).height * .75,
        ),
        child: ListView(
          shrinkWrap: true,
          padding: const EdgeInsets.only(bottom: 24),
          children: [
            const IosLargeTitle('已删除的课程'),
            IosGroup(
              footer: '恢复后，这门课会重新出现在原来的周次里。',
              children: [
                for (final o in rules)
                  IosRow(
                    title: name(o),
                    subtitle:
                        '第 ${(o.affectedWeeks.toList()..sort()).join('、')} 周',
                    trailing: Text(
                      o.type == ScheduleOverrideType.cancel ? '恢复' : '移除调整',
                      style: TextStyle(
                        fontSize: 16,
                        color: Theme.of(ctx).colorScheme.primary,
                      ),
                    ),
                    onTap: () => Navigator.pop(ctx, o.id),
                  ),
              ],
            ),
          ],
        ),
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

  Future<void> widgets() async {
    if (Platform.isAndroid) {
      const sizes = {'小号 2×2': 'small', '大号 4×2': 'large'};
      final size = await choose('选择小组件大小', sizes.keys.toList());
      if (size == null) return;
      if (await schedulePlatform.invokeMethod<bool>('pinWidget', sizes[size]) ==
          true) {
        return;
      }
    }
    if (mounted) message('长按主屏幕，在小组件列表中选择咕嘎课程表');
  }

  void select(int index) {
    if (index == 0 && tab == 0) {
      backToCurrentWeek();
    } else if (index != tab) {
      setState(() => visited.add(tab = index));
    }
  }

  void backToCurrentWeek() {
    if (week == currentWeek) return;
    if (pages.hasClients) {
      pages.animateToPage(
        currentWeek - 1,
        duration: const Duration(milliseconds: 320),
        curve: Curves.easeOutCubic,
      );
    } else {
      setState(() => week = currentWeek);
    }
  }

  Future<void> termMenu() async {
    final list = widget.store.book.tables, stamp = revision;
    final action = await showGlassMenu<String>(
      context,
      top: MediaQuery.paddingOf(context).top + 52,
      entries: [
        for (final t in list)
          GlassMenuEntry(
            'table:${t.id}',
            list.where((o) => o.headerTerm == t.headerTerm).length > 1
                ? '${t.name} · ${t.headerTerm}'
                : t.headerTerm,
            t.id == term.id ? Icons.check_rounded : Icons.outlined_flag_rounded,
            current: t.id == term.id,
          ),
        null,
        const GlassMenuEntry('start', '设置开学日期', Icons.event_outlined),
        const GlassMenuEntry('manage', '课表存档与管理', Icons.inventory_2_outlined),
        const GlassMenuEntry('removed', '已删除的课程', Icons.restore_rounded),
      ],
    );
    if (!mounted || action == null) return;
    if (action.startsWith('table:')) {
      final id = action.substring(6);
      if (id != term.id) {
        await widget.store.change((b) => b.activeId = id, expected: stamp);
      }
    } else if (action == 'start') {
      await startDate();
    } else if (action == 'manage') {
      await manage();
    } else {
      await removed();
    }
  }

  String todayLine() {
    final today = schoolToday(), status = todayStatus();
    const names = ['一', '二', '三', '四', '五', '六', '日'];
    final head = '周${names[today.weekday - 1]} ${today.month}/${today.day}';
    return status.isEmpty ? head : '$head · $status';
  }

  /// 「今天还有 N 节课」等；不在学期内时为空。
  String todayStatus() {
    final now = DateTime.now(), today = schoolToday();
    final start = timetableWeekStartForPage(term.start, 0);
    final days = DateTime.utc(
      today.year,
      today.month,
      today.day,
    ).difference(DateTime.utc(start.year, start.month, start.day)).inDays;
    if (days < 0 || days >= term.weeks * 7) return '';
    final todays = term.blocks
        .where(
          (c) => c.weekday == today.weekday && c.isActiveInWeek(days ~/ 7 + 1),
        )
        .toList();
    if (todays.isEmpty) return '今天没课';
    final ends = term.periodsOn(today).ends;
    String two(int v) => v.toString().padLeft(2, '0');
    final clockNow = '${two(now.hour)}:${two(now.minute)}';
    final left = todays.where((c) {
      final end =
          term.customClock(c)?.$2 ??
          (c.endSection <= ends.length ? ends[c.endSection - 1] : '23:59');
      return end.compareTo(clockNow) > 0;
    }).length;
    return left == 0 ? '今天的课已上完' : '今天还有 $left 节课';
  }

  Widget titleBar(BuildContext context) {
    final tokens = TimetableColors.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 8, 16, 6),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () => guarded(startDate),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '第 $week 周',
                    style: TextStyle(
                      color: tokens.textPrimary,
                      fontSize: 26,
                      fontWeight: FontWeight.w800,
                      height: 1.2,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    todayLine(),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 13,
                      color: tokens.contentSecondary,
                    ),
                  ),
                ],
              ),
            ),
          ),
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 180),
            child: TextButton(
              key: const ValueKey('guga-term-chip'),
              onPressed: () => guarded(termMenu),
              style: TextButton.styleFrom(
                backgroundColor: tokens.tagBackground,
                foregroundColor: tokens.tagText,
                minimumSize: const Size(0, 34),
                padding: const EdgeInsets.only(left: 12, right: 8),
                shape: const StadiumBorder(),
                textStyle: const TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                ),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Flexible(
                    child: Text(
                      term.headerTerm,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  const Icon(Icons.expand_more_rounded, size: 18),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// 课表本体（不含背景）。背景页的实时预览用自己的翻页控制器、不响应点按。
  Widget timetable(
    PageController controller, {
    double? opacity,
    bool preview = false,
  }) {
    final d = timetableWeekStartForPage(term.start, week - 1),
        blocks = term.blocks;
    final slots = blocks.fold(
      term.starts.length,
      (v, c) => v > c.endSection ? v : c.endSection,
    );
    final header = titleBar(context);
    if (blocks.isEmpty && term.courses.isEmpty) {
      return Column(
        children: [
          header,
          TimetableWeekdayHeader(d, withTimeGutter: true),
          Expanded(
            child: CampusStateCard(
              icon: Icons.calendar_view_week_rounded,
              title: '暂无课表',
              message: '导入或添加课程后，即可按周查看。',
              actions: [
                FilledButton(
                  onPressed: () => select(1),
                  child: const Text('从学校导入'),
                ),
                OutlinedButton(
                  onPressed: () => guarded(importFile),
                  child: const Text('从文件导入'),
                ),
                TextButton(
                  onPressed: () => guarded(editor),
                  child: const Text('手动添加课程'),
                ),
              ],
            ),
          ),
          if (!preview) const SizedBox(height: GugaDock.height + 24),
        ],
      );
    }
    return TimetableWeekView(
      header: header,
      courses: blocks,
      weekStart: d,
      academicWeek: week,
      semesterStart: term.start,
      maxWeek: term.weeks,
      slotCount: slots,
      controller: controller,
      onWeekSettled: () {
        if (!preview && pages.hasClients) {
          final page = (pages.page ?? 0).round() + 1;
          if (week != page) setState(() => week = page);
        }
      },
      canDragWeek: !preview,
      onCourseTap: (c) => guarded(() => detail(c)),
      starts: term.periodsOn(d).starts,
      ends: term.periodsOn(d).ends,
      fontScale: value('font', 1),
      cardOpacity: opacity ?? value('opacity', .55),
      slotHeight: value('height', defaultSlotHeight),
      textColor: color('text').color,
      courseColor: color('color').color,
    );
  }

  @override
  Widget build(BuildContext context) {
    final ios = IosColors.of(context);
    // 键盘弹起时底栏留在键盘下面不跟着上移，列表底部改为让出键盘高度。
    final dock = MediaQuery.paddingOf(context).bottom + 12 + GugaDock.height,
        keyboard = MediaQuery.viewInsetsOf(context).bottom,
        inset = keyboard > dock ? keyboard : dock;
    return Scaffold(
      resizeToAvoidBottomInset: false,
      backgroundColor: ios.page,
      body: LiquidGlassScene(
        background: IndexedStack(
          index: tab,
          children:
              [
                    RepaintBoundary(
                      key: picture,
                      child: ScheduleBackdrop(
                        store: widget.store,
                        term: term,
                        child: SafeArea(child: timetable(pages)),
                      ),
                    ),
                    if (visited.contains(1))
                      ColoredBox(
                        color: ios.page,
                        child: SafeArea(
                          bottom: false,
                          child: SchoolDirectory(
                            widget.store,
                            bottomInset: inset,
                            onImported: () => select(0),
                            onImportFile: () => guarded(importFile),
                          ),
                        ),
                      )
                    else
                      const SizedBox.shrink(),
                    if (visited.contains(2))
                      ColoredBox(
                        color: ios.page,
                        child: SafeArea(
                          bottom: false,
                          child: SettingsTab(
                            store: widget.store,
                            currentWeek: currentWeek,
                            today: todayStatus(),
                            guard: guarded,
                            bottomInset: inset,
                            actions: SettingsActions(
                              manage: manage,
                              startDate: startDate,
                              share: share,
                              removed: removed,
                              toggleReminder: toggle,
                              widgets: widgets,
                              periods: () => periods(revision),
                              background: background,
                              disconnect: disconnect,
                              licenses: licenses,
                            ),
                          ),
                        ),
                      )
                    else
                      const SizedBox.shrink(),
                  ].indexed
                  .map((e) => TickerMode(enabled: e.$1 == tab, child: e.$2))
                  .toList(),
        ),
        overlay: Positioned(
          left: 16,
          right: 16,
          bottom: MediaQuery.paddingOf(context).bottom + 12,
          child: GugaDock(
            tab: tab,
            onTab: select,
            onAdd: () => guarded(editor),
          ),
        ),
      ),
    );
  }
}
