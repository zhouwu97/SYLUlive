import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shenliyuan/platform/contracts/preferences_store.dart';

import '../../models/article_blocks.dart';
import '../../models/post.dart';
import '../../models/topic.dart';
import '../../providers/post_provider.dart';
import '../../services/publish_session_scope.dart';
import 'article_document.dart';
import 'article_media_store.dart';

/// 单条本机文章草稿（按账号隔离，不跨设备同步）。
class ArticleDraftEntry {
  const ArticleDraftEntry({
    required this.id,
    required this.title,
    required this.postType,
    required this.blocks,
    required this.assetPaths,
    required this.updatedAt,
    this.waterTagId,
    this.topics = const [],
  });

  final String id;
  final String title;
  final String postType;
  final List<ArticleDraftBlock> blocks;
  final Map<String, String> assetPaths;
  final DateTime updatedAt;
  final int? waterTagId;
  final List<TopicSelection> topics;

  String get displayTitle {
    if (title.trim().isNotEmpty) return title.trim();
    for (final b in blocks) {
      if ((b.type == ArticleBlockType.paragraph ||
              b.type == ArticleBlockType.heading) &&
          b.text.trim().isNotEmpty) {
        final raw = b.text.trim().replaceAll('\n', ' ');
        return raw.length > 26 ? '${raw.substring(0, 26)}…' : raw;
      }
    }
    return '未命名文章草稿';
  }

  int get imageCount =>
      blocks.where((b) => b.type == ArticleBlockType.image).length;

  Map<String, dynamic> toJson() => {
        'id': id,
        'title': title,
        'post_type': postType,
        'water_tag_id': waterTagId,
        'topics': topics.map((t) => t.toJson()).toList(growable: false),
        'blocks': blocks.map((b) => b.toDraftJson()).toList(growable: false),
        'asset_paths': assetPaths,
        'updated_at': updatedAt.toUtc().toIso8601String(),
      };

  static ArticleDraftEntry? fromJson(Map<String, dynamic> json) {
    final id = json['id']?.toString().trim() ?? '';
    if (id.isEmpty) return null;
    final rawBlocks = json['blocks'];
    final blocks = <ArticleDraftBlock>[];
    if (rawBlocks is List) {
      for (final item in rawBlocks) {
        if (item is Map) {
          final parsed =
              ArticleDraftBlock.fromDraftJson(Map<String, dynamic>.from(item));
          if (parsed != null) blocks.add(parsed);
        }
      }
    }
    final paths = <String, String>{};
    if (json['asset_paths'] is Map) {
      for (final entry in (json['asset_paths'] as Map).entries) {
        final k = entry.key.toString();
        final v = entry.value?.toString() ?? '';
        if (k.isNotEmpty && v.isNotEmpty) paths[k] = v;
      }
    }
    final topics = <TopicSelection>[];
    if (json['topics'] is List) {
      for (final item in json['topics'] as List) {
        if (item is Map) {
          final map = Map<String, dynamic>.from(item);
          final name = map['name']?.toString().trim() ?? '';
          if (name.isNotEmpty) {
            topics.add(TopicSelection(
              id: (map['id'] as num?)?.toInt(),
              name: name,
            ));
          }
        }
      }
    }
    return ArticleDraftEntry(
      id: id,
      title: json['title']?.toString() ?? '',
      postType: json['post_type']?.toString() ?? 'campus_life',
      waterTagId: (json['water_tag_id'] as num?)?.toInt(),
      topics: topics,
      blocks: blocks,
      assetPaths: paths,
      updatedAt:
          DateTime.tryParse(json['updated_at']?.toString() ?? '') ?? DateTime.now(),
    );
  }
}

/// 按 `userId` 隔离的本机多草稿箱（最多保留 10 条）。
abstract final class ArticleDraftStore {
  static const int maxDrafts = 10;
  static String _key(int userId) => 'article_drafts_v1_$userId';

