import 'package:shenliyuan/widgets/app_dialog.dart';
import 'dart:convert';
import 'dart:io';
import 'dart:async';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../widgets/app_page_background.dart';
import '../providers/edu_provider.dart';
import '../providers/theme_provider.dart';
import '../theme/app_colors.dart';
import '../models/exam_schedule.dart';
import '../services/exam_schedule_repository.dart';
import 'package:flutter/services.dart' show Clipboard, ClipboardData;
import '../services/academic_archive_exporter.dart';
import 'package:add_2_calendar/add_2_calendar.dart';
import 'package:share_plus/share_plus.dart';
import '../utils/share_position.dart';
import 'package:file_picker/file_picker.dart';
import '../widgets/glass_container.dart';
import '../features/academic/domain/academic_provider.dart';
import '../features/academic/application/academic_session_controller.dart';
import '../services/home_widget_service.dart';
import 'home_widget_settings_screen.dart';
import '../widgets/app_card.dart';
import '../providers/auth_provider.dart';
import '../widgets/app_bottom_sheet.dart';
import '../widgets/exam_notice_import_sheet.dart';
import '../theme/app_theme_tokens.dart';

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
    if (_authEpoch == auth?.accountSessionEpoch && _authUser == auth?.user?.id) {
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
    final now = DateTime.now();
    final year = now.year;
    if (now.month >= 8) {
      _currentSemester = '$year-${year + 1}-01';
    } else if (now.month <= 2) {
      _currentSemester = '${year - 1}-$year-01';
    } else {
      _currentSemester = '${year - 1}-$year-02';
    }
    _loadExams();
  }

  @override
  void dispose() {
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
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('请先登录后使用 AI 导入考试')));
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
            borderRadius: BorderRadius.vertical(top: Radius.circular(24))),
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
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(count == 0 ? '识别到的考试已在日程中' : '已添加 $count 场考试')));
    } finally {
      if (mounted) setState(() => _importing = false);
    }
  }

  Future<bool> _saveToLocal(List<ExamModel> next, int generation) async {
    next.sort((a, b) => a.startTime.compareTo(b.startTime));
    await _examRepository.save(next);
    if (!mounted || generation != _loadGeneration) return false;
    setState(() => _exams = next);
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
            border: OutlineInputBorder(),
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
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('已成功存档至：${file.savedPath}'),
            duration: const Duration(seconds: 5),
            action: SnackBarAction(
              label: '分享/打开',
              onPressed: () {
                Share.shareXFiles([XFile(file.shareFile.path)],
                    text: '沈理校园考试存档导出',
                    sharePositionOrigin: sharePosition(context));
              },
            ),
          ),
        );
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
        if (!next.any((e) =>
            e.name == exam.name && e.startTime == exam.startTime)) {
          next.add(exam);
        }
      }
      final count = next.length - _exams.length;
      failure = '考试保存失败，原日程已保留，请重试';
      if (count > 0 && !await _saveToLocal(next, generation)) return;
      if (!mounted || generation != _loadGeneration) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('成功导入 $count 场考试安排！')),
      );
    } catch (_) {
      if (!mounted || generation != _loadGeneration) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(failure)));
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

  String _formatExamDuration(DateTime start, DateTime end) {
    if (start.year == end.year &&
        start.month == end.month &&
        start.day == end.day) {
      return '${start.month}月${start.day}日 ${start.hour.toString().padLeft(2, '0')}:${start.minute.toString().padLeft(2, '0')} - ${end.hour.toString().padLeft(2, '0')}:${end.minute.toString().padLeft(2, '0')}';
    } else {
      return '${_formatTime(start)} - ${_formatTime(end)}';
    }
  }

  String _formatTime(DateTime time) {
    return '${time.month}月${time.day}日 ${time.hour.toString().padLeft(2, '0')}:${time.minute.toString().padLeft(2, '0')}';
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
              backgroundColor: Colors.red,
              foregroundColor: Colors.white,
            ),
            child: const Text('删除'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;

    // 先持久化再更新 UI：保存失败时保留旧列表，避免界面已删除而存档仍在。
    final remaining = List<ExamModel>.of(_exams)..remove(exam);
    try {
      await _examRepository.save(remaining);
    } catch (e) {
      debugPrint('删除考试保存失败: $e');
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('删除失败，已保留“${exam.name}”')),
      );
      return;
    }
    if (!mounted) return;
    setState(() => _exams = remaining);
    _syncWidget();
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('已删除 ${exam.name}')),
    );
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
        onSave: (exams) async {
          if (!mounted || generation != _loadGeneration) return false;
          final next = List<ExamModel>.of(_exams);
          if (index == null) {
            next.addAll(exams);
          } else {
            next[index] = exams.single;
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
    final isDark = Theme.of(context).brightness == Brightness.dark;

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

    return Scaffold(
      backgroundColor: AppPageBackground.color(context,
          isDark ? const Color(0xFF131720) : kCleanWarmBackgroundLight),
      appBar: AppBar(
        title: DropdownButtonHideUnderline(
          child: DropdownButton<String>(
            value: _currentSemester,
            // AppBar 右侧同时放置多个操作按钮时，必须让下拉框在剩余宽度内收缩，
            // 否则窄屏会触发 RenderFlex overflow，并在界面上显示调试溢出条。
            isExpanded: true,
            dropdownColor: isDark ? const Color(0xFF1E2235) : Colors.white,
            icon: Icon(
              Icons.arrow_drop_down,
              color: isDark ? Colors.white : Colors.black87,
            ),
            style: TextStyle(
              color: isDark ? Colors.white : Colors.black87,
              fontSize: 18,
              fontWeight: FontWeight.bold,
            ),
            onChanged: (String? newValue) {
              if (newValue != null) {
                if (mounted) {
                  setState(() {
                    _currentSemester = newValue;
                  });
                }
              }
            },
            items: availableSemesters.map<DropdownMenuItem<String>>((
              String value,
            ) {
              return DropdownMenuItem<String>(
                value: value,
                child: Text(
                  value,
                  style: TextStyle(color: isDark ? Colors.white : Colors.black),
                ),
              );
            }).toList(),
            selectedItemBuilder: (BuildContext context) {
              return availableSemesters.map<Widget>((String item) {
                return Center(
                  child: Text(
                    item,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: isDark ? Colors.white : Colors.black87,
                      fontSize: 18,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                );
              }).toList();
            },
          ),
        ),
        backgroundColor: AppPageBackground.color(context, Colors.transparent),
        elevation: 0,
        actions: [
          IconButton(
            icon: const Icon(Icons.widgets_outlined),
            tooltip: '桌面小组件',
            onPressed: () async {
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
              if (!context.mounted) return;
              await Navigator.of(context).push(
                MaterialPageRoute(
                  builder: (_) => const HomeWidgetSettingsScreen(),
                ),
              );
            },
          ),
          IconButton(
            icon: const Icon(Icons.file_upload_outlined),
            tooltip: '导入存档',
            onPressed: _loading || _importing || _loadError != null ? null : _importExams,
          ),
          IconButton(
            icon: const Icon(Icons.file_download_outlined),
            tooltip: '导出存档',
            onPressed: _loading || _importing ? null : _exportExams,
          ),
          PopupMenuButton<String>(
            tooltip: '添加考试', icon: const Icon(Icons.add),
            enabled: !_loading && !_importing && _loadError == null,
            onSelected: (value) {
              if (value == 'ai') {
                _openAIImport();
              } else {
                _showEditDialog();
              }
            },
            itemBuilder: (_) => const [
              PopupMenuItem(value: 'ai', child: Text('AI 导入考试')),
              PopupMenuItem(value: 'manual', child: Text('手动添加 / 粘贴 JSON')),
            ],
          ),
        ],
      ),
      body: _loading ? const Center(child: CircularProgressIndicator())
          : _loadError != null ? Center(child: Column(mainAxisSize: MainAxisSize.min, children: [
              Text(_loadError!), TextButton(onPressed: _loadExams, child: const Text('重试')),
            ]))
          : displayExams.isEmpty
          ? SafeArea(
              top: false,
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 8,
                ),
                child: AppContentSurface.card(
                  key: const ValueKey('exam-empty-panel'),
                  child: SizedBox.expand(
                    child: Center(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            Icons.event_note,
                            size: 64,
                            color: isDark ? Colors.white38 : Colors.grey[400],
                          ),
                          const SizedBox(height: 16),
                          Text(
                            '当前学期暂无考试安排',
                            style: TextStyle(
                              color: appContentSecondaryColor(
                                context,
                                isDark ? Colors.white54 : Colors.grey[600]!,
                              ),
                              fontSize: 16,
                            ),
                          ),
                          const SizedBox(height: 8),
                          Text(
                            '点击右上角 + 号添加',
                            style: TextStyle(
                              color: appContentSecondaryColor(
                                context,
                                isDark ? Colors.white38 : Colors.grey[500]!,
                              ),
                              fontSize: 13,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            )
          : ListView.builder(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
              itemCount: displayExams.length,
              itemBuilder: (context, index) {
                final exam = displayExams[index];
                final originalIndex = _exams.indexOf(exam);

                return Dismissible(
                  key: ValueKey(
                    '${exam.name}_${exam.startTime.millisecondsSinceEpoch}_$originalIndex',
                  ),
                  direction: DismissDirection.endToStart,
                  background: Container(
                    margin: const EdgeInsets.only(bottom: 12.0),
                    decoration: BoxDecoration(
                      color: Colors.red,
                      borderRadius: BorderRadius.circular(16),
                    ),
                    alignment: Alignment.centerRight,
                    padding: const EdgeInsets.only(right: 20),
                    child: const Icon(Icons.delete, color: Colors.white),
                  ),
                  confirmDismiss: (direction) async {
                    return await showAppDialog(
                      context: context,
                      builder: (BuildContext context) {
                        return AppAlertDialog(
                          title: const Text("确认删除"),
                          content: const Text("确定要删除这场考试吗？"),
                          actions: [
                            TextButton(
                              onPressed: () => Navigator.of(context).pop(false),
                              child: const Text("取消"),
                            ),
                            TextButton(
                              onPressed: () => Navigator.of(context).pop(true),
                              child: const Text(
                                "删除",
                                style: TextStyle(color: Colors.red),
                              ),
                            ),
                          ],
                        );
                      },
                    );
                  },
                  onDismissed: (direction) async {
                    // Dismissible 要求条目先离开树；存档写入失败时再把考试
                    // 放回列表，避免界面与本地数据分叉。
                    setState(() => _exams.remove(exam));
                    try {
                      await _examRepository.save(List<ExamModel>.of(_exams));
                      if (!mounted || !context.mounted) return;
                      _syncWidget();
                    } catch (e) {
                      debugPrint('侧滑删除保存失败: $e');
                      if (!mounted || !context.mounted) return;
                      setState(() => _exams.add(exam));
                      ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(content: Text('删除保存失败，“${exam.name}”已恢复')));
                      return;
                    }
                    if (!mounted || !context.mounted) return;
                    ScaffoldMessenger.of(
                      context,
                    ).showSnackBar(SnackBar(content: Text('已删除 ${exam.name}')));
                  },
                  child: Padding(
                    padding: const EdgeInsets.only(bottom: 12.0),
                    child: InkWell(
                      borderRadius: BorderRadius.circular(16),
                      onTap: () => _showEditDialog(exam, originalIndex),
                      child: Opacity(
                        opacity: exam.endTime.isBefore(now) ? 0.5 : 1.0,
                        child: GlassContainer(
                          padding: const EdgeInsets.all(16),
                          borderRadius: 16,
                          child: Row(
                            children: [
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      exam.name,
                                      style: TextStyle(
                                        fontSize: 16,
                                        fontWeight: FontWeight.bold,
                                        color: isDark
                                            ? Colors.white
                                            : const Color(0xFF1A1A2E),
                                      ),
                                    ),
                                    const SizedBox(height: 6),
                                    Row(
                                      children: [
                                        Icon(
                                          Icons.access_time,
                                          size: 14,
                                          color: isDark
                                              ? Colors.white54
                                              : Colors.grey[600],
                                        ),
                                        const SizedBox(width: 4),
                                        Expanded(
                                          child: Text(
                                            _formatExamDuration(
                                              exam.startTime,
                                              exam.endTime,
                                            ),
                                            style: TextStyle(
                                              fontSize: 13,
                                              color: isDark
                                                  ? Colors.white70
                                                  : Colors.grey[700],
                                            ),
                                          ),
                                        ),
                                      ],
                                    ),
                                  ],
                                ),
                              ),
                              const SizedBox(width: 12),
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 12,
                                  vertical: 8,
                                ),
                                decoration: BoxDecoration(
                                  color: AppColors.brandPrimary
                                      .withValues(alpha: 0.12),
                                  borderRadius: BorderRadius.circular(12),
                                ),
                                child: Column(
                                  children: [
                                    const Icon(
                                      Icons.location_on,
                                      color: AppColors.brandPrimary,
                                      size: 16,
                                    ),
                                    const SizedBox(height: 4),
                                    Text(
                                      exam.location.isNotEmpty
                                          ? exam.location
                                          : '未指定',
                                      style: const TextStyle(
                                        color: AppColors.brandPrimary,
                                        fontWeight: FontWeight.w700,
                                        fontSize: 12,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              const SizedBox(width: 8),
                              IconButton(
                                icon: Icon(
                                  Icons.edit_calendar,
                                  color: isDark
                                      ? Colors.white70
                                      : Colors.grey[600],
                                ),
                                tooltip: '添加到系统日历',
                                onPressed: () => _addToCalendar(exam),
                              ),
                              IconButton(
                                icon: Semantics(
                                  label: '删除考试',
                                  button: true,
                                  child: Icon(
                                    Icons.delete_outline,
                                    color: isDark
                                        ? Colors.red[300]
                                        : Colors.red[400],
                                  ),
                                ),
                                tooltip: '删除考试',
                                onPressed: () => _deleteExam(exam),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                );
              },
            ),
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
  });

  final ExamModel? exam;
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
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final exam = widget.exam;
    return AppAlertDialog(
      backgroundColor: isDark ? const Color(0xFF1E2235) : Colors.white,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      contentPadding: const EdgeInsets.all(24),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              exam == null ? '添加考试' : '编辑考试',
              style: const TextStyle(fontSize: 20, fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 16),
            if (exam == null) ...[
              SegmentedButton<bool>(
                segments: const [
                  ButtonSegment(value: false, label: Text('手动添加')),
                  ButtonSegment(value: true, label: Text('粘贴 JSON')),
                ],
                selected: {_isAiMode},
                onSelectionChanged: (Set<bool> newSelection) {
                  setState(() {
                    _isAiMode = newSelection.first;
                  });
                },
              ),
              const SizedBox(height: 16),
            ],
            if (_isAiMode) ...[
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: Theme.of(context)
                      .colorScheme
                      .secondaryContainer
                      .withValues(alpha: 0.5),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Icon(
                          Icons.lightbulb_outline,
                          size: 16,
                          color: Theme.of(context).colorScheme.secondary,
                        ),
                        const SizedBox(width: 4),
                        Text(
                          '使用步骤',
                          style: TextStyle(
                            fontWeight: FontWeight.bold,
                            fontSize: 14,
                            color: Theme.of(context).colorScheme.secondary,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Text(
                      '1. 点击下方按钮复制提示词；',
                      style: TextStyle(
                        fontSize: 13,
                        color: Theme.of(context).colorScheme.onSurfaceVariant,
                      ),
                    ),
                    Text(
                      '2. 将提示词与考试安排发给AI；',
                      style: TextStyle(
                        fontSize: 13,
                        color: Theme.of(context).colorScheme.onSurfaceVariant,
                      ),
                    ),
                    Text(
                      '3. 在下方粘贴 AI 回复的 JSON 代码。',
                      style: TextStyle(
                        fontSize: 13,
                        color: Theme.of(context).colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 16),
              ElevatedButton.icon(
                icon: const Icon(Icons.copy, size: 18),
                label: const Text('一键复制 AI 提示词'),
                style: ElevatedButton.styleFrom(
                  backgroundColor:
                      Theme.of(context).colorScheme.primaryContainer,
                  foregroundColor:
                      Theme.of(context).colorScheme.onPrimaryContainer,
                ),
                onPressed: () {
                  Clipboard.setData(ClipboardData(text: widget.promptText));
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(content: Text('提示词已复制！请前往 AI 助手处粘贴。')),
                  );
                },
              ),
              const SizedBox(height: 16),
              TextField(
                controller: _jsonCtrl,
                maxLines: 8,
                minLines: 5,
                decoration: InputDecoration(
                  hintText: '在此粘贴 AI 生成的 JSON 代码...',
                  border: const OutlineInputBorder(),
                  filled: true,
                  fillColor: Theme.of(context)
                      .colorScheme
                      .surfaceContainerHighest
                      .withValues(alpha: 0.3),
                ),
              ),
            ] else ...[
              TextField(
                controller: _nameCtrl,
                decoration: const InputDecoration(
                  labelText: '科目名称',
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 12),
              DropdownButtonFormField<String>(
                initialValue: _selectedSemester,
                decoration: const InputDecoration(
                  labelText: '归属学期',
                  border: OutlineInputBorder(),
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
                  final date = await showDatePicker(
                    context: context,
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
                    border: OutlineInputBorder(),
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
                        final time = await showTimePicker(
                          context: context,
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
                          border: OutlineInputBorder(),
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
                        final time = await showTimePicker(
                          context: context,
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
                          border: OutlineInputBorder(),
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
                  border: OutlineInputBorder(),
                ),
              ),
            ],
            if (_error != null) ...[
              const SizedBox(height: 12),
              Text(_error!, style: TextStyle(color: Theme.of(context).colorScheme.error)),
            ],
            const SizedBox(height: 24),
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                TextButton(
                  onPressed: () => Navigator.pop(context),
                  child: const Text('取消'),
                ),
                const SizedBox(width: 8),
                FilledButton(
                  onPressed: _saving ? null : _submit,
                  child: Text(_saving
                      ? '正在保存…'
                      : exam == null ? (_isAiMode ? '导入' : '添加') : '保存修改'),
                ),
              ],
            ),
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
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(saved ? '成功导入 ${exams.length} 场考试！' : '账号已切换，请重新打开'),
      ));
    }
  }

  Future<void> _submit() async {
    if (_isAiMode) {
      final code = _jsonCtrl.text.trim();
      if (code.isEmpty) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('请粘贴 JSON 代码！')),
        );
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
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('解析失败，请检查考试 JSON 格式')),
        );
        return;
      }
      await _commit(newExams);
      return;
    }

    if (_nameCtrl.text.trim().isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('科目名称不能为空')),
      );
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
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('结束时间不能早于开始时间')),
      );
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
