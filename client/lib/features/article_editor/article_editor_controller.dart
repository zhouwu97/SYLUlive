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

enum ArticleDraftSaveStatus {
  saved,
  skippedEmpty,
  boxFull,
  staleOrCancelled,
  failed,
}

/// 草稿保存结果，供退出确认、草稿箱切换与主动保存统一判断。
class ArticleDraftSaveResult {
  const ArticleDraftSaveResult(this.status, {this.errorMessage});

  final ArticleDraftSaveStatus status;
  final String? errorMessage;

  bool get isSuccess =>
      status == ArticleDraftSaveStatus.saved ||
      status == ArticleDraftSaveStatus.skippedEmpty;
}

typedef ArticleDraftUpserter
    = Future<({List<ArticleDraftEntry> drafts, bool saved, bool boxFull})>
        Function(
  int userId,
  ArticleDraftEntry entry, {
  int? expectedClearEpoch,
});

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
    this.publishUncertain = false,
  });

  final String id;
  final String title;
  final String postType;
  final List<ArticleDraftBlock> blocks;
  final Map<String, String> assetPaths;
  final DateTime updatedAt;
  final int? waterTagId;
  final List<TopicSelection> topics;
  /// 发帖请求发出前持久化置 true，明确成功/明确失败或用户核对后清零，跨进程保留。
  final bool publishUncertain;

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
        if (publishUncertain) 'publish_uncertain': true,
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
      publishUncertain: json['publish_uncertain'] == true,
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
    if (userId <= 0) {
      return (drafts: const <ArticleDraftEntry>[], saved: false, boxFull: false);
    }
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
      await _writeDrafts(userId, current);
      return (drafts: current, saved: true, boxFull: false);
    });
  }

  /// 删除草稿元数据。写入失败时抛错，且不得继续删除关联图片。
  ///
  /// [deleteFiles] 为 false 时只去掉草稿记录，把图片目录留给仍在编辑或撤销历史中的文档。
  static Future<List<ArticleDraftEntry>> remove(
    int userId,
    String draftId, {
    bool deleteFiles = true,
  }) async {
    if (userId <= 0) return const [];
    return _synchronized(userId, () async {
      final current = List<ArticleDraftEntry>.from(await loadAll(userId));
      current.removeWhere((e) => e.id == draftId);
      await _writeDrafts(userId, current);
      if (deleteFiles) {
        await ArticleMediaStore.deleteDraftFiles(userId, draftId);
      }
      return current;
    });
  }

  static Future<void> clearAccount(int userId) async {
    if (userId <= 0) return;
    // 立刻递增清理世代，确保任何正在进行的自动保存任务不会在清理后回写。
    _accountClearEpochs[userId] = clearEpochOf(userId) + 1;
    await _synchronized(userId, () async {
      final prefs = await AppPreferencesStore.getInstance();
      final removed = await prefs.remove(_key(userId));
      if (!removed) {
        throw StateError('文章草稿清理失败');
      }
      await ArticleMediaStore.clearAccountDraftFiles(userId);
    });
  }

  static Future<void> _writeDrafts(
    int userId,
    List<ArticleDraftEntry> current,
  ) async {
    final prefs = await AppPreferencesStore.getInstance();
    if (current.isEmpty) {
      final removed = await prefs.remove(_key(userId));
      if (!removed) {
        throw StateError('文章草稿删除失败');
      }
      return;
    }
    final saved = await prefs.setString(
      _key(userId),
      jsonEncode(current.map((e) => e.toJson()).toList(growable: false)),
    );
    if (!saved) {
      throw StateError('文章草稿写入失败');
    }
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
    ArticleDraftUpserter? draftUpserter,
  })  : _postType = initialPostType.isEmpty ? 'campus_life' : initialPostType,
        _isSessionValid = isSessionValid ?? _alwaysValid,
        _draftUpserter = draftUpserter ?? ArticleDraftStore.upsert {
    mediaStore.addListener(_onMediaChanged);
    if (editingPost != null) {
      _initFromEditingPost(editingPost!);
    } else {
      _doc = ArticleDraftDoc.empty(_generateBlockId());
      _isDocInitialized = true;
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
  final ArticleDraftUpserter _draftUpserter;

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
  bool _switchingDraft = false;
  bool _publishUncertain = false;
  bool _draftBoxFull = false;
  bool _draftPersistenceDisabled = false;
  bool _disposed = false;
  String _autoSaveStatus = '';
  int _draftGeneration = 0;
  Future<void> _saveChain = Future<void>.value();
  Timer? _historyDebounce;
  Timer? _draftDebounce;
  /// 草稿记录已删、但当前文档或撤销历史仍可能引用其图片目录。
  final Set<String> _retainedDraftFileIds = <String>{};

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
  bool get switchingDraft => _switchingDraft;
  bool get publishUncertain => _publishUncertain;
  bool get draftBoxFull => _draftBoxFull;
  String get autoSaveStatus => _autoSaveStatus;
  bool get _isLocked => _submitting || _switchingDraft;
  bool get canUndo => !_isLocked && _history.canUndo;
  bool get canRedo => !_isLocked && _history.canRedo;
  bool get canSwitchMode => !isEditing && !_isLocked && _doc.isEmpty;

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
    if (_switchingDraft) return '正在切换草稿，请稍候';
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
      final id = (clean.isNotEmpty && !usedIds.contains(clean))
          ? clean
          : _generateBlockId(usedIds);
      usedIds.add(id);
      return id;
    }

    final sourceBlocks = post.articleBlocks?.blocks ?? const <ArticleBlock>[];
    for (final src in sourceBlocks) {
      final id = allocId(src.id);
      if (src.type == ArticleBlockType.image) {
        final img = byFileId[src.fileId];
        if (img == null) {
          final missingAid = mediaStore.registerMissing(reason: '原图片资源不可用');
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
    if (_isLocked) return;
    _postType = slug;
    _waterTagId = tagId;
    _markDirty(immediateHistory: false);
    notifyListeners();
  }

  void setActiveCursor(String blockId, int offset) {
    if (_isLocked) return;
    _activeBlockId = blockId;
    _cursorOffset = offset;
  }

  void updateTitle(String value) {
    if (_isLocked || _doc.title == value) return;
    _doc = _doc.copyWith(title: value);
    _markDirty(immediateHistory: false);
    notifyListeners();
  }

  void updateBlockText(String blockId, String value, {int? cursorOffset}) {
    if (_isLocked) return;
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
    if (_isLocked) return;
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
    if (_isLocked || localPaths.isEmpty || remainingImageSlots <= 0) {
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

  /// 替换图片时分配独立的新 `assetId`，保留旧资源映射使撤销/重做能无损恢复替换前后的图片与图注。
  void replaceBlockImage(String blockId, String localPath) {
    if (_isLocked || localPath.isEmpty) return;
    final idx = _doc.blocks.indexWhere((b) => b.id == blockId);
    if (idx < 0 || _doc.blocks[idx].type != ArticleBlockType.image) return;
    _flushPendingTextHistory();
    final block = _doc.blocks[idx];
    final newAssetId = mediaStore.registerLocalAndUpload(localPath);
    final next = List<ArticleDraftBlock>.from(_doc.blocks);
    next[idx] = block.copyWith(assetId: newAssetId);
    _doc = _doc.copyWith(blocks: next);
    _markDirty(immediateHistory: true);
    notifyListeners();
  }

  String removeBlock(String blockId) {
    if (_isLocked) return _activeBlockId ?? _doc.blocks.first.id;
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
    if (_isLocked) return;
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
    if (_isLocked) return _activeBlockId ?? _doc.blocks.first.id;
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
    if (_isLocked) return false;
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
    if (_isLocked) return false;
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
    // 将核对状态持久化落盘，重启后不再误报待核对。
    if (!isEditing && !_doc.isEmpty) {
      unawaited(saveDraftNow(publishUncertainOverride: false));
    }
  }

  /// 捕获当前不可变文档快照并串行落盘；明确返回保存结果供调用方决定是否允许退页或切换。
  Future<ArticleDraftSaveResult> saveDraftNow({
    bool? publishUncertainOverride,
  }) {
    if (isEditing ||
        userId <= 0 ||
        _draftPersistenceDisabled ||
        _disposed ||
        !_isSessionValid()) {
      return Future<ArticleDraftSaveResult>.value(
        const ArticleDraftSaveResult(
          ArticleDraftSaveStatus.staleOrCancelled,
          errorMessage: '当前会话已变更，无法保存草稿',
        ),
      );
    }
    _draftDebounce?.cancel();

    final snapshotDoc = _doc;
    final snapshotPostType = _postType;
    final snapshotWaterTagId = _waterTagId;
    final snapshotTopics = List<TopicSelection>.unmodifiable(_topics);
    final snapshotDraftId = _currentDraftId ??= _newDraftId();
    final snapshotGen = _draftGeneration;
    final snapshotClearEpoch = ArticleDraftStore.clearEpochOf(userId);
    final snapshotUncertain = publishUncertainOverride ?? _publishUncertain;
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

    final resultCompleter = Completer<ArticleDraftSaveResult>();
    _saveChain = _saveChain.catchError((_) {}).then((_) async {
      if (!isStillValid()) {
        resultCompleter.complete(
          const ArticleDraftSaveResult(
            ArticleDraftSaveStatus.staleOrCancelled,
            errorMessage: '草稿状态已变化，请重试',
          ),
        );
        return;
      }
      // 若用户将已保存草稿清空且非待核对状态，只删除草稿记录。
      // 图片目录留给撤销恢复；真正删文件要等文档和历史都不再引用。
      if (snapshotDoc.isEmpty) {
        if (!snapshotUncertain &&
            _drafts.any((e) => e.id == snapshotDraftId)) {
          try {
            _drafts = await ArticleDraftStore.remove(
              userId,
              snapshotDraftId,
              deleteFiles: false,
            );
            _retainedDraftFileIds.add(snapshotDraftId);
            _draftBoxFull = false;
          } catch (_) {
            resultCompleter.complete(
              const ArticleDraftSaveResult(
                ArticleDraftSaveStatus.failed,
                errorMessage: '草稿保存失败，请稍后重试',
              ),
            );
            return;
          }
        }
        if (isStillValid()) {
          _dirty = false;
          _autoSaveStatus = '';
          notifyListeners();
        }
        resultCompleter.complete(
          const ArticleDraftSaveResult(ArticleDraftSaveStatus.skippedEmpty),
        );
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
          resultCompleter.complete(
            const ArticleDraftSaveResult(
              ArticleDraftSaveStatus.staleOrCancelled,
              errorMessage: '草稿已更新或会话失效，请重试',
            ),
          );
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
          publishUncertain: snapshotUncertain,
        );
        final res = await _draftUpserter(
          userId,
          entry,
          expectedClearEpoch: snapshotClearEpoch,
        );
        if (!isStillValid()) {
          resultCompleter.complete(
            const ArticleDraftSaveResult(
              ArticleDraftSaveStatus.staleOrCancelled,
              errorMessage: '草稿已更新或会话失效，请重试',
            ),
          );
          return;
        }
        _drafts = res.drafts;
        _draftBoxFull = res.boxFull;
        if (res.saved) {
          _dirty = false;
          _autoSaveStatus = '已自动保存';
          _retainedDraftFileIds.remove(snapshotDraftId);
          await _purgeUnreferencedDraftFiles(keepDraftId: snapshotDraftId);
          notifyListeners();
          resultCompleter.complete(
            const ArticleDraftSaveResult(ArticleDraftSaveStatus.saved),
          );
        } else if (res.boxFull) {
          const msg =
              '草稿箱已满（${ArticleDraftStore.maxDrafts}/${ArticleDraftStore.maxDrafts}），请先删除旧草稿再保存';
          _autoSaveStatus = msg;
          notifyListeners();
          resultCompleter.complete(
            const ArticleDraftSaveResult(
              ArticleDraftSaveStatus.boxFull,
              errorMessage: msg,
            ),
          );
        } else {
          _autoSaveStatus = '草稿保存失败，请重试';
          notifyListeners();
          resultCompleter.complete(
            const ArticleDraftSaveResult(
              ArticleDraftSaveStatus.failed,
              errorMessage: '草稿保存失败，请稍后重试',
            ),
          );
        }
      } catch (_) {
        if (!_disposed) {
          _autoSaveStatus = '草稿保存失败，请检查存储后重试';
          notifyListeners();
        }
        resultCompleter.complete(
          const ArticleDraftSaveResult(
            ArticleDraftSaveStatus.failed,
            errorMessage: '草稿保存失败，请检查存储空间后重试',
          ),
        );
      }
    });
    return resultCompleter.future;
  }

  /// 安全切换草稿：重复点击当前草稿不回滚未保存输入；切换前先保存当前草稿，保存失败则中止切换。
  Future<({bool switched, String? errorMessage})> restoreDraft(
    ArticleDraftEntry entry,
  ) async {
    if (_submitting || _switchingDraft || _disposed || !_isSessionValid()) {
      return (switched: false, errorMessage: '当前操作进行中，请稍候');
    }
    // 点击正在编辑的同一篇草稿：保留当前内存修改，不重新加载旧快照。
    if (!isEditing && _currentDraftId == entry.id && !_doc.isEmpty) {
      return (switched: true, errorMessage: null);
    }
    _switchingDraft = true;
    notifyListeners();
    try {
      if (!isEditing && _dirty && !_doc.isEmpty && _currentDraftId != entry.id) {
        final saveRes = await saveDraftNow();
        if (!saveRes.isSuccess) {
          return (
            switched: false,
            errorMessage: saveRes.errorMessage ?? '当前草稿保存失败，已取消切换',
          );
        }
      }
      if (_disposed || !_isSessionValid()) {
        return (switched: false, errorMessage: '当前会话已变更，无法切换草稿');
      }
      _draftDebounce?.cancel();
      _historyDebounce?.cancel();
      _draftGeneration++;
      final previousDraftId = _currentDraftId;
      _currentDraftId = entry.id;
      _postType = entry.postType.isEmpty ? 'campus_life' : entry.postType;
      _waterTagId = entry.waterTagId;
      _topics = entry.topics;
      _publishUncertain = entry.publishUncertain;
      final restoredBlocks = <ArticleDraftBlock>[];
      final usedIds = <String>{};
      String allocId([String? preferred]) {
        final clean = (preferred ?? '').trim();
        final id = (clean.isNotEmpty && !usedIds.contains(clean))
            ? clean
            : _generateBlockId(usedIds);
        usedIds.add(id);
        return id;
      }

      for (final b in entry.blocks) {
        final id = allocId(b.id);
        if (b.type == ArticleBlockType.image) {
          final path = entry.assetPaths[b.assetId];
          if (path == null ||
              path.isEmpty ||
              (!kIsWeb && !File(path).existsSync())) {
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
      _autoSaveStatus =
          _publishUncertain ? '已恢复草稿（上次发布待核对）' : '已恢复草稿';
      if (previousDraftId != null && previousDraftId != entry.id) {
        await _purgeUnreferencedDraftFiles(keepDraftId: entry.id);
      }
      return (switched: true, errorMessage: null);
    } finally {
      _switchingDraft = false;
      if (!_disposed) notifyListeners();
    }
  }

  Future<void> deleteDraft(String draftId) async {
    if (userId <= 0 || _isLocked) return;
    final deletingCurrent = _currentDraftId == draftId;
    try {
      _drafts = await ArticleDraftStore.remove(
        userId,
        draftId,
        deleteFiles: !deletingCurrent,
      );
    } catch (_) {
      return;
    }
    _draftBoxFull = false;
    if (deletingCurrent) {
      // 编辑器仍保留当前文档，图片目录改挂到新草稿 ID，保存成功后再删旧目录。
      _retainedDraftFileIds.add(draftId);
      _currentDraftId = _newDraftId();
      _draftGeneration++;
      if (!_doc.isEmpty) {
        _dirty = true;
      }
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
      // 发帖请求发出前先将“待核对”标记落盘；保存失败则禁止发出创建请求。
      if (!isEditing && userId > 0) {
        final persist = await saveDraftNow(publishUncertainOverride: true);
        if (persist.status != ArticleDraftSaveStatus.saved) {
          return CreatePostResult(
            success: false,
            errorMessage: persist.errorMessage ?? '发布前未能保存待核对草稿，请稍后重试',
          );
        }
        _publishUncertain = true;
      }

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
        _draftPersistenceDisabled = true;
        _draftGeneration++;
        _draftDebounce?.cancel();
        _dirty = false;
        _publishUncertain = false;
        await _saveChain.catchError((_) {});
        if (_currentDraftId != null && userId > 0) {
          _drafts = await ArticleDraftStore.remove(userId, _currentDraftId!);
          _retainedDraftFileIds.remove(_currentDraftId);
          await _purgeUnreferencedDraftFiles();
        }
      } else if (!result.success && result.outcomeUncertain) {
        _publishUncertain = true;
        // 保留已持久化的待核对草稿，不再降级覆盖。
      } else if (!result.success && !isEditing) {
        // 明确业务失败（非待核对）：清除待核对标记并立即落盘最新内容，避免退出丢稿。
        _publishUncertain = false;
        _dirty = true;
        await saveDraftNow(publishUncertainOverride: false);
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

  Future<void> _purgeUnreferencedDraftFiles({String? keepDraftId}) async {
    if (userId <= 0 || _retainedDraftFileIds.isEmpty) return;
    final persisted = _drafts.map((e) => e.id).toSet();
    final keep = keepDraftId ?? _currentDraftId;
    for (final id in _retainedDraftFileIds.toList(growable: false)) {
      if (id == keep || persisted.contains(id)) continue;
      await ArticleMediaStore.deleteDraftFiles(userId, id);
      _retainedDraftFileIds.remove(id);
    }
  }

  void _scheduleDraftSave() {
    if (isEditing || userId <= 0 || _draftPersistenceDisabled) return;
    _draftDebounce?.cancel();
    if (_doc.isEmpty) {
      _autoSaveStatus = '';
      if (!_publishUncertain &&
          _currentDraftId != null &&
          _drafts.any((e) => e.id == _currentDraftId)) {
        _draftDebounce = Timer(const Duration(milliseconds: 800), () {
          unawaited(saveDraftNow());
        });
      }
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
    final retained = _retainedDraftFileIds.toList(growable: false);
    final persisted = _drafts.map((e) => e.id).toSet();
    final uid = userId;
    mediaStore.removeListener(_onMediaChanged);
    mediaStore.dispose();
    for (final id in retained) {
      if (persisted.contains(id)) continue;
      unawaited(ArticleMediaStore.deleteDraftFiles(uid, id));
    }
    super.dispose();
  }
}
