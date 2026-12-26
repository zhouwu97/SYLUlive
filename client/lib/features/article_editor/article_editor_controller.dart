import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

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

/// 按 `userId` 隔离的本机多草稿箱（最多保留 10 条），按账号串行写入并受登出清理世代保护。
abstract final class ArticleDraftStore {
  static const int maxDrafts = 10;
  static String _key(int userId) => 'article_drafts_v1_$userId';

  static final Map<int, Future<void>> _accountLocks = {};
  static final Map<int, int> _accountClearEpochs = {};

  static int clearEpochOf(int userId) => _accountClearEpochs[userId] ?? 0;

  static Future<T> _synchronized<T>(int userId, Future<T> Function() action) {
    final prev = _accountLocks[userId] ?? Future<void>.value();
    final completer = Completer<T>();
    final next = prev.catchError((_) {}).then((_) async {
      try {
        completer.complete(await action());
      } catch (error, stackTrace) {
        completer.completeError(error, stackTrace);
      }
    });
    _accountLocks[userId] = next;
    return completer.future;
  }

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

  static Future<({List<ArticleDraftEntry> drafts, bool saved, bool boxFull})>
      upsert(
    int userId,
    ArticleDraftEntry entry, {
    int? expectedClearEpoch,
  }) async {
    if (userId <= 0) return (drafts: const <ArticleDraftEntry>[], saved: false, boxFull: false);
    return _synchronized(userId, () async {
      if (expectedClearEpoch != null &&
          clearEpochOf(userId) != expectedClearEpoch) {
        return (drafts: const <ArticleDraftEntry>[], saved: false, boxFull: false);
      }
      final current = List<ArticleDraftEntry>.from(await loadAll(userId));
      final exists = current.any((e) => e.id == entry.id);
      if (!exists && current.length >= maxDrafts) {
        // 达到容量上限时禁止静默淘汰旧草稿，交由用户显式清理。
        return (drafts: current, saved: false, boxFull: true);
      }
      current.removeWhere((e) => e.id == entry.id);
      current.insert(0, entry);
      final prefs = await AppPreferencesStore.getInstance();
      await prefs.setString(
        _key(userId),
        jsonEncode(current.map((e) => e.toJson()).toList(growable: false)),
      );
      return (drafts: current, saved: true, boxFull: false);
    });
  }

  static Future<List<ArticleDraftEntry>> remove(
    int userId,
    String draftId,
  ) async {
    if (userId <= 0) return const [];
    return _synchronized(userId, () async {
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
    });
  }

  static Future<void> clearAccount(int userId) async {
    if (userId <= 0) return;
    // 立刻递增清理世代，确保任何正在进行的自动保存任务不会在清理后回写。
    _accountClearEpochs[userId] = clearEpochOf(userId) + 1;
    await _synchronized(userId, () async {
      final prefs = await AppPreferencesStore.getInstance();
      await prefs.remove(_key(userId));
      await ArticleMediaStore.clearAccountDraftFiles(userId);
    });
  }
}

/// 统一编排文章文档命令、焦点/光标、撤销重做、媒体上传、串行快照草稿与发布。
class ArticleEditorController extends ChangeNotifier {
  ArticleEditorController({
    required this.userId,
    required this.mediaStore,
    this.editingPost,
    String initialPostType = 'campus_life',
    bool Function()? isSessionValid,
  })  : _postType = initialPostType.isEmpty ? 'campus_life' : initialPostType,
        _isSessionValid = isSessionValid ?? _alwaysValid {
    mediaStore.addListener(_onMediaChanged);
    if (editingPost != null) {
      _initFromEditingPost(editingPost!);
    } else {
      _doc = ArticleDraftDoc.empty(_generateBlockId());
      _activeBlockId = _doc.blocks.first.id;
      _history = ArticleUndoHistory(_doc);
      _currentDraftId = _newDraftId();
    }
  }

  static bool _alwaysValid() => true;
  static final Random _rng = Random.secure();

