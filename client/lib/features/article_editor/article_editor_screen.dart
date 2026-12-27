import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../config/water_post_taxonomy.dart';
import '../../models/article_blocks.dart';
import '../../models/post.dart';
import '../../providers/auth_provider.dart';
import '../../providers/post_provider.dart';
import '../../providers/water_section_provider.dart';
import '../../screens/publish/widgets/publish_editor_controls.dart';
import '../../screens/publish/widgets/publish_image_picker.dart';
import '../../screens/publish/widgets/publish_section_selector.dart';
import '../../services/publish_session_scope.dart';
import '../../theme/app_haptics.dart';
import '../../theme/app_theme_tokens.dart';
import '../../utils/app_feedback.dart';
import '../../utils/post_media_access.dart';
import '../../widgets/app_bottom_sheet.dart';
import '../../widgets/app_dialog.dart';
import '../../widgets/fading_app_bar.dart';
import '../../widgets/feed/article_body_view.dart';
import 'article_document.dart';
import 'article_editor_controller.dart';
import 'article_media_store.dart';

/// 图文混排「文章模式」原生块编辑器（仅水帖 `board_id == 1`）。
///
/// 空白新建态允许顶栏下拉切换「内容 / 文章」；一旦输入文字或添加图片，下拉自动隐藏锁定模式。
class ArticleEditorScreen extends StatefulWidget {
  const ArticleEditorScreen({
    super.key,
    this.editingPost,
    this.onReload,
    this.initialPostType,
    this.onSwitchToContent,
    this.openDrafts = false,
  });

  final Post? editingPost;
  final Future<void> Function()? onReload;
  final String? initialPostType;
  final ValueChanged<String>? onSwitchToContent;
  final bool openDrafts;

  @override
  State<ArticleEditorScreen> createState() => _ArticleEditorScreenState();
}

class _ArticleEditorScreenState extends State<ArticleEditorScreen> {
  late final ArticleEditorController _controller;
  late final TextEditingController _titleController;
  final Map<String, TextEditingController> _textControllers = {};
  final Map<String, TextEditingController> _captionControllers = {};
  final Map<String, FocusNode> _focusNodes = {};
  bool _showFormatBar = false;
  bool _revisionConflict = false;
  bool _reloading = false;

  late final PublishSessionScope _session;

  bool _ownsSession(AuthProvider auth) => _session.owns(
        userId: auth.user?.id,
        sessionEpoch: auth.accountSessionEpoch,
      );

  bool _isCurrent() => mounted && _ownsSession(context.read<AuthProvider>());

