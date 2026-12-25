import '../../widgets/app_wheel_picker.dart';
import 'package:flutter/services.dart';
import 'package:shenliyuan/widgets/app_popup_menu.dart';
import 'package:shenliyuan/widgets/app_dialog.dart';
import '../../widgets/app_page_background.dart';
import '../../widgets/app_card.dart';
import 'dart:convert';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:provider/provider.dart';

import '../../config/api_constants.dart';
import '../../models/poll_visibility.dart';
import '../../models/post.dart';
import '../../providers/poll_provider.dart';
import '../../services/poll_service.dart';
import '../../services/publish_session_scope.dart';
import '../../utils/app_feedback.dart';
import '../../theme/app_theme_tokens.dart';
import '../../widgets/campus/campus_theme.dart';
import '../../widgets/settings/settings_field.dart';
import '../../widgets/settings/settings_section.dart';
import '../../widgets/settings/settings_tile.dart';
import 'widgets/poll_option_editor.dart';
import '../../providers/theme_provider.dart';
import 'package:shenliyuan/theme/app_haptics.dart';
import '../../widgets/fading_app_bar.dart';

class PollComposerScreen extends StatefulWidget {
  final Post? editingPost;

  const PollComposerScreen({super.key, this.editingPost});

  @override
  State<PollComposerScreen> createState() => _PollComposerScreenState();
}

class _PollComposerScreenState extends State<PollComposerScreen> {
  static const _accent = CampusTheme.primary;
  static const _categoryNames = {
    'campus_life': '校园生活',
    'study': '学习',
    'activity': '活动',
    'other': '其他'
  };
  final _titleController = TextEditingController();
  final _descriptionController = TextEditingController();
  final _titleFocus = FocusNode();
  final List<TextEditingController> _optionControllers = [];
  final List<XFile> _newImages = [];

  /// 已上传成功的新图附件 ID，与 [_newImages] 一一对应（null = 还没上传）。
  ///
  /// 失败重试不能把已上传的图再传一遍：附件 ID 变了请求体就变了，
  /// 幂等键也就不能复用，"原样重试"会退化成一次新的提交。
  final List<int?> _newImageFileIds = [];
  PublishSessionScope? _uploadedImageScope;
  final List<PostImage> _existingImages = [];

  /// 冻结的绝对截止时间。
  ///
  /// 默认时长的语义是「从提交时刻起 N 小时」。历史实现把它写成动态 getter，
  /// 每次提交都重新计算，于是原样重试实际换了一个截止时间、也换了一把幂等键，
  /// 服务端无法识别成同一次提交——成功响应丢失时就会重复创建投票。
  DateTime? _frozenEndsAt;

  /// 与 [_frozenEndsAt] 配套的内容指纹：内容变了才算新的一次提交。
  String? _attemptContentKey;
  bool _submitting = false;
  String _category = 'campus_life';
  String _selectionMode = 'single';
  int _maxChoices = 1;
  String _resultsVisibility = PollVisibility.always;
  bool _allowChange = true;
  int? _durationHours = 72;
  DateTime? _customEndsAt;
  String? _titleError;

  bool get _isEditing => widget.editingPost != null;
  bool get _rulesLocked =>
      (widget.editingPost?.pollMeta?.participantCount ?? 0) > 0;

  @override
  void initState() {
    super.initState();
    final post = widget.editingPost;
    if (post != null && post.pollMeta != null) {
      final poll = post.pollMeta!;
      _titleController.text = post.title;
      _descriptionController.text = post.content;
      _category = poll.category;
      _selectionMode = poll.selectionMode;
      _maxChoices = poll.maxChoices;
      _resultsVisibility =
          poll.resultsVisibility == 'after_vote' && !_rulesLocked
              ? PollVisibility.afterEnd
              : poll.resultsVisibility;
      _allowChange = poll.allowChange;
      _durationHours = null;
      _customEndsAt = poll.endsAt;
      _existingImages.addAll(post.images);
      for (final option in poll.options) {
        _optionControllers.add(TextEditingController(text: option.text));
      }
    }
    while (_optionControllers.length < 2) {
      _optionControllers.add(TextEditingController());
    }
  }

