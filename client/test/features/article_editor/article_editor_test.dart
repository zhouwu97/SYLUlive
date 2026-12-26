import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shenliyuan/features/article_editor/article_document.dart';
import 'package:shenliyuan/features/article_editor/article_editor_controller.dart';
import 'package:shenliyuan/features/article_editor/article_media_store.dart';
import 'package:shenliyuan/models/article_blocks.dart';
import 'package:shenliyuan/models/post.dart';
import 'package:shenliyuan/models/publish_image_item.dart';
import 'package:shenliyuan/models/topic.dart';
import 'package:shenliyuan/platform/contracts/preferences_store.dart';
import 'package:shenliyuan/providers/post_provider.dart';
import 'package:shenliyuan/services/publish_session_scope.dart';
import 'package:shenliyuan/widgets/feed/article_body_view.dart';

class _StubPostProvider extends Fake
    with ChangeNotifier
    implements PostProvider {
  _StubPostProvider({this.createResult = const CreatePostResult(success: true)});

  CreatePostResult createResult;
  int createCalls = 0;

  @override
  Future<CreatePostResult> createPost({
    required int boardId,
    required String content,
    String? title,
    String? postType,
    int? waterTagId,
    double? price,
    String? contactType,
    String? contact,
    List<int>? fileIds,
    List<String>? marketTags,
    int? teamNeededCount,
    List<String>? teamRoles,
    DateTime? teamDeadline,
    List<TopicSelection>? topics,
    String? contentKind,
    String? contentBlocksJson,
    PublishSessionScope? session,
  }) async {
    createCalls++;
    return createResult;
  }
}

