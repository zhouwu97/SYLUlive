import '../widgets/app_wheel_picker.dart';
import 'package:shenliyuan/utils/app_feedback.dart';
import '../widgets/settings/campus_segmented_control.dart';
import '../widgets/glass_capsule.dart';
import 'package:shenliyuan/widgets/app_dialog.dart';
import 'dart:convert';
import 'dart:io';
import 'dart:async';
import 'package:flutter/material.dart';
import '../services/school_sync.dart';
import 'school_sync_screen.dart';
import 'package:provider/provider.dart';
import '../widgets/app_page_background.dart';
import '../providers/edu_provider.dart';
import '../models/exam_schedule.dart';
import '../services/exam_schedule_repository.dart';
import 'package:flutter/services.dart' show Clipboard, ClipboardData;
import '../services/academic_archive_exporter.dart';
import 'package:add_2_calendar/add_2_calendar.dart';
import 'package:share_plus/share_plus.dart';
import '../utils/share_position.dart';
import 'package:file_picker/file_picker.dart';
import '../features/academic/domain/academic_provider.dart';
import '../features/academic/application/academic_session_controller.dart';
import '../services/home_widget_service.dart';
import 'home_widget_settings_screen.dart';
import '../widgets/app_card.dart';
import '../providers/auth_provider.dart';
import '../widgets/app_bottom_sheet.dart';
import '../widgets/exam_notice_import_sheet.dart';
import '../theme/app_palette.dart';
import '../theme/app_theme_tokens.dart';
import '../widgets/app_action_popup_menu.dart';
import '../widgets/settings/settings_section.dart';
import '../widgets/settings/settings_tile.dart';
import '../widgets/state_placeholder.dart';
import '../theme/app_colors.dart';
import 'package:timetable/timetable.dart' show CourseColorSlots, getCourseColor;
import '../widgets/fading_app_bar.dart';

class ExamScheduleScreen extends StatefulWidget {
  /// [examRepository] 仅供测试注入失败/桩实现；生产入口使用默认仓储。
  const ExamScheduleScreen({super.key, ExamScheduleRepository? examRepository})
      : _examRepositoryOverride = examRepository;

  final ExamScheduleRepository? _examRepositoryOverride;

  @override
  State<ExamScheduleScreen> createState() => _ExamScheduleScreenState();
}

class _ExamScheduleScreenState extends State<ExamScheduleScreen> {
  List<ExamModel> _exams = [];
  late final _examRepository =
      widget._examRepositoryOverride ?? ExamScheduleRepository();
  Timer? _syncTimer;
  SchoolSync? _schoolSync;
  List<ExamModel> _school = ExamScheduleRepository.school;
  void _schoolChanged() {
    if (!mounted || identical(_school, ExamScheduleRepository.school)) return;
    _school = ExamScheduleRepository.school;
    setState(() => _exams = ExamScheduleRepository.combine(
        _exams.where((e) => e.schoolId == null).toList()));
  }

