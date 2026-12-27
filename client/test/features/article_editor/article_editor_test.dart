import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:provider/provider.dart';
import 'package:shenliyuan/features/article_editor/article_document.dart';
import 'package:shenliyuan/features/article_editor/article_editor_controller.dart';
import 'package:shenliyuan/features/article_editor/article_editor_screen.dart';
import 'package:shenliyuan/features/article_editor/article_media_store.dart';
import 'package:shenliyuan/models/article_blocks.dart';
import 'package:shenliyuan/models/post.dart';
import 'package:shenliyuan/models/publish_image_item.dart';
import 'package:shenliyuan/models/topic.dart';
import 'package:shenliyuan/models/user.dart';
import 'package:shenliyuan/platform/contracts/preferences_store.dart';
import 'package:shenliyuan/providers/auth_provider.dart';
import 'package:shenliyuan/providers/post_provider.dart';
import 'package:shenliyuan/providers/water_section_provider.dart';
import 'package:shenliyuan/screens/publish/create_post_screen.dart';
import 'package:shenliyuan/screens/image_viewer_screen.dart';
import 'package:shenliyuan/services/publish_session_scope.dart';
import 'package:shenliyuan/widgets/feed/article_body_view.dart';

import '../../helpers/emoji_flow_qa.dart' show settleEmojiQAImages;

class _StubAuthProvider extends Fake
    with ChangeNotifier
    implements AuthProvider {
  _StubAuthProvider({this.uid = 99});
  final int uid;

  @override
  final Dio dio = Dio();

  @override
  User? get user => User(
        id: uid,
        studentId: '20260001',
        nickname: '测试作者',
        avatar: '',
        createdAt: DateTime(2026, 1, 1),
      );

  @override
  int accountSessionEpoch = 1;

  void changeSession() {
    accountSessionEpoch++;
    notifyListeners();
  }
}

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

class _BoolFailPreferencesStore extends MemoryPreferencesStore {
  bool failSetString = false;
  bool failRemove = false;

  @override
  Future<bool> setString(String key, String value) async {
    if (failSetString) return false;
    return super.setString(key, value);
  }

  @override
  Future<bool> remove(String key) async {
    if (failRemove) return false;
    return super.remove(key);
  }
}

class _TestDocumentsPath extends PathProviderPlatform {
  _TestDocumentsPath(this.root);
  final String root;

  @override
  Future<String?> getApplicationDocumentsPath() async => root;
}

