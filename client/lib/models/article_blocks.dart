/// 图文混排文章的结构化协议（version 1）。
///
/// 服务端以 `content_blocks` 作为文章正文的唯一权威来源；客户端遇到未知
/// `version` 时不报错，直接回退读取服务端派生的 `title + content + images`。
enum ArticleBlockType {
  paragraph('paragraph'),
  heading('heading'),
  image('image'),
  divider('divider');

  const ArticleBlockType(this.wire);
  final String wire;

  static ArticleBlockType? tryParse(String? raw) {
    for (final value in ArticleBlockType.values) {
      if (value.wire == raw) return value;
    }
    return null;
  }
}

class ArticleBlock {
  const ArticleBlock({
    required this.id,
    required this.type,
    this.level = 0,
    this.text = '',
    this.fileId = 0,
    this.caption = '',
  });

  final String id;
  final ArticleBlockType type;
  final int level;
  final String text;
  final int fileId;
  final String caption;

  Map<String, dynamic> toJson() {
    switch (type) {
      case ArticleBlockType.paragraph:
        return {'id': id, 'type': type.wire, 'text': text};
      case ArticleBlockType.heading:
        return {
          'id': id,
          'type': type.wire,
          'level': level == 0 ? 2 : level,
          'text': text,
        };
      case ArticleBlockType.image:
        return {
          'id': id,
          'type': type.wire,
          'file_id': fileId,
          if (caption.trim().isNotEmpty) 'caption': caption.trim(),
        };
      case ArticleBlockType.divider:
        return {'id': id, 'type': type.wire};
    }
  }

  static ArticleBlock? fromJson(Map<String, dynamic> json) {
    final type = ArticleBlockType.tryParse(json['type']?.toString());
    if (type == null) return null;
    final id = json['id']?.toString().trim() ?? '';
    return ArticleBlock(
      id: id.isEmpty ? 'b0' : id,
      type: type,
      level: (json['level'] as num?)?.toInt() ?? (type == ArticleBlockType.heading ? 2 : 0),
      text: json['text']?.toString() ?? '',
      fileId: (json['file_id'] as num?)?.toInt() ?? 0,
      caption: json['caption']?.toString() ?? '',
    );
  }
}

class ArticleContentBlocks {
  const ArticleContentBlocks({
    required this.version,
    required this.blocks,
  });

  static const int currentVersion = 1;

  final int version;
  final List<ArticleBlock> blocks;

  bool get isSupportedVersion => version == currentVersion;

  Map<String, dynamic> toJson() => {
        'version': version,
        'blocks': blocks.map((b) => b.toJson()).toList(growable: false),
      };

  static ArticleContentBlocks? fromJson(dynamic raw) {
    if (raw is! Map) return null;
    final map = Map<String, dynamic>.from(raw);
    final version = (map['version'] as num?)?.toInt() ?? 0;
    if (version <= 0) return null;
    final rawBlocks = map['blocks'];
    final blocks = <ArticleBlock>[];
    if (rawBlocks is List) {
      for (final item in rawBlocks) {
        // 部分解析会让编辑保存静默删除未识别的块，整篇回退到只读正文。
        if (item is! Map) return null;
        final parsed = ArticleBlock.fromJson(Map<String, dynamic>.from(item));
        if (parsed == null) return null;
        blocks.add(parsed);
      }
    }
    return ArticleContentBlocks(version: version, blocks: blocks);
  }
}
