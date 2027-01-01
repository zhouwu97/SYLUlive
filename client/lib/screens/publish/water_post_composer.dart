import 'package:shenliyuan/widgets/app_bottom_sheet.dart';
import 'package:shenliyuan/widgets/app_card.dart';
import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:provider/provider.dart';
import 'package:flutter/services.dart';
import '../../config/api_constants.dart';
import '../../config/water_post_taxonomy.dart';
import '../../features/article_editor/article_editor_screen.dart';
import '../../models/post.dart';
import '../../models/publish_image_item.dart';
import '../../models/water_section.dart';
import '../../providers/auth_provider.dart';
import '../../providers/post_provider.dart';
import '../../services/publish_session_scope.dart';
import '../../services/publish_image_upload_queue.dart';
import '../../providers/water_section_provider.dart';
import '../../services/post_draft_service.dart';
import '../../theme/app_theme_tokens.dart';
import 'widgets/publish_editor_controls.dart';
import '../../utils/app_feedback.dart';
import '../../widgets/cached_avatar.dart';
import '../../widgets/water_section/section_avatar.dart';
import 'widgets/publish_image_picker.dart';
import 'widgets/publish_media_section.dart';
import 'widgets/publish_section_selector.dart';
import 'package:shenliyuan/theme/app_haptics.dart';
import '../../widgets/fading_app_bar.dart';
import 'package:shenliyuan/theme/app_icons.dart';

/// 水帖发布/编辑页（boardId == 1）。
///
/// 采用整体滚动编辑布局：正文与媒体顺序自然延展。
class WaterPostComposer extends StatefulWidget {
  final Post? editingPost;
  final String? initialPostType;

  const WaterPostComposer({super.key, this.editingPost, this.initialPostType});

  @override
  State<WaterPostComposer> createState() => _WaterPostComposerState();
}