void main() {
  setUp(() {
    AppPreferencesStore.setMockInitialValues({});
  });

  testWidgets('正文按实际比例展示横图和手机截图，仅超长图截取顶部并可打开完整图', (tester) async {
    final folder = Directory.systemTemp.createTempSync('article-render-');
    addTearDown(() => folder.deleteSync(recursive: true));
    for (final h in [45, 220, 240, 500]) {
      final file = File('${folder.path}/$h.png');
      await tester.runAsync(() async {
        final recorder = ui.PictureRecorder();
        final canvas = Canvas(recorder);
        canvas.drawColor(Colors.blue, BlendMode.src);
        canvas.drawRect(
            Rect.fromLTWH(0, h - 10, 100, 10), Paint()..color = Colors.red);
        final picture = recorder.endRecording();
        final image = await picture.toImage(100, h);
        final data = await image.toByteData(format: ui.ImageByteFormat.png);
        file.writeAsBytesSync(data!.buffer.asUint8List());
        image.dispose();
        picture.dispose();
      });
      await tester.pumpWidget(MaterialApp(
          home: Scaffold(
              body: SingleChildScrollView(
        child: SizedBox(
            width: 232,
            child: ArticleBodyView(
              title: '',
              blocks: const [
                ArticleBlock(id: 'i', type: ArticleBlockType.image)
              ],
              resolveImage: (_) => ArticleImageSource(localPath: file.path),
            )),
      ))));
      final image = tester.widget<Image>(find.byType(Image));
      await settleEmojiQAImages(
          tester, tester.element(find.byType(Image)), [image.image]);
      await tester.pumpAndSettle();
      final long = h > 240;
      expect(tester.getSize(find.byType(ArticleBlockImage)),
          Size(200, long ? 440 : h * 2.0));
      expect(find.text('长图 · 点击查看完整'), long ? findsOneWidget : findsNothing);
      final rendered = tester.widget<Image>(find.byType(Image));
      expect(rendered.fit, long ? BoxFit.cover : BoxFit.contain);
      if (long) {
        expect(rendered.alignment, Alignment.topCenter);
        await tester.tap(find.byType(ArticleBlockImage));
        await tester.pumpAndSettle();
        expect(
            tester
                .widget<ImageViewerScreen>(find.byType(ImageViewerScreen))
                .items!
                .single
                .localPath,
            file.path);
      }
    }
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
      await ArticleDraftStore.clearAccount(60);
      final mediaStore11 = ArticleMediaStore(
        uploader: (_, {required session, onProgress}) async =>
            const UploadImageResult.success(303),
        isSessionValid: () => true,
        sessionOf: () =>
            const PublishSessionScope(accountId: 60, accountSessionEpoch: 1),
      );
      final ctrl11 = ArticleEditorController(userId: 60, mediaStore: mediaStore11);
      ctrl11.updateBlockText(ctrl11.doc.blocks.first.id, '第十一篇正文');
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
      final saved11 = await ctrl11.saveDraftNow();
      expect(saved11.isSuccess, isFalse);
      expect(saved11.status, ArticleDraftSaveStatus.boxFull);
      expect(ctrl11.draftBoxFull, isTrue);
      final stored = await ArticleDraftStore.loadAll(60);
      expect(stored.length, ArticleDraftStore.maxDrafts);
      expect(stored.any((e) => e.id == 'd_full_0'), isTrue);
      ctrl.dispose();
      ctrl11.dispose();
    });

    test('第二轮复审回归: 磁盘写失败阻止切稿、重复点击当前草稿不丢字、跨进程恢复保留待核对、失败后保稿、换图可无损撤销、上传并发上限', () async {
      final tempDir = await Directory.systemTemp.createTemp('sylu_r2_');
      addTearDown(() async {
        if (tempDir.existsSync()) await tempDir.delete(recursive: true);
      });
      final imgA = File('${tempDir.path}/a.jpg')..writeAsBytesSync([1, 2]);
      final imgB = File('${tempDir.path}/b.jpg')..writeAsBytesSync([3, 4]);

      // 1. 磁盘写入失败时切换草稿 -> 必须中止切换，原文档完整保留
      final targetDraft = ArticleDraftEntry(
        id: 'd_other',
        title: '另一篇草稿',
        postType: 'campus_life',
        blocks: const [
          ArticleDraftBlock(
            id: 'p_other',
            type: ArticleBlockType.paragraph,
            text: '另一篇正文',
          ),
        ],
        assetPaths: const {},
        updatedAt: DateTime(2026, 12, 20),
      );
      final mediaFail = ArticleMediaStore(
        uploader: (_, {required session, onProgress}) async =>
            const UploadImageResult.success(11),
        isSessionValid: () => true,
        sessionOf: () =>
            const PublishSessionScope(accountId: 71, accountSessionEpoch: 1),
      );
      final failCtrl = ArticleEditorController(
        userId: 71,
        mediaStore: mediaFail,
        draftUpserter: (_, __, {expectedClearEpoch}) async =>
            throw const FileSystemException('磁盘已满'),
      );
      failCtrl.updateTitle('不能丢失的新文章');
      final swFail = await failCtrl.restoreDraft(targetDraft);
      expect(swFail.switched, isFalse);
      expect(failCtrl.doc.title, '不能丢失的新文章');
      failCtrl.dispose();

      // 2. 重复点击当前正在编辑的草稿 -> 不覆盖尚未自动保存的新输入
      final mediaSame = ArticleMediaStore(
        uploader: (_, {required session, onProgress}) async =>
            const UploadImageResult.success(12),
        isSessionValid: () => true,
        sessionOf: () =>
            const PublishSessionScope(accountId: 72, accountSessionEpoch: 1),
      );
      final sameCtrl = ArticleEditorController(
        userId: 72,
        mediaStore: mediaSame,
      );
      sameCtrl.updateTitle('初版标题');
      expect((await sameCtrl.saveDraftNow()).isSuccess, isTrue);
      final savedEntry = (await ArticleDraftStore.loadAll(72)).first;
      sameCtrl.updateTitle('刚打完未落盘的新标题');
      final swSame = await sameCtrl.restoreDraft(savedEntry);
      expect(swSame.switched, isTrue);
      expect(sameCtrl.doc.title, '刚打完未落盘的新标题');
      sameCtrl.dispose();

      // 3. 发布响应丢失后重启 App 恢复草稿 -> 仍保留 publishUncertain 禁止直接重发
      final mediaUncertain1 = ArticleMediaStore(
        uploader: (_, {required session, onProgress}) async =>
            const UploadImageResult.success(13),
        isSessionValid: () => true,
        sessionOf: () =>
            const PublishSessionScope(accountId: 73, accountSessionEpoch: 1),
      );
      final ctrlBeforeKill = ArticleEditorController(
        userId: 73,
        mediaStore: mediaUncertain1,
      );
      ctrlBeforeKill.updateBlockText(
        ctrlBeforeKill.doc.blocks.first.id,
        '可能已发布但断网的正文',
      );
      final lostRespProvider = _StubPostProvider(
        createResult: const CreatePostResult(
          success: false,
          errorMessage: '连接重置',
          outcomeUncertain: true,
        ),
      );
      final lostRes = await ctrlBeforeKill.submit(
        postProvider: lostRespProvider,
        session: const PublishSessionScope(accountId: 73, accountSessionEpoch: 1),
      );
      expect(lostRes.success, isFalse);
      expect(ctrlBeforeKill.publishUncertain, isTrue);
      ctrlBeforeKill.dispose();

      // 模拟杀进程重启，新建控制器从磁盘恢复草稿
      final persistedAfterKill = await ArticleDraftStore.loadAll(73);
      expect(persistedAfterKill, hasLength(1));
      expect(persistedAfterKill.first.publishUncertain, isTrue);
      final mediaUncertain2 = ArticleMediaStore(
        uploader: (_, {required session, onProgress}) async =>
            const UploadImageResult.success(14),
        isSessionValid: () => true,
        sessionOf: () =>
            const PublishSessionScope(accountId: 73, accountSessionEpoch: 1),
      );
      final ctrlAfterRestart = ArticleEditorController(
        userId: 73,
        mediaStore: mediaUncertain2,
      );
      expect(
        (await ctrlAfterRestart.restoreDraft(persistedAfterKill.first)).switched,
        isTrue,
      );
      expect(ctrlAfterRestart.publishUncertain, isTrue);
      expect(ctrlAfterRestart.canPublish, isFalse);
      ctrlAfterRestart.confirmPublishChecked();
      await Future<void>.delayed(Duration.zero);
      expect(ctrlAfterRestart.canPublish, isTrue);
      ctrlAfterRestart.dispose();

      // 4. 明确业务失败（非待核对）后立即退出 -> 最近输入已落盘且不误报待核对
      final mediaReject = ArticleMediaStore(
        uploader: (_, {required session, onProgress}) async =>
            const UploadImageResult.success(15),
        isSessionValid: () => true,
        sessionOf: () =>
            const PublishSessionScope(accountId: 74, accountSessionEpoch: 1),
      );
      final rejectCtrl = ArticleEditorController(
        userId: 74,
        mediaStore: mediaReject,
      );
      rejectCtrl.updateBlockText(rejectCtrl.doc.blocks.first.id, '业务拒绝前刚写好的正文');
      final rejectProvider = _StubPostProvider(
        createResult: const CreatePostResult(
          success: false,
          errorMessage: '标题或分区不合法',
          outcomeUncertain: false,
        ),
      );
      await rejectCtrl.submit(
        postProvider: rejectProvider,
        session: const PublishSessionScope(accountId: 74, accountSessionEpoch: 1),
      );
      rejectCtrl.dispose();
      final afterReject = await ArticleDraftStore.loadAll(74);
      expect(afterReject, hasLength(1));
      expect(afterReject.first.publishUncertain, isFalse);
      expect(afterReject.first.blocks.first.text, '业务拒绝前刚写好的正文');

      // 5. 替换图片后撤销与重做：保留各自资源与图注，且不重复上传
      var nextFid = 200;
      var uploadCount = 0;
      final mediaReplace = ArticleMediaStore(
        uploader: (_, {required session, onProgress}) async {
          uploadCount++;
          return UploadImageResult.success(++nextFid);
        },
        isSessionValid: () => true,
        sessionOf: () =>
            const PublishSessionScope(accountId: 75, accountSessionEpoch: 1),
      );
      final replaceCtrl = ArticleEditorController(
        userId: 75,
        mediaStore: mediaReplace,
      );
      replaceCtrl.insertLocalImages([imgA.path]);
      await Future<void>.delayed(Duration.zero);
      final imgBlock = replaceCtrl.doc.blocks
          .firstWhere((b) => b.type == ArticleBlockType.image);
      replaceCtrl.updateImageCaption(imgBlock.id, '重要图注');
      final oldAssetId = imgBlock.assetId;
      final oldFileId = mediaReplace.fileIdOf(oldAssetId);
      expect(oldFileId, 201);

      replaceCtrl.replaceBlockImage(imgBlock.id, imgB.path);
      await Future<void>.delayed(Duration.zero);
      final replacedBlock =
          replaceCtrl.doc.blocks.firstWhere((b) => b.id == imgBlock.id);
      final newAssetId = replacedBlock.assetId;
      expect(newAssetId, isNot(oldAssetId));
      expect(mediaReplace.fileIdOf(newAssetId), 202);
      expect(replacedBlock.caption, '重要图注');

      // 撤销恢复原图与原图注；重做恢复新图与原图注；全程只上传 2 次
      expect(replaceCtrl.undo(), isTrue);
      final undoneBlock =
          replaceCtrl.doc.blocks.firstWhere((b) => b.id == imgBlock.id);
      expect(undoneBlock.assetId, oldAssetId);
      expect(mediaReplace.fileIdOf(undoneBlock.assetId), 201);
      expect(undoneBlock.caption, '重要图注');

      expect(replaceCtrl.redo(), isTrue);
      final redoneBlock =
          replaceCtrl.doc.blocks.firstWhere((b) => b.id == imgBlock.id);
      expect(redoneBlock.assetId, newAssetId);
      expect(mediaReplace.fileIdOf(redoneBlock.assetId), 202);
      expect(uploadCount, 2);
      replaceCtrl.dispose();

      // 6. 预上传并发上限校验（最多 3 并发）
      var inflight = 0;
      var maxObserved = 0;
      final gates = <Completer<UploadImageResult>>[];
      final mediaQueue = ArticleMediaStore(
        uploader: (_, {required session, onProgress}) {
          inflight++;
          if (inflight > maxObserved) maxObserved = inflight;
          final c = Completer<UploadImageResult>();
          gates.add(c);
          return c.future.whenComplete(() => inflight--);
        },
        isSessionValid: () => true,
        sessionOf: () =>
            const PublishSessionScope(accountId: 76, accountSessionEpoch: 1),
      );
      final ids = List.generate(
        6,
        (_) => mediaQueue.registerLocalAndUpload(imgA.path),
      );
      await Future<void>.delayed(Duration.zero);
      expect(maxObserved, ArticleMediaStore.maxConcurrentUploads);
      expect(gates.length, ArticleMediaStore.maxConcurrentUploads);
      // 逐批放行全部 6 张
      var fid = 500;
      while (gates.isNotEmpty) {
        final batch = List<Completer<UploadImageResult>>.from(gates);
        gates.clear();
        for (final g in batch) {
          g.complete(UploadImageResult.success(++fid));
        }
        await Future<void>.delayed(Duration.zero);
      }
      expect(mediaQueue.allReady(ids), isTrue);
      expect(maxObserved, ArticleMediaStore.maxConcurrentUploads);
      mediaQueue.dispose();
    });

    test('第三轮复审: 草稿箱满或预保存失败时不得发帖；存储返回 false 保留文档；清空/删除草稿不提前删仍被引用的图片',
        () async {
      TestWidgetsFlutterBinding.ensureInitialized();
      final tempDir = await Directory.systemTemp.createTemp('sylu_r3_');
      final oldPaths = PathProviderPlatform.instance;
      PathProviderPlatform.instance = _TestDocumentsPath(tempDir.path);
      addTearDown(() async {
        PathProviderPlatform.instance = oldPaths;
        AppPreferencesStore.setMockInitialValues({});
        if (tempDir.existsSync()) await tempDir.delete(recursive: true);
      });
      final img = File('${tempDir.path}/keep.jpg')..writeAsBytesSync([7, 7, 7]);

      Future<void> waitUpload(ArticleMediaStore store, String assetId) async {
        for (var i = 0; i < 40; i++) {
          if (store.fileIdOf(assetId) > 0) return;
          await Future<void>.delayed(const Duration(milliseconds: 10));
        }
      }

      // 1. 草稿箱已满时点击发布 -> 创建接口调用次数必须为 0
      for (var i = 0; i < ArticleDraftStore.maxDrafts; i++) {
        await ArticleDraftStore.upsert(
          81,
          ArticleDraftEntry(
            id: 'd_pub_full_$i',
            title: '占位 $i',
            postType: 'campus_life',
            blocks: const [
              ArticleDraftBlock(
                id: 'p1',
                type: ArticleBlockType.paragraph,
                text: '旧内容',
              ),
            ],
            assetPaths: const {},
            updatedAt: DateTime(2026, 12, 1 + i),
          ),
        );
      }
      final mediaFull = ArticleMediaStore(
        uploader: (_, {required session, onProgress}) async =>
            const UploadImageResult.success(811),
        isSessionValid: () => true,
        sessionOf: () =>
            const PublishSessionScope(accountId: 81, accountSessionEpoch: 1),
      );
      final fullCtrl = ArticleEditorController(userId: 81, mediaStore: mediaFull);
      fullCtrl.updateBlockText(fullCtrl.doc.blocks.first.id, '第十一篇准备发布');
      final fullProvider = _StubPostProvider();
      final fullRes = await fullCtrl.submit(
        postProvider: fullProvider,
        session: const PublishSessionScope(accountId: 81, accountSessionEpoch: 1),
      );
      expect(fullRes.success, isFalse);
      expect(fullProvider.createCalls, 0);
      expect(fullCtrl.doc.blocks.first.text, '第十一篇准备发布');
      fullCtrl.dispose();

      // 2. 预保存时 setString 返回 false -> 同样不得发帖，文档保留
      final failStore = _BoolFailPreferencesStore()..failSetString = true;
      AppPreferencesStore.setCustomInstance(failStore);
      final mediaFailWrite = ArticleMediaStore(
        uploader: (_, {required session, onProgress}) async =>
            const UploadImageResult.success(812),
        isSessionValid: () => true,
        sessionOf: () =>
            const PublishSessionScope(accountId: 82, accountSessionEpoch: 1),
      );
      final failWriteCtrl =
          ArticleEditorController(userId: 82, mediaStore: mediaFailWrite);
      failWriteCtrl.updateTitle('写入失败也不能丢');
      final failWriteProvider = _StubPostProvider();
      final failWriteRes = await failWriteCtrl.submit(
        postProvider: failWriteProvider,
        session: const PublishSessionScope(accountId: 82, accountSessionEpoch: 1),
      );
      expect(failWriteRes.success, isFalse);
      expect(failWriteProvider.createCalls, 0);
      expect(failWriteCtrl.doc.title, '写入失败也不能丢');
      final saveFalse = await failWriteCtrl.saveDraftNow();
      expect(saveFalse.isSuccess, isFalse);
      expect(saveFalse.status, ArticleDraftSaveStatus.failed);
      failWriteCtrl.dispose();
      AppPreferencesStore.setMockInitialValues({});

      // 3. 存储接口返回 false 时，编辑器保留当前文档并报告失败
      final keepStore = _BoolFailPreferencesStore();
      AppPreferencesStore.setCustomInstance(keepStore);
      final mediaKeep = ArticleMediaStore(
        uploader: (_, {required session, onProgress}) async =>
            const UploadImageResult.success(813),
        isSessionValid: () => true,
        sessionOf: () =>
            const PublishSessionScope(accountId: 83, accountSessionEpoch: 1),
      );
      final keepCtrl = ArticleEditorController(userId: 83, mediaStore: mediaKeep);
      keepCtrl.updateTitle('先成功保存');
      expect((await keepCtrl.saveDraftNow()).isSuccess, isTrue);
      keepStore.failSetString = true;
      keepCtrl.updateTitle('失败后仍要留下的标题');
      final failedSave = await keepCtrl.saveDraftNow();
      expect(failedSave.status, ArticleDraftSaveStatus.failed);
      expect(keepCtrl.doc.title, '失败后仍要留下的标题');
      expect((await ArticleDraftStore.loadAll(83)).first.title, '先成功保存');
      keepCtrl.dispose();
      AppPreferencesStore.setMockInitialValues({});

      // 4. 清空带图草稿后撤销，图片仍可使用并重新保存
      final mediaClear = ArticleMediaStore(
        uploader: (_, {required session, onProgress}) async =>
            const UploadImageResult.success(814),
        isSessionValid: () => true,
        sessionOf: () =>
            const PublishSessionScope(accountId: 84, accountSessionEpoch: 1),
      );
      final clearCtrl =
          ArticleEditorController(userId: 84, mediaStore: mediaClear);
      clearCtrl.insertLocalImages([img.path]);
      final clearAsset = clearCtrl.doc.blocks
          .firstWhere((b) => b.type == ArticleBlockType.image)
          .assetId;
      await waitUpload(mediaClear, clearAsset);
      expect((await clearCtrl.saveDraftNow()).isSuccess, isTrue);
      final savedClear = (await ArticleDraftStore.loadAll(84)).first;
      final persistedPath = savedClear.assetPaths[clearAsset]!;
      expect(File(persistedPath).existsSync(), isTrue);

      clearCtrl.removeBlock(
        clearCtrl.doc.blocks
            .firstWhere((b) => b.type == ArticleBlockType.image)
            .id,
      );
      expect(clearCtrl.doc.isEmpty, isTrue);
      expect((await clearCtrl.saveDraftNow()).status,
          ArticleDraftSaveStatus.skippedEmpty);
      expect(await ArticleDraftStore.loadAll(84), isEmpty);
      expect(File(persistedPath).existsSync(), isTrue);

      expect(clearCtrl.undo(), isTrue);
      expect(clearCtrl.doc.imageCount, 1);
      expect(File(persistedPath).existsSync(), isTrue);
      expect(clearCtrl.hasMissingImages, isFalse);
      expect((await clearCtrl.saveDraftNow()).isSuccess, isTrue);
      expect(await ArticleDraftStore.loadAll(84), hasLength(1));
      clearCtrl.dispose();

      // 5. 删除当前草稿时，不破坏仍在编辑的文档资源
      final mediaDelete = ArticleMediaStore(
        uploader: (_, {required session, onProgress}) async =>
            const UploadImageResult.success(815),
        isSessionValid: () => true,
        sessionOf: () =>
            const PublishSessionScope(accountId: 85, accountSessionEpoch: 1),
      );
      final deleteCtrl =
          ArticleEditorController(userId: 85, mediaStore: mediaDelete);
      deleteCtrl.insertLocalImages([img.path]);
      final deleteAsset = deleteCtrl.doc.blocks
          .firstWhere((b) => b.type == ArticleBlockType.image)
          .assetId;
      await waitUpload(mediaDelete, deleteAsset);
      expect((await deleteCtrl.saveDraftNow()).isSuccess, isTrue);
      final currentId = deleteCtrl.currentDraftId!;
      final deletePath =
          (await ArticleDraftStore.loadAll(85)).first.assetPaths[deleteAsset]!;
      expect(File(deletePath).existsSync(), isTrue);

      await deleteCtrl.deleteDraft(currentId);
      expect(await ArticleDraftStore.loadAll(85), isEmpty);
      expect(deleteCtrl.doc.imageCount, 1);
      expect(File(deletePath).existsSync(), isTrue);
      expect(deleteCtrl.hasMissingImages, isFalse);
      expect(mediaDelete.get(deleteAsset)?.localPath, isNotNull);
      expect(File(mediaDelete.get(deleteAsset)!.localPath!).existsSync(), isTrue);
      expect((await deleteCtrl.saveDraftNow()).isSuccess, isTrue);
      expect(await ArticleDraftStore.loadAll(85), hasLength(1));
      deleteCtrl.dispose();

      // 6. 元数据删除失败时不得继续删除关联图片
      final removeFailStore = _BoolFailPreferencesStore();
      AppPreferencesStore.setCustomInstance(removeFailStore);
      final mediaRemove = ArticleMediaStore(
        uploader: (_, {required session, onProgress}) async =>
            const UploadImageResult.success(816),
        isSessionValid: () => true,
        sessionOf: () =>
            const PublishSessionScope(accountId: 86, accountSessionEpoch: 1),
      );
      final removeCtrl =
          ArticleEditorController(userId: 86, mediaStore: mediaRemove);
      removeCtrl.insertLocalImages([img.path]);
      final removeAsset = removeCtrl.doc.blocks
          .firstWhere((b) => b.type == ArticleBlockType.image)
          .assetId;
      await waitUpload(mediaRemove, removeAsset);
      expect((await removeCtrl.saveDraftNow()).isSuccess, isTrue);
      final removePath =
          (await ArticleDraftStore.loadAll(86)).first.assetPaths[removeAsset]!;
      removeFailStore.failRemove = true;
      removeFailStore.failSetString = true;
      await expectLater(
        ArticleDraftStore.remove(86, removeCtrl.currentDraftId!),
        throwsStateError,
      );
      expect(File(removePath).existsSync(), isTrue);
      expect(await ArticleDraftStore.loadAll(86), hasLength(1));
      removeCtrl.dispose();
    });
  });

  group('编辑已发布文章', () {
    const summary = {
      'id': 42,
      'author_id': 99,
      'content_kind': 'article',
      'title': '列表旧标题',
      'content': '列表摘要',
    };
    final detail = {
      ...summary,
      'title': '校园散步',
      'revision': 7,
      'viewer_permissions': {'can_edit': true},
      'content_blocks': {
        'version': 1,
        'blocks': [
          {'id': 'p', 'type': 'paragraph', 'text': '图书馆前的银杏'},
          {'id': 'i', 'type': 'image', 'file_id': 71, 'caption': '秋天'},
        ],
      },
      'images': [
        {'file_id': 71}
      ],
    };

    Future<_StubAuthProvider> openEditor(
      WidgetTester tester,
      InterceptorSendCallback respond, {
      Map<String, dynamic> initial = summary,
    }) async {
      final auth = _StubAuthProvider();
      auth.dio.interceptors.add(InterceptorsWrapper(onRequest: respond));
      await tester.pumpWidget(MultiProvider(
        providers: [
          ChangeNotifierProvider<AuthProvider>.value(value: auth),
          ChangeNotifierProvider(
              create: (_) => PostProvider(auth.dio, enableCache: false)),
        ],
        child: MaterialApp(
          home: Builder(
              builder: (context) => Scaffold(
                    body: TextButton(
                      onPressed: () => Navigator.push<bool>(
                          context,
                          MaterialPageRoute(
                            builder: (_) => CreatePostScreen(
                                boardId: 1,
                                editingPost: Post.fromJson(initial)),
                          )),
                      child: const Text('编辑帖子'),
                    ),
                  )),
        ),
      ));
      await tester.tap(find.text('编辑帖子'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      return auth;
    }

    testWidgets('列表摘要先读详情，离线可重试，预览并保存时保留原图和详情版本', (tester) async {
      final requests = <RequestOptions>[];
      await openEditor(tester, (options, handler) {
        requests.add(options);
        if (requests.length == 1) {
          handler.reject(DioException(
              requestOptions: options, type: DioExceptionType.connectionError));
          return;
        }
        handler.resolve(
            Response(requestOptions: options, statusCode: 200, data: detail));
      });
      await tester.pumpAndSettle();
      expect(find.text('重试'), findsOneWidget);
      await tester.tap(find.text('重试'));
      await tester.pumpAndSettle();
      expect(find.text('校园散步'), findsOneWidget);
      expect(find.text('图书馆前的银杏'), findsOneWidget);
      expect(find.text('秋天'), findsOneWidget);
      expect(find.text('列表摘要'), findsNothing);
      await tester.enterText(
          find.byKey(const ValueKey('article-title-input')), '银杏大道');
      await tester.tap(find.text('预览'));
      await tester.pumpAndSettle();
      expect(find.text('银杏大道'), findsOneWidget);
      await tester.pageBack();
      await tester.pumpAndSettle();
      await tester.tap(find.text('保存'));
      await tester.pumpAndSettle();
      expect(find.text('编辑帖子'), findsOneWidget);
      expect(requests.map((r) => r.method), ['GET', 'GET', 'PUT']);
      expect(requests.every((r) => r.path == '/posts/42'), isTrue);
      final fields = Map.fromEntries((requests.last.data as FormData).fields);
      expect(fields['expected_revision'], '7');
      expect(fields['title'], '银杏大道');
      expect(
          jsonDecode(fields['content_blocks_json']!), detail['content_blocks']);
      expect(fields, isNot(contains('file_ids')));
    });

    testWidgets('版本冲突保留修改，取消或读取失败不清空，成功后使用新版本保存', (tester) async {
      var reads = 0;
      final revisions = <String?>[];
      final latest = {...detail, 'revision': 8, 'title': '新版标题'};
      await openEditor(tester, (options, handler) {
        if (options.method == 'PUT') {
          revisions.add(Map.fromEntries(
              (options.data as FormData).fields)['expected_revision']);
          if (revisions.length == 1) {
            handler.reject(DioException.badResponse(
              statusCode: 409,
              requestOptions: options,
              response: Response(
                  requestOptions: options,
                  statusCode: 409,
                  data: {'code': 'revision_conflict'}),
            ));
            return;
          }
        } else if (++reads == 1) {
          handler.reject(DioException(
              requestOptions: options, type: DioExceptionType.connectionError));
          return;
        }
        handler.resolve(
            Response(requestOptions: options, statusCode: 200, data: latest));
      }, initial: detail);
      final title = find.byKey(const ValueKey('article-title-input'));
      final save = find.byKey(const ValueKey('article-publish-btn'));
      await tester.enterText(title, '本次修改');
      await tester.tap(save);
      await tester.pumpAndSettle();
      expect(tester.widget<FilledButton>(save).onPressed, isNull);
      for (final action in ['取消', '放弃修改并载入', '放弃修改并载入']) {
        expect(find.text('本次修改'), findsOneWidget);
        await tester.tap(find.text('载入最新版'));
        await tester.pumpAndSettle();
        await tester.tap(find.text(action));
        await tester.pumpAndSettle();
      }
      expect(reads, 2);
      expect(find.text('新版标题'), findsOneWidget);
      expect(find.text('载入最新版'), findsNothing);
      await tester.enterText(title, '合并后标题');
      await tester.tap(save);
      await tester.pumpAndSettle();
      expect(revisions, ['7', '8']);
      expect(find.text('编辑帖子'), findsOneWidget);
    });

    testWidgets('清空原文仍需确认退出，继续编辑可撤销', (tester) async {
      await openEditor(tester, (_, __) => fail('完整详情不应重复加载'), initial: {
        ...detail,
        'title': '',
        'content_blocks': {
          'version': 1,
          'blocks': [
            {'id': 'p', 'type': 'paragraph', 'text': '原文'},
          ]
        },
      });
      await tester.enterText(find.widgetWithText(TextField, '原文'), '');
      await tester.pump(const Duration(milliseconds: 450));
      expect(find.text('请先填写正文或添加图片'), findsOneWidget);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.text('放弃编辑？'), findsOneWidget);
      await tester.tap(find.text('继续编辑'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('撤销'));
      await tester.pumpAndSettle();
      expect(find.text('原文'), findsOneWidget);
    });

    testWidgets('删图后撤销可恢复图注，保存回包缺少编号时阻止重复写入', (tester) async {
      var writes = 0;
      await openEditor(tester, (options, handler) {
        writes++;
        handler.resolve(Response(
            requestOptions: options,
            statusCode: 200,
            data: <String, dynamic>{}));
      }, initial: detail);
      await tester.enterText(find.widgetWithText(TextField, '秋天'), '初秋');
      await tester.tap(find.byTooltip('删除图片'));
      await tester.pumpAndSettle();
      expect(find.text('初秋'), findsNothing);
      await tester.tap(find.byTooltip('撤销'));
      await tester.pumpAndSettle();
      expect(find.text('初秋'), findsOneWidget);
      await tester.tap(find.text('保存'));
      await tester.pumpAndSettle();
      expect(find.text('已核对'), findsOneWidget);
      expect(find.text('初秋'), findsOneWidget);
      expect(
          tester
              .widget<FilledButton>(
                  find.byKey(const ValueKey('article-publish-btn')))
              .onPressed,
          isNull);
      expect(writes, 1);
    });

    test('满 80 块且图片结尾的文章可原样保存，新增有效段落则超限', () {
      final doc = ArticleDraftDoc(blocks: [
        for (var i = 1; i < kArticleMaxBlocks; i++)
          ArticleDraftBlock(
              id: 'p$i', type: ArticleBlockType.paragraph, text: '段落'),
        const ArticleDraftBlock(
            id: 'i', type: ArticleBlockType.image, assetId: 'a'),
        const ArticleDraftBlock(id: 'tail', type: ArticleBlockType.paragraph),
      ]);
      expect(doc.validationError, isNull);
      expect(
          doc.toProtocolBlocks((_) => 71).blocks, hasLength(kArticleMaxBlocks));
      final changed = doc.copyWith(
          blocks: [...doc.blocks]..last = doc.blocks.last.copyWith(text: '新增'));
      expect(changed.validationError, contains('80'));
    });

    testWidgets('保存中切换账号，旧回包不更新新列表也不关闭新页面', (tester) async {
      final pending = Completer<void>();
      final auth = await openEditor(tester, (options, handler) async {
        await pending.future;
        handler.resolve(
            Response(requestOptions: options, statusCode: 200, data: detail));
      }, initial: detail);
      final posts =
          tester.element(find.byType(ArticleEditorScreen)).read<PostProvider>();
      await tester.enterText(
          find.byKey(const ValueKey('article-title-input')), '修改标题');
      await tester.tap(find.text('保存'));
      await tester.pump();
      auth.changeSession();
      await posts.invalidateHomeFeedCaches();
      pending.complete();
      await tester.pumpAndSettle();
      expect(posts.postFor(42), isNull);
      expect(find.text('登录状态已变化，请重新打开文章'), findsOneWidget);
      expect(find.text('文章已更新'), findsNothing);
    });

    testWidgets('详情加载中切换会话，迟到的旧正文不能打开编辑器', (tester) async {
      final pending = Completer<void>();
      final auth = await openEditor(tester, (options, handler) async {
        await pending.future;
        handler.resolve(
            Response(requestOptions: options, statusCode: 200, data: detail));
      });
      expect(find.text('正在读取文章…'), findsOneWidget);
      auth.changeSession();
      pending.complete();
      await tester.pumpAndSettle();
      expect(find.text('登录状态已变化，请重新打开文章'), findsOneWidget);
      expect(find.byType(ArticleEditorScreen), findsNothing);
    });

    for (final (name, response, message) in [
      ('空数据', <String, dynamic>{}, '文章不存在或已删除'),
      (
        '权限不足',
        {
          ...detail,
          'viewer_permissions': {'can_edit': false}
        },
        '当前账号不能编辑这篇文章'
      ),
      (
        '未来版本',
        {
          ...detail,
          'content_blocks': {'version': 2, 'blocks': []}
        },
        '暂不支持编辑'
      ),
      (
        '未知内容块',
        {
          ...detail,
          'content_blocks': {
            'version': 1,
            'blocks': [
              {'id': 'p', 'type': 'paragraph', 'text': '已知段落'},
              {'id': 'x', 'type': 'future'},
            ]
          }
        },
        '暂不支持编辑'
      ),
    ]) {
      testWidgets('$name 阻止写入', (tester) async {
        await openEditor(tester, (options, handler) {
          handler.resolve(Response(
              requestOptions: options, statusCode: 200, data: response));
        });
        await tester.pumpAndSettle();
        expect(find.text(message), findsOneWidget);
        expect(find.byType(ArticleEditorScreen), findsNothing);
      });
    }
  });

  testWidgets('P0-01 UI 回归: 草稿箱已满时点击返回并选择“保存草稿”，编辑页不得关闭且输入保留',
      (tester) async {
    // 预填 10 条已满草稿
    for (var i = 0; i < ArticleDraftStore.maxDrafts; i++) {
      await ArticleDraftStore.upsert(
        99,
        ArticleDraftEntry(
          id: 'd_ui_full_$i',
          title: '已有草稿 $i',
          postType: 'campus_life',
          blocks: const [
            ArticleDraftBlock(
              id: 'p1',
              type: ArticleBlockType.paragraph,
              text: '旧内容',
            ),
          ],
          assetPaths: const {},
          updatedAt: DateTime(2026, 12, 1 + i),
        ),
      );
    }

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<AuthProvider>.value(
            value: _StubAuthProvider(uid: 99),
          ),
          ChangeNotifierProvider<PostProvider>.value(
            value: _StubPostProvider(),
          ),
          Provider<WaterSectionProvider?>.value(value: null),
        ],
        child: MaterialApp(
          home: Builder(
            builder: (ctx) => Scaffold(
              body: Center(
                child: ElevatedButton(
                  onPressed: () => Navigator.of(ctx).push(
                    MaterialPageRoute<void>(
                      builder: (_) => const ArticleEditorScreen(),
                    ),
                  ),
                  child: const Text('打开文章编辑器'),
                ),
              ),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('打开文章编辑器'));
    await tester.pumpAndSettle();
    expect(find.byType(ArticleEditorScreen), findsOneWidget);

    // 输入第 11 篇文章标题
    await tester.enterText(
      find.byKey(const ValueKey('article-title-input')),
      '第十一篇不能丢失的文章',
    );
    await tester.pump();

    // 点击返回 -> 弹出保存确认框 -> 点击“保存草稿”
    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();
    expect(find.text('是否保存草稿？'), findsOneWidget);

    await tester.tap(find.text('保存草稿'));
    await tester.pumpAndSettle();

    // 保存失败（草稿箱已满）时编辑器必须保持打开，且标题内容完好无损。
    expect(find.byType(ArticleEditorScreen), findsOneWidget);
    expect(find.text('第十一篇不能丢失的文章'), findsOneWidget);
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