  static Future<List<ArticleDraftEntry>> loadAll(int userId) async {
    if (userId <= 0) return const [];
    final prefs = await AppPreferencesStore.getInstance();
    final raw = prefs.getString(_key(userId));
    if (raw == null || raw.isEmpty) return const [];
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List) return const [];
      final list = <ArticleDraftEntry>[];
      for (final item in decoded) {
        if (item is Map) {
          final parsed =
              ArticleDraftEntry.fromJson(Map<String, dynamic>.from(item));
          if (parsed != null) list.add(parsed);
        }
      }
      list.sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
      return list;
    } catch (_) {
      return const [];
    }
  }

  static Future<List<ArticleDraftEntry>> upsert(
    int userId,
    ArticleDraftEntry entry,
  ) async {
    if (userId <= 0) return const [];
    final current = List<ArticleDraftEntry>.from(await loadAll(userId));
    current.removeWhere((e) => e.id == entry.id);
    current.insert(0, entry);
    while (current.length > maxDrafts) {
      final evicted = current.removeLast();
      unawaited(ArticleMediaStore.deleteDraftFiles(userId, evicted.id));
    }
    final prefs = await AppPreferencesStore.getInstance();
    await prefs.setString(
      _key(userId),
      jsonEncode(current.map((e) => e.toJson()).toList(growable: false)),
    );
    return current;
  }

  static Future<List<ArticleDraftEntry>> remove(
    int userId,
    String draftId,
  ) async {
    if (userId <= 0) return const [];
    final current = List<ArticleDraftEntry>.from(await loadAll(userId));
    current.removeWhere((e) => e.id == draftId);
    final prefs = await AppPreferencesStore.getInstance();
    if (current.isEmpty) {
      await prefs.remove(_key(userId));
    } else {
      await prefs.setString(
        _key(userId),
        jsonEncode(current.map((e) => e.toJson()).toList(growable: false)),
      );
    }
    await ArticleMediaStore.deleteDraftFiles(userId, draftId);
    return current;
  }

  static Future<void> clearAccount(int userId) async {
    if (userId <= 0) return;
    final prefs = await AppPreferencesStore.getInstance();
    await prefs.remove(_key(userId));
    await ArticleMediaStore.clearAccountDraftFiles(userId);
  }
}

/// 统一编排文章文档命令、焦点/光标、撤销重做、媒体上传、自动防抖草稿与发布。
class ArticleEditorController extends ChangeNotifier {
  ArticleEditorController({
    required this.userId,
    required this.mediaStore,
    this.editingPost,
    String initialPostType = 'campus_life',
  }) : _postType = initialPostType.isEmpty ? 'campus_life' : initialPostType {
    mediaStore.addListener(notifyListeners);
    if (editingPost != null) {
      _initFromEditingPost(editingPost!);
    } else {
      _doc = ArticleDraftDoc.empty(_nextBlockId());
      _activeBlockId = _doc.blocks.first.id;
      _history = ArticleUndoHistory(_doc);
      _currentDraftId = 'd_${DateTime.now().millisecondsSinceEpoch}';
    }
  }

  final int userId;
  final ArticleMediaStore mediaStore;
  final Post? editingPost;

  late ArticleDraftDoc _doc;
  late ArticleUndoHistory _history;
  String _postType;
  int? _waterTagId;
  List<TopicSelection> _topics = const [];
  String? _activeBlockId;
  int? _cursorOffset;
  String? _currentDraftId;
  List<ArticleDraftEntry> _drafts = const [];
  bool _dirty = false;
  bool _submitting = false;
  bool _draftPersistenceDisabled = false;
  String _autoSaveStatus = '';
  int _blockSeq = 0;
  Timer? _historyDebounce;
  Timer? _draftDebounce;

  bool get isEditing => editingPost != null;
  ArticleDraftDoc get doc => _doc;
  String get postType => _postType;
  int? get waterTagId => _waterTagId;
  List<TopicSelection> get topics => _topics;
  String? get activeBlockId => _activeBlockId;
  List<ArticleDraftEntry> get drafts => _drafts;
  bool get dirty => _dirty;
  bool get submitting => _submitting;
  String get autoSaveStatus => _autoSaveStatus;
  bool get canUndo => _history.canUndo;
  bool get canRedo => _history.canRedo;
  bool get canSwitchMode => !isEditing && _doc.isEmpty;