  @override
  void initState() {
    super.initState();
    final auth = context.read<AuthProvider>();
    _session = PublishSessionScope(
      accountId: auth.user?.id ?? 0,
      accountSessionEpoch: auth.accountSessionEpoch,
    );

    final mediaStore = ArticleMediaStore(
      uploader: (file, {required session, onProgress}) =>
          context.read<PostProvider>().uploadImage(
                file,
                session: session,
                onProgress: onProgress,
              ),
      isSessionValid: _isCurrent,
      sessionOf: () => _session,
    );

    _controller = ArticleEditorController(
      userId: _session.accountId,
      mediaStore: mediaStore,
      editingPost: widget.editingPost,
      initialPostType: widget.initialPostType ?? 'campus_life',
      isSessionValid: _isCurrent,
    )..addListener(_onControllerChanged);

    _titleController = TextEditingController(text: _controller.doc.title);
    _syncBlockControllers();
    _controller.loadDrafts().then((_) {
      if (_isCurrent() && widget.openDrafts) _openDraftBox();
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) context.read<WaterSectionProvider?>()?.loadSections();
    });
  }

  void _onControllerChanged() {
    if (!mounted) return;
    if (_titleController.text != _controller.doc.title) {
      _titleController.value = TextEditingValue(
        text: _controller.doc.title,
        selection:
            TextSelection.collapsed(offset: _controller.doc.title.length),
      );
    }
    _syncBlockControllers();
    setState(() {});
  }

  void _syncBlockControllers() {
    final activeIds = _controller.doc.blocks.map((b) => b.id).toSet();
    _textControllers.removeWhere((id, ctrl) {
      if (activeIds.contains(id)) return false;
      ctrl.dispose();
      return true;
    });
    _captionControllers.removeWhere((id, ctrl) {
      if (activeIds.contains(id)) return false;
      ctrl.dispose();
      return true;
    });
    _focusNodes.removeWhere((id, node) {
      if (activeIds.contains(id)) return false;
      node.dispose();
      return true;
    });

    for (final blk in _controller.doc.blocks) {
      if (blk.type == ArticleBlockType.paragraph ||
          blk.type == ArticleBlockType.heading) {
        final existing = _textControllers[blk.id];
        if (existing == null) {
          _textControllers[blk.id] = TextEditingController(text: blk.text);
        } else if (existing.text != blk.text) {
          existing.value = TextEditingValue(
            text: blk.text,
            selection: TextSelection.collapsed(offset: blk.text.length),
          );
        }
        _focusNodes.putIfAbsent(blk.id, () {
          final node = FocusNode();
          node.addListener(() {
            if (node.hasFocus) {
              final ctrl = _textControllers[blk.id];
              _controller.setActiveCursor(
                blk.id,
                ctrl?.selection.baseOffset ?? blk.text.length,
              );
              if (_showFormatBar && mounted) setState(() {});
            }
          });
          return node;
        });
      } else if (blk.type == ArticleBlockType.image) {
        final existing = _captionControllers[blk.id];
        if (existing == null) {
          _captionControllers[blk.id] =
              TextEditingController(text: blk.caption);
        } else if (existing.text != blk.caption) {
          existing.value = TextEditingValue(
            text: blk.caption,
            selection: TextSelection.collapsed(offset: blk.caption.length),
          );
        }
      }
    }
  }

  @override
  void dispose() {
    _controller.removeListener(_onControllerChanged);
    _controller.dispose();
    _titleController.dispose();
    for (final c in _textControllers.values) {
      c.dispose();
    }
    for (final c in _captionControllers.values) {
      c.dispose();
    }
    for (final n in _focusNodes.values) {
      n.dispose();
    }
    super.dispose();
  }

  Future<void> _handleBack() async {
    if (_controller.submitting || _controller.switchingDraft || _reloading) {
      return;
    }
    if (!_controller.dirty ||
        (!_controller.isEditing && _controller.doc.isEmpty)) {
      if (mounted) Navigator.of(context).pop();
      return;
    }
    if (_controller.isEditing) {
      final discard = await showAppDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('放弃编辑？'),
          content: const Text('当前修改尚未保存，离开后将丢失本次更改。'),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              child: const Text('继续编辑'),
            ),
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(true),
              style: TextButton.styleFrom(
                foregroundColor: AppThemeTokens.of(ctx).error,
              ),
              child: const Text('放弃'),
            ),
          ],
        ),
      );
      if (discard == true && mounted) Navigator.of(context).pop();
      return;
    }
    final choice = await showAppDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('是否保存草稿？'),
        content: const Text('保存后可在发帖页右上角草稿箱继续编辑（仅存本机）。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop('discard'),
            style: TextButton.styleFrom(
              foregroundColor: AppThemeTokens.of(ctx).error,
            ),
            child: const Text('放弃修改'),
          ),
          TextButton(
            onPressed: () => Navigator.of(ctx).pop('keep'),
            child: const Text('继续编辑'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop('save'),
            child: const Text('保存草稿'),
          ),
        ],
      ),
    );
    if (!mounted) return;
    if (choice == 'save') {
      final res = await _controller.saveDraftNow();
      if (!mounted) return;
      if (!res.isSuccess) {
        AppFeedback.error(
          res.errorMessage ?? '草稿保存失败，请处理后重试',
          context: context,
        );
        return;
      }
      Navigator.of(context).pop();
    } else if (choice == 'discard') {
      Navigator.of(context).pop();
    }
  }

  void _switchToContent() {
    if (!_controller.canSwitchMode) return;
    FocusScope.of(context).unfocus();
    widget.onSwitchToContent?.call(_controller.postType);
  }

  Future<void> _insertEmoji() async {
    final focus = FocusManager.instance.primaryFocus;
    final field = focus?.context?.findAncestorStateOfType<EditableTextState>();
    final blockId = _controller.activeBlockId;
    final text = field?.widget.controller ?? _textControllers[blockId];
    if (text == null) {
      AppFeedback.info('请先点选要插入表情的位置', context: context);
      return;
    }
    final next = await pickPublishEmoji(context, text.value);
    if (!_isCurrent() || next == null) return;
    if (field != null) {
      if (!field.mounted) return;
      field.userUpdateTextEditingValue(next, SelectionChangedCause.toolbar);
    } else if (blockId != null) {
      text.value = next;
      _controller.updateBlockText(blockId, next.text,
          cursorOffset: next.selection.end);
    }
  }

  Future<void> _replaceImage(String blockId) async {
    if (_controller.submitting) return;
    try {
      final picked = await selectPostPhotos(context, 1);
      if (picked.isEmpty || !_isCurrent()) return;
      _controller.replaceBlockImage(blockId, picked.first.path);
      AppHaptics.light();
    } catch (_) {
      if (mounted && _ownsSession(context.read<AuthProvider>())) {
        AppFeedback.error('无法读取图片，请重新选择', context: context);
      }
    }
  }

  Future<void> _pickImages() async {
    final remain = _controller.remainingImageSlots;
    if (remain <= 0) {
      AppFeedback.info('文章最多插入 $kArticleMaxImages 张图片', context: context);
      return;
    }
    try {
      final picked = await selectPostPhotos(context, remain);
      if (picked.isEmpty || !_isCurrent()) return;
      final paths = picked
          .map((f) => f.path)
          .where((p) => p.isNotEmpty)
          .toList(growable: false);
      if (paths.isEmpty) return;
      final focusId = _controller.insertLocalImages(paths);
      AppHaptics.light();
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _focusNodes[focusId]?.requestFocus();
      });
    } catch (_) {
      if (mounted && _ownsSession(context.read<AuthProvider>())) {
        AppFeedback.error('无法读取图片，请重新选择', context: context);
      }
    }
  }

  Future<void> _openSectionPicker() async {
    final provider = context.read<WaterSectionProvider?>();
    final sections = provider?.sections
            .where((s) => s.status == 'active')
            .toList(growable: false) ??
        const [];
    if (sections.isEmpty) return;
    final selected = await showAppModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (ctx) {
        final tokens = AppThemeTokens.of(ctx);
        return SafeArea(
          child: ListView.builder(
            shrinkWrap: true,
            itemCount: sections.length,
            itemBuilder: (_, index) {
              final sec = sections[index];
              final active = sec.slug == _controller.postType;
              return ListTile(
                title: Text(sec.title),
                trailing: active
                    ? Icon(Icons.check_rounded, color: tokens.primary)
                    : null,
                onTap: () => Navigator.of(ctx).pop(sec.slug),
              );
            },
          ),
        );
      },
    );
    if (selected != null && mounted) {
      _controller.setSection(selected);
    }
  }

  Future<void> _openDraftBox() async {
    await showAppModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (ctx) {
        final tokens = AppThemeTokens.of(ctx);
        return StatefulBuilder(
          builder: (ctx, setSheetState) {
            final drafts = _controller.drafts;
            return SafeArea(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text(
                          '本机草稿箱 (${drafts.length}/${ArticleDraftStore.maxDrafts})',
                          style: TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w700,
                            color: tokens.textPrimary,
                          ),
                        ),
                        if (!_controller.doc.isEmpty)
                          TextButton(
                            onPressed: () async {
                              final res = await _controller.saveDraftNow();
                              setSheetState(() {});
                              if (!mounted) return;
                              if (!res.isSuccess) {
                                AppFeedback.error(
                                  res.errorMessage ?? '草稿保存失败，请稍后重试',
                                  context: context,
                                );
                              } else if (res.status ==
                                  ArticleDraftSaveStatus.saved) {
                                AppFeedback.success('草稿已保存', context: context);
                              }
                            },
                            child: const Text('存当前草稿'),
                          ),
                      ],
                    ),
                    if (_controller.draftBoxFull)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 8),
                        child: Text(
                          '草稿箱已满（${ArticleDraftStore.maxDrafts}/${ArticleDraftStore.maxDrafts}），请先删除旧草稿再新建保存。',
                          style: TextStyle(fontSize: 12, color: tokens.error),
                        ),
                      ),
                    if (drafts.isEmpty)
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 28),
                        child: Text(
                          '暂无文章草稿',
                          textAlign: TextAlign.center,
                          style: TextStyle(color: tokens.textSecondary),
                        ),
                      )
                    else
                      Flexible(
                        child: ListView.separated(
                          shrinkWrap: true,
                          itemCount: drafts.length,
                          separatorBuilder: (_, __) => Divider(
                            height: 1,
                            color: tokens.outline.withValues(alpha: 0.6),
                          ),
                          itemBuilder: (_, index) {
                            final d = drafts[index];
                            return ListTile(
                              contentPadding: EdgeInsets.zero,
                              title: Text(
                                d.displayTitle,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                              subtitle: Text(
                                '${waterCategoryLabelOf(d.postType)} · ${d.imageCount} 张图',
                                style: TextStyle(
                                  fontSize: 12,
                                  color: tokens.textSecondary,
                                ),
                              ),
                              onTap: _controller.switchingDraft
                                  ? null
                                  : () async {
                                      final sw =
                                          await _controller.restoreDraft(d);
                                      if (!mounted) return;
                                      if (!sw.switched) {
                                        setSheetState(() {});
                                        AppFeedback.error(
                                          sw.errorMessage ?? '当前草稿保存失败，已取消切换',
                                          context: context,
                                        );
                                        return;
                                      }
                                      if (ctx.mounted) Navigator.of(ctx).pop();
                                    },
                              trailing: IconButton(
                                icon: Icon(
                                  Icons.delete_outline_rounded,
                                  color: tokens.error,
                                  size: 20,
                                ),
                                onPressed: () async {
                                  await _controller.deleteDraft(d.id);
                                  setSheetState(() {});
                                },
                              ),
                            );
                          },
                        ),
                      ),
                  ],
                ),
              ),
            );
          },
        );
      },
    );
  }

  void _openPreview() {
    FocusScope.of(context).unfocus();
    final previewBlocks = <ArticleBlock>[];
    final sources = <String, ArticleImageSource>{};
    for (final b in _controller.doc.blocks) {
      if (b.type == ArticleBlockType.image) {
        final asset = _controller.mediaStore.get(b.assetId);
        if (asset == null) continue;
        previewBlocks.add(ArticleBlock(
          id: b.id,
          type: ArticleBlockType.image,
          fileId: asset.fileId,
          caption: b.caption,
        ));
        sources[b.id] = ArticleImageSource(
          postImage: asset.remoteImage,
          localPath: asset.localPath,
          caption: b.caption,
        );
      } else {
        previewBlocks.add(ArticleBlock(
          id: b.id,
          type: b.type,
          level: b.level,
          text: b.text,
        ));
      }
    }
    final preview = _ArticlePreviewPage(
      editingPost: widget.editingPost,
      session: _session,
      title: _controller.doc.title,
      blocks: previewBlocks,
      resolveImage: (b) => sources[b.id],
    );
    Navigator.of(context).push(MaterialPageRoute(builder: (_) => preview));
  }

  Future<void> _reloadLatest() async {
    FocusScope.of(context).unfocus();
    final confirmed = await AppFeedback.confirmDanger(
      context,
      title: '载入最新版本？',
      message: '载入成功后将放弃本次未保存的修改。读取失败时会保留当前内容。',
      confirmText: '放弃修改并载入',
    );
    if (!confirmed || !_isCurrent()) return;
    setState(() => _reloading = true);
    await widget.onReload!();
    if (mounted) setState(() => _reloading = false);
  }

  Future<void> _submit() async {
    if (!_isCurrent()) return;
    FocusScope.of(context).unfocus();
    final result = await _controller.submit(
      postProvider: context.read<PostProvider>(),
      session: _session,
    );
    if (!mounted || !_ownsSession(context.read<AuthProvider>())) return;
    if (result.success) {
      AppHaptics.light();
      AppFeedback.success(
        _controller.isEditing ? '文章已更新' : '文章已发布',
        context: context,
      );
      Navigator.of(context).pop(true);
    } else if (result.revisionConflict && widget.onReload != null) {
      setState(() => _revisionConflict = true);
    } else {
      AppFeedback.error(
        result.errorMessage ?? '提交失败，请重试',
        context: context,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final tokens = AppThemeTokens.of(context);
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final sections = context.watch<WaterSectionProvider?>();
    final sectionTitle = sections?.getBySlug(_controller.postType)?.title ??
        waterCategoryLabelOf(_controller.postType);

    final firstImageId = _controller.doc.blocks
        .where((b) => b.type == ArticleBlockType.image)
        .map((b) => b.id)
        .firstOrNull;

    final activeBlock = _controller.doc.blocks
        .where((b) => b.id == _controller.activeBlockId)
        .firstOrNull;
    final activeType = activeBlock?.type ?? ArticleBlockType.paragraph;
    final blockReason = _controller.publishBlockReason;
    final canSwitch =
        _controller.canSwitchMode && widget.onSwitchToContent != null;
    final surface = publishEditorSurface(tokens);

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _handleBack();
      },
      child: Scaffold(
        backgroundColor: surface,
        appBar: FadingAppBar(
          child: AppBar(
            backgroundColor: surface,
            shape: Border(bottom: BorderSide(color: tokens.divider, width: .5)),
            surfaceTintColor: Colors.transparent,
            scrolledUnderElevation: 0,
            systemOverlayStyle: (isDark
                    ? SystemUiOverlayStyle.light
                    : SystemUiOverlayStyle.dark)
                .copyWith(statusBarColor: Colors.transparent),
            leading: BackButton(onPressed: _handleBack),
            centerTitle: true,
            titleSpacing: 0,
            title: PublishModeTitle(
              article: true,
              editing: _controller.isEditing,
              onSwitch: canSwitch ? _switchToContent : null,
            ),
            actions: [
              if (!_controller.isEditing) ...[
                PublishDraftButton(
                  count: _controller.drafts.length,
                  onPressed: _controller.submitting ? null : _openDraftBox,
                ),
                const SizedBox(width: 6),
              ],
              Padding(
                padding: const EdgeInsets.only(right: 12),
                child: FilledButton(
                  key: const ValueKey('article-publish-btn'),
                  onPressed: blockReason == null && !_revisionConflict
                      ? _submit
                      : null,
                  style: FilledButton.styleFrom(
                    minimumSize: const Size(64, 34),
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    shape: const StadiumBorder(),
                  ),
                  child: _controller.submitting
                      ? const SizedBox(
                          width: 14,
                          height: 14,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: Colors.white,
                          ),
                        )
                      : Text(_controller.isEditing ? '保存' : '发布'),
                ),
              ),
            ],
          ),
        ),
        body: AbsorbPointer(
          absorbing: _controller.submitting || _reloading,
          child: Column(
            children: [
              if (_revisionConflict || _controller.publishUncertain)
                Material(
                  color: tokens.error.withValues(alpha: 0.1),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 10,
                    ),
                    child: Row(
                      children: [
                        Icon(
                          Icons.warning_amber_rounded,
                          size: 18,
                          color: tokens.error,
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            _revisionConflict
                                ? '原文已更新，本次修改尚未保存。'
                                : _controller.isEditing
                                    ? '保存结果尚未确认，请先核对原文，避免重复保存。'
                                    : '上次发布结果尚未确认，请先到个人主页核对是否已成功，避免重复发帖。',
                            style: TextStyle(
                              fontSize: 12.5,
                              color: tokens.textPrimary,
                            ),
                          ),
                        ),
                        TextButton(
                          onPressed: _revisionConflict
                              ? _reloadLatest
                              : _controller.confirmPublishChecked,
                          child: Text(_revisionConflict
                              ? (_reloading ? '读取中…' : '载入最新版')
                              : '已核对'),
                        ),
                      ],
                    ),
                  ),
                ),
              Expanded(
                child: ColoredBox(
                  color: surface,
                  child: ListView(
                    padding: const EdgeInsets.fromLTRB(16, 6, 16, 36),
                    keyboardDismissBehavior:
                        ScrollViewKeyboardDismissBehavior.onDrag,
                    children: [
                      // 保持标题和正文在列表中的位置，避免首次自动保存时重建输入框。
                      if (_controller.autoSaveStatus.isEmpty)
                        const SizedBox.shrink()
                      else
                        Padding(
                          padding: const EdgeInsets.only(bottom: 6),
                          child: Text(
                            _controller.autoSaveStatus,
                            style: TextStyle(
                              fontSize: 11.5,
                              color: tokens.textSecondary,
                            ),
                          ),
                        ),
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Expanded(
                            child: TextField(
                              key: const ValueKey('article-title-input'),
                              controller: _titleController,
                              maxLines: null,
                              inputFormatters: [
                                LengthLimitingTextInputFormatter(
                                    kArticleMaxTitleChars),
                              ],
                              onChanged: _controller.updateTitle,
                              style: TextStyle(
                                fontSize: 21,
                                height: 1.38,
                                fontWeight: FontWeight.w700,
                                color: tokens.textPrimary,
                              ),
                              decoration: InputDecoration(
                                filled: false,
                                contentPadding:
                                    const EdgeInsets.symmetric(vertical: 8),
                                hintText: '标题（选填）',
                                hintStyle: TextStyle(
                                  color: tokens.textSecondary
                                      .withValues(alpha: 0.7),
                                  fontWeight: FontWeight.w600,
                                ),
                                border: InputBorder.none,
                                isDense: true,
                              ),
                            ),
                          ),
                          Padding(
                            padding: const EdgeInsets.only(top: 6, left: 6),
                            child: Text(
                              '${_controller.doc.title.runes.length}/$kArticleMaxTitleChars',
                              style: TextStyle(
                                fontSize: 11,
                                color: tokens.textSecondary,
                              ),
                            ),
                          ),
                        ],
                      ),
                      Divider(
                        height: 18,
                        color: tokens.outline.withValues(alpha: 0.7),
                      ),
                      for (var i = 0; i < _controller.doc.blocks.length; i++)
                        _buildBlockTile(
                          context,
                          _controller.doc.blocks[i],
                          index: i,
                          total: _controller.doc.blocks.length,
                          isCover: _controller.doc.blocks[i].id == firstImageId,
                        ),
                    ],
                  ),
                ),
              ),
              if (_controller.isEditing &&
                  blockReason != null &&
                  !_controller.submitting &&
                  !_controller.publishUncertain &&
                  !_revisionConflict)
                Padding(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
                  child: Text(blockReason,
                      style: TextStyle(color: tokens.error, fontSize: 13)),
                ),
              _buildBottomDock(context, sectionTitle, activeType),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildBlockTile(
    BuildContext context,
    ArticleDraftBlock block, {
    required int index,
    required int total,
    required bool isCover,
  }) {
    final tokens = AppThemeTokens.of(context);
    switch (block.type) {
      case ArticleBlockType.paragraph:
      case ArticleBlockType.heading:
        final isHeading = block.type == ArticleBlockType.heading;
        final ctrl = _textControllers[block.id]!;
        final node = _focusNodes[block.id]!;
        return Padding(
          key: ValueKey('article-block-${block.id}'),
          padding: EdgeInsets.only(top: isHeading ? 8 : 2, bottom: 6),
          child: TextField(
            controller: ctrl,
            focusNode: node,
            maxLines: null,
            onChanged: (val) => _controller.updateBlockText(
              block.id,
              val,
              cursorOffset: ctrl.selection.baseOffset,
            ),
            onTap: () => _controller.setActiveCursor(
              block.id,
              ctrl.selection.baseOffset,
            ),
            style: TextStyle(
              fontSize: isHeading ? 18 : 16,
              height: isHeading ? 1.45 : 1.68,
              fontWeight: isHeading ? FontWeight.w700 : FontWeight.w400,
              color: tokens.textPrimary,
            ),
            decoration: InputDecoration(
              filled: false,
              hintText:
                  isHeading ? '输入小标题…' : (index == 0 ? '开始写正文…' : '继续输入文字…'),
              hintStyle: TextStyle(
                color: tokens.textSecondary.withValues(alpha: 0.65),
              ),
              border: InputBorder.none,
              isDense: true,
              contentPadding: const EdgeInsets.symmetric(vertical: 4),
            ),
          ),
        );

      case ArticleBlockType.divider:
        return Padding(
          key: ValueKey('article-block-${block.id}'),
          padding: const EdgeInsets.symmetric(vertical: 10),
          child: InkWell(
            borderRadius: BorderRadius.circular(8),
            onTap: () => _controller.removeBlock(block.id),
            child: Row(
              children: [
                Expanded(child: Divider(color: tokens.outline)),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 10),
                  child: Text(
                    '分割线 · 点按删除',
                    style: TextStyle(
                      fontSize: 11,
                      color: tokens.textSecondary,
                    ),
                  ),
                ),
                Expanded(child: Divider(color: tokens.outline)),
              ],
            ),
          ),
        );

      case ArticleBlockType.image:
        final asset = _controller.mediaStore.get(block.assetId);
        final captionCtrl = _captionControllers[block.id]!;
        return Padding(
          key: ValueKey('article-block-${block.id}'),
          padding: const EdgeInsets.symmetric(vertical: 8),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(14),
                child: Stack(
                  children: [
                    _buildEditorImage(asset, tokens),
                    if (isCover)
                      Positioned(
                        top: 10,
                        left: 10,
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 3,
                          ),
                          decoration: BoxDecoration(
                            color: tokens.primary,
                            borderRadius: BorderRadius.circular(10),
                          ),
                          child: const Text(
                            '封面',
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w700,
                              color: Colors.white,
                            ),
                          ),
                        ),
                      ),
                    Positioned(
                      top: 0,
                      right: 0,
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (index > 0)
                            _imgActionBtn(
                              label: '上移图片',
                              icon: Icons.arrow_upward_rounded,
                              onTap: () => _controller.moveBlock(block.id, -1),
                            ),
                          if (index < total - 1)
                            _imgActionBtn(
                              label: '下移图片',
                              icon: Icons.arrow_downward_rounded,
                              onTap: () => _controller.moveBlock(block.id, 1),
                            ),
                          _imgActionBtn(
                            label: '删除图片',
                            icon: Icons.close_rounded,
                            onTap: () => _controller.removeBlock(block.id),
                          ),
                        ],
                      ),
                    ),
                    if (asset != null &&
                        asset.status == ArticleMediaStatus.uploading)
                      Positioned.fill(
                        child: Container(
                          color: Colors.black54,
                          alignment: Alignment.center,
                          child: Text(
                            '上传中 ${(asset.progress * 100).round()}%',
                            style: const TextStyle(
                              color: Colors.white,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      ),
                    if (asset == null ||
                        asset.status == ArticleMediaStatus.missing)
                      Positioned.fill(
                        child: Container(
                          color: Colors.black.withValues(alpha: 0.72),
                          alignment: Alignment.center,
                          padding: const EdgeInsets.all(12),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(
                                asset?.errorMessage ?? '图片资源不可用（已保留原位置与图注）',
                                textAlign: TextAlign.center,
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontWeight: FontWeight.w600,
                                  fontSize: 13,
                                ),
                              ),
                              const SizedBox(height: 10),
                              Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  FilledButton.tonal(
                                    onPressed: () => _replaceImage(block.id),
                                    child: const Text('重新选择'),
                                  ),
                                  const SizedBox(width: 8),
                                  TextButton(
                                    onPressed: () =>
                                        _controller.removeBlock(block.id),
                                    style: TextButton.styleFrom(
                                      foregroundColor: Colors.white70,
                                    ),
                                    child: const Text('删除'),
                                  ),
                                ],
                              ),
                            ],
                          ),
                        ),
                      ),
                    if (asset != null &&
                        asset.status == ArticleMediaStatus.failed)
                      Positioned.fill(
                        child: Container(
                          color: Colors.black54,
                          alignment: Alignment.center,
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(
                                asset.errorMessage ?? '上传失败',
                                style: const TextStyle(color: Colors.white),
                              ),
                              const SizedBox(height: 8),
                              Wrap(
                                children: [
                                  FilledButton.tonal(
                                    onPressed: () => _controller.mediaStore
                                        .upload(asset.assetId),
                                    child: const Text('重试'),
                                  ),
                                  TextButton(
                                    onPressed: () =>
                                        _controller.removeBlock(block.id),
                                    style: TextButton.styleFrom(
                                        foregroundColor: Colors.white),
                                    child: const Text('删除'),
                                  ),
                                ],
                              ),
                            ],
                          ),
                        ),
                      ),
                  ],
                ),
              ),
              TextField(
                controller: captionCtrl,
                textAlign: TextAlign.center,
                maxLines: 1,
                inputFormatters: [
                  LengthLimitingTextInputFormatter(kArticleMaxCaptionChars),
                ],
                onChanged: (v) => _controller.updateImageCaption(block.id, v),
                style: TextStyle(
                  fontSize: 12.5,
                  color: tokens.textSecondary,
                ),
                decoration: InputDecoration(
                  filled: false,
                  hintText: '请输入图片描述（选填）',
                  hintStyle: TextStyle(
                    fontSize: 12.5,
                    color: tokens.textSecondary.withValues(alpha: 0.65),
                  ),
                  border: InputBorder.none,
                  isDense: true,
                  contentPadding: const EdgeInsets.only(top: 8, bottom: 4),
                ),
              ),
            ],
          ),
        );
    }
  }

  Widget _buildEditorImage(ArticleMediaAsset? asset, AppThemeTokens tokens) {
    final remote = asset?.remoteImage;
    if (asset?.localPath?.isNotEmpty == true ||
        remote?.resolvedOriginUrl.isNotEmpty == true) {
      final source =
          ArticleImageSource(postImage: remote, localPath: asset?.localPath);
      final access = widget.editingPost == null
          ? const PostMediaAccess.public()
          : resolvePostMediaAccess(context, widget.editingPost!);
      return GestureDetector(
        onTap: () => ArticleBodyView.openGallery(context, access, [source], 0),
        child: SizedBox(
          width: double.infinity,
          child: ArticleBlockImage(source: source, access: access),
        ),
      );
    }
    return Container(
      height: 160,
      color: tokens.background,
      alignment: Alignment.center,
      child: Icon(Icons.image_outlined, color: tokens.textSecondary),
    );
  }

  Widget _imgActionBtn({
    required String label,
    required IconData icon,
    required VoidCallback onTap,
  }) {
    return IconButton(
      tooltip: label,
      onPressed: onTap,
      iconSize: 28,
      icon: Container(
        width: 28,
        height: 28,
        decoration: BoxDecoration(
          color: Colors.black.withValues(alpha: 0.58),
          shape: BoxShape.circle,
        ),
        child: Icon(icon, size: 16, color: Colors.white),
      ),
    );
  }

  Widget _buildBottomDock(
    BuildContext context,
    String sectionTitle,
    ArticleBlockType activeType,
  ) {
    final tokens = AppThemeTokens.of(context);
    return DecoratedBox(
      decoration: BoxDecoration(
        color: publishEditorSurface(tokens),
        border: Border(top: BorderSide(color: tokens.divider, width: .5)),
      ),
      child: SafeArea(
        top: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            PublishSectionSelector(
              title: sectionTitle,
              onTap: _openSectionPicker,
              count:
                  '${_controller.doc.totalWordCount} 字 · ${_controller.doc.imageCount}/$kArticleMaxImages 图',
            ),
            if (_showFormatBar)
              Container(
                width: double.infinity,
                padding:
                    const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
                color: tokens.background,
                child: Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  children: [
                    _formatChip(
                      label: '正文',
                      selected: activeType == ArticleBlockType.paragraph,
                      onTap: () => _controller
                          .setStyleOrDivider(ArticleBlockType.paragraph),
                    ),
                    _formatChip(
                      label: '小标题',
                      selected: activeType == ArticleBlockType.heading,
                      onTap: () => _controller
                          .setStyleOrDivider(ArticleBlockType.heading),
                    ),
                    _formatChip(
                      label: '＋ 分割线',
                      selected: false,
                      onTap: () => _controller
                          .setStyleOrDivider(ArticleBlockType.divider),
                    ),
                  ],
                ),
              ),
            SizedBox(
              height: 46,
              child: Row(
                children: [
                  const SizedBox(width: 6),
                  IconButton(
                    tooltip: '插入表情',
                    icon: const Icon(Icons.sentiment_satisfied_alt_rounded,
                        size: 23),
                    onPressed: _insertEmoji,
                  ),
                  IconButton(
                    tooltip: '插入图片',
                    icon: const Icon(Icons.photo_outlined, size: 22),
                    onPressed: _pickImages,
                  ),
                  TextButton(
                    onPressed: () =>
                        setState(() => _showFormatBar = !_showFormatBar),
                    style: TextButton.styleFrom(
                      padding: EdgeInsets.zero,
                      minimumSize: const Size(44, 36),
                      foregroundColor:
                          _showFormatBar ? tokens.primary : tokens.textPrimary,
                    ),
                    child: const Text(
                      'Aa',
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  const Spacer(),
                  IconButton(
                    tooltip: '撤销',
                    icon: const Icon(Icons.undo_rounded, size: 20),
                    onPressed: _controller.canUndo ? _controller.undo : null,
                  ),
                  IconButton(
                    tooltip: '重做',
                    icon: const Icon(Icons.redo_rounded, size: 20),
                    onPressed: _controller.canRedo ? _controller.redo : null,
                  ),
                  Padding(
                    padding: const EdgeInsets.only(right: 10),
                    child: TextButton(
                      onPressed: _openPreview,
                      style: TextButton.styleFrom(
                        backgroundColor: tokens.surfaceMuted,
                        foregroundColor: tokens.textPrimary,
                        minimumSize: const Size(48, 32),
                        padding: const EdgeInsets.symmetric(horizontal: 8),
                        shape: const StadiumBorder(),
                      ),
                      child: const Text('预览', style: TextStyle(fontSize: 12.5)),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _formatChip({
    required String label,
    required bool selected,
    required VoidCallback onTap,
  }) {
    final tokens = AppThemeTokens.of(context);
    return InkWell(
      borderRadius: BorderRadius.circular(12),
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
        decoration: BoxDecoration(
          color: selected ? tokens.primary : tokens.card,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: selected ? tokens.primary : tokens.outline,
          ),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 12.5,
            fontWeight: FontWeight.w600,
            color: selected ? Colors.white : tokens.textPrimary,
          ),
        ),
      ),
    );
  }
}

/// 发布前预览页：直接复用 [ArticleBodyView]，确保与详情页排版完全一致。
class _ArticlePreviewPage extends StatelessWidget {
  const _ArticlePreviewPage({
    required this.editingPost,
    required this.session,
    required this.title,
    required this.blocks,
    required this.resolveImage,
  });

  final Post? editingPost;
  final PublishSessionScope session;
  final String title;
  final List<ArticleBlock> blocks;
  final ArticleImageSource? Function(ArticleBlock block) resolveImage;

  @override
  Widget build(BuildContext context) {
    final tokens = AppThemeTokens.of(context);
    final auth = context.watch<AuthProvider>();
    if (!session.owns(
        userId: auth.user?.id, sessionEpoch: auth.accountSessionEpoch)) {
      return Scaffold(
        appBar: AppBar(),
        body: const Center(child: Text('登录状态已变化，请重新打开文章')),
      );
    }
    return Scaffold(
      backgroundColor: publishEditorSurface(tokens),
      appBar: AppBar(
        title: Text(editingPost == null ? '发布前预览' : '文章预览'),
        centerTitle: true,
        backgroundColor: publishEditorSurface(tokens),
        surfaceTintColor: Colors.transparent,
      ),
      body: SingleChildScrollView(
        padding: const EdgeInsets.only(bottom: 32),
        child: ArticleBodyView(
          access: editingPost == null
              ? const PostMediaAccess.public()
              : resolvePostMediaAccess(context, editingPost!),
          title: title,
          blocks: blocks,
          resolveImage: resolveImage,
          selectable: false,
        ),
      ),
    );
  }
}