  @override
  void dispose() {
    _titleController.dispose();
    _descriptionController.dispose();
    _titleFocus.dispose();
    for (final controller in _optionControllers) {
      controller.dispose();
    }
    super.dispose();
  }

  /// 只在「新的一次提交」时解析一次；原样重试复用 [_frozenEndsAt]。
  DateTime _resolveEndsAt() => _durationHours != null
      ? DateTime.now().add(Duration(hours: _durationHours!))
      : _customEndsAt!;

  /// 除截止时间以外的草稿内容指纹。
  ///
  /// 截止时间单独处理：默认时长要到提交瞬间才解析成绝对时间，
  /// 不能反过来用它判断"内容有没有变"。
  String _draftContentKey() => jsonEncode(<String, dynamic>{
        'title': _titleController.text.trim(),
        'description': _descriptionController.text.trim(),
        'category': _category,
        'selection_mode': _selectionMode,
        'max_choices': _selectionMode == 'single' ? 1 : _maxChoices,
        'results_visibility': _resultsVisibility,
        'allow_change': _allowChange,
        'duration_hours': _durationHours,
        'custom_ends_at': _customEndsAt?.toUtc().toIso8601String(),
        'options': _optionControllers
            .map((controller) => controller.text.trim())
            .toList(),
        'existing_file_ids':
            _existingImages.map((image) => image.fileId).toList(),
        'new_images': _newImages.map((image) => image.path).toList(),
      });

  Future<void> _pickImages() async {
    final remaining = 3 - _existingImages.length - _newImages.length;
    if (remaining <= 0) return;
    final picked = await ImagePicker().pickMultiImage();
    if (!mounted) return;
    setState(() {
      for (final image in picked.take(remaining)) {
        _newImages.add(image);
        _newImageFileIds.add(null);
      }
    });
  }

  Future<void> _pickCustomEnd() async {
    final now = DateTime.now();
    final initial = _customEndsAt ?? now.add(const Duration(days: 3));
    final value = await showAppDateTimePicker(
      context: context,
      title: '截止时间',
      firstDate: now,
      lastDate: now.add(const Duration(days: 30)),
      initialDate: initial,
    );
    if (value == null || !mounted) return;
    if (value.isBefore(now.add(const Duration(minutes: 30)))) {
      AppFeedback.info('截止时间至少晚于当前时间 30 分钟', context: context);
      return;
    }
    setState(() {
      _durationHours = null;
      _customEndsAt = value;
    });
  }

  String? _validate() {
    final title = _titleController.text.trim();
    if (title.isEmpty) {
      setState(() => _titleError = '请填写问题');
      _titleFocus.requestFocus();
      return _titleError;
    }
    final options =
        _optionControllers.map((controller) => controller.text.trim()).toList();
    if (options.any((option) => option.isEmpty)) return '请填写全部投票选项';
    if (options.map((option) => option.toLowerCase()).toSet().length !=
        options.length) {
      return '投票选项不能重复';
    }
    if (_selectionMode == 'multiple' &&
        (_maxChoices < 2 || _maxChoices > options.length)) {
      return '最大可选数量超出选项范围';
    }
    return null;
  }

  /// 上传尚未上传的新图；已成功的复用附件 ID，保证原样重试拿到同一份请求体。
  Future<List<int>> _uploadNewImages(
      PollProvider provider, PublishSessionScope scope) async {
    final pending = <int>[
      for (var i = 0; i < _newImages.length; i++)
        if (_newImageFileIds[i] == null) i,
    ];
    if (pending.isNotEmpty) {
      final uploaded = await provider.service.uploadImages(
          [for (final index in pending) _newImages[index]],
          session: scope);
      if (uploaded.length != pending.length) {
        throw const PollApiException('upload_failed', '图片上传失败，请重试');
      }
      for (var i = 0; i < pending.length; i++) {
        _newImageFileIds[pending[i]] = uploaded[i];
      }
    }
    _uploadedImageScope = scope;
    return [for (final id in _newImageFileIds) id!];
  }