  int get remainingImageSlots =>
      (kArticleMaxImages - _doc.imageCount).clamp(0, kArticleMaxImages);

  Iterable<String> get _activeAssetIds => _doc.blocks
      .where((b) => b.type == ArticleBlockType.image)
      .map((b) => b.assetId);

  bool get hasUploadingImages => mediaStore.hasActiveUploads(_activeAssetIds);
  bool get hasFailedImages => mediaStore.hasFailedUploads(_activeAssetIds);

  bool get canPublish =>
      !_submitting &&
      _doc.hasMeaningfulContent &&
      !hasUploadingImages &&
      !hasFailedImages &&
      mediaStore.allReady(_activeAssetIds);

  String _nextBlockId() {
    _blockSeq++;
    return 'b$_blockSeq';
  }

  void _initFromEditingPost(Post post) {
    _postType = post.postType.isEmpty ? 'campus_life' : post.postType;
    _waterTagId = post.waterTagId;
    _topics = post.topics
        .map((t) => TopicSelection(id: t.id, name: t.name))
        .toList(growable: false);
    final byFileId = <int, PostImage>{
      for (final img in post.images)
        if (img.fileId > 0) img.fileId: img,
    };
    final blocks = <ArticleDraftBlock>[];
    final sourceBlocks = post.articleBlocks?.blocks ?? const <ArticleBlock>[];
    for (final src in sourceBlocks) {
      final id = src.id.isNotEmpty ? src.id : _nextBlockId();
      if (src.type == ArticleBlockType.image) {
        final img = byFileId[src.fileId];
        if (img == null) continue;
        final aid = mediaStore.registerRemote(img);
        blocks.add(ArticleDraftBlock(
          id: id,
          type: ArticleBlockType.image,
          assetId: aid,
          caption: src.caption,
        ));
      } else {
        blocks.add(ArticleDraftBlock(
          id: id,
          type: src.type,
          level: src.level,
          text: src.text,
        ));
      }
    }
    if (blocks.isEmpty || blocks.last.type != ArticleBlockType.paragraph) {
      blocks.add(ArticleDraftBlock(
        id: _nextBlockId(),
        type: ArticleBlockType.paragraph,
      ));
    }
    // 防止新生成的块 ID 与已有块冲突。
    _blockSeq = blocks.length + 10;
    _doc = ArticleDraftDoc(title: post.title, blocks: blocks);
    _activeBlockId = blocks.first.id;
    _history = ArticleUndoHistory(_doc);
  }

  Future<void> loadDrafts() async {
    if (isEditing || userId <= 0) return;
    _drafts = await ArticleDraftStore.loadAll(userId);
    notifyListeners();
  }

  void setSection(String slug, {int? tagId}) {
    _postType = slug;
    _waterTagId = tagId;
    _markDirty(immediateHistory: false);
    notifyListeners();
  }

  void setActiveCursor(String blockId, int offset) {
    _activeBlockId = blockId;
    _cursorOffset = offset;
  }

  void updateTitle(String value) {
    if (_doc.title == value) return;
    _doc = _doc.copyWith(title: value);
    _markDirty(immediateHistory: false);
    notifyListeners();
  }

  void updateBlockText(String blockId, String value, {int? cursorOffset}) {
    final idx = _doc.blocks.indexWhere((b) => b.id == blockId);
    if (idx < 0 || _doc.blocks[idx].text == value) return;
    final next = List<ArticleDraftBlock>.from(_doc.blocks);
    next[idx] = next[idx].copyWith(text: value);
    _doc = _doc.copyWith(blocks: next);
    _activeBlockId = blockId;
    if (cursorOffset != null) _cursorOffset = cursorOffset;
    _markDirty(immediateHistory: false);
    notifyListeners();
  }

