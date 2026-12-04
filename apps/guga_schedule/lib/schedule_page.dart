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

import 'ai_import.dart';
import 'appearance_page.dart';
import 'course_sheet.dart';
import 'features/school_import/preview.dart';
import 'features/school_import/school_import.dart';
import 'features/workspaces/archives.dart';
import 'features/workspaces/transfer.dart';
import 'features/workspaces/workspace.dart';
import 'glass/scene.dart';
import 'glass_dock.dart';
import 'ios.dart';
import 'periods_page.dart';
import 'platform/calendar_sync.dart';
import 'platform/projection.dart';
import 'settings_tab.dart';
import 'theme_reveal.dart';
import 'today_page.dart';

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
  int get currentWeek => ((termDayIndex(term, schoolToday()) / 7).floor() + 1)
      .clamp(1, term.weeks);

  late int week = currentWeek;
  late final pages = PageController(initialPage: week - 1);
  // 必须在 initState 里取值：带初始值的 late 字段要到第一次读取才求值，
  // 那时已是改后的值，首次改开学日期或导入就不会重新定位到本周。
  late String selected;
  late DateTime firstDay;
  final picture = GlobalKey();
  int reminderCount = 0;

  /// 底栏标签：0 今天、1 课表、2 导入、3 设置。打开先停在今天。
  int tab = 0;

  /// 导入、设置首次切到时才构建，之后保留滚动位置。
  final visited = {0, 1};

  /// 今天页选中的日期；课表页点星期栏也改它。
  final selectedDay = ValueNotifier(schoolToday());

  /// 导入页底部搜索：搜索词交给学校目录筛选。
  final schoolQuery = TextEditingController();
  bool searching = false;

  /// 往下滚时底栏收起，往上滚、点小圆或换标签时展开。
  bool dockCollapsed = false;
  Future<void> platformWrite = Future.value();
  bool calendarBusy = false;
  Timer? clock;

  @override
  void initState() {
    super.initState();
    selected = term.id;
    firstDay = term.start;
    WidgetsBinding.instance.addObserver(this);
    widget.store.addListener(changed);
    timetableRequests.addListener(showTimetable);
    sync();
    // 取色上线前选的壁纸补算一次；图片损坏时保持原样显示。
    ensureWallpaperTint(widget.store).ignore();
    // 表头“今天还有几节课”随时间变化。
    clock = Timer.periodic(const Duration(minutes: 1), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    widget.store.removeListener(changed);
    timetableRequests.removeListener(showTimetable);
    clock?.cancel();
    pages.dispose();
    selectedDay.dispose();
    schoolQuery.dispose();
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
        final count = await projectSchedule(
          term,
          keepAlive: widget.store.book.keepAlive,
        );
        if (mounted && stamp == revision) reminderCount = count;
      } on PlatformException {
        if (mounted) message('系统提醒或小组件更新失败，返回课表可重试');
      } on MissingPluginException {
        /* Widget 测试无原生引擎。 */
      }
      if (mounted && stamp == revision && widget.store.book.calendarEnabled) {
        await guarded(() => syncCalendar(stamp));
      }
    });
  }

  Future<void> syncCalendar(int stamp) async {
    final book = widget.store.book;
    try {
      final id = await syncSystemCalendar(
        book.calendarId,
        book.active,
        () => mounted && stamp == revision,
      );
      if (id == null || id == book.calendarId) return;
      var recorded = false;
      try {
        if (!mounted || stamp != revision) return;
        await widget.store.change((b) => b.calendarId = id, expected: stamp);
        recorded = true;
      } finally {
        if (!recorded) await removeSystemCalendar(id);
      }
    } on PlatformException catch (error) {
      if (!mounted || stamp != revision) return;
      if (error.code == 'calendar_permission') {
        await widget.store.change(
          (b) => b.calendarEnabled = false,
          expected: stamp,
        );
        if (mounted) message('系统日历权限已关闭，已停止同步');
      } else {
        message(error.message ?? '系统日历同步失败，返回课表可重试');
      }
    }
  }

  Future<void> toggleCalendar(bool enabled) async {
    if (calendarBusy) return;
    setState(() => calendarBusy = true);
    try {
      if (enabled && !await requestCalendarPermission()) {
        if (mounted) message('未获得系统日历权限');
        return;
      }
      if (!mounted) return;
      final pending = platformWrite.then((_) async {
        if (!mounted) return;
        final id = widget.store.book.calendarId;
        var removed = false;
        if (!enabled && id != null) {
          try {
            await removeSystemCalendar(id);
            removed = true;
          } on PlatformException catch (error) {
            if (error.code != 'calendar_permission') rethrow;
            if (mounted) message('请恢复日历权限后重新开关同步，以删除旧日历');
          }
        }
        await widget.store.change((book) {
          book.calendarEnabled = enabled;
          if (removed) book.calendarId = null;
        });
      });
      platformWrite = pending.then<void>(
        (_) {},
        onError: (Object _, StackTrace _) {},
      );
      await pending;
    } finally {
      if (mounted) setState(() => calendarBusy = false);
    }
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

  /// [day] 来自今天页的「＋」：预选那天的星期和所在教学周。
  Future<void> editor([CourseBlock? course, DateTime? day]) {
    final stamp = revision, target = term.id, d = day ?? DateTime.now();
    final dayWeek = day == null ? null : teachingWeekOf(term, day);
    return showCourseSheet(
      context,
      course: course,
      currentWeek: week,
      maxWeek: term.weeks,
      starts: term.periodsOn(d).starts,
      ends: term.periodsOn(d).ends,
      weekday: day?.weekday,
      weeks: dayWeek == null ? null : {dayWeek},
      isCurrent: () => mounted && target == term.id,
      onAiImport: course == null ? aiImport : null,
      overlaps: (d) => term.overlaps(d, self: course),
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

  Future<void> aiImport() async {
    final saved = await Navigator.push<bool>(
      context,
      MaterialPageRoute(builder: (_) => AiImportPage(widget.store)),
    );
    if (mounted && saved == true) select(1);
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
      if (mounted && saved == true) select(1);
    }
  }

  Future<void> periods() => Navigator.push(
    context,
    MaterialPageRoute(builder: (_) => PeriodsPage(store: widget.store)),
  );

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
    final archives = listArchives();
    String time(DateTime t) =>
        '${t.month}月${t.day}日 ${t.hour.toString().padLeft(2, '0')}:'
        '${t.minute.toString().padLeft(2, '0')}';
    final action = await showModalBottomSheet<Object>(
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
            FutureBuilder(
              future: archives,
              builder: (ctx, snap) => IosGroup(
                header: '存档文件',
                footer: Platform.isIOS
                    ? '存在「文件」App › 我的 iPhone › 咕嘎课程表，卸载 App 也不会丢。存档含课程、教室和老师，不含学校账号。'
                    : '存在手机的「下载/咕嘎课程表」文件夹，卸载 App 也不会丢。存档含课程、教室和老师，不含学校账号。',
                children: [
                  IosRow(
                    key: const ValueKey('guga-archive-save'),
                    icon: Icons.inventory_2_rounded,
                    tint: const Color(0xFFFF9F0A),
                    title: '存档当前课表',
                    chevron: true,
                    onTap: () => Navigator.pop(ctx, '存档当前课表'),
                  ),
                  if (snap.connectionState != ConnectionState.done)
                    const IosRow(title: '正在读取存档…')
                  else if (snap.data case final folder?) ...[
                    for (final a in folder.files)
                      IosRow(
                        icon: Icons.description_rounded,
                        tint: const Color(0xFF8E8E93),
                        title: a.title,
                        subtitle: [
                          if (a.summary case final s?) ...[
                            if (s.term.isNotEmpty) s.term,
                            '${s.courses} 门课',
                          ] else
                            '无法读取',
                          time(a.modified),
                        ].join(' · '),
                        chevron: true,
                        onTap: () => Navigator.pop(ctx, a),
                      ),
                    if (folder.needsGrant)
                      IosRow(
                        key: const ValueKey('guga-archive-grant'),
                        icon: Icons.folder_open_rounded,
                        tint: const Color(0xFF3478F6),
                        title: '读取文件夹里的其它存档',
                        subtitle: '重装后或拷进来的存档，授权一次就能看到',
                        chevron: true,
                        onTap: () => Navigator.pop(ctx, '授权存档文件夹'),
                      ),
                  ] else
                    const IosRow(title: '读不到存档文件夹'),
                ],
              ),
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
    if (action is ScheduleArchive) return openArchive(action);
    if (action is! String) return;
    if (action == '授权存档文件夹') {
      if (await grantArchives() && mounted) await manage();
      return;
    }
    if (action == '存档当前课表') {
      final name = await input(action, value: '${term.name} 存档');
      if (name == null) return;
      await writeArchive(term, name);
      if (!mounted) return;
      message(Platform.isIOS ? '已存到「文件」App 的咕嘎课程表文件夹' : '已存到「下载/咕嘎课程表」');
      await manage();
      return;
    }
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
    await createTable(action);
  }

  /// 「新建课表」或「为当前课表新建学期」：先起名，再切过去。
  Future<void> createTable(String action) async {
    final stamp = revision;
    final name = await input(action);
    if (name == null) return;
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

  /// 课表页长按右下圆钮：添加课程之外的两种建课方式。
  Future<void> addMenu() async {
    final action = await showGlassMenu<String>(
      context,
      entries: const [
        GlassMenuEntry('add', '添加课程', Icons.add_rounded),
        GlassMenuEntry('ai', 'AI 识别截图', Icons.auto_awesome_outlined),
        GlassMenuEntry('table', '新建课表', Icons.table_chart_outlined),
      ],
    );
    if (!mounted || action == null) return;
    await switch (action) {
      'add' => editor(),
      'ai' => aiImport(),
      _ => createTable('新建课表'),
    };
  }

  /// 右下圆钮跟着标签换事做；今天页的「＋」给选中的那天加课，导入页是搜索，
  /// 设置页是深浅色开关（还没解锁时按住 1.3 秒打开开发者模式）。
  DockAction dockAction(DateTime day) => switch (tab) {
    0 => DockAction(
      icon: Icons.add_rounded,
      label: '给${day.month}月${day.day}日添加课程',
      onTap: () => guarded(() => editor(null, day)),
    ),
    1 => DockAction(
      icon: Icons.add_rounded,
      label: '添加课程，长按有更多方式',
      onTap: () => guarded(editor),
      onHold: () => guarded(addMenu),
    ),
    2 => DockAction(
      icon: Icons.search_rounded,
      label: '搜索学校或教务系统',
      onTap: () => setState(() => searching = true),
    ),
    _ => DockAction(
      icon: Theme.of(context).brightness == Brightness.dark
          ? Icons.light_mode_rounded
          : Icons.dark_mode_rounded,
      label: Theme.of(context).brightness == Brightness.dark
          ? '切换到浅色'
          : '切换到深色',
      onTap: () => guarded(toggleTheme),
      onHold: widget.store.book.developer
          ? null
          : () => guarded(unlockDeveloper),
      charge: true,
    ),
  };

  /// 切到和眼前相反的深浅色（顺带关掉「跟随手机」），从右下圆钮处揭开。
  Future<void> toggleTheme() {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final size = MediaQuery.sizeOf(context);
    const r = GugaDock.height / 2;
    final center = Offset(
      size.width - 16 - r,
      size.height - MediaQuery.paddingOf(context).bottom - 12 - r,
    );
    return ThemeReveal.run(
      context,
      center,
      () => widget.store.change((b) => b.theme = dark ? 'light' : 'dark'),
    );
  }

  Future<void> unlockDeveloper() async {
    await widget.store.change((b) => b.developer = true);
    message('咕嘎！开发者模式已打开，设置最下面多了一组');
  }

  void endSearch() {
    schoolQuery.clear();
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() => searching = false);
  }

  /// 点一份存档：恢复走导入预览（新建一张课表），或删除这个文件。
  Future<void> openArchive(ScheduleArchive a) async {
    final pick = await showIosActions(
      context,
      title: a.title,
      message: a.file,
      actions: ['恢复为新课表', '删除存档文件'],
      destructive: const {'删除存档文件'},
    );
    if (!mounted || pick == null) return;
    if (pick == '删除存档文件') {
      if (await choose('删除「${a.file}」？文件删除后无法恢复', ['取消', '确认删除']) != '确认删除') {
        return;
      }
      await deleteArchive(a.uri);
      if (!mounted) return;
      message('存档文件已删除');
      await manage();
      return;
    }
    if (a.summary == null) {
      throw const FormatException('这份文件不是咕嘎课程表的存档，或已损坏');
    }
    final stamp = revision;
    final draft = parseScheduleFile('${a.file}.json', a.text!, term);
    final saved = await Navigator.push<bool>(
      context,
      MaterialPageRoute(
        builder: (_) => ImportPreview(draft, widget.store, stamp),
      ),
    );
    if (mounted && saved == true) select(1);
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

  Future<void> appearance() => Navigator.push(
    context,
    MaterialPageRoute(
      builder: (_) => AppearancePage(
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
      if (tab != 1) setState(() => tab = 1);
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

  Future<void> editCourseInfo(
    CourseBlock c,
    Meeting base,
    int stamp,
    int shownWeek,
  ) async {
    const restore = '恢复教务原值';
    final field = await choose('修改课程信息', [
      '课程名',
      '教师',
      '教室',
      if (term.hasCourseInfoEdits(c)) restore,
    ]);
    if (!mounted || field == null) return;
    if (field == restore) {
      await restoreCourseInfo(c, stamp);
      return;
    }
    final original = switch (field) {
      '课程名' => c.name,
      '教师' => c.teacher ?? '',
      _ => c.location ?? '',
    };
    final value = await showIosInput(context, title: field, value: original);
    if (!mounted || value == null || value == original) return;
    if (field == '课程名') {
      await edit((t) => t.renameCourse(c.courseKey!, value), expected: stamp);
      return;
    }
    final rule = term.overrides
        .where((rule) => rule.id == c.overrideId)
        .firstOrNull;
    final sourceWeek = shownWeek - (rule?.weekOffset ?? 0);
    final available = base.weeks.isEmpty
        ? {for (var w = 1; w <= term.weeks; w++) w}
        : base.weeks;
    final scope = await choose('应用周次', [
      '全部周次',
      if (available.contains(sourceWeek)) '仅本周',
      '指定周次',
    ]);
    if (!mounted || scope == null) return;
    final selected = switch (scope) {
      '全部周次' => available,
      '仅本周' => {sourceWeek},
      _ => await SelectWeeksSheet.show(
        context,
        course: c,
        currentAcademicWeek: sourceWeek,
        sourceWeeks: available,
        totalTeachingWeeks: term.weeks,
      ),
    };
    if (!mounted || selected == null) return;
    await edit((t) {
      t.adjust(
        c,
        field == '教师'
            ? ScheduleOverrideType.changeTeacher
            : ScheduleOverrideType.changeRoom,
        selected,
        teacher: field == '教师' ? value : null,
        target: field == '教室'
            ? (
                weekday: base.weekday,
                startSection: base.startSection,
                endSection: base.endSection,
                newRoom: value,
              )
            : null,
      );
    }, expected: stamp);
  }

  Future<void> restoreCourseInfo(CourseBlock c, int stamp) async {
    final action = await showIosActions(
      context,
      title: '恢复教务原值',
      message: '恢复课程名和这条排课的教师、教室。',
      actions: ['恢复'],
    );
    if (mounted && action != null) {
      await edit((t) => t.restoreCourseInfo(c), expected: stamp);
    }
  }

  Future<void> detail(CourseBlock c, {int? shownWeek}) async {
    final academicWeek = shownWeek ?? week;
    final stamp = revision,
        base = term.meeting(c.meetingKey!),
        target = term.id;
    Future<bool?> cancel(BuildContext ctx, ScheduleOverride? old) =>
        CourseCancellationSheet.show(
          ctx,
          course: c,
          baseMeeting: base,
          totalTeachingWeeks: term.weeks,
          currentAcademicWeek: academicWeek,
          isCurrent: () => mounted && target == term.id,
          onDelete: (weeks) => edit(
            (t) => t.adjust(
              c,
              ScheduleOverrideType.cancel,
              weeks,
              editing: old?.type.affectsTime == true ? old?.id : null,
            ),
            expected: stamp,
          ),
        );
    await CourseDetailSheet.show(
      context,
      course: c,
      currentAcademicWeek: academicWeek,
      overrides: term.overrides,
      onEditInfo: c.source == CourseSource.edu.name
          ? () => guarded(() => editCourseInfo(c, base, stamp, academicWeek))
          : null,
      hasInfoEdits: term.hasCourseInfoEdits(c),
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
        baseMeeting: term.adjustable(c.meetingKey!),
        totalTeachingWeeks: term.weeks,
        isCurrent: () => mounted && target == term.id,
        currentAcademicWeek: academicWeek,
        existingOverride: old?.type == ScheduleOverrideType.changeTeacher
            ? null
            : old,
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
            editing: old?.type == ScheduleOverrideType.changeTeacher
                ? null
                : old?.id,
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

  /// 申请通知权限；被拒时提示去系统设置打开。
  Future<bool> notificationsAllowed() async {
    if (await schedulePlatform.invokeMethod<bool>('requestPermission') ==
        true) {
      return true;
    }
    if (!mounted) return false;
    final action = await choose('系统通知权限已关闭', ['返回课表', '打开系统设置']);
    if (action == '打开系统设置') {
      await schedulePlatform.invokeMethod('notificationSettings');
    }
    return false;
  }

  Future<void> toggle(bool enabled) async {
    if (enabled && !await notificationsAllowed()) return;
    // 直接用系统通知提醒；只有通知权限被关时才在上面提示去开。
    await edit((t) => t.reminders = enabled);
  }

  /// 走真实提醒同一条路（系统闹钟 → 广播 → 通知），退到桌面也能验证横幅。
  Future<void> testReminder() async {
    if (!await notificationsAllowed()) return;
    await schedulePlatform.invokeMethod('testReminder');
    if (mounted) message('5 秒后弹出测试提醒，可以先回到桌面或锁屏');
  }

  /// 常驻通知栏：卡片本身就是通知，先要通知权限；改完由 sync() 交给原生起停前台服务。
  /// iOS 上是锁屏实时活动，不需要通知权限，但用户可以在系统设置里单独关掉。
  Future<void> toggleKeepAlive(bool enabled) async {
    if (enabled) {
      if (Platform.isIOS) {
        if (await schedulePlatform.invokeMethod<bool>('liveActivity') != true) {
          if (!mounted) return;
          final action = await choose('实时活动需要 iOS 16.2 以上，并在系统设置里允许', [
            '返回',
            '打开系统设置',
          ]);
          if (action == '打开系统设置') {
            await schedulePlatform.invokeMethod('notificationSettings');
          }
          return;
        }
      } else if (!await notificationsAllowed()) {
        return;
      }
    }
    await widget.store.change((b) => b.keepAlive = enabled);
    if (enabled && mounted) {
      message(Platform.isIOS ? '锁屏和灵动岛会显示正在上或下一节课' : '已在通知栏常驻课程卡片；国产手机还要允许自启动');
    }
  }

  /// 横幅、后台运行、精确闹钟：哪项没开就给哪项的入口。
  Future<void> reminderSetup() async {
    final health =
        await schedulePlatform.invokeMapMethod<String, bool>(
          'reminderHealth',
        ) ??
        const {};
    if (!mounted) return;
    final exact = health['exact'] ?? true, battery = health['battery'] ?? true;
    const alarm = '开启闹钟和提醒', background = '允许后台运行', banner = '打开横幅通知';
    final action = await showIosActions(
      context,
      title: '让提醒准时弹出',
      message: [
        if (!exact) '「闹钟和提醒」未开启，提醒可能晚到',
        battery ? '后台运行：已允许' : '后台运行：未允许，省电时提醒可能被拦',
        '没有横幅时，在通知设置里打开「悬浮通知 / 横幅」',
        '小米、OPPO、vivo、华为等还要允许「自启动」，不要从最近任务里强行清掉',
      ].join('\n'),
      actions: [if (!exact) alarm, if (!battery) background, banner],
    );
    final method = switch (action) {
      alarm => 'exactAlarmSettings',
      background => 'allowBackground',
      banner => 'notificationSettings',
      _ => null,
    };
    if (method != null) await schedulePlatform.invokeMethod(method);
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
      selectedDay.value = schoolToday();
    } else if (index == 1 && tab == 1) {
      backToCurrentWeek();
    } else if (index != tab) {
      setState(() {
        visited.add(tab = index);
        dockCollapsed = false;
      });
    }
  }

  /// 只看竖向列表的手势方向：手指往上推（内容往下走）收起，往回拉展开。
  bool dockScroll(UserScrollNotification n) {
    if (n.metrics.axis != Axis.vertical) return false;
    final collapse = switch (n.direction) {
      ScrollDirection.reverse => true,
      ScrollDirection.forward => false,
      ScrollDirection.idle => dockCollapsed,
    };
    if (collapse != dockCollapsed) setState(() => dockCollapsed = collapse);
    return false;
  }

  /// 点提醒通知进来：不管停在哪一页，都回到课表的本周。
  void showTimetable() {
    if (!mounted) return;
    if (tab != 1) setState(() => tab = 1);
    // 切标签后课表这一帧才挂上 PageController，等它画出来再翻页。
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) backToCurrentWeek();
    });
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

  /// 点周课表的星期栏：切到今天页并选中那一天。
  void openDay(DateTime day) {
    selectedDay.value = day;
    if (tab != 0) {
      setState(() {
        tab = 0;
        dockCollapsed = false;
      });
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
    final today = schoolToday();
    var status = todayStatus();
    // 翻到别的周时，副标题改为提示本周是第几周，和「回到本周」配对。
    if (status.isNotEmpty && week != currentWeek) {
      status = '本周是第 $currentWeek 周';
    }
    const names = ['一', '二', '三', '四', '五', '六', '日'];
    final head = '周${names[today.weekday - 1]} ${today.month}/${today.day}';
    return status.isEmpty ? head : '$head · $status';
  }

  /// 「今天还有 N 节课」等；不在学期内时为空。
  String todayStatus() => todayScheduleStatus(term, DateTime.now());

  /// 标题行里两个胶囊（回到本周、学期）同高同字号，竖直中线对齐「第 N 周」这行字。
  static const titleLine = 26 * 1.2, pillHeight = 30.0;

  /// 只在离开本周时出现；点按区域撑满标题行高。
  /// 放不下完整胶囊（学期名长、屏幕窄）时退成同高的圆形图标钮，再放不下就不显示，
  /// 此时仍可再点一次底栏「课表」回到本周。
  Widget backToWeekPill(TimetableColors tokens) => LayoutBuilder(
    builder: (context, box) {
      const full = 114.0, compact = 46.0;
      if (box.maxWidth < compact) return const SizedBox.shrink();
      final icon = Icon(Icons.replay_rounded, size: 16, color: tokens.tagText);
      return Semantics(
        button: true,
        label: '回到本周',
        excludeSemantics: true,
        child: GestureDetector(
          key: const ValueKey('guga-back-to-week'),
          behavior: HitTestBehavior.opaque,
          onTap: backToCurrentWeek,
          child: Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: 8,
              vertical: (titleLine - pillHeight) / 2,
            ),
            child: box.maxWidth < full
                ? Container(
                    width: pillHeight,
                    height: pillHeight,
                    decoration: ShapeDecoration(
                      color: tokens.tagBackground,
                      shape: const CircleBorder(),
                    ),
                    child: icon,
                  )
                : Container(
                    height: pillHeight,
                    padding: const EdgeInsets.only(left: 10, right: 12),
                    decoration: ShapeDecoration(
                      color: tokens.tagBackground,
                      shape: const StadiumBorder(),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        icon,
                        const SizedBox(width: 4),
                        Text(
                          '回到本周',
                          maxLines: 1,
                          style: TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w600,
                            color: tokens.tagText,
                          ),
                        ),
                      ],
                    ),
                  ),
          ),
        ),
      );
    },
  );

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
                  Row(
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
                      Flexible(
                        child: AnimatedSwitcher(
                          duration: const Duration(milliseconds: 180),
                          transitionBuilder: (child, a) => FadeTransition(
                            opacity: a,
                            child: ScaleTransition(scale: a, child: child),
                          ),
                          child: week == currentWeek
                              ? const SizedBox.shrink()
                              : backToWeekPill(tokens),
                        ),
                      ),
                    ],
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
          Container(
            height: titleLine,
            alignment: Alignment.center,
            constraints: const BoxConstraints(maxWidth: 180),
            child: TextButton(
              key: const ValueKey('guga-term-chip'),
              onPressed: () => guarded(termMenu),
              style: TextButton.styleFrom(
                backgroundColor: tokens.tagBackground,
                foregroundColor: tokens.tagText,
                minimumSize: const Size(0, pillHeight),
                fixedSize: const Size.fromHeight(pillHeight),
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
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
    final text = scheduleText(term, Theme.of(context).brightness);
    if (blocks.isEmpty && term.courses.isEmpty) {
      return Column(
        children: [
          header,
          TimetableWeekdayHeader(
            d,
            withTimeGutter: true,
            onDayTap: preview ? null : openDay,
            today: schoolToday(),
          ),
          Expanded(
            child: CampusStateCard(
              icon: Icons.calendar_view_week_rounded,
              title: '暂无课表',
              message: '导入或添加课程后，即可按周查看。',
              actions: [
                FilledButton(
                  onPressed: () => select(2),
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
      onDayTap: preview ? null : openDay,
      today: schoolToday(),
      onCourseTap: (c) => guarded(() => detail(c)),
      starts: term.periodsOn(d).starts,
      ends: term.periodsOn(d).ends,
      fontScale: value('font', 1),
      cardOpacity: opacity ?? value('opacity', .55),
      slotHeight: value('height', defaultSlotHeight),
      textColor: text.color,
      tintedText: text.tinted,
      readableText: text.readable,
      uniformInactive: true,
      locationPrefix: '@',
      courseColor: color('color').color,
    );
  }

  @override
  Widget build(BuildContext context) {
    final ios = IosColors.of(context);
    // 键盘弹起时底栏留在键盘下面不跟着上移，列表底部改为让出键盘高度；
    // 底部搜索时底栏托着搜索框停在键盘上方。通知等把标签切走时搜索先收起。
    // 今天页之外，底栏上方再托一条「下一节」，列表底部一并让出。
    final searchOpen = searching && tab == 2,
        next = tab == 0 || searchOpen
            ? null
            : nextClassOf(term, DateTime.now()),
        pad = MediaQuery.paddingOf(context).bottom,
        keyboard = MediaQuery.viewInsetsOf(context).bottom,
        lift = (searchOpen && keyboard > pad ? keyboard : pad) + 12,
        dock =
            lift +
            GugaDock.height +
            (next == null ? 0 : NextClassBar.height + 10),
        inset = keyboard > dock ? keyboard : dock,
            // 收起时小条挪进底栏中间；列表底部仍按展开时让出，收展时内容不跳。
            collapsed =
            dockCollapsed && !searchOpen;
    return Scaffold(
      resizeToAvoidBottomInset: false,
      backgroundColor: ios.page,
      body: LiquidGlassScene(
        background: NotificationListener<UserScrollNotification>(
          onNotification: dockScroll,
          child: IndexedStack(
            index: tab,
            children:
                [
                      ColoredBox(
                        color: ios.page,
                        child: SafeArea(
                          bottom: false,
                          child: TodayPage(
                            store: widget.store,
                            day: selectedDay,
                            bottomInset: inset,
                            onImport: () => select(2),
                            onCourseTap: (c, w) =>
                                guarded(() => detail(c, shownWeek: w)),
                          ),
                        ),
                      ),
                      RepaintBoundary(
                        key: picture,
                        child: ScheduleBackdrop(
                          store: widget.store,
                          term: term,
                          child: SafeArea(child: timetable(pages)),
                        ),
                      ),
                      if (visited.contains(2))
                        ColoredBox(
                          color: ios.page,
                          child: SafeArea(
                            bottom: false,
                            child: SchoolDirectory(
                              widget.store,
                              query: schoolQuery,
                              bottomInset: inset,
                              onImported: () => select(1),
                              onImportFile: () => guarded(importFile),
                            ),
                          ),
                        )
                      else
                        const SizedBox.shrink(),
                      if (visited.contains(3))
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
                                toggleCalendar: calendarBusy
                                    ? null
                                    : toggleCalendar,
                                testReminder: testReminder,
                                reminderSetup: reminderSetup,
                                toggleKeepAlive: toggleKeepAlive,
                                widgets: widgets,
                                periods: periods,
                                appearance: appearance,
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
        ),
        overlay: Positioned(
          left: 16,
          right: 16,
          bottom: lift,
          // 搜索时系统返回先退出搜索。
          child: PopScope(
            canPop: !searchOpen,
            onPopInvokedWithResult: (didPop, _) {
              if (!didPop) endSearch();
            },
            child: ValueListenableBuilder(
              valueListenable: selectedDay,
              builder: (_, day, _) => Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  AnimatedSwitcher(
                    duration: const Duration(milliseconds: 250),
                    transitionBuilder: (child, a) => FadeTransition(
                      opacity: a,
                      child: SlideTransition(
                        position: Tween(
                          begin: const Offset(0, .25),
                          end: Offset.zero,
                        ).animate(a),
                        child: child,
                      ),
                    ),
                    child: next == null || collapsed
                        ? const SizedBox(width: double.infinity)
                        : Padding(
                            padding: const EdgeInsets.only(bottom: 10),
                            child: NextClassBar(
                              term,
                              next,
                              onTap: () => openDay(schoolToday()),
                            ),
                          ),
                  ),
                  GugaDock(
                    tab: tab,
                    onTab: select,
                    action: dockAction(day),
                    search: searchOpen ? schoolQuery : null,
                    onSearchEnd: endSearch,
                    collapsed: collapsed,
                    onExpand: () => setState(() => dockCollapsed = false),
                    accessory: next == null
                        ? null
                        : NextClassBar(
                            term,
                            next,
                            compact: true,
                            onTap: () => openDay(schoolToday()),
                          ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