  Future<void> _fetchSchool() async {
    final sync = _schoolSync!;
    final requested = _currentSemester;
    if (!sync.ready) await sync.restore();
    if (!mounted) return;
    if (!sync.ready) {
      await SchoolSyncScreen.open(context);
      return;
    }
    if (requested != _currentSemester) return;
    await sync.run(force: true, examTerm: requested);
    if (mounted && requested == _currentSemester && sync.status.isNotEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(sync.status)));
    }
  }

  AuthProvider? _auth;
  int? _authEpoch;
  int? _authUser;
  int _loadGeneration = 0;
  bool _loading = true;
  bool _importing = false;
  String? _loadError;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _schoolSync ??= context.read<SchoolSync?>()?..addListener(_schoolChanged);
    final auth = context.read<AuthProvider?>();
    if (identical(auth, _auth)) return;
    _auth?.removeListener(_sessionChanged);
    _auth = auth;
    _authEpoch = auth?.accountSessionEpoch;
    _authUser = auth?.user?.id;
    auth?.addListener(_sessionChanged);
  }

  void _sessionChanged() {
    final auth = _auth;
    if (_authEpoch == auth?.accountSessionEpoch &&
        _authUser == auth?.user?.id) {
      return;
    }
    _authEpoch = auth?.accountSessionEpoch;
    _authUser = auth?.user?.id;
    _syncTimer?.cancel();
    _loadGeneration++;
    // 登录失效通知先于本机日程清理到达，不能把旧账号的数据重新读回页面。
    if (auth == null || !auth.isLoggedIn || _authUser == null) {
      setState(() {
        _exams = [];
        _loading = false;
        _loadError = null;
      });
      return;
    }
    _exams = [];
    _loadExams();
  }

  late String _currentSemester;

  List<String> get _availableSemesters {
    final s = _exams.map((e) => e.semester).where((s) => s.isNotEmpty).toSet();
    final now = DateTime.now();
    int startYear = now.year - 4; // 默认往前推4年

    try {
      startYear = context.read<EduProvider>().enrollmentYear;
    } catch (_) {}

    int count = (now.year - startYear) + 2;
    if (count < 4) count = 4;

    for (int i = 0; i < count; i++) {
      int year = startYear + i;
      s.add('$year-${year + 1}-01');
      s.add('$year-${year + 1}-02');
    }

    if (!s.contains(_currentSemester)) {
      s.add(_currentSemester);
    }
    final list = s.toList();
    list.sort((a, b) => b.compareTo(a));
    return list;
  }

  @override
  void initState() {
    super.initState();
    _currentSemester = ExamScheduleRepository.currentSemester(DateTime.now());
    _loadExams();
  }

  @override
  void dispose() {
    _schoolSync?.removeListener(_schoolChanged);
    _auth?.removeListener(_sessionChanged);
    _syncTimer?.cancel();
    super.dispose();
  }

  Future<void> _loadExams() async {
    final generation = ++_loadGeneration;
    setState(() {
      _loading = true;
      _loadError = null;
    });
    try {
      final exams = await _examRepository.load();
      if (!mounted || generation != _loadGeneration) return;
      setState(() {
        _exams = List<ExamModel>.of(exams);
        _loading = false;
      });
      _syncWidget();
    } catch (_) {
      if (!mounted || generation != _loadGeneration) return;
      setState(() {
        _loading = false;
        _loadError = '考试安排读取失败，请重试';
      });
    }
  }

  Future<void> _openAIImport() async {
    final auth = _auth;
    if (auth == null || !auth.isLoggedIn || auth.user == null) {
      AppFeedback.info('请先登录后使用 AI 导入考试', context: context);
      return;
    }
    final epoch = auth.accountSessionEpoch;
    final userId = auth.user!.id;
    final semester = _currentSemester;
    bool isCurrent() =>
        mounted &&
        auth.isLoggedIn &&
        auth.user?.id == userId &&
        auth.accountSessionEpoch == epoch &&
        _currentSemester == semester;
    setState(() => _importing = true);
    try {
      final count = await showAppModalBottomSheet<int>(
        context: context,
        isScrollControlled: true,
        useRootNavigator: true,
        useSafeArea: true,
        isDismissible: false,
        enableDrag: false,
        showDragHandle: false,
        constraints: const BoxConstraints(maxWidth: 540),
        backgroundColor: AppThemeTokens.of(context).background,
        shape: const RoundedRectangleBorder(
            borderRadius: BorderRadius.vertical(top: Radius.circular(28))),
        builder: (_) => ExamNoticeImportSheet(
            auth: auth,
            semester: semester,
            isCurrent: isCurrent,
            save: (exams) =>
                _examRepository.addRecognized(exams, isCurrent: isCurrent)),
      );
      if (!isCurrent() || count == null) return;
      await _loadExams();
      if (!mounted || !isCurrent()) return;
      AppFeedback.success(count == 0 ? '识别到的考试已在日程中' : '已添加 $count 场考试', context: context);
    } finally {
      if (mounted) setState(() => _importing = false);
    }
  }

  Future<bool> _saveToLocal(List<ExamModel> next, int generation) async {
    next.sort((a, b) => a.startTime.compareTo(b.startTime));
    await _examRepository.save(next);
    if (!mounted || generation != _loadGeneration) return false;
    setState(() => _exams = ExamScheduleRepository.combine(next.where((x)=>x.schoolId==null).toList()));
    _syncWidget();
    return true;
  }

  Future<void> _exportExams() async {
    if (_exams.where((e) => e.semester == _currentSemester).isEmpty) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('当前学期没有可导出的考试')));
      return;
    }

    final exportSemester = _currentSemester;
    final exportExams =
        _exams.where((e) => e.semester == exportSemester).toList();
    final nameCtrl = TextEditingController(text: '考试存档_$_currentSemester');
    final route = DialogRoute<String>(
      context: context,
      builder: (ctx) => AppAlertDialog(
        title: const Text('导出存档'),
        content: TextField(
          controller: nameCtrl,
          decoration: const InputDecoration(
            labelText: '自定义文件名',
            suffixText: '.json',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, nameCtrl.text.trim()),
            child: const Text('确定导出'),
          ),
        ],
      ),
    );

    final fileName = await Navigator.of(context).push(route);
    await route.completed;
    nameCtrl.dispose();
    if (!mounted || fileName == null || fileName.isEmpty) return;

    try {
      final now = DateTime.now();

      final exportData = {
        'version': 1,
        'semester': exportSemester,
        'export_time': now.toIso8601String(),
        'exams': exportExams.map((e) => e.toJson()).toList(),
      };

      final file = await AcademicArchiveExporter.save(
          fileName: '$fileName.json',
          content: jsonEncode(exportData),
          folder: '考试存档');

      if (mounted) {
        AppFeedback.action('已成功存档至：${file.savedPath}', actionLabel: '分享/打开', onAction: () {
                Share.shareXFiles([XFile(file.shareFile.path)],
                    text: '沈理校园考试存档导出',
                    sharePositionOrigin: sharePosition(context));
              }, context: context);
      }
    } catch (e) {
      debugPrint('导出考试存档失败: $e');
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('导出失败: $e')));
      }
    }
  }

  Future<void> _importExams() async {
    final generation = _loadGeneration;
    var failure = '考试存档读取失败，请检查文件格式后重试';
    setState(() => _importing = true);
    try {
      final result = await FilePicker.platform.pickFiles(type: FileType.any);
      if (!mounted || generation != _loadGeneration || result == null) return;
      final file = result.files.single;
      final content = file.bytes != null
          ? utf8.decode(file.bytes!)
          : await File(file.path!).readAsString();
      if (!mounted || generation != _loadGeneration) return;
      final Map<String, dynamic> data = jsonDecode(content);
      final entries = data['exams'] as List;
      final next = List<ExamModel>.of(_exams);
      for (final entry in entries) {
        final exam = ExamModel.fromJson(entry);
        if (!next
            .any((e) => e.name == exam.name && e.startTime == exam.startTime)) {
          next.add(exam);
        }
      }
      final count = next.length - _exams.length;
      failure = '考试保存失败，原日程已保留，请重试';
      if (count > 0 && !await _saveToLocal(next, generation)) return;
      if (!mounted || generation != _loadGeneration) return;
      AppFeedback.success('成功导入 $count 场考试安排！', context: context);
    } catch (_) {
      if (!mounted || generation != _loadGeneration) return;
      AppFeedback.info(failure, context: context);
    } finally {
      if (mounted) setState(() => _importing = false);
    }
  }

  void _syncWidget() {
    _syncTimer?.cancel();
    _syncTimer = Timer(const Duration(milliseconds: 500), () async {
      AcademicIdentityKey? identity;
      try {
        identity = context.read<AcademicSessionController>().identity;
      } catch (_) {}
      await HomeWidgetService.syncExamData(
        _exams.map(
          (exam) => HomeWidgetExamEntry(
            name: exam.name,
            startTime: exam.startTime,
            endTime: exam.endTime,
            location: exam.location,
          ),
        ),
        identity: identity,
      );
    });
  }

  String generateExamPrompt() {
    final now = DateTime.now();
    return '''
你是一个专业的教务数据提取助手。请从以下文本中提取考试信息。
当前系统时间为：${now.year}年${now.month}月${now.day}日。
如果文本中只包含月日，请结合当前系统时间推算最合理的年份（例如，当前是12月，考试时间是1月，则年份应为下一年）。

请严格输出 JSON 数组格式，不要包含任何其他解释性文字，字段要求如下：
[
  {
    "name": "科目名称(如：大学物理)",
    "startTime": "YYYY-MM-DD HH:mm",
    "endTime": "YYYY-MM-DD HH:mm",
    "location": "考试地点"
  }
]
''';
  }

  void _addToCalendar(ExamModel exam) {
    final Event event = Event(
      title: '考试: ${exam.name}',
      description: '沈理校园 - 考试提醒',
      location: exam.location,
      startDate: exam.startTime,
      endDate: exam.endTime,
      iosParams: const IOSParams(
        reminder: Duration(hours: 1), // iOS: 提前1小时
      ),
    );
    Add2Calendar.addEvent2Cal(event);
  }

  Future<void> _deleteExam(ExamModel exam) async {
    final deletingGeneration = _loadGeneration;
    final confirmed = await showAppDialog<bool>(
      context: context,
      builder: (dialogContext) => AppAlertDialog(
        title: const Text('确认删除'),
        content: Text('确定要删除“${exam.name}”吗？'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            style: FilledButton.styleFrom(
              backgroundColor: AppColors.dangerFill,
              foregroundColor: Colors.white,
            ),
            child: const Text('删除'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted || deletingGeneration != _loadGeneration) {
      return;
    }

    // 先持久化再更新 UI：保存失败时保留旧列表，避免界面已删除而存档仍在。
    final remaining = List<ExamModel>.of(_exams)..remove(exam);
    try {
      await _examRepository.save(remaining);
    } catch (e) {
      debugPrint('删除考试保存失败: $e');
      if (!mounted) return;
      AppFeedback.error('删除失败，已保留“${exam.name}”', context: context);
      return;
    }
    if (!mounted || deletingGeneration != _loadGeneration) return;
    setState(() => _exams = ExamScheduleRepository.combine(remaining.where((x)=>x.schoolId==null).toList()));
    _syncWidget();
    AppFeedback.success('已删除 ${exam.name}', context: context);
  }

  void _showEditDialog([ExamModel? exam, int? index]) {
    final generation = _loadGeneration;
    showAppDialog<void>(
      context: context,
      builder: (_) => _ExamEditDialog(
        exam: exam,
        currentSemester: _currentSemester,
        availableSemesters: _availableSemesters,
        promptText: generateExamPrompt(),
        onDelete: exam == null ? null : () => _deleteExam(exam),
        onSave: (exams) async {
          if (!mounted || generation != _loadGeneration) return false;
          final next = List<ExamModel>.of(_exams);
          if (index == null) {
            next.addAll(exams);
          } else {
            final position = next.indexOf(exam!);
            if (position < 0) return false;
            next[position] = exams.single;
          }
          return _saveToLocal(next, generation);
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) =>
      AppPageBackground(builder: _buildPageWithBackground);

  Widget _buildPageWithBackground(BuildContext context) {
    final displayExams =
        _exams.where((e) => e.semester == _currentSemester).toList();

    final now = DateTime.now();
    displayExams.sort((a, b) {
      final aPast = a.endTime.isBefore(now);
      final bPast = b.endTime.isBefore(now);
      if (aPast && !bPast) return 1;
      if (!aPast && bPast) return -1;
      return a.startTime.compareTo(b.startTime);
    });
    final availableSemesters = _availableSemesters;

    final sync = context.watch<SchoolSync?>();
    final busy = _loading || _importing || _loadError != null;
    final upcoming =
        displayExams.where((exam) => !exam.endTime.isBefore(now)).toList();
    final past = displayExams.skip(upcoming.length).toList();

    return Scaffold(
      backgroundColor: AppPageBackground.color(
          context, AppThemeTokens.of(context).background),
      appBar: FadingAppBar(child: AppBar(
        title: const Text('考试安排'),
        backgroundColor: AppPageBackground.color(context, Colors.transparent),
        actions: [
          GlassCapsuleActions(children: [
            AppActionPopupMenu(
              icon: const Icon(Icons.more_horiz_rounded),
              entries: [
                if (sync != null && sync.supported) ...[
                  AppPopupAction(
                    value: 'school',
                    label: sync.busy ? '正在同步' : '从教务获取考试',
                    icon: Icons.sync,
                    enabled: !busy && !sync.busy,
                  ),
                  const AppPopupAction(
                    value: 'syncSettings',
                    label: '教务同步设置',
                    icon: Icons.settings_outlined,
                  ),
                ],
                const AppPopupAction(
                  value: 'widget',
                  label: '桌面小组件',
                  icon: Icons.widgets_rounded,
                ),
                AppPopupAction(
                  value: 'import',
                  label: '导入存档',
                  icon: Icons.file_open_rounded,
                  enabled: !busy,
                ),
                AppPopupAction(
                  value: 'export',
                  label: '导出存档',
                  icon: Icons.ios_share_rounded,
                  enabled: !_loading && !_importing,
                ),
              ],
              onSelected: (value) => switch (value) {
                'school' => _fetchSchool(),
                'syncSettings' => SchoolSyncScreen.open(context),
                'widget' => _openWidgetSettings(),
                'import' => _importExams(),
                _ => _exportExams(),
              },
            ),
            AppActionPopupMenu(
              tooltip: '添加考试',
              icon: const Icon(Icons.add_rounded),
              width: 220,
              entries: [
                AppPopupAction(
                  value: 'ai',
                  label: 'AI 导入考试',
                  icon: Icons.auto_awesome_rounded,
                  enabled: !busy,
                ),
                AppPopupAction(
                  value: 'manual',
                  label: '手动添加 / 粘贴 JSON',
                  icon: Icons.edit_rounded,
                  enabled: !busy,
                ),
              ],
              onSelected: (value) =>
                  value == 'ai' ? _openAIImport() : _showEditDialog(),
            ),
          ]),
        ],
      )),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _loadError != null
              ? StatePlaceholder(
                  icon: Icons.cloud_off_rounded,
                  title: _loadError!,
                  actionLabel: '重试',
                  onAction: _loadExams,
                )
              : Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 680),
                    child: ListView(
                      padding: const EdgeInsets.fromLTRB(16, 4, 16, 32),
                      children: [
                        Align(
                          alignment: Alignment.centerLeft,
                          child: _termPill(availableSemesters),
                        ),
                        const SizedBox(height: 12),
                        if (displayExams.isEmpty)
                          Padding(
                            padding: const EdgeInsets.only(top: 72),
                            child: StatePlaceholder(
                              icon: Icons.event_note_rounded,
                              title: '这学期还没有考试安排',
                              subtitle: '粘贴一条考试通知就能自动填好，也可以手动添加。',
                              actionLabel: 'AI 导入考试',
                              onAction: _openAIImport,
                            ),
                          )
                        else ...[
                          if (upcoming.isNotEmpty) _nextExam(upcoming.first),
                          if (upcoming.length > 1)
                            _examGroup('接下来', upcoming.skip(1)),
                          if (past.isNotEmpty) _examGroup('已结束', past),
                          SettingsSection(
                            children: [
                              SettingsTile(
                                title: 'AI 导入考试',
                                subtitle: '发通知截图或文字，自动填好',
                                onTap: _openAIImport,
                              ),
                              SettingsTile(
                                title: '桌面小组件',
                                subtitle: '不打开 App 也能看到倒计时',
                                onTap: _openWidgetSettings,
                              ),
                            ],
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
    );
  }

  Widget _termPill(List<String> semesters) {
    final tokens = AppThemeTokens.of(context);
    return AppActionPopupMenu(
      tooltip: '切换学期',
      width: 240,
      entries: [
        for (final semester in semesters)
          AppPopupAction(
            value: semester,
            label: _termLabel(semester),
            icon: Icons.event_rounded,
            selected: semester == _currentSemester,
          ),
      ],
      onSelected: (value) => setState(() => _currentSemester = value),
      child: Container(
        padding: const EdgeInsets.fromLTRB(14, 7, 8, 7),
        decoration: BoxDecoration(
          color: tokens.primaryContainer,
          borderRadius: BorderRadius.circular(999),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Flexible(
              child: Text(
                _termLabel(_currentSemester),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w600,
                  color: tokens.onPrimaryContainer,
                ),
              ),
            ),
            Icon(Icons.expand_more_rounded,
                size: 20, color: tokens.onPrimaryContainer),
          ],
        ),
      ),
    );
  }

  /// 「2026-2027-01」显示成「2026—2027 第一学期」，其他写法原样显示。
  String _termLabel(String semester) {
    final match = RegExp(r'^(\d{4})-(\d{4})-0?([123])$').firstMatch(semester);
    if (match == null) return semester;
    return '${match[1]}—${match[2]} '
        '第${'一二三'[int.parse(match[3]!) - 1]}学期';
  }

  /// 距考试还有几天，按日历日计算；开考后显示「进行中」。
  String _countdown(ExamModel exam) {
    final now = DateTime.now();
    if (exam.endTime.isBefore(now)) return '已结束';
    if (!exam.startTime.isAfter(now)) return '进行中';
    final days = DateUtils.dateOnly(exam.startTime)
        .difference(DateUtils.dateOnly(now))
        .inDays;
    return days == 0 ? '今天' : '$days 天后';
  }

  Widget _nextExam(ExamModel exam) {
    final tokens = AppThemeTokens.of(context);
    final countdown = _countdown(exam);
    final day = RegExp(r'^\d+').stringMatch(countdown);
    final start = exam.startTime;
    final secondary = TextStyle(
      fontSize: 14.5,
      height: 1.45,
      color: tokens.textSecondary,
    );
    return _dismissible(
      exam,
      radius: BorderRadius.circular(AppShape.of(context).lg),
      child: Padding(
        padding: const EdgeInsets.only(bottom: 14),
        child: AppCardSurface(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: tokens.card,
            borderRadius: BorderRadius.circular(AppShape.of(context).lg),
          ),
          child: Column(
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          day ?? countdown,
                          style: TextStyle(
                            fontSize: day == null ? 28 : 44,
                            height: 1.1,
                            fontWeight: FontWeight.w700,
                            color: tokens.textPrimary,
                          ),
                        ),
                        Text(
                          day == null ? exam.name : '天后，${exam.name}',
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: secondary,
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 12),
                  Flexible(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: [
                        Text(
                          '${start.month} 月 ${start.day} 日 '
                          '周${'一二三四五六日'[start.weekday - 1]}',
                          style: TextStyle(
                            fontSize: 16,
                            height: 1.5,
                            fontWeight: FontWeight.w700,
                            color: tokens.textPrimary,
                          ),
                        ),
                        Text(_timeRange(exam), style: secondary),
                        if (exam.location.isNotEmpty)
                          Text(
                            exam.location,
                            textAlign: TextAlign.end,
                            style: secondary,
                          ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              Row(
                children: [
                  Expanded(
                    child: FilledButton.icon(
                      onPressed: () => _addToCalendar(exam),
                      style: _pillButton(
                          tokens.primaryContainer, tokens.onPrimaryContainer),
                      icon: const Icon(Icons.event_rounded, size: 19),
                      label: const Text('加到系统日历'),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: FilledButton(
                      onPressed: () =>
                          _showEditDialog(exam, _exams.indexOf(exam)),
                      style:
                          _pillButton(tokens.surfaceMuted, tokens.textPrimary),
                      child: const Text('编辑'),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  ButtonStyle _pillButton(Color background, Color foreground) =>
      FilledButton.styleFrom(
        backgroundColor: background,
        foregroundColor: foreground,
        minimumSize: const Size(0, 40),
        padding: const EdgeInsets.symmetric(horizontal: 10),
        shape: const StadiumBorder(),
      );

  Widget _examGroup(String title, Iterable<ExamModel> exams) => SettingsSection(
        title: title,
        children: [for (final exam in exams) _examRow(exam)],
      );

  Widget _examRow(ExamModel exam) {
    final tokens = AppThemeTokens.of(context);
    final past = exam.endTime.isBefore(DateTime.now());
    return _dismissible(
      exam,
      child: InkWell(
        onTap: exam.schoolId != null
            ? null
            : () => _showEditDialog(exam, _exams.indexOf(exam)),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
          child: Row(
            children: [
              Container(
                width: 4,
                height: 36,
                decoration: BoxDecoration(
                  color: past
                      ? tokens.outline
                      : getCourseColor(exam.name,
                              palette: tokens.coursePalette,
                              slots: CourseColorSlots.of(context))
                          .withValues(alpha: 1),
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      exam.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w600,
                        color: past ? tokens.textSecondary : tokens.textPrimary,
                      ),
                    ),
                    Text(
                      [
                        '${exam.startTime.month} 月 ${exam.startTime.day} 日 '
                            '周${'一二三四五六日'[exam.startTime.weekday - 1]} '
                            '${_timeRange(exam)}',
                        if (exam.location.isNotEmpty) exam.location,
                        if (exam.needsReview)
                          '教务未列出，请核对'
                        else if (exam.schoolId != null)
                          '教务'
                        else if (ExamScheduleRepository.school.any(exam.matches))
                          '已匹配教务',
                        if(_exams.any(exam.clashes))'安排冲突，请核对',
                      ].join('，'),
                      style: TextStyle(
                        fontSize: 13,
                        height: 1.45,
                        color: tokens.textSecondary,
                      ),
                    ),
                  ],
                ),
              ),
              if (!past) ...[
                const SizedBox(width: 10),
                Text(
                  _countdown(exam),
                  style: TextStyle(fontSize: 15, color: tokens.textSecondary),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  String _timeRange(ExamModel exam) =>
      '${_clock(exam.startTime)}–${_clock(exam.endTime)}';

  String _clock(DateTime time) =>
      '${time.hour.toString().padLeft(2, '0')}:${time.minute.toString().padLeft(2, '0')}';

  /// 左滑删除；编辑弹窗里也有删除按钮。
  Widget _dismissible(
    ExamModel exam, {
    required Widget child,
    BorderRadius? radius,
  }) =>
      Dismissible(
        key: ValueKey(
          '${exam.name}_${exam.startTime.millisecondsSinceEpoch}_${_exams.indexOf(exam)}',
        ),
        direction: exam.schoolId != null
            ? DismissDirection.none
            : DismissDirection.endToStart,
        background: Container(
          decoration: BoxDecoration(color: Colors.red, borderRadius: radius),
          alignment: Alignment.centerRight,
          padding: const EdgeInsets.only(right: 20),
          child: const Icon(Icons.delete_rounded, color: Colors.white),
        ),
        // 确认、保存和列表更新都在 _deleteExam 里完成，保存失败时条目原样保留。
        confirmDismiss: (_) async {
          await _deleteExam(exam);
          return false;
        },
        child: child,
      );

  Future<void> _openWidgetSettings() async {
    _syncTimer?.cancel();
    AcademicIdentityKey? identity;
    try {
      identity = context.read<AcademicSessionController>().identity;
    } catch (_) {}
    await HomeWidgetService.syncExamData(
      _exams.map(
        (exam) => HomeWidgetExamEntry(
          name: exam.name,
          startTime: exam.startTime,
          endTime: exam.endTime,
          location: exam.location,
        ),
      ),
      identity: identity,
    );
    if (!mounted) return;
    await Navigator.of(context).push(
      MaterialPageRoute(builder: (_) => const HomeWidgetSettingsScreen()),
    );
  }
}

/// 独立管理考试编辑弹窗的输入控制器，确保在退场动画结束后再释放。
class _ExamEditDialog extends StatefulWidget {
  const _ExamEditDialog({
    required this.exam,
    required this.currentSemester,
    required this.availableSemesters,
    required this.promptText,
    required this.onSave,
    this.onDelete,
  });

  final ExamModel? exam;
  final VoidCallback? onDelete;
  final String currentSemester;
  final List<String> availableSemesters;
  final String promptText;
  final Future<bool> Function(List<ExamModel>) onSave;

  @override
  State<_ExamEditDialog> createState() => _ExamEditDialogState();
}

class _ExamEditDialogState extends State<_ExamEditDialog> {
  late final TextEditingController _nameCtrl;
  late final TextEditingController _locCtrl;
  late final TextEditingController _jsonCtrl;
  late String _selectedSemester;
  late DateTime _examDate;
  late TimeOfDay _startTime;
  late TimeOfDay _endTime;
  late bool _isAiMode;
  bool _saving = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    final exam = widget.exam;
    final now = DateTime.now();
    _nameCtrl = TextEditingController(text: exam?.name ?? '');
    _locCtrl = TextEditingController(text: exam?.location ?? '');
    _jsonCtrl = TextEditingController();
    _selectedSemester = exam?.semester ?? widget.currentSemester;
    _examDate = exam?.startTime ?? now;
    // 新建默认 9:00–11:00；用“当前+2 小时”在 22 点后会跨零点，提交被判结束早于开始。
    _startTime = exam == null
        ? const TimeOfDay(hour: 9, minute: 0)
        : TimeOfDay.fromDateTime(exam.startTime);
    _endTime = exam == null
        ? const TimeOfDay(hour: 11, minute: 0)
        : TimeOfDay.fromDateTime(exam.endTime);
    _isAiMode = exam == null;
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    _locCtrl.dispose();
    _jsonCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => PopScope<void>(
        canPop: !_saving,
        child: AbsorbPointer(absorbing: _saving, child: _dialog(context)),
      );

  Widget _dialog(BuildContext context) {
    final exam = widget.exam;
    return AppAlertDialog(
      title: Text(exam == null ? '添加考试' : '编辑考试'),
      actions: [
        if (widget.onDelete != null)
          TextButton(
            onPressed: () {
              Navigator.pop(context);
              widget.onDelete!();
            },
            style: TextButton.styleFrom(
              foregroundColor: Theme.of(context).colorScheme.error,
            ),
            child: const Text('删除'),
          ),
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('取消'),
        ),
        FilledButton(
          onPressed: _saving ? null : _submit,
          child: Text(_saving
              ? '正在保存…'
              : exam == null
                  ? (_isAiMode ? '导入' : '添加')
                  : '保存修改'),
        ),
      ],
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (exam == null) ...[
              CampusSegmentedControl<bool>(
                items: const [
                  CampusSegmentItem(value: false, label: '手动添加'),
                  CampusSegmentItem(value: true, label: '粘贴 JSON'),
                ],
                selectedValue: _isAiMode,
                onSelectionChanged: (value) =>
                    setState(() => _isAiMode = value),
              ),
              const SizedBox(height: 16),
            ],
            if (_isAiMode) ...[
              Text(
                '1. 复制提示词\n2. 把提示词和考试安排一起发给 AI\n3. 把 AI 回复的 JSON 粘贴到下面',
                style: TextStyle(
                  fontSize: 14,
                  height: 1.6,
                  color: AppThemeTokens.of(context).textSecondary,
                ),
              ),
              const SizedBox(height: 16),
              FilledButton.tonalIcon(
                style: AppThemeTokens.of(context).tonalButton,
                icon: const Icon(Icons.copy_rounded, size: 18),
                label: const Text('复制提示词'),
                onPressed: () {
                  Clipboard.setData(ClipboardData(text: widget.promptText));
                  AppFeedback.info('提示词已复制！请前往 AI 助手处粘贴。', context: context);
                },
              ),
              const SizedBox(height: 16),
              TextField(
                controller: _jsonCtrl,
                maxLines: 8,
                minLines: 5,
                decoration: const InputDecoration(hintText: '在此粘贴 JSON'),
              ),
            ] else ...[
              TextField(
                controller: _nameCtrl,
                decoration: const InputDecoration(
                  labelText: '科目名称',
                ),
              ),
              const SizedBox(height: 12),
              DropdownButtonFormField<String>(
                initialValue: _selectedSemester,
                decoration: const InputDecoration(
                  labelText: '归属学期',
                ),
                items: widget.availableSemesters
                    .map((s) => DropdownMenuItem(value: s, child: Text(s)))
                    .toList(),
                onChanged: (val) {
                  if (val != null) {
                    setState(() => _selectedSemester = val);
                  }
                },
              ),
              const SizedBox(height: 12),
              InkWell(
                onTap: () async {
                  final date = await showAppDatePicker(
                    context: context,
                    title: '考试日期',
                    initialDate: _examDate,
                    firstDate: DateTime(2000),
                    lastDate: DateTime(2100),
                  );
                  if (date != null && mounted) {
                    setState(() {
                      _examDate = date;
                    });
                  }
                },
                child: InputDecorator(
                  decoration: const InputDecoration(
                    labelText: '考试日期',
                  ),
                  child: Text(
                    '${_examDate.year}年${_examDate.month}月${_examDate.day}日',
                  ),
                ),
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: InkWell(
                      onTap: () async {
                        final time = await showAppTimePicker(
                          context: context,
                          title: '开始时间',
                          initialTime: _startTime,
                        );
                        if (time != null && mounted) {
                          setState(() {
                            _startTime = time;
                            final startMins =
                                _startTime.hour * 60 + _startTime.minute;
                            final endMins =
                                _endTime.hour * 60 + _endTime.minute;
                            if (endMins <= startMins) {
                              final newEndMins = startMins + 120;
                              _endTime = TimeOfDay(
                                hour: (newEndMins ~/ 60) % 24,
                                minute: newEndMins % 60,
                              );
                            }
                          });
                        }
                      },
                      child: InputDecorator(
                        decoration: const InputDecoration(
                          labelText: '开始时间',
                        ),
                        child: Text(
                          '${_startTime.hour.toString().padLeft(2, '0')}:${_startTime.minute.toString().padLeft(2, '0')}',
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: InkWell(
                      onTap: () async {
                        final time = await showAppTimePicker(
                          context: context,
                          title: '结束时间',
                          initialTime: _endTime,
                        );
                        if (time != null && mounted) {
                          setState(() {
                            _endTime = time;
                          });
                        }
                      },
                      child: InputDecorator(
                        decoration: const InputDecoration(
                          labelText: '结束时间',
                        ),
                        child: Text(
                          '${_endTime.hour.toString().padLeft(2, '0')}:${_endTime.minute.toString().padLeft(2, '0')}',
                        ),
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _locCtrl,
                decoration: const InputDecoration(
                  labelText: '考试地点',
                ),
              ),
            ],
            if (_error != null) ...[
              const SizedBox(height: 12),
              Text(_error!,
                  style: TextStyle(color: Theme.of(context).colorScheme.error)),
            ],
          ],
        ),
      ),
    );
  }

  Future<void> _commit(List<ExamModel> exams) async {
    if (_saving) return;
    setState(() {
      _saving = true;
      _error = null;
    });
    final bool saved;
    try {
      saved = await widget.onSave(exams);
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _error = '考试保存失败，请重试';
      });
      return;
    }
    if (!mounted) return;
    Navigator.pop(context);
    if (!saved || _isAiMode) {
      AppFeedback.info(saved ? '成功导入 ${exams.length} 场考试！' : '账号已切换，请重新打开', context: context);
    }
  }

  Future<void> _submit() async {
    if (_isAiMode) {
      final code = _jsonCtrl.text.trim();
      if (code.isEmpty) {
        AppFeedback.info('请粘贴 JSON 代码！', context: context);
        return;
      }
      final List<ExamModel> newExams;
      try {
        final List dynamicList = jsonDecode(code);
        newExams = dynamicList.map((e) {
          return ExamModel(
            name: e['name'],
            startTime: DateTime.parse(e['startTime']),
            endTime: DateTime.parse(e['endTime']),
            location: e['location'],
            semester: widget.currentSemester,
          );
        }).toList();
      } catch (_) {
        AppFeedback.error('解析失败，请检查考试 JSON 格式', context: context);
        return;
      }
      await _commit(newExams);
      return;
    }

    if (_nameCtrl.text.trim().isEmpty) {
      AppFeedback.info('科目名称不能为空', context: context);
      return;
    }

    final startDateTime = DateTime(
      _examDate.year,
      _examDate.month,
      _examDate.day,
      _startTime.hour,
      _startTime.minute,
    );
    final endDateTime = DateTime(
      _examDate.year,
      _examDate.month,
      _examDate.day,
      _endTime.hour,
      _endTime.minute,
    );

    if (endDateTime.isBefore(startDateTime)) {
      AppFeedback.info('结束时间不能早于开始时间', context: context);
      return;
    }

    await _commit([
      ExamModel(
        name: _nameCtrl.text.trim(),
        startTime: startDateTime,
        endTime: endDateTime,
        location: _locCtrl.text.trim(),
        semester: _selectedSemester,
      ),
    ]);
  }
}