  final int userId;
  final ArticleMediaStore mediaStore;
  final Post? editingPost;
  final bool Function() _isSessionValid;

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
  bool _publishUncertain = false;
  bool _draftBoxFull = false;
  bool _draftPersistenceDisabled = false;
  bool _disposed = false;
  String _autoSaveStatus = '';
  int _draftGeneration = 0;
  Future<void> _saveChain = Future<void>.value();
  Timer? _historyDebounce;
  Timer? _draftDebounce;

  bool get isEditing => editingPost != null;
  ArticleDraftDoc get doc => _doc;
  String get postType => _postType;
  int? get waterTagId => _waterTagId;
  List<TopicSelection> get topics => _topics;
  String? get activeBlockId => _activeBlockId;
  String? get currentDraftId => _currentDraftId;
  List<ArticleDraftEntry> get drafts => _drafts;
  bool get dirty => _dirty;
  bool get submitting => _submitting;
  bool get publishUncertain => _publishUncertain;
  bool get draftBoxFull => _draftBoxFull;
  String get autoSaveStatus => _autoSaveStatus;
  bool get canUndo => !_submitting && _history.canUndo;
  bool get canRedo => !_submitting && _history.canRedo;
  bool get canSwitchMode => !isEditing && !_submitting && _doc.isEmpty;

  int get remainingImageSlots =>
      (kArticleMaxImages - _doc.imageCount).clamp(0, kArticleMaxImages);

  Iterable<String> get _activeAssetIds => _doc.blocks
      .where((b) => b.type == ArticleBlockType.image)
      .map((b) => b.assetId);

  bool get hasUploadingImages => mediaStore.hasActiveUploads(_activeAssetIds);
  bool get hasFailedImages => mediaStore.hasFailedUploads(_activeAssetIds);
  bool get hasMissingImages => mediaStore.hasMissingAssets(_activeAssetIds);

  String? get publishBlockReason {
    if (_submitting) return '正在提交，请稍候';
    if (_publishUncertain) return '发布结果尚未确认，请先核对个人主页';
    if (hasMissingImages) return '存在不可用的图片，请重新选择或删除';
    if (hasUploadingImages) return '图片仍在上传中，请稍候';
    if (hasFailedImages) return '存在上传失败的图片，请重试或删除';
    final docError = _doc.validationError;
    if (docError != null) return docError;
    if (!mediaStore.allReady(_activeAssetIds)) return '部分图片尚未就绪，请稍候';
    return null;
  }

  bool get canPublish => publishBlockReason == null;

  void _onMediaChanged() {
    if (!_disposed) notifyListeners();
  }

  static String _randomHex(int bytes) {
    final buf = StringBuffer();
    for (var i = 0; i < bytes; i++) {
      buf.write(_rng.nextInt(256).toRadixString(16).padLeft(2, '0'));
    }
    return buf.toString();
  }

  static String _newDraftId() =>
      'd_${DateTime.now().millisecondsSinceEpoch}_${_randomHex(3)}';

  String _generateBlockId([Iterable<String> extraUsed = const []]) {
    final used = <String>{
      ...extraUsed,
      if (_isDocInitialized) ..._doc.blocks.map((b) => b.id),
    };
    for (var attempt = 0; attempt < 32; attempt++) {
      final candidate = 'b_${_randomHex(6)}';
      if (!used.contains(candidate)) return candidate;
    }
    return 'b_${DateTime.now().microsecondsSinceEpoch}';
  }

  bool _isDocInitialized = false;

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
    final usedIds = <String>{};
    String allocId([String? preferred]) {
      final clean = (preferred ?? '').trim();
      final id =
          (clean.isNotEmpty && !usedIds.contains(clean)) ? clean : _generateBlockId(usedIds);
      usedIds.add(id);
      return id;
    }

