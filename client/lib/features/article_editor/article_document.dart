import 'dart:convert';

import '../../models/article_blocks.dart';

const int kArticleMaxTitleChars = 60;
const int kArticleMaxBlocks = 80;
const int kArticleMaxImages = 20;
const int kArticleMaxHeadingChars = 80;
const int kArticleMaxCaptionChars = 80;
const int kArticleMaxTextChars = 10000;

/// 编辑器内的不可变内容块。图片仅保存稳定的 [assetId]，不耦合网络上传进度。
class ArticleDraftBlock {
  const ArticleDraftBlock({
    required this.id,
    required this.type,
    this.level = 0,
    this.text = '',
    this.assetId = '',
    this.caption = '',
  });

  final String id;
  final ArticleBlockType type;
  final int level;
  final String text;
  final String assetId;
  final String caption;

  ArticleDraftBlock copyWith({
    ArticleBlockType? type,
    int? level,
    String? text,
    String? assetId,
    String? caption,
  }) {
    return ArticleDraftBlock(
      id: id,
      type: type ?? this.type,
      level: level ?? this.level,
      text: text ?? this.text,
      assetId: assetId ?? this.assetId,
      caption: caption ?? this.caption,
    );
  }

  Map<String, dynamic> toDraftJson() => {
        'id': id,
        'type': type.wire,
        if (level != 0) 'level': level,
        if (text.isNotEmpty) 'text': text,
        if (assetId.isNotEmpty) 'asset_id': assetId,
        if (caption.isNotEmpty) 'caption': caption,
      };

  static ArticleDraftBlock? fromDraftJson(Map<String, dynamic> json) {
    final type = ArticleBlockType.tryParse(json['type']?.toString());
    if (type == null) return null;
    final id = json['id']?.toString().trim() ?? '';
    if (id.isEmpty) return null;
    return ArticleDraftBlock(
      id: id,
      type: type,
      level: (json['level'] as num?)?.toInt() ??
          (type == ArticleBlockType.heading ? 2 : 0),
      text: json['text']?.toString() ?? '',
      assetId: json['asset_id']?.toString() ?? '',
      caption: json['caption']?.toString() ?? '',
    );
  }
}

/// 不可变文章文档快照，供命令变换与撤销/重做栈使用。
class ArticleDraftDoc {
  const ArticleDraftDoc({
    this.title = '',
    required this.blocks,
  });

  final String title;
  final List<ArticleDraftBlock> blocks;

  factory ArticleDraftDoc.empty(String firstBlockId) => ArticleDraftDoc(
        title: '',
        blocks: [
          ArticleDraftBlock(
            id: firstBlockId,
            type: ArticleBlockType.paragraph,
          ),
        ],
      );

  bool get isEmpty {
    if (title.trim().isNotEmpty) return false;
    return !blocks.any((b) =>
        b.type == ArticleBlockType.image ||
        b.type == ArticleBlockType.divider ||
        b.text.trim().isNotEmpty);
  }

  int get imageCount =>
      blocks.where((b) => b.type == ArticleBlockType.image).length;

  int get textCharCount {
    var total = 0;
    for (final b in blocks) {
      if (b.type == ArticleBlockType.paragraph ||
          b.type == ArticleBlockType.heading) {
        total += b.text.trim().runes.length;
      } else if (b.type == ArticleBlockType.image) {
        total += b.caption.trim().runes.length;
      }
    }
    return total;
  }

  int get totalWordCount => title.trim().runes.length + textCharCount;

  /// 与服务端 `ParseArticleBlocks` 一致的完整客户端内容边界校验。
  String? get validationError {
    if (title.trim().runes.length > kArticleMaxTitleChars) {
      return '文章标题不能超过 $kArticleMaxTitleChars 字';
    }
    if (blocks.length > kArticleMaxBlocks) {
      return '文章内容块不能超过 $kArticleMaxBlocks 个';
    }
    if (imageCount > kArticleMaxImages) {
      return '文章图片不能超过 $kArticleMaxImages 张';
    }
    for (final b in blocks) {
      if (b.type == ArticleBlockType.heading &&
          b.text.trim().runes.length > kArticleMaxHeadingChars) {
        return '小标题不能超过 $kArticleMaxHeadingChars 字';
      }
      if (b.type == ArticleBlockType.image &&
          b.caption.trim().runes.length > kArticleMaxCaptionChars) {
        return '图片描述不能超过 $kArticleMaxCaptionChars 字';
      }
    }
    if (textCharCount > kArticleMaxTextChars) {
      return '文章正文与图注总字数不能超过 $kArticleMaxTextChars 字';
    }
    if (!hasMeaningfulContent) {
      return '请先填写正文或添加图片';
    }
    return null;
  }

  bool get hasMeaningfulContent =>
      imageCount > 0 ||
      blocks.any((b) =>
          (b.type == ArticleBlockType.paragraph ||
              b.type == ArticleBlockType.heading) &&
          b.text.trim().isNotEmpty);

