import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';

import '../../providers/auth_provider.dart';
import '../../providers/course_schedule_provider.dart';
import '../../services/schedule/course_notice_import.dart';
import '../../theme/app_theme_tokens.dart';
import 'course_preview_tile.dart';

typedef CourseNoticeImportOutcome = ({
  int count,
  int firstWeek,
  bool conflicts,
});

class CourseNoticeImportSheet extends StatefulWidget {
  const CourseNoticeImportSheet({
    super.key,
    required this.auth,
    required this.schedule,
    required this.semesterStart,
    required this.isCurrent,
  });

  final AuthProvider auth;
  final CourseScheduleProvider schedule;
  final DateTime semesterStart;
  final bool Function() isCurrent;

  @override
  State<CourseNoticeImportSheet> createState() =>
      _CourseNoticeImportSheetState();
}

class _CourseNoticeImportSheetState extends State<CourseNoticeImportSheet> {
  final _text = TextEditingController();
  String? _referenceDate;
  late final _service = CourseNoticeImportService(widget.auth.dio);
  late final _authEpoch = widget.auth.accountSessionEpoch;
  late final _userId = widget.auth.user!.id;
  Uint8List? _image;
  List<String> _classes = const [];
  String? _selectedClass;
  List<CustomCourseDraft>? _previewDrafts;
  String? _error;
  CancelToken? _request;
  bool _picking = false;
  bool _saving = false;

  bool get _busy => _picking || _request != null || _saving;
  bool get _hasInput => _image != null || _text.text.trim().isNotEmpty;

  @override
  void dispose() {
    _request?.cancel();
    _text.dispose();
    super.dispose();
  }

  void _contentChanged() {
    _classes = const [];
    _selectedClass = null;
    _previewDrafts = null;
    _referenceDate = null;
    _error = null;
  }

  void _checkScope() {
    if (!widget.isCurrent()) {
      throw const CourseNoticeImportException('账号或学期已切换，请重新打开课表导入');
    }
  }

  Future<void> _pickImage() async {
    FocusScope.of(context).unfocus();
    setState(() {
      _picking = true;
      _error = null;
    });
    try {
      _checkScope();
      final file = await ImagePicker().pickImage(
        source: ImageSource.gallery,
        maxWidth: 2400,
        maxHeight: 2400,
        requestFullMetadata: false,
      );
      if (file == null || !mounted) return;
      if (await file.length() > 24 * 1024 * 1024) {
        throw const FormatException('图片超过 24 MB');
      }
      final prepared =
          await compute(prepareCourseNoticeImage, await file.readAsBytes());
      if (!mounted) return;
      _checkScope();
      setState(() {
        _image = prepared;
        _contentChanged();
      });
    } on CourseNoticeImportException catch (error) {
      if (mounted) setState(() => _error = error.message);
    } catch (_) {
      if (mounted) {
        setState(() => _error = '图片无法读取，请裁剪或另存为 JPG、PNG 后重试');
      }
    } finally {
      if (mounted) setState(() => _picking = false);
    }
  }

  Future<void> _recognize() async {
    if (_busy) return;
    final request = CancelToken();
    setState(() {
      _request = request;
      _error = null;
    });
    FocusScope.of(context).unfocus();
    try {
      _checkScope();
      final text = _text.text.trim();
      final image = _image;
      final referenceDate = _referenceDate ??= DateTime.now()
          .toUtc()
          .add(const Duration(hours: 8))
          .toIso8601String()
          .substring(0, 10);
      final result = await _service.recognize(
        text: text,
        imageBytes: image,
        classLabel: _selectedClass,
        referenceDate: referenceDate,
        authEpoch: _authEpoch,
        userId: _userId,
        cancelToken: request,
      );
      if (!mounted || request.isCancelled) return;
      _checkScope();
      if (result.classes.isNotEmpty) {
        setState(() => _classes = result.classes);
        return;
      }
      if (result.courses.isEmpty) {
        throw const CourseNoticeImportException('没有识别到可导入的课程，请补充排课内容');
      }
      final schedule = widget.schedule;
      final drafts = result.resolve(
        semesterStart: widget.semesterStart,
        maxWeek: schedule.currentTerm.maxWeek,
        maxSection:
            schedule.periodSlotCount < 12 ? 12 : schedule.periodSlotCount,
        useStandardPeriodTimes: !schedule.usesProviderPeriodLayout,
      );
      setState(() => _previewDrafts = drafts);
    } on CourseNoticeImportException catch (error) {
      if (mounted && !request.isCancelled) {
        setState(() => _error = error.message);
      }
    } on DioException catch (error) {
      if (mounted && !request.isCancelled) {
        setState(() => _error = _requestError(error));
      }
    } catch (_) {
      if (mounted && !request.isCancelled) {
        setState(() => _error = '识别结果无法读取，请重试');
      }
    } finally {
      if (mounted) setState(() => _request = null);
    }
  }

