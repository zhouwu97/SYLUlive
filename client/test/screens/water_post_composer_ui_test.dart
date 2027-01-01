import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show MethodChannel;
import 'package:photo_manager/photo_manager.dart' show PermissionState;
import 'package:flutter_test/flutter_test.dart';
import 'package:dio/dio.dart';
import 'package:provider/provider.dart';
import 'package:shenliyuan/models/post.dart';
import 'package:shenliyuan/features/agent/agent_photo_picker.dart';
import 'package:shenliyuan/models/publish_image_item.dart';
import 'package:shenliyuan/models/user.dart';
import 'package:shenliyuan/models/topic.dart';
import 'package:shenliyuan/platform/contracts/preferences_store.dart';
import 'package:shenliyuan/providers/auth_provider.dart';
import 'package:shenliyuan/providers/post_provider.dart';
import 'package:shenliyuan/services/publish_session_scope.dart';
import 'package:shenliyuan/providers/water_section_provider.dart';
import 'package:shenliyuan/screens/publish/water_post_composer.dart';
import 'package:shenliyuan/screens/publish/create_post_screen.dart';
import 'package:shenliyuan/screens/publish/widgets/publish_image_grid.dart';
import 'package:shenliyuan/services/post_draft_service.dart';
import 'package:image_picker_platform_interface/image_picker_platform_interface.dart';

import '../helpers/load_test_fonts.dart';
import 'package:shenliyuan/theme/app_icons.dart';

class FakeAuthProvider extends Fake
    with ChangeNotifier
    implements AuthProvider {
  FakeAuthProvider({this.userId = 1, this.sessionEpoch = 1});

  int? userId;
  int sessionEpoch;

  @override
  Dio get dio => Dio();

  @override
  User? get user => userId == null
      ? null
      : User(
          id: userId!,
          studentId: '123456',
          nickname: '测试用户',
          avatar: '',
          createdAt: DateTime(2026, 1, 1),
        );

  @override
  int get accountSessionEpoch => sessionEpoch;

  void switchAccount(int? id) {
    userId = id;
    sessionEpoch++;
    notifyListeners();
  }
}

class _MultiPicker extends ImagePickerPlatform {
  _MultiPicker(this.files, {this.onPick});
  final List<XFile> files;
  final void Function()? onPick;
  int? limit;
  @override
  Future<List<XFile>> getMultiImageWithOptions({
    MultiImagePickerOptions options = const MultiImagePickerOptions(),
  }) async {
    limit = options.limit;
    onPick?.call();
    return files;
  }
}

class FakePostProvider extends Fake
    with ChangeNotifier
    implements PostProvider {
  int createPostCalls = 0;
  int updatePostCalls = 0;
  int uploadCalls = 0;
  List<int>? lastFileIds;
  String? lastContent;
  String? lastTitle;
  List<TopicSelection>? lastTopics;
  Completer<CreatePostResult>? createPostCompleter;
  PublishSessionScope? lastSession;
  Completer<UploadImageResult>? uploadCompleter;
  UploadImageResult uploadResult = const UploadImageResult.success(1);
  final uploadTokens = <CancelToken>[];

  @override
  Post? postFor(int postId) => null;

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
    createPostCalls++;
    lastFileIds = fileIds;
    lastContent = content;
    lastTitle = title;
    lastTopics = topics;
    final completer = createPostCompleter;
    if (completer != null) return completer.future;
    return const CreatePostResult(success: true);
  }

  @override
  Future<CreatePostResult> updatePost({
    required int postId,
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
    bool sendTeamFields = false,
    bool sendWaterTagField = false,
    List<TopicSelection>? topics,
    String? contentKind,
    String? contentBlocksJson,
    int? expectedRevision,
    PublishSessionScope? session,
  }) async {
    updatePostCalls++;
    lastContent = content;
    lastTitle = title;
    lastTopics = topics;
    return const CreatePostResult(success: true);
  }

  @override
  Future<UploadImageResult> uploadImage(XFile file,
      {void Function(int sent, int total)? onProgress,
      PublishSessionScope? session,
      CancelToken? cancelToken}) async {
    uploadCalls++;
    lastSession = session;
    if (cancelToken != null) uploadTokens.add(cancelToken);
    if (uploadCompleter != null) return uploadCompleter!.future;
    return uploadResult;
  }
}