class _WaterPostComposerState extends State<WaterPostComposer>
    with PublishImagePickerMixin {
  static const _maxImages = 9;
  static const _maxContentLength = 2000;
  static const double _contentFontSize = 17;

  final _undo = UndoHistoryController();
  bool _articleMode = false;
  bool _openArticleDrafts = false;
  bool _restoring = false;

  final _formKey = GlobalKey<FormState>();
  final _contentController = TextEditingController();
  bool _isLoading = false;
  bool _isWritingPost = false;
  String _selectedPostType = 'campus_life';
  int? _selectedTagId;
  bool _hasExplicitInitialPostType = false;

  // C-2 统一图片列表（existing + local 混合，顺序即发布顺序）。
  final List<PublishImageItem> _images = [];
  int _localImageSeq = 0;

  String _nextLocalImageId() {
    _localImageSeq++;
    return 'local-${DateTime.now().millisecondsSinceEpoch}-$_localImageSeq';
  }

  // C-1 草稿：防抖自动保存，发布成功清理。
  final PostDraftService _draftService = PostDraftService();
  Timer? _draftDebounce;
  static const Duration _draftDebounceDuration = Duration(milliseconds: 800);

  // 发布成功后禁止 dispose/定时器再次把已发布内容写回草稿。
  bool _draftPersistenceDisabled = false;
  Future<void>? _draftWriteInFlight;

  // ---------------------------------------------------------------------------
  // PublishImagePickerMixin 抽象成员实现
  // ---------------------------------------------------------------------------

  @override
  void onImageAdded(XFile image) {
    if (!mounted || !canAddMoreImages) return;
    _scheduleDraftSave();
    setState(
        () => _images.add(PublishImageItem.local(image, _nextLocalImageId())));
    _preuploadImages(retryId: _images.last.id);
  }

  // ---------------------------------------------------------------------------
  // 辅助状态
  // ---------------------------------------------------------------------------

  bool get _isEditing => widget.editingPost != null;

  int get _totalImageCount => _images.length;

  @override
  bool get canAddMoreImages => !_isLoading && _totalImageCount < _maxImages;

  @override
  int get remainingImageSlots => _maxImages - _totalImageCount;

  // ---- 统一图片操作 ----

  void _removeImage(String id) {
    if (_isWritingPost) return;
    _scheduleDraftSave();
    for (final item in _images.where((e) => e.id == id)) {
      _imageUploads?.remove(item);
    }
    setState(() => _images.removeWhere((e) => e.id == id));
  }

  /// 拖拽排序：把 dragged 移到 target 所在位置（语义见 reorderImages）。
  void _moveImage(String draggedId, String targetId) {
    if (_isLoading) return;
    reorderImages(_images, draggedId, targetId);
    _scheduleDraftSave();
    setState(() {});
  }

  PublishImageUploadQueue? _imageUploads;
  PublishSessionScope? _imageUploadScope;
  UploadImageResult? _lastUploadError;

  PublishImageUploadQueue _queueFor(
      AuthProvider auth, PublishSessionScope scope) {
    _imageUploadScope?.ensure(
      userId: auth.user?.id,
      sessionEpoch: auth.accountSessionEpoch,
    );
    _ensurePublishSession(auth, scope);
    _imageUploadScope ??= scope;
    return _imageUploads ??= PublishImageUploadQueue(
      isActive: (item) =>
          _ownsPublishSession(auth, scope) && _images.contains(item),
      upload: (item, cancelToken) async {
        _ensurePublishSession(auth, scope);
        final result = await context.read<PostProvider>().uploadImage(
          item.localFile!,
          session: scope,
          cancelToken: cancelToken,
          onProgress: (sent, total) {
            if (total > 0 &&
                _ownsPublishSession(auth, scope) &&
                _images.contains(item)) {
              item.progress = sent / total;
              setState(() {});
            }
          },
        );
        _ensurePublishSession(auth, scope);
        return result;
      },
      onStateChanged: () {
        if (_ownsPublishSession(auth, scope)) setState(() {});
      },
    );
  }

  void _preuploadImages({String? retryId}) {
    final auth = context.read<AuthProvider>();
    final accountId = auth.user?.id;
    if (accountId == null || accountId <= 0) return;
    final scope = PublishSessionScope(
      accountId: accountId,
      accountSessionEpoch: auth.accountSessionEpoch,
    );
    try {
      final queue = _queueFor(auth, scope);
      for (final item in _images) {
        if (retryId == null || item.id == retryId) {
          queue.enqueue(item, retry: retryId != null);
        }
      }
    } on PublishSessionChanged {
      AppFeedback.error('登录状态已变化，请重新打开发布页', context: context);
    }
  }

  Future<bool> _uploadLocalImages({
    required AuthProvider auth,
    required PublishSessionScope scope,
  }) async {
    final success = await _queueFor(auth, scope).uploadAll(_images);
    _ensurePublishSession(auth, scope);
    _lastUploadError = null;
    for (final item in _images) {
      _lastUploadError ??= item.uploadError;
    }
    return success;
  }

  bool _ownsPublishSession(AuthProvider auth, PublishSessionScope scope) {
    return mounted &&
        scope.owns(
          userId: auth.user?.id,
          sessionEpoch: auth.accountSessionEpoch,
        );
  }

  void _ensurePublishSession(AuthProvider auth, PublishSessionScope scope) {
    if (!_ownsPublishSession(auth, scope)) {
      throw const PublishSessionChanged();
    }
  }

  /// 点击失败项立即重试，成功项继续复用。
  void _retryImage(String id) {
    if (_isLoading) return;
    _preuploadImages(retryId: id);
  }

  int get _charCount => _contentController.text.length;

  String _userFacingPostError(String? message) {
    final text = message ?? (_isEditing ? '更新失败' : '发布失败');
    if (text.contains('禁言')) {
      final action = _isEditing ? '编辑' : '发布';
      return '$text\n如认为禁言有误，可在通知中查看处理原因，并联系版块管理员申诉。解除后可继续$action。';
    }
    return text;
  }

  WaterPostCategory get _selectedCategory =>
      waterCategoryOf(_selectedPostType) ?? waterCategoryOf('campus_life')!;

  WaterSection get _selectedSection {
    final provider = context.read<WaterSectionProvider>();
    final fromProvider = provider.getBySlug(_selectedPostType);
    if (fromProvider != null) return fromProvider;
    final legacy = _selectedCategory;
    return WaterSection.fromLegacyCategory(legacy);
  }

  // ---------------------------------------------------------------------------
  // 生命周期
  // ---------------------------------------------------------------------------

  @override
  void initState() {
    super.initState();
    final post = widget.editingPost;
    _hasExplicitInitialPostType =
        post != null || (widget.initialPostType?.trim().isNotEmpty ?? false);
    if (post != null) {
      // 旧帖的标题并进正文一起编辑，保存后不再单独存标题。
      _contentController.text = post.feedText;
      _images.addAll(post.images.map(PublishImageItem.existing));
      // 普通 Composer 不再暴露 legacy WaterTag；编辑旧帖时一并清空。
      _selectedTagId = null;
    }
    final rawPostType = post?.postType ?? widget.initialPostType;
    _selectedPostType = rawPostType != null && rawPostType.trim().isNotEmpty
        ? rawPostType.trim()
        : 'campus_life';
    _contentController.addListener(_onContentChanged);
    if (!_isEditing) {
      _restoring = true;
      unawaited(_restoreDraft().whenComplete(() {
        if (mounted) setState(() => _restoring = false);
      }));
    }
    // 加载版块列表供标签选择
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final provider = context.read<WaterSectionProvider>();
      if (provider.sections.isEmpty) provider.loadSections();
    });
  }

  @override
  void dispose() {
    _imageUploads?.close();
    _draftDebounce?.cancel();
    if (!_draftPersistenceDisabled) {
      unawaited(_persistDraft()); // 普通退出仍保留当前草稿
    }
    _contentController.removeListener(_onContentChanged);
    _undo.dispose();
    _contentController.dispose();
    super.dispose();
  }

  void _onContentChanged() {
    _scheduleDraftSave();
    setState(() {});
  }

  // ── C-1 草稿 ─────────────────────────────────────────────────────

  Future<void> _restoreDraft() async {
    final draft = await _draftService.load();
    if (draft == null || draft.isEmpty || !mounted) return;
    if (_contentController.text.isEmpty) {
      // 旧版草稿可能单独存了标题，一并放回正文。
      _contentController.text = [draft.title, draft.content]
          .where((text) => text.trim().isNotEmpty)
          .join('\n');
    }
    if (!_hasExplicitInitialPostType && draft.postType.isNotEmpty) {
      _selectedPostType = draft.postType;
    }
    // 兼容旧草稿结构，但不把普通 WaterTag 恢复到新 Composer。
    _selectedTagId = null;
    for (final path in draft.draftImagePaths) {
      final file = File(path);
      if (await file.exists() && mounted && canAddMoreImages) {
        _images.add(PublishImageItem.local(XFile(path), _nextLocalImageId()));
      }
    }
    if (mounted) setState(() {});
  }

  /// 防抖自动保存草稿（正文/图片变化时调用）。
  void _scheduleDraftSave() {
    if (_isEditing) return;
    _draftDebounce?.cancel();
    _draftDebounce = Timer(_draftDebounceDuration, _persistDraft);
  }

  Future<void> _persistDraft() async {
    if (_isEditing || _draftPersistenceDisabled) return;
    final write = _writeDraft();
    _draftWriteInFlight = write;
    try {
      await write;
    } finally {
      if (identical(_draftWriteInFlight, write)) {
        _draftWriteInFlight = null;
      }
    }
  }

  Future<void> _handleBack() async {
    if (_isLoading) return;
    _draftDebounce?.cancel();
    await _persistDraft();
    if (mounted) Navigator.of(context).maybePop();
  }

  Future<void> _writeDraft() async {
    final draft = PostDraft(
      title: '',
      content: _contentController.text.trim(),
      postType: _selectedPostType,
      waterTagId: _selectedTagId,
      draftImagePaths: _images
          .where((e) => e.source == PublishImageSource.local)
          .map((e) => e.localFile!.path)
          .toList(),
      updatedAt: DateTime.now(),
    );
    if (draft.isEmpty) {
      await _draftService.clear();
      return;
    }
    await _draftService.save(draft);
  }

  // ---------------------------------------------------------------------------
  // 校验
  // ---------------------------------------------------------------------------

  bool _validate() {
    final content = _contentController.text.trim();
    final isFormValid = _formKey.currentState!.validate();
    // C-1：没有标题，正文 required。
    if (content.isEmpty) {
      if (mounted) {
        AppFeedback.error('写点内容再发布吧', context: context);
      }
      return false;
    }
    if (content.length > _maxContentLength) {
      if (mounted) {
        AppFeedback.error('正文最多 2000 字', context: context);
      }
      return false;
    }
    return isFormValid;
  }

  // ---------------------------------------------------------------------------
  // 提交
  // ---------------------------------------------------------------------------

  Future<void> _submit() async {
    if (_isLoading) return;
    if (!_validate()) return;

    final auth = context.read<AuthProvider>();
    final accountId = auth.user?.id;
    if (accountId == null || accountId <= 0) {
      AppFeedback.error('请先登录后再发布', context: context);
      return;
    }
    final scope = PublishSessionScope(
      accountId: accountId,
      accountSessionEpoch: auth.accountSessionEpoch,
    );
    final content = _contentController.text.trim();

    if (mounted) setState(() => _isLoading = true);

    try {
      final postProvider = context.read<PostProvider>();

      // 复用选图时的预上传任务；仅等待未完成项，失败项由图片上的重试恢复。
      if (!await _uploadLocalImages(auth: auth, scope: scope)) {
        if (mounted) {
          AppFeedback.error(
            _lastUploadError?.message ?? '图片上传失败，请点击图片重试',
            context: context,
          );
        }
        return;
      }
      _ensurePublishSession(auth, scope);

      // C-2：file_ids 严格等于 UI 图片顺序（existing + local 混合）。
      final fileIds = uploadedFileIdsInOrder(_images);
      if (fileIds == null) {
        if (mounted) {
          AppFeedback.error(
            '图片上传失败，请检查网络或图片是否过大',
            context: context,
          );
        }
        return;
      }

      _ensurePublishSession(auth, scope);
      setState(() => _isWritingPost = true);
      final result = _isEditing
          ? await postProvider.updatePost(
              postId: widget.editingPost!.id,
              boardId: 1,
              content: content,
              title: '',
              postType: _selectedPostType,
              waterTagId: _selectedTagId,
              price: 0,
              contact: '',
              fileIds: fileIds,
              sendWaterTagField: true,
              session: scope,
            )
          : await postProvider.createPost(
              boardId: 1,
              content: content,
              title: '',
              postType: _selectedPostType,
              waterTagId: _selectedTagId,
              price: null,
              contact: null,
              fileIds: fileIds.isNotEmpty ? fileIds : null,
              session: scope,
            );

      _ensurePublishSession(auth, scope);
      if (!mounted) return;
      if (result.success) {
        _draftDebounce?.cancel();

        final pendingWrite = _draftWriteInFlight;
        if (pendingWrite != null) {
          try {
            await pendingWrite;
          } catch (_) {
            // 草稿写入失败不应阻断已成功的帖子发布；下面仍执行清理。
          }
        }
        _ensurePublishSession(auth, scope);
        _draftPersistenceDisabled = true;
        await _draftService.clear();

        _ensurePublishSession(auth, scope);
        final successMessage = _submitSuccessMessage(result.post);
        if (!mounted) return;
        AppHaptics.success();
        Navigator.of(context).pop(true);
        WidgetsBinding.instance.addPostFrameCallback((_) {
          AppFeedback.success(successMessage);
        });
      } else {
        AppHaptics.error();
        AppFeedback.error(
          _userFacingPostError(result.errorMessage),
          context: context,
        );
      }
    } on PublishSessionChanged {
      if (mounted) {
        AppFeedback.error(
          '登录状态已变化，本次发布已取消，请重新确认',
          context: context,
        );
      }
    } catch (e) {
      if (mounted) {
        AppHaptics.error();
        AppFeedback.error('发布失败：$e', context: context);
      }
    } finally {
      if (mounted) {
        setState(() {
          _isLoading = false;
          _isWritingPost = false;
        });
      }
    }
  }

  ExpAward? _firstAwardWhere(
    List<ExpAward> awards,
    bool Function(ExpAward award) test,
  ) {
    for (final award in awards) {
      if (test(award)) return award;
    }
    return null;
  }

  String _submitSuccessMessage(Post? post) {
    final awards = post?.expAwards ?? const <ExpAward>[];
    final globalAward = _firstAwardWhere(awards, (a) => a.scope == 'global');
    final sectionAward =
        _firstAwardWhere(awards, (a) => a.scope == 'water_section');
    final lines = <String>[_isEditing ? '保存成功' : '发布成功'];

    final expParts = <String>[];
    if (globalAward != null && globalAward.exp > 0) {
      expParts.add('全站经验 +${globalAward.exp}');
    }
    if (sectionAward != null && sectionAward.exp > 0) {
      final sectionName = sectionAward.sectionTitle.isNotEmpty
          ? sectionAward.sectionTitle
          : _selectedSection.title;
      expParts.add('$sectionName经验 +${sectionAward.exp}');
    }
    if (expParts.isNotEmpty) {
      lines.add(expParts.join(' · '));
    }
    if (sectionAward != null && sectionAward.levelUp) {
      final sectionName = sectionAward.sectionTitle.isNotEmpty
          ? sectionAward.sectionTitle
          : _selectedSection.title;
      final title = sectionAward.titleAfter.isNotEmpty
          ? '「${sectionAward.titleAfter}」'
          : '';
      lines.add('$sectionName升级到 Lv.${sectionAward.levelAfter}$title');
    } else if (globalAward != null && globalAward.levelUp) {
      lines.add('全站等级升级到 Lv.${globalAward.levelAfter}');
    }

    return lines.join('\n');
  }

  // ---------------------------------------------------------------------------
  // 界面构建
  // ---------------------------------------------------------------------------

  Future<void> _showCategorySheet() async {
    final provider = context.read<WaterSectionProvider>();
    final sections = provider.sections.isNotEmpty
        ? provider.activeSections
        : kWaterPostCategories.map(WaterSection.fromLegacyCategory).toList();
    final selected = await showAppModalBottomSheet<String>(
      context: context,
      useSafeArea: true,
      showDragHandle: true,
      builder: (context) {
        final isDark = Theme.of(context).brightness == Brightness.dark;
        return ListView.separated(
          shrinkWrap: true,
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 18),
          itemCount: sections.length + 1,
          separatorBuilder: (_, __) => const SizedBox(height: 4),
          itemBuilder: (context, index) {
            if (index == 0) {
              return Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Text(
                  '选择版块',
                  style: TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.w700,
                    color: AppThemeTokens.of(context).textPrimary,
                  ),
                ),
              );
            }
            final sec = sections[index - 1];
            final isSelected = sec.slug == _selectedPostType;
            final color = colorHexToColor(sec.colorHex, fallback: Colors.teal);
            return InkWell(
              borderRadius: BorderRadius.circular(10),
              onTap: () => Navigator.of(context).pop(sec.slug),
              child: Padding(
                padding:
                    const EdgeInsets.symmetric(horizontal: 4, vertical: 10),
                child: Row(
                  children: [
                    SectionAvatar(
                      section: sec,
                      size: 30,
                      radius: 30, // make it circular
                      accentColor: color,
                      isDark: isDark,
                      showBorder: true,
                      borderColor: color.withValues(alpha: 0.15),
                      borderWidth: 1,
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            sec.title,
                            style: TextStyle(
                              fontSize: 14,
                              fontWeight: FontWeight.w600,
                              color: isDark
                                  ? Colors.white
                                  : const Color(0xFF16181D),
                            ),
                          ),
                          const SizedBox(height: 3),
                          Text(
                            sec.subtitle.isNotEmpty
                                ? sec.subtitle
                                : sec.description,
                            style: TextStyle(
                              fontSize: 12,
                              color: isDark
                                  ? Colors.white54
                                  : const Color(0xFF5C5D66),
                            ),
                          ),
                        ],
                      ),
                    ),
                    if (isSelected)
                      Icon(
                        AppIcons.check,
                        size: 20,
                        color: Theme.of(context).colorScheme.primary,
                      ),
                  ],
                ),
              ),
            );
          },
        );
      },
    );

    if (selected != null && mounted) {
      setState(() {
        _selectedPostType = selected;
        _selectedTagId = null;
      });
      _scheduleDraftSave();
    }
  }

  bool get _canSwitchToArticle =>
      !_isEditing &&
      !_restoring &&
      !_isLoading &&
      _contentController.text.trim().isEmpty &&
      _images.isEmpty;

  void _switchToArticle({bool drafts = false}) {
    if (!_canSwitchToArticle) return;
    FocusScope.of(context).unfocus();
    setState(() {
      _openArticleDrafts = drafts;
      _articleMode = true;
    });
  }

  Future<void> _insertEmoji() async {
    final next = await pickPublishEmoji(context, _contentController.value);
    if (!mounted || next == null || _isLoading) return;
    if (next.text.length > _maxContentLength) {
      AppFeedback.info('正文最多 2000 字', context: context);
      return;
    }
    _contentController.value = next;
  }

  @override
  Widget build(BuildContext context) {
    if (_articleMode) {
      return ArticleEditorScreen(
        initialPostType: _selectedPostType,
        openDrafts: _openArticleDrafts,
        onSwitchToContent: (section) => setState(() {
          _selectedPostType = section;
          _articleMode = false;
        }),
      );
    }

    final tokens = AppThemeTokens.of(context);
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final user = context.watch<AuthProvider>().user;
    context.watch<WaterSectionProvider>();
    final section = _selectedSection;
    final surface = publishEditorSurface(tokens);
    return Scaffold(
      backgroundColor: surface,
      appBar: FadingAppBar(
          child: AppBar(
        backgroundColor: surface,
        surfaceTintColor: Colors.transparent,
        scrolledUnderElevation: 0,
        systemOverlayStyle:
            (isDark ? SystemUiOverlayStyle.light : SystemUiOverlayStyle.dark)
                .copyWith(
          systemNavigationBarColor: Colors.transparent,
          systemNavigationBarDividerColor: Colors.transparent,
          systemNavigationBarIconBrightness:
              isDark ? Brightness.light : Brightness.dark,
          systemNavigationBarContrastEnforced: false,
        ),
        leading: BackButton(onPressed: _handleBack),
        titleSpacing: 0,
        title: PublishModeTitle(
          article: false,
          editing: _isEditing,
          onSwitch: _canSwitchToArticle ? _switchToArticle : null,
        ),
        centerTitle: true,
        actions: [
          if (_canSwitchToArticle) ...[
            PublishDraftButton(onPressed: () => _switchToArticle(drafts: true)),
            const SizedBox(width: 6),
          ],
          _buildPublishButton(tokens),
          const SizedBox(width: 12),
        ],
        shape: Border(bottom: BorderSide(color: tokens.divider, width: .5)),
      )),
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(
            child: ColoredBox(
              color: surface,
              child: Form(
                key: _formKey,
                child: SingleChildScrollView(
                  keyboardDismissBehavior:
                      ScrollViewKeyboardDismissBehavior.onDrag,
                  padding: const EdgeInsets.fromLTRB(16, 14, 16, 24),
                  child: Column(
                    children: [
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          CachedAvatar(
                            radius: 20,
                            imageUrl: user == null || user.avatar.isEmpty
                                ? null
                                : ApiConstants.fullUrl(user.avatar),
                            fallbackText: user?.nickname,
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                TextFormField(
                                  controller: _contentController,
                                  undoController: _undo,
                                  autofocus: !_isEditing,
                                  inputFormatters: [
                                    LengthLimitingTextInputFormatter(
                                        _maxContentLength),
                                  ],
                                  decoration: InputDecoration(
                                    hintText: '有什么想说的？',
                                    hintStyle: TextStyle(
                                      color: tokens.textSecondary,
                                      fontSize: _contentFontSize,
                                    ),
                                    filled: false,
                                    border: InputBorder.none,
                                    enabledBorder: InputBorder.none,
                                    focusedBorder: InputBorder.none,
                                    contentPadding:
                                        const EdgeInsets.symmetric(vertical: 7),
                                  ),
                                  style: TextStyle(
                                    fontSize: _contentFontSize,
                                    height: 1.55,
                                    color: tokens.textPrimary,
                                  ),
                                  minLines: 1,
                                  maxLines: null,
                                  textAlignVertical: TextAlignVertical.top,
                                ),
                                const SizedBox(height: 16),
                                PublishMediaSection(
                                  images: _images,
                                  canAddMore: canAddMoreImages,
                                  canRemove: !_isWritingPost,
                                  onAdd: pickImage,
                                  onRemove: _removeImage,
                                  onReorder: _moveImage,
                                  onRetry: _retryImage,
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
          AppCardSurface(
            key: const ValueKey('water-publish-bottom-surface'),
            followCardOpacity: false,
            decoration: BoxDecoration(
              color: surface,
              borderRadius: BorderRadius.zero,
              border: Border(top: BorderSide(color: tokens.divider, width: .5)),
            ),
            child: SafeArea(
              top: false,
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                PublishSectionSelector(
                  title: section.title,
                  notice: section.isSensitive ? section.noticeText : null,
                  onTap: _isLoading ? null : _showCategorySheet,
                  count:
                      '$_charCount/$_maxContentLength  ·  $_totalImageCount/$_maxImages 图',
                ),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  child: Row(children: [
                    IconButton(
                      tooltip: '插入表情',
                      icon: const Icon(AppIcons.smile,
                          size: 23),
                      onPressed: _isLoading ? null : _insertEmoji,
                    ),
                    IconButton(
                      tooltip: '插入图片',
                      icon: const Icon(AppIcons.image, size: 23),
                      onPressed: canAddMoreImages ? pickImage : null,
                    ),
                    const Spacer(),
                    ValueListenableBuilder(
                      valueListenable: _undo,
                      builder: (_, history, __) => Row(children: [
                        IconButton(
                          tooltip: '撤销',
                          icon: const Icon(AppIcons.undo, size: 21),
                          onPressed: !_isLoading && history.canUndo
                              ? _undo.undo
                              : null,
                        ),
                        IconButton(
                          tooltip: '重做',
                          icon: const Icon(AppIcons.redo, size: 21),
                          onPressed: !_isLoading && history.canRedo
                              ? _undo.redo
                              : null,
                        ),
                      ]),
                    ),
                  ]),
                ),
              ]),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildPublishButton(AppThemeTokens tokens) => Center(
        child: FilledButton(
          onPressed: _isLoading ? null : _submit,
          style: FilledButton.styleFrom(
            backgroundColor: _contentController.text.trim().isEmpty
                ? tokens.primary.withValues(alpha: .12)
                : tokens.primaryFill,
            foregroundColor: _contentController.text.trim().isEmpty
                ? tokens.primary
                : tokens.onPrimaryFill,
            minimumSize: const Size(64, 36),
            padding: const EdgeInsets.symmetric(horizontal: 14),
            shape: const StadiumBorder(),
          ),
          child: _isLoading
              ? SizedBox.square(
                  dimension: 18,
                  child: CircularProgressIndicator(
                      strokeWidth: 2, color: tokens.primary),
                )
              : Text(
                  _isEditing ? '保存' : '发布',
                  style: const TextStyle(
                      fontSize: 15, fontWeight: FontWeight.w600),
                ),
        ),
      );
}
