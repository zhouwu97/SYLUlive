import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shenliyuan/features/article_editor/article_document.dart';
import 'package:shenliyuan/features/article_editor/article_media_store.dart';
import 'package:shenliyuan/models/article_blocks.dart';
import 'package:shenliyuan/models/post.dart';
import 'package:shenliyuan/models/publish_image_item.dart';
import 'package:shenliyuan/services/publish_session_scope.dart';
import 'package:shenliyuan/widgets/feed/article_body_view.dart';

void main() {
  group('ArticleDocCommands & ArticleUndoHistory', () {
    test('光标中间拆段插图、删图合并段落与协议规范化', () {
      var seq = 1;
      String nextId() => 'b${seq++}';
      final initial = ArticleDraftDoc(
        title: '测试标题',
        blocks: [
          ArticleDraftBlock(
            id: nextId(),
            type: ArticleBlockType.paragraph,
            text: '前半段后半段',
          ),
        ],
      );

      final inserted = ArticleDocCommands.insertImagesAt(
        doc: initial,
        activeBlockId: 'b1',
        cursorOffset: 3,
        assetIds: const ['a1'],
        nextBlockId: nextId,
      );
      expect(inserted.doc.blocks.length, 3);
      expect(inserted.doc.blocks[0].text, '前半段');
      expect(inserted.doc.blocks[1].type, ArticleBlockType.image);
      expect(inserted.doc.blocks[1].assetId, 'a1');
      expect(inserted.doc.blocks[2].text, '后半段');
      expect(inserted.focusBlockId, inserted.doc.blocks[2].id);

      // 删除图片后前后段落自动合并。
      final removed = ArticleDocCommands.removeBlock(
        doc: inserted.doc,
        blockId: inserted.doc.blocks[1].id,
        nextBlockId: nextId,
      );
      expect(removed.doc.blocks.length, 1);
      expect(removed.doc.blocks.first.text, '前半段\n后半段');

      // 协议序列化跳过空段与首尾重复分割线。
      const withDividers = ArticleDraftDoc(
        title: '',
        blocks: [
          ArticleDraftBlock(id: 'd1', type: ArticleBlockType.divider),
          ArticleDraftBlock(
            id: 'h1',
            type: ArticleBlockType.heading,
            level: 2,
            text: '小标题',
          ),
          ArticleDraftBlock(
            id: 'i1',
            type: ArticleBlockType.image,
            assetId: 'a1',
            caption: '  图注说明  ',
          ),
          ArticleDraftBlock(id: 'd2', type: ArticleBlockType.divider),
          ArticleDraftBlock(id: 'd3', type: ArticleBlockType.divider),
          ArticleDraftBlock(
            id: 'p1',
            type: ArticleBlockType.paragraph,
            text: '   ',
          ),
        ],
      );
      final proto = withDividers.toProtocolBlocks((aid) => aid == 'a1' ? 88 : 0);
      expect(proto.version, 1);
      expect(proto.blocks.length, 2);
      expect(proto.blocks[0].type, ArticleBlockType.heading);
      expect(proto.blocks[1].fileId, 88);
      expect(proto.blocks[1].caption, '图注说明');
    });

    test('撤销重做与媒体上传状态解耦，重做复用原 fileId', () {
      final mediaStore = ArticleMediaStore(
        uploader: (_, {required session, onProgress}) async =>
            const UploadImageResult.success(501),
        isSessionValid: () => true,
        sessionOf: () =>
            const PublishSessionScope(accountId: 1, accountSessionEpoch: 1),
      );
      final aid = mediaStore.registerRemote(
        PostImage(
          id: 1,
          postId: 1,
          fileId: 501,
          originUrl: '/uploads/501.jpg',
        ),
      );

      final doc0 = ArticleDraftDoc.empty('b1');
      final history = ArticleUndoHistory(doc0);
      final inserted = ArticleDocCommands.insertImagesAt(
        doc: doc0,
        activeBlockId: 'b1',
        cursorOffset: 0,
        assetIds: [aid],
        nextBlockId: () => 'b2',
      );
      history.record(inserted.doc);

      final undone = history.undo();
      expect(undone, isNotNull);
      expect(undone!.imageCount, 0);
      // 媒体资源仍保留已上传 fileId。
      expect(mediaStore.fileIdOf(aid), 501);

      final redone = history.redo();
      expect(redone, isNotNull);
      expect(redone!.imageCount, 1);
      expect(mediaStore.fileIdOf(aid), 501);
      mediaStore.dispose();
    });

    test('未知协议版本安全降级回退，已支持版本启用混排渲染', () {
      final unsupported = Post.fromJson({
        'id': 10,
        'board_id': 1,
        'author_id': 1,
        'content_kind': 'article',
        'title': '未来文章',
        'content': '降级纯文本',
        'content_blocks': {
          'version': 99,
          'blocks': [
            {'id': 'b1', 'type': 'paragraph', 'text': '未来段'},
          ],
        },
        'created_at': '2026-12-26T12:00:00Z',
      });
      expect(unsupported.isArticle, isTrue);
      expect(unsupported.hasSupportedArticleBlocks, isFalse);

      final supported = Post.fromJson({
        'id': 11,
        'board_id': 1,
        'author_id': 1,
        'content_kind': 'article',
        'title': '',
        'content': '正文一段',
        'content_blocks': {
          'version': 1,
          'blocks': [
            {'id': 'b1', 'type': 'paragraph', 'text': '正文一段'},
          ],
        },
        'created_at': '2026-12-26T12:00:00Z',
      });
      expect(supported.isArticle, isTrue);
      expect(supported.hasSupportedArticleBlocks, isTrue);
    });
  });

  testWidgets('ArticleBodyView 渲染无标题与带小标题、段落、分割线文章', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: ArticleBodyView(
              title: '沈理校园更新',
              blocks: const [
                ArticleBlock(
                  id: 'h1',
                  type: ArticleBlockType.heading,
                  level: 2,
                  text: '第一部分',
                ),
                ArticleBlock(
                  id: 'p1',
                  type: ArticleBlockType.paragraph,
                  text: '这是混排正文内容。',
                ),
                ArticleBlock(id: 'd1', type: ArticleBlockType.divider),
              ],
              resolveImage: (_) => null,
            ),
          ),
        ),
      ),
    );

    expect(find.text('沈理校园更新'), findsOneWidget);
    expect(find.text('第一部分'), findsOneWidget);
    expect(find.text('这是混排正文内容。'), findsOneWidget);
    expect(find.byType(Divider), findsOneWidget);
  });
}