  void updateImageCaption(String blockId, String caption) {
    final idx = _doc.blocks.indexWhere((b) => b.id == blockId);
    if (idx < 0 || _doc.blocks[idx].caption == caption) return;
    final next = List<ArticleDraftBlock>.from(_doc.blocks);
    next[idx] = next[idx].copyWith(caption: caption);
    _doc = _doc.copyWith(blocks: next);
    _markDirty(immediateHistory: false);
    notifyListeners();
  }

  String insertLocalImages(List<String> localPaths) {
    if (localPaths.isEmpty || remainingImageSlots <= 0) {
      return _activeBlockId ?? _doc.blocks.last.id;
    }
    final limited = localPaths.take(remainingImageSlots).toList(growable: false);
    final assetIds =
        limited.map((p) => mediaStore.registerLocalAndUpload(p)).toList();
    final res = ArticleDocCommands.insertImagesAt(
      doc: _doc,
      activeBlockId: _activeBlockId,
      cursorOffset: _cursorOffset,
      assetIds: assetIds,
      nextBlockId: _nextBlockId,
    );
    _doc = res.doc;
    _activeBlockId = res.focusBlockId;
    _cursorOffset = 0;
    _markDirty(immediateHistory: true);
    notifyListeners();
    return res.focusBlockId;
  }

  String removeBlock(String blockId) {
    final res = ArticleDocCommands.removeBlock(
      doc: _doc,
      blockId: blockId,
      nextBlockId: _nextBlockId,
    );
    _doc = res.doc;
    _activeBlockId = res.focusBlockId;
    _markDirty(immediateHistory: true);
    notifyListeners();
    return res.focusBlockId;
  }

  void moveBlock(String blockId, int delta) {
    final nextDoc = ArticleDocCommands.moveBlock(
      doc: _doc,
      blockId: blockId,
      delta: delta,
      nextBlockId: _nextBlockId,
    );
    if (identical(nextDoc, _doc)) return;
    _doc = nextDoc;
    _markDirty(immediateHistory: true);
    notifyListeners();
  }

  String setStyleOrDivider(ArticleBlockType targetType) {
    final res = ArticleDocCommands.setStyleOrInsertDivider(
      doc: _doc,
      activeBlockId: _activeBlockId,
      targetType: targetType,
      nextBlockId: _nextBlockId,
    );
    _doc = res.doc;
    _activeBlockId = res.focusBlockId;
    _markDirty(immediateHistory: true);
    notifyListeners();
    return res.focusBlockId;
  }

  bool undo() {
    final prev = _history.undo();
    if (prev == null) return false;
    _doc = prev;
    _activeBlockId = _doc.blocks.first.id;
    _scheduleDraftSave();
    notifyListeners();
    return true;
  }

  bool redo() {
    final next = _history.redo();
    if (next == null) return false;
    _doc = next;
    _activeBlockId = _doc.blocks.first.id;
    _scheduleDraftSave();
    notifyListeners();
    return true;
  }

  Future<void> saveDraftNow() async {
    if (isEditing || userId <= 0 || _draftPersistenceDisabled) return;
    _draftDebounce?.cancel();
    if (_doc.isEmpty) return;
    final draftId =
        _currentDraftId ??= 'd_${DateTime.now().millisecondsSinceEpoch}';
    final copiedPaths = await mediaStore.persistLocalCopiesForDraft(
      userId: userId,
      draftId: draftId,
      assetIds: _activeAssetIds,
    );
    final entry = ArticleDraftEntry(
      id: draftId,
      title: _doc.title,
      postType: _postType,
      waterTagId: _waterTagId,
      topics: _topics,
      blocks: _doc.blocks,
      assetPaths: copiedPaths,
      updatedAt: DateTime.now(),
    );
    _drafts = await ArticleDraftStore.upsert(userId, entry);
    _dirty = false;
    _autoSaveStatus = '已自动保存';
    notifyListeners();
  }