  void _discardUploadedImages() {
    for (var i = 0; i < _newImageFileIds.length; i++) {
      _newImageFileIds[i] = null;
    }
    _uploadedImageScope = null;
  }

  Future<void> _submit() async {
    final error = _validate();
    if (error != null) {
      AppFeedback.error(error, context: context);
      return;
    }
    // 内容没变才算"原样重试"：沿用上一次的绝对截止时间和幂等键。
    // 用户改过任何字段就是新的一次提交，截止时间重新计算，幂等键也随之换新。
    final contentKey = _draftContentKey();
    if (contentKey != _attemptContentKey) {
      _attemptContentKey = contentKey;
      _frozenEndsAt = null;
    }
    final endsAt = _frozenEndsAt ??= _resolveEndsAt();

    final provider = context.read<PollProvider>();
    final scope = provider.sessionScope;
    if (scope == null) {
      AppFeedback.error('登录状态已失效，请重新登录后再发布', context: context);
      return;
    }
    if (_uploadedImageScope != null &&
        !provider.ownsSession(_uploadedImageScope!)) {
      _discardUploadedImages();
    }

    setState(() => _submitting = true);
    try {
      final uploaded = await _uploadNewImages(provider, scope);
      if (!provider.ownsSession(scope)) throw const PublishSessionChanged();
      final draft = PollDraft(
        title: _titleController.text.trim(),
        description: _descriptionController.text.trim(),
        category: _category,
        selectionMode: _selectionMode,
        maxChoices: _selectionMode == 'single' ? 1 : _maxChoices,
        resultsVisibility: _resultsVisibility,
        allowChange: _allowChange,
        endsAt: endsAt,
        options: _optionControllers
            .map((controller) => controller.text.trim())
            .toList(),
        fileIds: [..._existingImages.map((image) => image.fileId), ...uploaded],
      );
      final pollId = widget.editingPost?.pollMeta?.id;
      final result = pollId == null
          ? await provider.createPoll(draft, session: scope)
          : await provider.updatePoll(pollId, draft, session: scope);
      if (!mounted) return;
      if (!provider.ownsSession(scope)) throw const PublishSessionChanged();
      if (result == null) {
        final message = pollId == null
            ? provider.lastActionError
            : provider.mutationError(pollId);
        AppFeedback.error(
          message ?? (_isEditing ? '更新失败' : '发布失败'),
          context: context,
        );
        return;
      }
      _attemptContentKey = null;
      _frozenEndsAt = null;
      Navigator.pop(context, result);
    } on PublishSessionChanged {
      _discardUploadedImages();
      if (mounted) {
        AppFeedback.error('登录状态已变化，本次发布已取消，请重新确认', context: context);
      }
    } on PollApiException catch (error) {
      if (mounted) {
        if (!provider.ownsSession(scope)) {
          _discardUploadedImages();
          AppFeedback.error('登录状态已变化，本次发布已取消，请重新确认', context: context);
        } else {
          AppFeedback.error(error.userMessage, context: context);
        }
      }
    } finally {
      if (mounted) setState(() => _submitting = false);
    }
  }

  void _preview() {
    showAppDialog<void>(
      context: context,
      builder: (context) => AppAlertDialog(
        title: Text(_titleController.text.trim().isEmpty
            ? '投票预览'
            : _titleController.text.trim()),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: _optionControllers
              .map((controller) => Padding(
                    padding: const EdgeInsets.symmetric(vertical: 5),
                    child: Row(children: [
                      const Icon(Icons.radio_button_off,
                          size: 19, color: _accent),
                      const SizedBox(width: 8),
                      Expanded(
                          child: Text(controller.text.trim().isEmpty
                              ? '未填写选项'
                              : controller.text.trim())),
                    ]),
                  ))
              .toList(),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context), child: const Text('关闭'))
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) =>
      AppPageBackground(builder: _buildPageWithBackground);