Widget buildComposerTestApp(
  FakePostProvider postProvider, {
  FakeAuthProvider? authProvider,
  Post? editingPost,
}) {
  final auth = authProvider ?? FakeAuthProvider();
  return MultiProvider(
    providers: [
      ChangeNotifierProvider<AuthProvider>(
        create: (_) => auth,
      ),
      ChangeNotifierProvider<PostProvider>.value(
        value: postProvider,
      ),
      ChangeNotifierProvider<WaterSectionProvider>(
        create: (_) => WaterSectionProvider(null),
      ),
    ],
    child: MaterialApp(
      theme: ThemeData(
        useMaterial3: true,
        fontFamily: 'NotoSansCJKsc',
      ),
      home: WaterPostComposer(editingPost: editingPost),
    ),
  );
}

Widget buildComposerNavigationTestApp(
  FakePostProvider postProvider, {
  FakeAuthProvider? authProvider,
}) {
  final auth = authProvider ?? FakeAuthProvider();
  return MultiProvider(
    providers: [
      ChangeNotifierProvider<AuthProvider>(create: (_) => auth),
      ChangeNotifierProvider<PostProvider>.value(value: postProvider),
      ChangeNotifierProvider<WaterSectionProvider>(
        create: (_) => WaterSectionProvider(null),
      ),
    ],
    child: MaterialApp(
      home: Builder(
        builder: (context) => Scaffold(
          body: Center(
            child: ElevatedButton(
              onPressed: () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => const CreatePostScreen(boardId: 1),
                ),
              ),
              child: const Text('打开发布页'),
            ),
          ),
        ),
      ),
    ),
  );
}