    final sourceBlocks = post.articleBlocks?.blocks ?? const <ArticleBlock>[];
    for (final src in sourceBlocks) {
      final id = allocId(src.id);
      if (src.type == ArticleBlockType.image) {
        final img = byFileId[src.fileId];
        if (img == null) {
          // 缺失图片不静默跳过，保留原块与图注供用户重新选图或显式删除。
          final missingAid = mediaStore.registerMissing(
            reason: '原图片资源不可用',
          );
          blocks.add(ArticleDraftBlock(
            id: id,
            type: ArticleBlockType.image,
            assetId: missingAid,
            caption: src.caption,
          ));
          continue;
        }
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
        id: allocId(),
        type: ArticleBlockType.paragraph,
      ));
    }
    _doc = ArticleDraftDoc(title: post.title, blocks: blocks);
    _isDocInitialized = true;
    _activeBlockId = blocks.first.id;
    _history = ArticleUndoHistory(_doc);
  }

  Future<void> loadDrafts() async {
    if (isEditing || userId <= 0) return;
    _drafts = await ArticleDraftStore.loadAll(userId);
    if (!_disposed) notifyListeners();
  }

  void setSection(String slug, {int? tagId}) {
    if (_submitting) return;
    _postType = slug;
    _waterTagId = tagId;
    _markDirty(immediateHistory: false);
    notifyListeners();
  }

  void setActiveCursor(String blockId, int offset) {
    if (_submitting) return;
    _activeBlockId = blockId;
    _cursorOffset = offset;
  }

  void updateTitle(String value) {
    if (_submitting || _doc.title == value) return;
    _doc = _doc.copyWith(title: value);
    _markDirty(immediateHistory: false);
    notifyListeners();
  }

  void updateBlockText(String blockId, String value, {int? cursorOffset}) {
    if (_submitting) return;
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
    if (_submitting) return;
    final idx = _doc.blocks.indexWhere((b) => b.id == blockId);
    if (idx < 0 || _doc.blocks[idx].caption == caption) return;
    final next = List<ArticleDraftBlock>.from(_doc.blocks);
    next[idx] = next[idx].copyWith(caption: caption);
    _doc = _doc.copyWith(blocks: next);
    _markDirty(immediateHistory: false);
    notifyListeners();
  }

  /// 在结构操作前先将防抖中的文本变更落入撤销栈，避免“打字+插图”被合并成一次撤销。
  void _flushPendingTextHistory() {
    if (_historyDebounce?.isActive == true) {
      _historyDebounce!.cancel();
      _history.record(_doc);
    }
  }

  String insertLocalImages(List<String> localPaths) {
    if (_submitting || localPaths.isEmpty || remainingImageSlots <= 0) {
      return _activeBlockId ?? _doc.blocks.last.id;
    }
    _flushPendingTextHistory();
    final limited = localPaths.take(remainingImageSlots).toList(growable: false);
    final assetIds =
        limited.map((p) => mediaStore.registerLocalAndUpload(p)).toList();
    final batchUsed = <String>{};
    String allocId() {
      final id = _generateBlockId(batchUsed);
      batchUsed.add(id);
      return id;
    }

    final res = ArticleDocCommands.insertImagesAt(
      doc: _doc,
      activeBlockId: _activeBlockId,
      cursorOffset: _cursorOffset,
      assetIds: assetIds,
      nextBlockId: allocId,
    );
    _doc = res.doc;
    _activeBlockId = res.focusBlockId;
    _cursorOffset = 0;
    _markDirty(immediateHistory: true);
    notifyListeners();
    return res.focusBlockId;
  }

  /// 就地替换缺失或上传失败图片块的本地图片，保留块位置、块 ID 与图注。
  void replaceBlockImage(String blockId, String localPath) {
    if (_submitting || localPath.isEmpty) return;
    final idx = _doc.blocks.indexWhere((b) => b.id == blockId);
    if (idx < 0 || _doc.blocks[idx].type != ArticleBlockType.image) return;
    _flushPendingTextHistory();
    final block = _doc.blocks[idx];
    final assetId =
        block.assetId.isNotEmpty ? block.assetId : 'a_${_randomHex(6)}';
    mediaStore.replaceWithLocalAndUpload(assetId, localPath);
    if (block.assetId != assetId) {
      final next = List<ArticleDraftBlock>.from(_doc.blocks);
      next[idx] = block.copyWith(assetId: assetId);
      _doc = _doc.copyWith(blocks: next);
    }
    _markDirty(immediateHistory: true);
    notifyListeners();
  }

  String removeBlock(String blockId) {
    if (_submitting) return _activeBlockId ?? _doc.blocks.first.id;
    _flushPendingTextHistory();
    final res = ArticleDocCommands.removeBlock(
      doc: _doc,
      blockId: blockId,
      nextBlockId: _generateBlockId,
    );
    _doc = res.doc;
    _activeBlockId = res.focusBlockId;
    _markDirty(immediateHistory: true);
    notifyListeners();
    return res.focusBlockId;
  }

  void moveBlock(String blockId, int delta) {
    if (_submitting) return;
    _flushPendingTextHistory();
    final nextDoc = ArticleDocCommands.moveBlock(
      doc: _doc,
      blockId: blockId,
      delta: delta,
      nextBlockId: _generateBlockId,
    );
    if (identical(nextDoc, _doc)) return;
    _doc = nextDoc;
    _markDirty(immediateHistory: true);
    notifyListeners();
  }

  String setStyleOrDivider(ArticleBlockType targetType) {
    if (_submitting) return _activeBlockId ?? _doc.blocks.first.id;
    _flushPendingTextHistory();
    final batchUsed = <String>{};
    String allocId() {
      final id = _generateBlockId(batchUsed);
      batchUsed.add(id);
      return id;
    }

    final res = ArticleDocCommands.setStyleOrInsertDivider(
      doc: _doc,
      activeBlockId: _activeBlockId,
      targetType: targetType,
      nextBlockId: allocId,
    );
    _doc = res.doc;
    _activeBlockId = res.focusBlockId;
    _markDirty(immediateHistory: true);
    notifyListeners();
    return res.focusBlockId;
  }

  bool undo() {
    if (_submitting) return false;
    _flushPendingTextHistory();
    final prev = _history.undo();
    if (prev == null) return false;
    _doc = prev;
    _activeBlockId = _doc.blocks.first.id;
    _draftGeneration++;
    _dirty = true;
    _scheduleDraftSave();
    notifyListeners();
    return true;
  }

  bool redo() {
    if (_submitting) return false;
    final next = _history.redo();
    if (next == null) return false;
    _doc = next;
    _activeBlockId = _doc.blocks.first.id;
    _draftGeneration++;
    _dirty = true;
    _scheduleDraftSave();
    notifyListeners();
    return true;
  }

  void confirmPublishChecked() {
    if (!_publishUncertain) return;
    _publishUncertain = false;
    notifyListeners();
  }

  /// 捕获当前不可变文档快照并串行落盘；在复制图片前后均复核会话、世代与发布状态。
  Future<bool> saveDraftNow() {
    if (isEditing ||
        userId <= 0 ||
        _draftPersistenceDisabled ||
        _disposed ||
        !_isSessionValid()) {
      return Future<bool>.value(false);
    }
    _draftDebounce?.cancel();
    if (_doc.isEmpty) return Future<bool>.value(false);

    // 在任何 await 之前冻结全部不可变快照，杜绝文档与图片跨快照错配。
    final snapshotDoc = _doc;
    final snapshotPostType = _postType;
    final snapshotWaterTagId = _waterTagId;
    final snapshotTopics = List<TopicSelection>.unmodifiable(_topics);
    final snapshotDraftId = _currentDraftId ??= _newDraftId();
    final snapshotGen = _draftGeneration;
    final snapshotClearEpoch = ArticleDraftStore.clearEpochOf(userId);
    final snapshotAssetIds = snapshotDoc.blocks
        .where((b) => b.type == ArticleBlockType.image)
        .map((b) => b.assetId)
        .toList(growable: false);

    bool isStillValid() =>
        !_disposed &&
        !_draftPersistenceDisabled &&
        _isSessionValid() &&
        snapshotGen == _draftGeneration &&
        ArticleDraftStore.clearEpochOf(userId) == snapshotClearEpoch;

    final resultCompleter = Completer<bool>();
    _saveChain = _saveChain.catchError((_) {}).then((_) async {
      if (!isStillValid()) {
        resultCompleter.complete(false);
        return;
      }
      try {
        final copiedPaths = await mediaStore.persistLocalCopiesForDraft(
          userId: userId,
          draftId: snapshotDraftId,
          assetIds: snapshotAssetIds,
          shouldContinue: isStillValid,
        );
        if (!isStillValid()) {
          resultCompleter.complete(false);
          return;
        }
        final entry = ArticleDraftEntry(
          id: snapshotDraftId,
          title: snapshotDoc.title,
          postType: snapshotPostType,
          waterTagId: snapshotWaterTagId,
          topics: snapshotTopics,
          blocks: snapshotDoc.blocks,
          assetPaths: copiedPaths,
          updatedAt: DateTime.now(),
        );
        final res = await ArticleDraftStore.upsert(
          userId,
          entry,
          expectedClearEpoch: snapshotClearEpoch,
        );
        if (!isStillValid()) {
          resultCompleter.complete(false);
          return;
        }
        _drafts = res.drafts;
        _draftBoxFull = res.boxFull;
        if (res.saved) {
          _dirty = false;
          _autoSaveStatus = '已自动保存';
        } else if (res.boxFull) {
          _autoSaveStatus = '草稿箱已满（${ArticleDraftStore.maxDrafts}/${ArticleDraftStore.maxDrafts}），请先删除旧草稿';
        }
        notifyListeners();
        resultCompleter.complete(res.saved);
      } catch (_) {
        if (!_disposed) {
          _autoSaveStatus = '草稿保存失败，请手动重试';
          notifyListeners();
        }
        resultCompleter.complete(false);
      }
    });
    return resultCompleter.future;
  }

  Future<void> restoreDraft(ArticleDraftEntry entry) async {
    if (_submitting) return;
    // 切换草稿前先可靠落盘当前未保存修改，防止静默丢稿。
    if (!isEditing && _dirty && !_doc.isEmpty && _currentDraftId != entry.id) {
      await saveDraftNow();
    }
    _draftDebounce?.cancel();
    _historyDebounce?.cancel();
    _draftGeneration++;
    _currentDraftId = entry.id;
    _postType = entry.postType.isEmpty ? 'campus_life' : entry.postType;
    _waterTagId = entry.waterTagId;
    _topics = entry.topics;
    final restoredBlocks = <ArticleDraftBlock>[];
    final usedIds = <String>{};
    String allocId([String? preferred]) {
      final clean = (preferred ?? '').trim();
      final id =
          (clean.isNotEmpty && !usedIds.contains(clean)) ? clean : _generateBlockId(usedIds);
      usedIds.add(id);
      return id;
    }

    for (final b in entry.blocks) {
      final id = allocId(b.id);
      if (b.type == ArticleBlockType.image) {
        final path = entry.assetPaths[b.assetId];
        if (path == null || path.isEmpty || (!kIsWeb && !File(path).existsSync())) {
          // 图片路径缺失或文件已被清理：保留块位置与图注，显示不可用占位等待用户处理。
          final aid = mediaStore.registerMissing(
            preferredId: b.assetId.isNotEmpty ? b.assetId : null,
            reason: '草稿图片文件已不可用',
          );
          restoredBlocks.add(ArticleDraftBlock(
            id: id,
            type: ArticleBlockType.image,
            assetId: aid,
            caption: b.caption,
          ));
          continue;
        }
        mediaStore.registerLocalAndUpload(path, preferredId: b.assetId);
        restoredBlocks.add(ArticleDraftBlock(
          id: id,
          type: ArticleBlockType.image,
          assetId: b.assetId,
          caption: b.caption,
        ));
      } else {
        restoredBlocks.add(ArticleDraftBlock(
          id: id,
          type: b.type,
          level: b.level,
          text: b.text,
        ));
      }
    }
    if (restoredBlocks.isEmpty ||
        restoredBlocks.last.type != ArticleBlockType.paragraph) {
      restoredBlocks.add(ArticleDraftBlock(
        id: allocId(),
        type: ArticleBlockType.paragraph,
      ));
    }
    _doc = ArticleDraftDoc(title: entry.title, blocks: restoredBlocks);
    _isDocInitialized = true;
    _activeBlockId = restoredBlocks.first.id;
    _history.reset(_doc);
    _dirty = false;
    _draftBoxFull = false;
    _autoSaveStatus = '已恢复草稿';
    notifyListeners();
  }

  Future<void> deleteDraft(String draftId) async {
    if (userId <= 0 || _submitting) return;
    _drafts = await ArticleDraftStore.remove(userId, draftId);
    _draftBoxFull = false;
    if (_currentDraftId == draftId) {
      _currentDraftId = _newDraftId();
      _draftGeneration++;
    }
    if (!_disposed) notifyListeners();
  }

  Future<CreatePostResult> submit({
    required PostProvider postProvider,
    required PublishSessionScope session,
  }) async {
    final reason = publishBlockReason;
    if (reason != null) {
      return CreatePostResult(success: false, errorMessage: reason);
    }
    _flushPendingTextHistory();
    // 发布前冻结本次提交快照，提交期间拒绝一切文档变更。
    final snapshotDoc = _doc;
    final snapshotTitle = snapshotDoc.title.trim();
    final snapshotPostType = _postType;
    final snapshotWaterTagId = _waterTagId;
    final snapshotTopics = List<TopicSelection>.unmodifiable(_topics);
    final String blocksJson;
    try {
      blocksJson = snapshotDoc.toProtocolJson(mediaStore.fileIdOf);
    } on StateError catch (e) {
      return CreatePostResult(success: false, errorMessage: e.message);
    }

    _submitting = true;
    _draftDebounce?.cancel();
    notifyListeners();
    try {
      final result = isEditing
          ? await postProvider.updatePost(
              postId: editingPost!.id,
              boardId: 1,
              content: '',
              title: snapshotTitle,
              postType: snapshotPostType,
              contentBlocksJson: blocksJson,
              expectedRevision: editingPost!.revision,
              waterTagId: snapshotWaterTagId,
              sendWaterTagField: true,
              topics: snapshotTopics,
              session: session,
            )
          : await postProvider.createPost(
              boardId: 1,
              content: '',
              title: snapshotTitle,
              postType: snapshotPostType,
              contentKind: 'article',
              contentBlocksJson: blocksJson,
              waterTagId: snapshotWaterTagId,
              topics: snapshotTopics,
              session: session,
            );
      if (result.success && !isEditing) {
        // 先关闭持久化并递增世代，再等待在途写入队列排空后删稿，彻底杜绝草稿复活。
        _draftPersistenceDisabled = true;
        _draftGeneration++;
        _draftDebounce?.cancel();
        _dirty = false;
        _publishUncertain = false;
        await _saveChain.catchError((_) {});
        if (_currentDraftId != null && userId > 0) {
          _drafts = await ArticleDraftStore.remove(userId, _currentDraftId!);
        }
      } else if (!result.success && result.outcomeUncertain) {
        _publishUncertain = true;
      }
      return result;
    } finally {
      _submitting = false;
      if (!_disposed) notifyListeners();
    }
  }

  void _markDirty({required bool immediateHistory}) {
    _dirty = true;
    _draftGeneration++;
    if (immediateHistory) {
      _historyDebounce?.cancel();
      _history.record(_doc);
    } else {
      _historyDebounce?.cancel();
      _historyDebounce = Timer(const Duration(milliseconds: 400), () {
        if (_disposed) return;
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
    _disposed = true;
    _draftGeneration++;
    _historyDebounce?.cancel();
    _draftDebounce?.cancel();
    mediaStore.removeListener(_onMediaChanged);
    mediaStore.dispose();
    super.dispose();
  }
}