  Future<void> _confirmImport() async {
    final drafts = _previewDrafts;
    if (_busy || drafts == null) return;
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      _checkScope();
      final schedule = widget.schedule;
      final added = await schedule.importCustomCourses(
        drafts,
        isCurrent: () => mounted && widget.isCurrent(),
      );
      if (!mounted) return;
      _checkScope();
      final keys = added.map((course) => course.courseKey).toSet();
      final weeks = added.isEmpty
          ? drafts.expand((draft) => draft.weeks)
          : added.expand((course) => course.weeks);
      Navigator.of(context).pop<CourseNoticeImportOutcome>((
        count: added.length,
        firstWeek: weeks.reduce((a, b) => a < b ? a : b),
        conflicts: schedule.courses.any(
          (course) => keys.contains(course.courseKey) && course.hasConflict,
        ),
      ));
    } on CourseNoticeImportException catch (error) {
      if (mounted) setState(() => _error = error.message);
    } catch (_) {
      if (mounted) {
        setState(() {
          _error = widget.isCurrent() ? '课程保存失败，请重试' : '账号或学期已切换，请重新打开课表导入';
        });
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  String _requestError(DioException error) {
    if (!widget.isCurrent()) return '账号或学期已切换，请重新打开课表导入';
    final response = error.response;
    return switch (response?.statusCode) {
      400
          when response?.data is Map &&
              response!.data['code'] == 'schedule_import_invalid_image' =>
        '图片无法读取，请换一张图片后重试',
      400 => '请提供课程文字或图片，文字最多 4000 字',
      401 || 403 => '当前登录状态无法使用 AI 导入，请重新登录后重试',
      404 || 503 => '课表 AI 导入暂不可用，请稍后重试',
      413 => '提交内容过大，请缩短文字或裁剪图片后重试',
      422 => '没有识别到课程，请补充课程名称和上课时间后重试',
      429 => '识别请求过于频繁，请稍后重试',
      502 => 'AI 识别服务暂时无法返回结果，请重试',
      504 => 'AI 识别超时，请重试',
      _ => '连接失败，输入已保留，请重试',
    };
  }

  @override
  Widget build(BuildContext context) {
    final keyboardHeight = MediaQuery.viewInsetsOf(context).bottom;
    return PopScope<CourseNoticeImportOutcome>(
      canPop: !_saving,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) _request?.cancel();
      },
      child: Padding(
        padding: EdgeInsets.only(bottom: keyboardHeight),
        child: SafeArea(
          top: false,
          child: LayoutBuilder(
            builder: (context, constraints) {
              final drafts = _previewDrafts;
              final content = Padding(
                padding: const EdgeInsets.fromLTRB(20, 18, 20, 8),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    _buildHeader(context),
                    const SizedBox(height: 16),
                    if (drafts != null)
                      ...drafts.map(_buildPreviewTile)
                    else ...[
                      _buildComposer(
                        context,
                        // 编辑说明会清除旧班级，保持键盘期间的图片预览高度。
                        compactPhoto: keyboardHeight > 0 || _classes.isNotEmpty,
                      ),
                      if (_classes.isNotEmpty) ...[
                        const SizedBox(height: 18),
                        _buildClassPicker(context),
                      ],
                    ],
                  ],
                ),
              );
              final footer = _buildFooter(context);
              final scrollFooter = constraints.maxHeight < 200;
              return Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Flexible(
                    child: SingleChildScrollView(
                      key: ValueKey(drafts != null),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [content, if (scrollFooter) footer],
                      ),
                    ),
                  ),
                  if (!scrollFooter) footer,
                ],
              );
            },
          ),
        ),
      ),
    );
  }

  Widget _buildHeader(BuildContext context) {
    final theme = Theme.of(context);
    final tokens = AppThemeTokens.of(context);
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Semantics(
                header: true,
                child: Text(
                  _previewDrafts == null ? 'AI 导入课表' : '导入预览',
                  style: theme.textTheme.titleLarge?.copyWith(
                    color: tokens.textPrimary,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
              const SizedBox(height: 4),
              Text(
                [
                  widget.schedule.currentTerm.title,
                  if (_previewDrafts != null && _selectedClass != null)
                    _selectedClass,
                ].join(' · '),
                style: theme.textTheme.bodySmall
                    ?.copyWith(color: tokens.textSecondary),
              ),
            ],
          ),
        ),
        SizedBox.square(
          dimension: 48,
          child: IconButton(
            tooltip: '关闭',
            onPressed: _saving ? null : () => Navigator.of(context).pop(),
            icon: const Icon(Icons.close_rounded),
          ),
        ),
      ],
    );
  }

  Widget _buildPreviewTile(CustomCourseDraft draft) {
    final weekdayLabel = '周${'一二三四五六日'[draft.weekday - 1]}';
    final start = widget.semesterStart;
    // 预览使用已校验的周次与节次，和确认后写入的课程同源。
    final date = draft.weeks.length == 1
        ? DateTime(start.year, start.month,
            start.day + (draft.weeks.single - 1) * 7 + draft.weekday - 1)
        : null;
    return CoursePreviewTile(
      course: {
        'name': draft.name,
        'start_section': draft.startSection,
        'end_section': draft.endSection,
        'location': draft.location,
        'teacher': draft.teacher,
        'weeks': draft.weeks,
      },
      isDark: Theme.of(context).brightness == Brightness.dark,
      dayLabel: date == null
          ? weekdayLabel
          : '${date.year}年${date.month}月${date.day}日 $weekdayLabel',
      note: draft.note,
    );
  }

  Widget _buildComposer(BuildContext context, {required bool compactPhoto}) {
    final theme = Theme.of(context);
    final tokens = AppThemeTokens.of(context);
    final bytes = _image;
    final label = bytes == null ? '课程通知' : '补充文字说明';
    final headingStyle =
        theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700);

    return DecoratedBox(
      decoration: BoxDecoration(
        color: tokens.card,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: tokens.cardBorder),
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 6, 14, 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (bytes == null)
              Align(
                alignment: AlignmentDirectional.centerStart,
                child: TextButton.icon(
                  onPressed: _busy ? null : _pickImage,
                  style: TextButton.styleFrom(
                    padding: EdgeInsets.zero,
                    minimumSize: const Size(0, 48),
                  ),
                  icon:
                      const Icon(Icons.add_photo_alternate_outlined, size: 20),
                  label: const Text('选择图片'),
                ),
              )
            else ...[
              Row(
                children: [
                  if (compactPhoto)
                    _photoPreview(context, bytes, width: 64, height: 38)
                  else
                    Icon(
                      Icons.image_outlined,
                      size: 20,
                      color: theme.colorScheme.primary,
                    ),
                  const SizedBox(width: 8),
                  Expanded(child: Text('课表图片', style: headingStyle)),
                  TextButton(
                    onPressed: _busy ? null : _pickImage,
                    child: const Text('更换'),
                  ),
                  SizedBox.square(
                    dimension: 48,
                    child: IconButton(
                      onPressed: _busy
                          ? null
                          : () => setState(() {
                                _image = null;
                                _contentChanged();
                              }),
                      tooltip: '移除图片',
                      icon: const Icon(Icons.close_rounded, size: 20),
                    ),
                  ),
                ],
              ),
              if (!compactPhoto) ...[
                const SizedBox(height: 4),
                _photoPreview(context, bytes,
                    width: double.infinity, height: 118),
              ],
            ],
            Divider(height: 24, color: tokens.cardBorder),
            Wrap(
              spacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text(label, style: headingStyle),
                if (bytes != null)
                  Text(
                    '选填',
                    style: theme.textTheme.bodySmall
                        ?.copyWith(color: tokens.textSecondary),
                  ),
              ],
            ),
            const SizedBox(height: 8),
            Semantics(
              label: label,
              child: TextField(
                controller: _text,
                enabled: !_busy,
                minLines: 2,
                maxLines: 5,
                maxLength: 4000,
                onChanged: (_) => setState(_contentChanged),
                style: theme.textTheme.bodyLarge?.copyWith(height: 1.5),
                decoration: InputDecoration(
                  hintText: bytes == null ? '粘贴课程通知' : '可补充时间、地点或例外安排',
                  border: InputBorder.none,
                  enabledBorder: InputBorder.none,
                  focusedBorder: InputBorder.none,
                  disabledBorder: InputBorder.none,
                  isCollapsed: true,
                  filled: false,
                  counterText: '',
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _photoPreview(
    BuildContext context,
    Uint8List bytes, {
    required double width,
    required double height,
  }) {
    return Container(
      width: width,
      height: height,
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.surfaceContainerLow,
        borderRadius: BorderRadius.circular(8),
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(5),
        child: Image.memory(
          bytes,
          fit: BoxFit.contain,
          semanticLabel: '已选课表图片',
        ),
      ),
    );
  }

  Widget _buildClassPicker(BuildContext context) {
    final theme = Theme.of(context);
    final tokens = AppThemeTokens.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                '选择当前班级',
                style: theme.textTheme.titleSmall
                    ?.copyWith(fontWeight: FontWeight.w700),
              ),
            ),
            const SizedBox(width: 8),
            Text(
              '含共同课程',
              style: theme.textTheme.bodySmall
                  ?.copyWith(color: tokens.textSecondary),
            ),
          ],
        ),
        const SizedBox(height: 8),
        RadioGroup<String>(
          groupValue: _selectedClass,
          onChanged: (label) {
            if (_busy) return;
            setState(() {
              _selectedClass = label;
              _error = null;
            });
          },
          child: Column(
            children: [
              for (final label in _classes)
                Padding(
                  padding: const EdgeInsets.only(bottom: 4),
                  child: RadioListTile<String>(
                    value: label,
                    enabled: !_busy,
                    selected: label == _selectedClass,
                    selectedTileColor: theme.colorScheme.primary.withValues(
                      alpha: 0.10,
                    ),
                    visualDensity: VisualDensity.standard,
                    contentPadding: const EdgeInsets.symmetric(horizontal: 8),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(10),
                      side: label == _selectedClass
                          ? BorderSide(
                              color: theme.colorScheme.primary
                                  .withValues(alpha: 0.40),
                            )
                          : BorderSide.none,
                    ),
                    title: Text(label),
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildFooter(BuildContext context) {
    final theme = Theme.of(context);
    final tokens = AppThemeTokens.of(context);
    final reviewing = _previewDrafts != null;
    final buttonLabel = _saving
        ? '正在保存…'
        : _request != null
            ? '正在识别…'
            : _picking
                ? '正在处理图片…'
                : reviewing
                    ? '确认添加'
                    : _classes.isNotEmpty
                        ? '预览所选班级'
                        : '识别并预览';
    final action = FilledButton(
      style: FilledButton.styleFrom(
        minimumSize: const Size.fromHeight(48),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      ),
      onPressed: _busy
          ? null
          : reviewing
              ? _confirmImport
              : _hasInput && (_classes.isEmpty || _selectedClass != null)
                  ? _recognize
                  : null,
      child: Text(buttonLabel, textAlign: TextAlign.center),
    );
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 8, 20, 12),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (_error case final message?) ...[
            Semantics(
              liveRegion: true,
              child: Text(
                message,
                style: theme.textTheme.bodySmall
                    ?.copyWith(color: theme.colorScheme.error),
              ),
            ),
            const SizedBox(height: 8),
          ],
          if (reviewing)
            Row(
              children: [
                TextButton(
                  onPressed: _busy
                      ? null
                      : () => setState(() {
                            _previewDrafts = null;
                            _error = null;
                          }),
                  child: const Text('返回修改'),
                ),
                const SizedBox(width: 8),
                Expanded(child: action),
              ],
            )
          else ...[
            Row(
              children: [
                Icon(
                  Icons.info_outline_rounded,
                  size: 16,
                  color: tokens.textSecondary,
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    _classes.isEmpty ? '提交的图片和文字会发送给 AI。' : '所选班级会随图片和文字发给 AI。',
                    style: theme.textTheme.bodySmall
                        ?.copyWith(color: tokens.textSecondary),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            action,
          ],
        ],
      ),
    );
  }
}