  Widget _buildPageWithBackground(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final glass = context.watch<ThemeProvider?>()?.frostedGlass == true;
    final tokens = AppThemeTokens.of(context);
    final input = SettingsField.inputDecoration.copyWith(
      hintStyle: TextStyle(fontSize: 16, color: tokens.textTertiary),
    );
    return Scaffold(
      backgroundColor:
          AppPageBackground.color(context, CampusTheme.pageBackground(context)),
      appBar: FadingAppBar(
          child: AppBar(
        systemOverlayStyle:
            (isDark ? SystemUiOverlayStyle.light : SystemUiOverlayStyle.dark)
                .copyWith(
          systemNavigationBarColor: Colors.transparent,
          systemNavigationBarDividerColor: Colors.transparent,
          systemNavigationBarIconBrightness:
              isDark ? Brightness.light : Brightness.dark,
          systemNavigationBarContrastEnforced: false,
        ),
        backgroundColor: AppPageBackground.color(context, Colors.transparent),
        elevation: 0,
        scrolledUnderElevation: 0,
        centerTitle: true,
        title: Text(_isEditing ? '编辑投票' : '发起投票'),
        actions: [
          TextButton(
            onPressed: _preview,
            child: const Text('预览', style: TextStyle(fontSize: 16)),
          ),
          const SizedBox(width: 8),
        ],
      )),
      body: SafeArea(
        child: ListView(
          addRepaintBoundaries: !glass,
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
          children: [
            if (_rulesLocked)
              const SettingsSection(children: [
                SettingsTile(
                  title: '已有用户参与',
                  subtitle: '为保证公平，只能修改补充说明和图片。',
                ),
              ]),
            SettingsSection(children: [
              SettingsField(
                label: '问题',
                child: TextField(
                  controller: _titleController,
                  focusNode: _titleFocus,
                  enabled: !_rulesLocked,
                  maxLength: 80,
                  onChanged: (_) => setState(() => _titleError = null),
                  decoration: input.copyWith(
                    hintText: '想问大家什么',
                    errorText: _titleError,
                    counterText: '',
                  ),
                ),
              ),
              SettingsField(
                label: '补充说明',
                child: TextField(
                  controller: _descriptionController,
                  maxLength: 1000,
                  minLines: 2,
                  maxLines: 6,
                  onChanged: (_) => setState(() {}),
                  decoration: input.copyWith(hintText: '选填', counterText: ''),
                ),
              ),
            ]),
            SettingsSection(
              title: '选项，${_optionControllers.length}/10',
              children: [
                ReorderableListView.builder(
                  shrinkWrap: true,
                  padding: EdgeInsets.zero,
                  physics: const NeverScrollableScrollPhysics(),
                  buildDefaultDragHandles: false,
                  itemCount: _optionControllers.length,
                  onReorder: (oldIndex, newIndex) {
                    if (newIndex > oldIndex) newIndex--;
                    setState(() {
                      final item = _optionControllers.removeAt(oldIndex);
                      _optionControllers.insert(newIndex, item);
                    });
                  },
                  itemBuilder: (context, index) => PollOptionEditor(
                    key: ValueKey(_optionControllers[index]),
                    index: index,
                    controller: _optionControllers[index],
                    enabled: !_rulesLocked,
                    canDelete: _optionControllers.length > 2,
                    onDelete: () => setState(() {
                      final controller = _optionControllers.removeAt(index);
                      controller.dispose();
                      if (_maxChoices > _optionControllers.length) {
                        _maxChoices = _optionControllers.length;
                      }
                    }),
                  ),
                ),
                if (!_rulesLocked && _optionControllers.length < 10)
                  InkWell(
                    onTap: () => setState(
                        () => _optionControllers.add(TextEditingController())),
                    child: SizedBox(
                      height: 50,
                      child: Row(children: [
                        const SizedBox(width: 16),
                        Icon(Icons.add_rounded,
                            size: 22, color: tokens.primary),
                        const SizedBox(width: 8),
                        Text('添加选项',
                            style:
                                TextStyle(fontSize: 16, color: tokens.primary)),
                      ]),
                    ),
                  ),
              ],
            ),
            SettingsSection(
              title: '图片，${_existingImages.length + _newImages.length}/3',
              children: [
                Padding(
                  padding: const EdgeInsets.all(16),
                  child: SizedBox(
                    height: 88,
                    child: ListView(
                      addRepaintBoundaries: !glass,
                      scrollDirection: Axis.horizontal,
                      children: [
                        for (final (index, image) in _existingImages.indexed)
                          _ExistingImage(
                            image: image,
                            onRemove: () =>
                                setState(() => _existingImages.removeAt(index)),
                          ),
                        for (final (index, image) in _newImages.indexed)
                          _NewImage(
                            image: image,
                            onRemove: () => setState(() {
                              _newImages.removeAt(index);
                              _newImageFileIds.removeAt(index);
                            }),
                          ),
                        if (_existingImages.length + _newImages.length < 3)
                          Tooltip(
                            message: '添加图片',
                            child: Material(
                              color: tokens.surfaceMuted,
                              borderRadius: BorderRadius.circular(12),
                              clipBehavior: Clip.antiAlias,
                              child: InkWell(
                                onTap: _pickImages,
                                child: SizedBox.square(
                                  dimension: 88,
                                  child: Icon(Icons.add_photo_alternate_rounded,
                                      size: 26, color: tokens.textSecondary),
                                ),
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
            SettingsSection(title: '投票设置', children: [
              _menuTile<String>(
                title: '分类',
                value: _categoryNames[_category]!,
                options: _categoryNames,
                onSelected: (value) => setState(() => _category = value),
              ),
              SettingsTile(
                title: '允许多选',
                trailing: Switch(
                  value: _selectionMode == 'multiple',
                  onChanged: AppHaptics.ticked(_rulesLocked
                      ? null
                      : (multiple) => setState(() {
                            _selectionMode = multiple ? 'multiple' : 'single';
                            _maxChoices = multiple ? 2 : 1;
                          })),
                ),
              ),
              if (_selectionMode == 'multiple')
                _menuTile<int>(
                  title: '每人最多选择',
                  value: '${_maxChoices.clamp(2, _optionControllers.length)} 项',
                  options: {
                    for (var i = 2; i <= _optionControllers.length; i++)
                      i: '$i 项',
                  },
                  onSelected: (value) => setState(() => _maxChoices = value),
                ),
              _menuTile<int>(
                title: '截止时间',
                value: _durationHours == null
                    ? _formatDate(_customEndsAt!)
                    : _durationLabel(),
                options: const {
                  1: '1 小时',
                  24: '1 天',
                  72: '3 天',
                  168: '7 天',
                  -1: '自定义',
                },
                onSelected: (value) => value == -1
                    ? _pickCustomEnd()
                    : setState(() => _durationHours = value),
              ),
              if (_rulesLocked && _resultsVisibility == 'after_vote')
                const SettingsTile(title: '结果展示', value: '投票后可见')
              else
                _menuTile<String>(
                  title: '结果展示',
                  subtitle: PollVisibility.createOptions
                      .firstWhere((o) => o.value == _resultsVisibility)
                      .description,
                  value: PollVisibility.createOptions
                      .firstWhere((o) => o.value == _resultsVisibility)
                      .title,
                  options: {
                    for (final option in PollVisibility.createOptions)
                      option.value: option.title,
                  },
                  onSelected: (value) =>
                      setState(() => _resultsVisibility = value),
                ),
              SettingsTile(
                title: '允许修改选择',
                trailing: Switch(
                  value: _allowChange,
                  onChanged: AppHaptics.ticked(_rulesLocked
                      ? null
                      : (value) => setState(() => _allowChange = value)),
                ),
              ),
            ]),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Text('投票默认匿名，只展示汇总结果。',
                  style: TextStyle(fontSize: 13, color: tokens.textSecondary)),
            ),
          ],
        ),
      ),
      bottomNavigationBar: AppCardSurface(
        key: const ValueKey('poll-publish-bottom-surface'),
        followCardOpacity: false,
        decoration: BoxDecoration(
            color: tokens.background, borderRadius: BorderRadius.zero),
        child: SafeArea(
          top: false,
          minimum: const EdgeInsets.fromLTRB(16, 8, 16, 12),
          child: SizedBox(
            height: 48,
            child: FilledButton(
              onPressed: _submitting ? null : _submit,
              child: _submitting
                  ? const SizedBox.square(
                      dimension: 20,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : Text(_isEditing ? '保存修改' : '发布投票',
                      style: const TextStyle(fontSize: 16)),
            ),
          ),
        ),
      ),
    );
  }

  /// 整行可点的下拉选择。
  Widget _menuTile<T>({
    required String title,
    String? subtitle,
    required String value,
    required Map<T, String> options,
    required ValueChanged<T> onSelected,
  }) {
    return AppPopupMenuButton<T>(
      enabled: !_rulesLocked,
      position: PopupMenuPosition.under,
      // 右移 1 像素，系统就按右缘对齐，菜单落在取值下面。
      offset: const Offset(1, 0),
      onSelected: onSelected,
      itemBuilder: (_) => [
        for (final entry in options.entries)
          PopupMenuItem(value: entry.key, child: Text(entry.value)),
      ],
      child: SettingsTile(
        title: title,
        subtitle: subtitle,
        value: value,
        trailing: Icon(Icons.unfold_more_rounded,
            size: 18, color: AppThemeTokens.of(context).textTertiary),
      ),
    );
  }

  String _durationLabel() {
    switch (_durationHours) {
      case 1:
        return '1 小时';
      case 24:
        return '1 天';
      case 72:
        return '3 天';
      case 168:
        return '7 天';
      default:
        return '自定义';
    }
  }

  String _formatDate(DateTime value) =>
      '${value.month} 月 ${value.day} 日 ${value.hour.toString().padLeft(2, '0')}:${value.minute.toString().padLeft(2, '0')}';
}

class _ExistingImage extends StatelessWidget {
  final PostImage image;
  final VoidCallback onRemove;
  const _ExistingImage({required this.image, required this.onRemove});

  @override
  Widget build(BuildContext context) => _ImageFrame(
        onRemove: onRemove,
        child: CachedNetworkImage(
            imageUrl: ApiConstants.fullUrl(image.url), fit: BoxFit.cover),
      );
}

class _NewImage extends StatelessWidget {
  final XFile image;
  final VoidCallback onRemove;
  const _NewImage({required this.image, required this.onRemove});

  @override
  Widget build(BuildContext context) => _ImageFrame(
        onRemove: onRemove,
        child: kIsWeb
            ? Image.network(image.path, fit: BoxFit.cover)
            : FutureBuilder<Uint8List>(
                future: image.readAsBytes(),
                builder: (_, snapshot) => snapshot.hasData
                    ? Image.memory(snapshot.data!, fit: BoxFit.cover)
                    : const Center(
                        child: CircularProgressIndicator(strokeWidth: 2)),
              ),
      );
}

class _ImageFrame extends StatelessWidget {
  final Widget child;
  final VoidCallback onRemove;
  const _ImageFrame({required this.child, required this.onRemove});

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 88,
      margin: const EdgeInsets.only(right: 10),
      child: Stack(fit: StackFit.expand, children: [
        ClipRRect(borderRadius: BorderRadius.circular(12), child: child),
        Positioned(
          right: 2,
          top: 2,
          child: Material(
            color: Colors.black54,
            shape: const CircleBorder(),
            child: InkWell(
              onTap: onRemove,
              customBorder: const CircleBorder(),
              child: const Padding(
                  padding: EdgeInsets.all(4),
                  child: Icon(Icons.close, size: 16, color: Colors.white)),
            ),
          ),
        ),
      ]),
    );
  }
}