  String get summaryExcerpt {
    final parts = <String>[];
    for (final b in blocks) {
      if ((b.type == ArticleBlockType.paragraph ||
              b.type == ArticleBlockType.heading) &&
          b.text.trim().isNotEmpty) {
        parts.add(b.text.trim());
      }
    }
    return parts.join(' ');
  }

  ArticleDraftDoc copyWith({
    String? title,
    List<ArticleDraftBlock>? blocks,
  }) =>
      ArticleDraftDoc(
        title: title ?? this.title,
        blocks: blocks ?? this.blocks,
      );

  /// 序列化为提交给服务端的单一数据源协议（version 1）。
  ArticleContentBlocks toProtocolBlocks(int Function(String assetId) fileIdOf) {
    final out = <ArticleBlock>[];
    for (final b in blocks) {
      switch (b.type) {
        case ArticleBlockType.paragraph:
          final text = b.text.trim();
          if (text.isEmpty) continue;
          out.add(ArticleBlock(
            id: b.id,
            type: ArticleBlockType.paragraph,
            text: text,
          ));
          break;
        case ArticleBlockType.heading:
          final text = b.text.trim();
          if (text.isEmpty) continue;
          out.add(ArticleBlock(
            id: b.id,
            type: ArticleBlockType.heading,
            level: 2,
            text: text,
          ));
          break;
        case ArticleBlockType.image:
          final fileId = fileIdOf(b.assetId);
          if (fileId <= 0) {
            throw StateError('文章包含未就绪或缺失的图片块（${b.id}），禁止静默丢弃');
          }
          out.add(ArticleBlock(
            id: b.id,
            type: ArticleBlockType.image,
            fileId: fileId,
            caption: b.caption.trim(),
          ));
          break;
        case ArticleBlockType.divider:
          if (out.isEmpty || out.last.type == ArticleBlockType.divider) {
            continue;
          }
          out.add(ArticleBlock(id: b.id, type: ArticleBlockType.divider));
          break;
      }
    }
    while (out.isNotEmpty && out.last.type == ArticleBlockType.divider) {
      out.removeLast();
    }
    return ArticleContentBlocks(
      version: ArticleContentBlocks.currentVersion,
      blocks: out,
    );
  }

  String toProtocolJson(int Function(String assetId) fileIdOf) =>
      jsonEncode(toProtocolBlocks(fileIdOf).toJson());

  String fingerprint() => jsonEncode({
        'title': title,
        'blocks': blocks.map((b) => b.toDraftJson()).toList(growable: false),
      });
}

/// 纯函数文档编辑命令，便于独立单元测试。
abstract final class ArticleDocCommands {
  static ({ArticleDraftDoc doc, String focusBlockId}) insertImagesAt({
    required ArticleDraftDoc doc,
    required String? activeBlockId,
    required int? cursorOffset,
    required List<String> assetIds,
    required String Function() nextBlockId,
  }) {
    if (assetIds.isEmpty) {
      return (
        doc: doc,
        focusBlockId: activeBlockId ?? doc.blocks.last.id,
      );
    }
    final nextBlocks = List<ArticleDraftBlock>.from(doc.blocks);
    var idx = activeBlockId == null
        ? -1
        : nextBlocks.indexWhere((b) => b.id == activeBlockId);
    if (idx < 0) idx = nextBlocks.length - 1;

    final imageBlocks = assetIds
        .map((aid) => ArticleDraftBlock(
              id: nextBlockId(),
              type: ArticleBlockType.image,
              assetId: aid,
            ))
        .toList(growable: false);

    final target = nextBlocks[idx];
    late final String focusId;
    if (target.type == ArticleBlockType.paragraph ||
        target.type == ArticleBlockType.heading) {
      final raw = target.text;
      final pos =
          (cursorOffset ?? raw.length).clamp(0, raw.length);
      final before = raw.substring(0, pos);
      final after = raw.substring(pos);
      final replacement = <ArticleDraftBlock>[];
      if (before.isNotEmpty || idx == 0) {
        replacement.add(target.copyWith(text: before));
      }
      replacement.addAll(imageBlocks);
      final tail = ArticleDraftBlock(
        id: nextBlockId(),
        type: ArticleBlockType.paragraph,
        text: after,
      );
      replacement.add(tail);
      focusId = tail.id;
      nextBlocks.replaceRange(idx, idx + 1, replacement);
    } else {
      final tail = ArticleDraftBlock(
        id: nextBlockId(),
        type: ArticleBlockType.paragraph,
      );
      focusId = tail.id;
      nextBlocks.insertAll(idx + 1, [...imageBlocks, tail]);
    }

    return (doc: doc.copyWith(blocks: nextBlocks), focusBlockId: focusId);
  }