void main() {
  setUpAll(loadTestFonts);
  setUp(() {
    AppPreferencesStore.setMockInitialValues({});
  });

  for (final failed in [false, true]) {
    testWidgets('${failed ? '上传失败' : '上传成功'}后移除图片，发布不再引用也不重传', (tester) async {
      final provider = FakePostProvider()
        ..uploadResult = failed
            ? const UploadImageResult.failure(message: '网络失败')
            : const UploadImageResult.success(1);
      await tester.pumpWidget(buildComposerTestApp(provider));
      await tester.pumpAndSettle();
      final dynamic state = tester.state(find.byType(WaterPostComposer));
      state.onImageAdded(XFile('/tmp/removable.jpg'));
      await tester.pumpAndSettle();
      expect(find.byTooltip('切换发帖模式'), findsNothing);
      final id = tester
          .widget<PublishImageGrid>(find.byType(PublishImageGrid))
          .images
          .single
          .id;
      final remove = find.byKey(ValueKey('publish-image-remove-$id'));
      await tester.ensureVisible(remove);
      await tester.tap(remove);
      await tester.pumpAndSettle();
      expect(find.byType(PublishImageGrid), findsNothing);
      expect(find.byTooltip('切换发帖模式'), findsOneWidget);
      await tester.enterText(find.byType(TextFormField).last, '只发文字');
      await tester.tap(find.text('发布'));
      await tester.pumpAndSettle();
      expect(provider.createPostCalls, 1);
      expect(provider.lastFileIds, isNull);
      expect(provider.uploadCalls, 1);
    });
  }

  testWidgets('发布仍等待上传时可以取消单图，不再等待旧请求或引用已删图片', (tester) async {
    final pending = Completer<UploadImageResult>();
    final provider = FakePostProvider()..uploadCompleter = pending;
    await tester.pumpWidget(buildComposerTestApp(provider));
    await tester.pumpAndSettle();
    final dynamic state = tester.state(find.byType(WaterPostComposer));
    state.onImageAdded(XFile('/tmp/uploading.jpg'));
    await tester.pump();
    final id = tester
        .widget<PublishImageGrid>(find.byType(PublishImageGrid))
        .images
        .single
        .id;
    await tester.enterText(find.byType(TextFormField).last, '取消图片后继续发布');
    await tester.tap(find.text('发布'));
    await tester.pump();
    expect(provider.createPostCalls, 0);
    final remove = find.byKey(ValueKey('publish-image-remove-$id'));
    expect(tester.widget<IconButton>(remove).onPressed, isNotNull);
    await tester.ensureVisible(remove);
    await tester.tap(remove);
    await tester.pumpAndSettle();
    expect(provider.uploadTokens.single.isCancelled, isTrue);
    expect(provider.createPostCalls, 1);
    expect(provider.lastFileIds, isNull);
    pending.complete(const UploadImageResult.success(99));
    await tester.pumpAndSettle();
    expect(provider.createPostCalls, 1);
    expect(provider.lastFileIds, isNull);
  });

  testWidgets('帖子写入HTTP已经开始时明确禁用移除，已发送附件不假装取消', (tester) async {
    final pending = Completer<CreatePostResult>();
    final provider = FakePostProvider()..createPostCompleter = pending;
    await tester.pumpWidget(buildComposerTestApp(provider));
    await tester.pumpAndSettle();
    final dynamic state = tester.state(find.byType(WaterPostComposer));
    state.onImageAdded(XFile('/tmp/uploaded.jpg'));
    await tester.pumpAndSettle();
    final id = tester
        .widget<PublishImageGrid>(find.byType(PublishImageGrid))
        .images
        .single
        .id;
    await tester.enterText(find.byType(TextFormField).last, '正在发帖');
    await tester.tap(find.text('发布'));
    await tester.pump();
    expect(provider.createPostCalls, 1);
    final button = tester
        .widget<IconButton>(find.byKey(ValueKey('publish-image-remove-$id')));
    expect(button.onPressed, isNull);
    expect(button.tooltip, contains('正在发布'));
    expect(provider.lastFileIds, [1]);
    pending.complete(
        const CreatePostResult(success: false, errorMessage: '服务器暂不可用'));
    await tester.pumpAndSettle();
    expect(
        tester
            .widget<IconButton>(
                find.byKey(ValueKey('publish-image-remove-$id')))
            .onPressed,
        isNotNull,
        reason: '发布失败后恢复取消入口');
  });

  testWidgets('选择图片立即预上传，发布复用文件且最多九张', (tester) async {
    final provider = FakePostProvider();
    await tester.pumpWidget(buildComposerTestApp(provider));
    await tester.pumpAndSettle();
    final dynamic state = tester.state(find.byType(WaterPostComposer));
    for (var i = 0; i < 10; i++) {
      state.onImageAdded(XFile('/tmp/selected-$i.jpg'));
    }
    await tester.pumpAndSettle();
    expect(provider.uploadCalls, 9);
    expect(provider.createPostCalls, 0);
    await tester.enterText(find.byType(TextFormField).last, '多图发布');
    await tester.tap(find.text('发布'));
    await tester.pumpAndSettle();
    expect(provider.uploadCalls, 9);
    expect(provider.lastFileIds, hasLength(9));
  });

  testWidgets('普通内容和文章点插图后才打开内置相册，拒绝权限可退出或改用系统相册', (tester) async {
    const channel = MethodChannel('com.fluttercandies/photo_manager');
    final messenger = tester.binding.defaultBinaryMessenger;
    var requests = 0;
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'requestPermissionExtend') requests++;
      return PermissionState.denied.index;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    final provider = FakePostProvider();
    await tester.pumpWidget(buildComposerTestApp(provider));
    await tester.pumpAndSettle();
    for (final limit in [9, 20]) {
      if (limit == 20) {
        await tester.tap(find.text('内容'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('文章'));
        await tester.pumpAndSettle();
        expect(tester.widget<Scaffold>(find.byType(Scaffold)).backgroundColor,
            Colors.white);
      }
      expect(find.byType(AgentPhotoPicker), findsNothing);
      expect(requests, limit == 9 ? 0 : 1);
      await tester.tap(find.byTooltip('插入图片'));
      await tester.pumpAndSettle();
      expect(
          tester.widget<AgentPhotoPicker>(find.byType(AgentPhotoPicker)).limit,
          limit);
      expect(requests, limit == 9 ? 1 : 2);
      expect(find.text('去设置开启'), findsOneWidget);
      expect(find.text('用系统相册选择'), findsOneWidget);
      Navigator.of(tester.element(find.byType(AgentPhotoPicker))).pop();
      await tester.pumpAndSettle();
      expect(provider.uploadCalls, 0);
    }
  });

  testWidgets('相册支持多选，剩一格时忽略超选并接受大于10MB的可处理图片', (tester) async {
    final original = ImagePickerPlatform.instance;
    addTearDown(() => ImagePickerPlatform.instance = original);
    final picker = _MultiPicker([
      XFile.fromData(Uint8List(11 * 1024 * 1024), name: 'large.jpg'),
      XFile.fromData(Uint8List(1), name: 'extra.jpg'),
    ]);
    ImagePickerPlatform.instance = picker;
    final provider = FakePostProvider();
    await tester.pumpWidget(buildComposerTestApp(provider));
    await tester.pumpAndSettle();
    final dynamic state = tester.state(find.byType(WaterPostComposer));
    for (var i = 0; i < 8; i++) {
      state.onImageAdded(XFile('/tmp/photo-$i.jpg'));
    }
    await tester.pumpAndSettle();
    await state.pickImage(ImageSource.gallery);
    await tester.pumpAndSettle();
    expect(picker.limit, 2);
    expect(provider.uploadCalls, 9);
    expect(find.text('图片大小不能超过 10MB'), findsNothing);
  });

  testWidgets('相册返回前切换账号，不把旧选择上传给新账号', (tester) async {
    final original = ImagePickerPlatform.instance;
    addTearDown(() => ImagePickerPlatform.instance = original);
    final auth = FakeAuthProvider();
    ImagePickerPlatform.instance = _MultiPicker([
      XFile.fromData(Uint8List(1), name: 'photo.jpg'),
    ], onPick: () => auth.switchAccount(2));
    final provider = FakePostProvider();
    await tester.pumpWidget(buildComposerTestApp(provider, authProvider: auth));
    await tester.pumpAndSettle();
    final dynamic state = tester.state(find.byType(WaterPostComposer));
    await state.pickImage(ImageSource.gallery);
    await tester.pumpAndSettle();
    expect(provider.uploadCalls, 0);
    expect(find.text('登录状态已变化，请重新选择图片'), findsOneWidget);
  });

  testWidgets('成功发布后下一次打开发布页不恢复已发布草稿', (WidgetTester tester) async {
    final postProvider = FakePostProvider();

    await tester.pumpWidget(buildComposerNavigationTestApp(postProvider));
    await tester.tap(find.text('打开发布页'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextFormField).last, '这条内容已经发布');
    await tester.tap(find.text('发布'));
    await tester.pumpAndSettle();
    await tester.runAsync(() async {
      await Future<void>.delayed(Duration.zero);
    });

    expect(find.byType(WaterPostComposer), findsNothing);
    expect(await PostDraftService().load(), isNull);
  });

  testWidgets('发布请求完成前切换账号不会执行旧账号成功回调', (WidgetTester tester) async {
    await tester.binding.setSurfaceSize(const Size(800, 1000));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final auth = FakeAuthProvider();
    final postProvider = FakePostProvider();
    final createCompleter = Completer<CreatePostResult>();
    postProvider.createPostCompleter = createCompleter;

    await tester.pumpWidget(
      buildComposerNavigationTestApp(
        postProvider,
        authProvider: auth,
      ),
    );
    await tester.tap(find.text('打开发布页'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextFormField).last, '账号 A 准备发布的内容');
    await tester.tap(find.text('发布'));
    await tester.pump();
    expect(postProvider.createPostCalls, 1);

    auth.switchAccount(2);
    createCompleter.complete(const CreatePostResult(success: true));
    await tester.pumpAndSettle();

    expect(find.byType(WaterPostComposer), findsOneWidget);
    expect(find.text('登录状态已变化，本次发布已取消，请重新确认'), findsOneWidget);
  });

  testWidgets('未发布返回后仍恢复草稿', (WidgetTester tester) async {
    final postProvider = FakePostProvider();

    await tester.pumpWidget(buildComposerNavigationTestApp(postProvider));
    await tester.tap(find.text('打开发布页'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextFormField).last, '暂未发布的草稿');
    tester.state<NavigatorState>(find.byType(Navigator).first).pop();
    await tester.pumpAndSettle();
    await tester.runAsync(() async {
      await Future<void>.delayed(const Duration(milliseconds: 200));
    });

    await tester.tap(find.text('打开发布页'));
    await tester.pumpAndSettle();
    final contentEditable =
        tester.widget<EditableText>(find.byType(EditableText).last);
    expect(contentEditable.controller.text, '暂未发布的草稿');
  });

  testWidgets('WaterPostComposer renders compact publishing layout',
      (WidgetTester tester) async {
    final postProvider = FakePostProvider();

    await tester.pumpWidget(buildComposerTestApp(postProvider));
    await tester.pumpAndSettle();

    expect(find.text('内容'), findsOneWidget);
    expect(find.byTooltip('切换发帖模式'), findsOneWidget);
    expect(find.text('切换到文章'), findsNothing);
    expect(find.bySemanticsLabel('发布到校园生活'), findsOneWidget);
    expect(find.text('校园生活'), findsOneWidget);
    expect(find.text('有什么想说的？'), findsOneWidget);
    expect(find.byType(TextFormField), findsOneWidget, reason: '帖子没有标题');
    expect(find.text('添加话题'), findsNothing);
    expect(find.text('地点'), findsNothing);
    expect(find.text('发布'), findsOneWidget);
    expect(find.byIcon(AppIcons.plusCircle), findsNothing);
  });

  testWidgets('首页写帖子进入后，点顶部内容切文章，清空后能原路切回', (tester) async {
    await tester.pumpWidget(buildComposerNavigationTestApp(FakePostProvider()));
    await tester.tap(find.text('打开发布页'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('内容'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('文章'));
    await tester.pumpAndSettle();
    final title = find.byKey(const ValueKey('article-title-input'));
    expect(title, findsOneWidget);
    expect(find.text('切回普通内容'), findsNothing);
    await tester.enterText(title, '校园一角');
    await tester.pump();
    expect(find.byTooltip('切换发帖模式'), findsNothing);
    await tester.enterText(title, '');
    await tester.pump();
    await tester.tap(find.text('文章'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('内容'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextFormField), '已有文字');
    await tester.pump();
    expect(find.byTooltip('切换发帖模式'), findsNothing);
    await tester.enterText(find.byType(TextFormField), '');
    await tester.pump();
    expect(find.byTooltip('切换发帖模式'), findsOneWidget);
    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();
    expect(find.text('打开发布页'), findsOneWidget);
  });

  testWidgets('小屏大字体下可切换文章并在标题光标处插入表情', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 700);
    tester.platformDispatcher.textScaleFactorTestValue = 1.5;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await tester.pumpWidget(buildComposerTestApp(FakePostProvider()));
    await tester.pumpAndSettle();
    await tester.tap(find.text('内容'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('文章'));
    await tester.pumpAndSettle();
    final title = find.byKey(const ValueKey('article-title-input'));
    await tester.enterText(title, '春天');
    tester.widget<TextField>(title).controller!.selection =
        const TextSelection.collapsed(offset: 1);
    await tester.tap(find.byTooltip('插入表情'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('😀'));
    await tester.pumpAndSettle();
    expect(find.text('春😀天'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('普通内容用表情和撤销重做，切换后可打开文章草稿箱', (tester) async {
    await tester.pumpWidget(buildComposerTestApp(FakePostProvider()));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('插入表情'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('😀'));
    await tester.pumpAndSettle();
    await tester.pump(const Duration(milliseconds: 600));
    expect(find.text('😀'), findsOneWidget);
    await tester.tap(find.byTooltip('撤销'));
    await tester.pumpAndSettle();
    expect(find.text('😀'), findsNothing);
    await tester.tap(find.byTooltip('重做'));
    await tester.pumpAndSettle();
    expect(find.text('😀'), findsOneWidget);
    await tester.enterText(find.byType(TextFormField), '');
    await tester.pump();
    await tester.tap(find.text('草稿'));
    await tester.pumpAndSettle();
    expect(find.text('暂无文章草稿'), findsOneWidget);
  });

  testWidgets('content publishes without a title',
      (WidgetTester tester) async {
    final postProvider = FakePostProvider();

    await tester.pumpWidget(buildComposerTestApp(postProvider));
    await tester.pumpAndSettle();

    await tester.enterText(
      find.byType(TextFormField).last,
      '今天食堂二楼的窗口很好吃',
    );
    await tester.tap(find.text('发布'));
    await tester.pumpAndSettle();

    expect(postProvider.createPostCalls, 1, reason: '有正文即可发布');
  });

  testWidgets('missing content shows validation message',
      (WidgetTester tester) async {
    final postProvider = FakePostProvider();

    await tester.pumpWidget(buildComposerTestApp(postProvider));
    await tester.pumpAndSettle();

    await tester.tap(find.text('发布'));
    await tester.pump();

    expect(find.text('写点内容再发布吧'), findsOneWidget);
    expect(postProvider.createPostCalls, 0);
  });

  testWidgets('typing content updates limited character counter',
      (WidgetTester tester) async {
    final postProvider = FakePostProvider();

    await tester.pumpWidget(buildComposerTestApp(postProvider));
    await tester.pumpAndSettle();

    await tester.enterText(
      find.byType(TextFormField).last,
      '今天食堂二楼的窗口很好吃',
    );
    await tester.pump();

    expect(find.text('12/2000  ·  0/9 图'), findsOneWidget);
    expect(find.byTooltip('切换发帖模式'), findsNothing);
  });

  testWidgets('content input enforces 2000 character limit',
      (WidgetTester tester) async {
    final postProvider = FakePostProvider();
    final longContent = List.filled(2001, 'a').join();

    await tester.pumpWidget(buildComposerTestApp(postProvider));
    await tester.pumpAndSettle();

    await tester.enterText(find.byType(TextFormField).last, longContent);
    await tester.pump();

    expect(find.text('2000/2000  ·  0/9 图'), findsOneWidget);

    await tester.tap(find.text('发布'));
    await tester.pumpAndSettle();

    expect(postProvider.createPostCalls, 1);
    expect(postProvider.lastContent?.length, 2000);
  });

  testWidgets('publishing does not submit topics_json',
      (WidgetTester tester) async {
    final postProvider = FakePostProvider();

    await tester.pumpWidget(buildComposerTestApp(postProvider));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextFormField).last, '不再提交话题的内容');
    await tester.tap(find.text('发布'));
    await tester.pumpAndSettle();

    expect(postProvider.createPostCalls, 1);
    expect(postProvider.lastTopics, isNull);
  });

  testWidgets(
      'editing an old post preserves its topics by omitting topics_json',
      (WidgetTester tester) async {
    final postProvider = FakePostProvider();
    final oldPost = Post(
      id: 42,
      content: '历史帖子内容',
      boardId: 1,
      authorId: 1,
      topics: const [Topic(id: 7, name: '历史话题')],
      createdAt: DateTime(2026, 1, 1),
    );

    await tester.pumpWidget(
      buildComposerTestApp(postProvider, editingPost: oldPost),
    );
    await tester.pumpAndSettle();
    expect(find.byTooltip('切换发帖模式'), findsNothing);
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();

    expect(postProvider.updatePostCalls, 1);
    expect(postProvider.lastTopics, isNull);
  });
}