void main() {
  setUp(() {
    AppPreferencesStore.setMockInitialValues({});
  });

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

      // 协议序列化跳过空段与首尾重复分割线；缺失图片直接抛错禁止静默丢弃。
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

      expect(
        () => withDividers.toProtocolBlocks((_) => 0),
        throwsStateError,
      );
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

  group('ArticleEditorController 稳定性与异步竞态回归（P0 / P1）', () {
    test('P0-03: 自动保存挂起期间发布成功或退出清理，均不会让草稿复活或回写', () async {
      final tempDir = await Directory.systemTemp.createTemp('sylu_draft_race_');
      addTearDown(() async {
        if (tempDir.existsSync()) await tempDir.delete(recursive: true);
      });
      final srcImg = File('${tempDir.path}/src.jpg')..writeAsBytesSync([1, 2, 3]);

      // 场景 A：自动保存正在复制图片期间发布成功 -> 草稿不得复活
      final copyGate = Completer<Directory>();
      final mediaStoreA = ArticleMediaStore(
        uploader: (_, {required session, onProgress}) async =>
            const UploadImageResult.success(901),
        isSessionValid: () => true,
        sessionOf: () =>
            const PublishSessionScope(accountId: 42, accountSessionEpoch: 1),
        draftDirResolver: (_, __) => copyGate.future,
      );
      final ctrlA = ArticleEditorController(
        userId: 42,
        mediaStore: mediaStoreA,
      );
      ctrlA.updateBlockText(ctrlA.doc.blocks.first.id, '准备发布正文');
      ctrlA.insertLocalImages([srcImg.path]);
      await Future<void>.delayed(Duration.zero);

      final inFlightSave = ctrlA.saveDraftNow();
      final provider = _StubPostProvider();
      final submitFuture = ctrlA.submit(
        postProvider: provider,
        session: const PublishSessionScope(accountId: 42, accountSessionEpoch: 1),
      );
      // 放行挂起中的目录解析，模拟发布期间拷贝才完成。
      copyGate.complete(Directory('${tempDir.path}/draft_a'));
      final submitRes = await submitFuture;
      await inFlightSave;
      expect(submitRes.success, isTrue);
      expect(await ArticleDraftStore.loadAll(42), isEmpty);
      ctrlA.dispose();

      // 场景 B：退出登录 clearAccount 期间存在在途自动保存 -> 不得回写
      var sessionAlive = true;
      final copyGateB = Completer<Directory>();
      final mediaStoreB = ArticleMediaStore(
        uploader: (_, {required session, onProgress}) async =>
            const UploadImageResult.success(902),
        isSessionValid: () => sessionAlive,
        sessionOf: () =>
            const PublishSessionScope(accountId: 43, accountSessionEpoch: 1),
        draftDirResolver: (_, __) => copyGateB.future,
      );
      final ctrlB = ArticleEditorController(
        userId: 43,
        mediaStore: mediaStoreB,
        isSessionValid: () => sessionAlive,
      );
      ctrlB.updateBlockText(ctrlB.doc.blocks.first.id, '退出前未写完草稿');
      ctrlB.insertLocalImages([srcImg.path]);
      await Future<void>.delayed(Duration.zero);

      final inFlightSaveB = ctrlB.saveDraftNow();
      sessionAlive = false;
      final clearFuture = ArticleDraftStore.clearAccount(43);
      copyGateB.complete(Directory('${tempDir.path}/draft_b'));
      await Future.wait([inFlightSaveB, clearFuture]);
      expect(await ArticleDraftStore.loadAll(43), isEmpty);
      ctrlB.dispose();
    });

    test('P0-04: 草稿与已发布文章缺失图片时保留块位置与图注，禁止发布直至用户替换或删除', () async {
      final tempDir = await Directory.systemTemp.createTemp('sylu_missing_img_');
      addTearDown(() async {
        if (tempDir.existsSync()) await tempDir.delete(recursive: true);
      });
      final replacementImg = File('${tempDir.path}/new.jpg')
        ..writeAsBytesSync([9, 8, 7]);

      final mediaStore = ArticleMediaStore(
        uploader: (_, {required session, onProgress}) async =>
            const UploadImageResult.success(777),
        isSessionValid: () => true,
        sessionOf: () =>
            const PublishSessionScope(accountId: 50, accountSessionEpoch: 1),
      );
      final ctrl = ArticleEditorController(
        userId: 50,
        mediaStore: mediaStore,
      );

      final brokenDraft = ArticleDraftEntry(
        id: 'd_broken',
        title: '带缺失图片的草稿',
        postType: 'campus_life',
        blocks: const [
          ArticleDraftBlock(
            id: 'p1',
            type: ArticleBlockType.paragraph,
            text: '前段',
          ),
          ArticleDraftBlock(
            id: 'img_lost',
            type: ArticleBlockType.image,
            assetId: 'a_lost',
            caption: '不能丢失的图注',
          ),
          ArticleDraftBlock(
            id: 'p2',
            type: ArticleBlockType.paragraph,
            text: '后段',
          ),
        ],
        assetPaths: const {'a_lost': '/nonexistent/deleted_file.jpg'},
        updatedAt: DateTime.now(),
      );

      await ctrl.restoreDraft(brokenDraft);
      expect(ctrl.doc.blocks.length, 3);
      expect(ctrl.doc.blocks[1].id, 'img_lost');
      expect(ctrl.doc.blocks[1].caption, '不能丢失的图注');
      expect(ctrl.hasMissingImages, isTrue);
      expect(ctrl.canPublish, isFalse);

      // 用户显式重新选择图片后，保留原 blockId 与图注并恢复可发布状态。
      ctrl.replaceBlockImage('img_lost', replacementImg.path);
      await Future<void>.delayed(Duration.zero);
      expect(ctrl.hasMissingImages, isFalse);
      expect(ctrl.doc.blocks[1].id, 'img_lost');
      expect(ctrl.doc.blocks[1].caption, '不能丢失的图注');
      expect(ctrl.canPublish, isTrue);
      ctrl.dispose();
    });

    test('P0-05 & P1: 稀疏 Block ID 不冲突；打字后立即插图分为两步撤销；草稿箱满不静默淘汰；不确定发布阻断重发', () async {
      final tempDir = await Directory.systemTemp.createTemp('sylu_p1_checks_');
      addTearDown(() async {
        if (tempDir.existsSync()) await tempDir.delete(recursive: true);
      });
      final imgFile = File('${tempDir.path}/pic.jpg')..writeAsBytesSync([4, 5, 6]);

      // 稀疏 Block ID 编辑恢复后连续新建 30 块无冲突
      final sparsePost = Post.fromJson({
        'id': 88,
        'board_id': 1,
        'author_id': 1,
        'content_kind': 'article',
        'title': '稀疏ID文章',
        'content': '段一',
        'content_blocks': {
          'version': 1,
          'blocks': [
            {'id': 'b1', 'type': 'paragraph', 'text': '段一'},
            {'id': 'b14', 'type': 'paragraph', 'text': '段二'},
            {'id': 'b35', 'type': 'paragraph', 'text': '段三'},
          ],
        },
        'created_at': '2026-12-26T12:00:00Z',
      });
      final mediaStore1 = ArticleMediaStore(
        uploader: (_, {required session, onProgress}) async =>
            const UploadImageResult.success(301),
        isSessionValid: () => true,
        sessionOf: () =>
            const PublishSessionScope(accountId: 1, accountSessionEpoch: 1),
      );
      final editCtrl = ArticleEditorController(
        userId: 1,
        mediaStore: mediaStore1,
        editingPost: sparsePost,
      );
      for (var i = 0; i < 15; i++) {
        editCtrl.setStyleOrDivider(ArticleBlockType.divider);
      }
      final ids = editCtrl.doc.blocks.map((b) => b.id).toList();
      expect(ids.toSet().length, ids.length);
      editCtrl.dispose();

      // 打字后 400ms 内立即插图 -> 撤销应分两步（先撤图，再撤文字）
      final mediaStore2 = ArticleMediaStore(
        uploader: (_, {required session, onProgress}) async =>
            const UploadImageResult.success(302),
        isSessionValid: () => true,
        sessionOf: () =>
            const PublishSessionScope(accountId: 60, accountSessionEpoch: 1),
      );
      final ctrl = ArticleEditorController(userId: 60, mediaStore: mediaStore2);
      final pId = ctrl.doc.blocks.first.id;
      ctrl.updateBlockText(pId, '刚打完的文字', cursorOffset: 6);
      ctrl.insertLocalImages([imgFile.path]);
      await Future<void>.delayed(Duration.zero);

      expect(ctrl.doc.imageCount, 1);
      expect(ctrl.undo(), isTrue);
      expect(ctrl.doc.imageCount, 0);
      expect(ctrl.doc.blocks.first.text, '刚打完的文字');
      expect(ctrl.undo(), isTrue);
      expect(ctrl.doc.blocks.first.text, isEmpty);

      // 不确定发布结果锁定重复提交，核对后恢复
      ctrl.updateBlockText(ctrl.doc.blocks.first.id, '正文');
      final uncertainProvider = _StubPostProvider(
        createResult: const CreatePostResult(
          success: false,
          errorMessage: '请求超时',
          outcomeUncertain: true,
        ),
      );
      final res = await ctrl.submit(
        postProvider: uncertainProvider,
        session: const PublishSessionScope(accountId: 60, accountSessionEpoch: 1),
      );
      expect(res.success, isFalse);
      expect(ctrl.publishUncertain, isTrue);
      expect(ctrl.canPublish, isFalse);
      ctrl.confirmPublishChecked();
      expect(ctrl.canPublish, isTrue);

      // 草稿箱满 10 条时新建第 11 条不静默淘汰最旧草稿
      for (var i = 0; i < ArticleDraftStore.maxDrafts; i++) {
        await ArticleDraftStore.upsert(
          60,
          ArticleDraftEntry(
            id: 'd_full_$i',
            title: '旧草稿 $i',
            postType: 'campus_life',
            blocks: const [
              ArticleDraftBlock(
                id: 'p1',
                type: ArticleBlockType.paragraph,
                text: '正文',
              ),
            ],
            assetPaths: const {},
            updatedAt: DateTime(2026, 12, 1 + i),
          ),
        );
      }
      final saved11 = await ctrl.saveDraftNow();
      expect(saved11, isFalse);
      expect(ctrl.draftBoxFull, isTrue);
      final stored = await ArticleDraftStore.loadAll(60);
      expect(stored.length, ArticleDraftStore.maxDrafts);
      expect(stored.any((e) => e.id == 'd_full_0'), isTrue);
      ctrl.dispose();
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