  Future<void> restoreDraft(ArticleDraftEntry entry) async {
    _currentDraftId = entry.id;
    _postType = entry.postType.isEmpty ? 'campus_life' : entry.postType;
    _waterTagId = entry.waterTagId;
    _topics = entry.topics;
    final restoredBlocks = <ArticleDraftBlock>[];
    for (final b in entry.blocks) {
      if (b.type == ArticleBlockType.image) {
        final path = entry.assetPaths[b.assetId];
        if (path == null || path.isEmpty) continue;
        // 跨进程恢复时使用本地持久副本按需上传，不依赖易失效历史 file_id。
        mediaStore.registerLocalAndUpload(path, preferredId: b.assetId);
        restoredBlocks.add(b);
      } else {
        restoredBlocks.add(b);
      }
    }
    if (restoredBlocks.isEmpty ||
        restoredBlocks.last.type != ArticleBlockType.paragraph) {
      restoredBlocks.add(ArticleDraftBlock(
        id: _nextBlockId(),
        type: ArticleBlockType.paragraph,
      ));
    }
    _blockSeq = restoredBlocks.length + 20;
    _doc = ArticleDraftDoc(title: entry.title, blocks: restoredBlocks);
    _activeBlockId = restoredBlocks.first.id;
    _history.reset(_doc);
    _dirty = false;
    _autoSaveStatus = '已恢复草稿';
    notifyListeners();
  }

  Future<void> deleteDraft(String draftId) async {
    if (userId <= 0) return;
    _drafts = await ArticleDraftStore.remove(userId, draftId);
    if (_currentDraftId == draftId) {
      _currentDraftId = 'd_${DateTime.now().millisecondsSinceEpoch}';
    }
    notifyListeners();
  }

  Future<CreatePostResult> submit({
    required PostProvider postProvider,
    required PublishSessionScope session,
  }) async {
    if (!canPublish) {
      return CreatePostResult(
        success: false,
        errorMessage: hasUploadingImages
            ? '图片仍在上传中，请稍候'
            : hasFailedImages
                ? '存在上传失败的图片，请重试或删除'
                : '请先填写正文或添加图片',
      );
    }
    _submitting = true;
    notifyListeners();
    try {
      final blocksJson = _doc.toProtocolJson(mediaStore.fileIdOf);
      final title = _doc.title.trim();
      final result = isEditing
          ? await postProvider.updatePost(
              postId: editingPost!.id,
              boardId: 1,
              content: '',
              title: title,
              postType: _postType,
              contentBlocksJson: blocksJson,
              expectedRevision: editingPost!.revision,
              waterTagId: _waterTagId,
              sendWaterTagField: true,
              topics: _topics,
              session: session,
            )
          : await postProvider.createPost(
              boardId: 1,
              content: '',
              title: title,
              postType: _postType,
              contentKind: 'article',
              contentBlocksJson: blocksJson,
              waterTagId: _waterTagId,
              topics: _topics,
              session: session,
            );
      if (result.success && !isEditing) {
        _draftPersistenceDisabled = true;
        _draftDebounce?.cancel();
        _dirty = false;
        if (_currentDraftId != null && userId > 0) {
          await ArticleDraftStore.remove(userId, _currentDraftId!);
        }
      }
      return result;
    } finally {
      _submitting = false;
      notifyListeners();
    }
  }

  void _markDirty({required bool immediateHistory}) {
    _dirty = true;
    if (immediateHistory) {
      _historyDebounce?.cancel();
      _history.record(_doc);
    } else {
      _historyDebounce?.cancel();
      _historyDebounce = Timer(const Duration(milliseconds: 400), () {
        _history.record(_doc);
        notifyListeners();
      });
    }
    _scheduleDraftSave();
  }

  void _scheduleDraftSave() {
    if (isEditing || userId <= 0 || _draftPersistenceDisabled) return;
    _draftDebounce?.cancel();
    if (_doc.isEmpty) {
      _autoSaveStatus = '';
      return;
    }
    _autoSaveStatus = '正在保存…';
    _draftDebounce = Timer(const Duration(milliseconds: 800), () {
      unawaited(saveDraftNow());
    });
  }

  @override
  void dispose() {
    _historyDebounce?.cancel();
    _draftDebounce?.cancel();
    mediaStore.removeListener(notifyListeners);
    mediaStore.dispose();
    super.dispose();
  }
}