  static ({ArticleDraftDoc doc, String focusBlockId}) removeBlock({
    required ArticleDraftDoc doc,
    required String blockId,
    required String Function() nextBlockId,
  }) {
    final nextBlocks = List<ArticleDraftBlock>.from(doc.blocks);
    final idx = nextBlocks.indexWhere((b) => b.id == blockId);
    if (idx < 0) {
      return (doc: doc, focusBlockId: nextBlocks.first.id);
    }
    nextBlocks.removeAt(idx);
    String focusId;
    if (idx > 0 && idx < nextBlocks.length) {
      final prev = nextBlocks[idx - 1];
      final next = nextBlocks[idx];
      if (prev.type == ArticleBlockType.paragraph &&
          next.type == ArticleBlockType.paragraph) {
        final join = prev.text.isNotEmpty && next.text.isNotEmpty ? '\n' : '';
        nextBlocks[idx - 1] = prev.copyWith(text: '${prev.text}$join${next.text}');
        nextBlocks.removeAt(idx);
        focusId = nextBlocks[idx - 1].id;
      } else {
        focusId = nextBlocks[idx - 1].id;
      }
    } else if (nextBlocks.isEmpty) {
      final created = ArticleDraftBlock(
        id: nextBlockId(),
        type: ArticleBlockType.paragraph,
      );
      nextBlocks.add(created);
      focusId = created.id;
    } else {
      focusId = nextBlocks[(idx - 1).clamp(0, nextBlocks.length - 1)].id;
    }
    return (doc: doc.copyWith(blocks: nextBlocks), focusBlockId: focusId);
  }

  static ArticleDraftDoc moveBlock({
    required ArticleDraftDoc doc,
    required String blockId,
    required int delta,
    required String Function() nextBlockId,
  }) {
    final nextBlocks = List<ArticleDraftBlock>.from(doc.blocks);
    final idx = nextBlocks.indexWhere((b) => b.id == blockId);
    final target = idx + delta;
    if (idx < 0 || target < 0 || target >= nextBlocks.length) return doc;
    final moved = nextBlocks.removeAt(idx);
    nextBlocks.insert(target, moved);
    if (nextBlocks.last.type != ArticleBlockType.paragraph) {
      nextBlocks.add(ArticleDraftBlock(
        id: nextBlockId(),
        type: ArticleBlockType.paragraph,
      ));
    }
    return doc.copyWith(blocks: nextBlocks);
  }

  static ({ArticleDraftDoc doc, String focusBlockId}) setStyleOrInsertDivider({
    required ArticleDraftDoc doc,
    required String? activeBlockId,
    required ArticleBlockType targetType,
    required String Function() nextBlockId,
  }) {
    final nextBlocks = List<ArticleDraftBlock>.from(doc.blocks);
    var idx = activeBlockId == null
        ? -1
        : nextBlocks.indexWhere((b) => b.id == activeBlockId);
    if (idx < 0) idx = nextBlocks.length - 1;

    if (targetType == ArticleBlockType.divider) {
      final divider = ArticleDraftBlock(
        id: nextBlockId(),
        type: ArticleBlockType.divider,
      );
      final tail = ArticleDraftBlock(
        id: nextBlockId(),
        type: ArticleBlockType.paragraph,
      );
      nextBlocks.insertAll(idx + 1, [divider, tail]);
      return (doc: doc.copyWith(blocks: nextBlocks), focusBlockId: tail.id);
    }

    final current = nextBlocks[idx];
    if (current.type == ArticleBlockType.paragraph ||
        current.type == ArticleBlockType.heading) {
      nextBlocks[idx] = current.copyWith(
        type: targetType,
        level: targetType == ArticleBlockType.heading ? 2 : 0,
      );
      return (doc: doc.copyWith(blocks: nextBlocks), focusBlockId: current.id);
    }
    final created = ArticleDraftBlock(
      id: nextBlockId(),
      type: targetType,
      level: targetType == ArticleBlockType.heading ? 2 : 0,
    );
    nextBlocks.insert(idx + 1, created);
    return (doc: doc.copyWith(blocks: nextBlocks), focusBlockId: created.id);
  }
}

/// 仅记录文档结构的撤销/重做栈，与网络上传状态完全解耦。
class ArticleUndoHistory {
  ArticleUndoHistory(ArticleDraftDoc initial, {this.maxDepth = 30})
      : _undo = [initial],
        _lastFingerprint = initial.fingerprint();

  final int maxDepth;
  final List<ArticleDraftDoc> _undo;
  final List<ArticleDraftDoc> _redo = [];
  String _lastFingerprint;

  bool get canUndo => _undo.length > 1;
  bool get canRedo => _redo.isNotEmpty;

  void record(ArticleDraftDoc doc) {
    final fp = doc.fingerprint();
    if (fp == _lastFingerprint) return;
    _undo.add(doc);
    if (_undo.length > maxDepth) {
      _undo.removeAt(0);
    }
    _redo.clear();
    _lastFingerprint = fp;
  }

  ArticleDraftDoc? undo() {
    if (!canUndo) return null;
    _redo.add(_undo.removeLast());
    final current = _undo.last;
    _lastFingerprint = current.fingerprint();
    return current;
  }

  ArticleDraftDoc? redo() {
    if (!canRedo) return null;
    final next = _redo.removeLast();
    _undo.add(next);
    _lastFingerprint = next.fingerprint();
    return next;
  }

  void reset(ArticleDraftDoc doc) {
    _undo
      ..clear()
      ..add(doc);
    _redo.clear();
    _lastFingerprint = doc.fingerprint();
  }
}
