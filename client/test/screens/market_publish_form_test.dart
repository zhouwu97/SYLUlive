import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shenliyuan/models/post.dart';
import 'package:shenliyuan/models/publish_image_item.dart';
import 'package:shenliyuan/models/user.dart';
import 'package:shenliyuan/models/topic.dart';
import 'package:shenliyuan/providers/auth_provider.dart';
import 'package:shenliyuan/providers/post_provider.dart';
import 'package:shenliyuan/services/publish_session_scope.dart';
import 'package:shenliyuan/providers/theme_provider.dart';
import 'package:shenliyuan/screens/publish/market_publish_form.dart';
import 'package:shenliyuan/screens/publish/widgets/publish_image_grid.dart';
import 'package:image_picker/image_picker.dart';

class _FakeAuthProvider extends Fake
    with ChangeNotifier
    implements AuthProvider {
  _FakeAuthProvider({User? user, this.accountSessionEpoch = 3})
      : currentUser = user ?? _verifiedUser(1);

  static User _verifiedUser(int id) => User(
        id: id,
        studentId: '123456',
        nickname: '测试用户',
        avatar: '',
        createdAt: DateTime(2026, 1, 1),
        academicConfigured: true,
      );

  User? currentUser;
  Future<void> Function()? onRefresh;

  @override
  Future<void> refreshUser() async {
    await onRefresh?.call();
  }

  /// 模拟切换账号：新用户 + 新的会话代次。
  void switchAccount({int id = 2}) {
    currentUser = _verifiedUser(id);
    accountSessionEpoch++;
    notifyListeners();
  }

  @override
  User? get user => currentUser;

  @override
  int accountSessionEpoch;
}

class _FakePostProvider extends Fake
    with ChangeNotifier
    implements PostProvider {
  int createPostCalls = 0;
  int updatePostCalls = 0;
  String? lastContent;
  String? lastContactType;
  String? lastContact;
  List<int>? lastFileIds;
  List<String>? lastMarketTags;
  int? lastMarketDurationHours;
  PublishSessionScope? lastSession;
  void Function()? onUpload;
  Duration uploadDelay = Duration.zero;
  Completer<UploadImageResult>? uploadCompleter;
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
    int? marketDurationHours,
    ({DateTime at, String place, String area})? lostFound,
    int? teamNeededCount,
    List<String>? teamRoles,
    DateTime? teamDeadline,
    List<TopicSelection>? topics,
    PublishSessionScope? session,
  }) async {
    createPostCalls++;
    lastSession = session;
    lastContent = content;
    lastContactType = contactType;
    lastContact = contact;
    lastFileIds = fileIds;
    lastMarketTags = marketTags;
    lastMarketDurationHours = marketDurationHours;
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
    ({DateTime at, String place, String area})? lostFound,
    int? teamNeededCount,
    List<String>? teamRoles,
    DateTime? teamDeadline,
    bool sendTeamFields = false,
    bool sendWaterTagField = false,
    List<TopicSelection>? topics,
    PublishSessionScope? session,
  }) async {
    updatePostCalls++;
    lastSession = session;
    lastContent = content;
    lastContactType = contactType;
    lastContact = contact;
    lastFileIds = fileIds;
    lastMarketTags = marketTags;
    return const CreatePostResult(success: true);
  }

  @override
  Future<UploadImageResult> uploadImage(XFile file,
      {void Function(int sent, int total)? onProgress,
      PublishSessionScope? session,
      CancelToken? cancelToken}) async {
    lastSession = session;
    if (cancelToken != null) uploadTokens.add(cancelToken);
    if (uploadCompleter != null) return uploadCompleter!.future;
    if (uploadDelay > Duration.zero) await Future<void>.delayed(uploadDelay);
    onUpload?.call();
    return const UploadImageResult.success(1);
  }
}

Widget _buildMarketForm({
  _FakePostProvider? postProvider,
  MarketPublishForm? form,
  AuthProvider? auth,
}) {
  return MultiProvider(
    providers: [
      ChangeNotifierProvider<AuthProvider>.value(
        value: auth ?? _FakeAuthProvider(),
      ),
      ChangeNotifierProvider<PostProvider>.value(
        value: postProvider ?? _FakePostProvider(),
      ),
      ChangeNotifierProvider<ThemeProvider>(
        create: (_) => ThemeProvider(loadOnStart: false),
      ),
    ],
    child: MaterialApp(
      theme: ThemeData(
        useMaterial3: true,
        fontFamily: 'NotoSansCJKsc',
      ),
      home: form ?? const MarketPublishForm(defaultPostType: 'sell'),
    ),
  );
}

void main() {
  Future<void> fillRequiredMarketFields(WidgetTester tester) async {
    await tester.enterText(find.byType(TextFormField).at(0), '出一台显示器');
    await tester.enterText(find.byType(TextFormField).at(1), '99');
    await tester.enterText(find.byType(TextFormField).at(2), '成色很好，无坏点');
  }

  Future<void> selectContactType(WidgetTester tester, String label) async {
    await tester
        .ensureVisible(find.byKey(const ValueKey('market-contact-type')));
    await tester.tap(find.byKey(const ValueKey('market-contact-type')));
    await tester.pumpAndSettle();
    await tester.tap(find.text(label).last);
    await tester.pumpAndSettle();
  }

  Future<void> addLocalImage(WidgetTester tester) async {
    final dynamic state = tester.state(find.byType(MarketPublishForm));
    state.onImageAdded(XFile('/tmp/market-publish-form-test.png'));
    await tester.pump();
  }

  testWidgets('等待发布时取消最后一张上传图，商品必填校验重新生效', (tester) async {
    final pending = Completer<UploadImageResult>();
    final provider = _FakePostProvider()..uploadCompleter = pending;
    await tester.pumpWidget(_buildMarketForm(postProvider: provider));
    await tester.pumpAndSettle();
    await fillRequiredMarketFields(tester);
    await addLocalImage(tester);
    final id = tester
        .widget<PublishImageGrid>(find.byType(PublishImageGrid))
        .images
        .single
        .id;
    await tester.tap(find.text('发布出售').last);
    await tester.pump();
    final remove = find.byKey(ValueKey('publish-image-remove-$id'));
    await tester.ensureVisible(remove);
    await tester.tap(remove);
    await tester.pumpAndSettle();
    expect(provider.uploadTokens.single.isCancelled, isTrue);
    expect(provider.createPostCalls, 0);
    expect(find.byKey(const ValueKey('market-image-required-error')),
        findsOneWidget);
    pending.complete(const UploadImageResult.success(99));
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 2));
    expect(provider.createPostCalls, 0);
  });

  testWidgets('发布商品时把点亮的描述选项作为 marketTags 提交', (tester) async {
    final postProvider = _FakePostProvider();

    await tester.pumpWidget(_buildMarketForm(postProvider: postProvider));
    await tester.pumpAndSettle();

    await tester.ensureVisible(find.text('自提'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('自提'));
    await tester.pumpAndSettle();

    await tester.enterText(find.byType(TextFormField).at(0), '出一台显示器');
    await tester.enterText(find.byType(TextFormField).at(1), '99');
    await tester.enterText(find.byType(TextFormField).at(2), '成色很好，无坏点');
    await addLocalImage(tester);
    await tester.tap(find.text('发布出售').last);
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 2));

    expect(postProvider.createPostCalls, 1);
    expect(postProvider.lastContent, '成色很好，无坏点');
    expect(postProvider.lastMarketTags, ['自提']);
  });

  testWidgets('选择微信并输入账号后提交结构化联系方式', (tester) async {
    final postProvider = _FakePostProvider();
    await tester.pumpWidget(_buildMarketForm(postProvider: postProvider));
    await tester.pumpAndSettle();

    await fillRequiredMarketFields(tester);
    await addLocalImage(tester);
    await selectContactType(tester, '微信');
    await tester.enterText(
      find.byKey(const ValueKey('market-contact-value')),
      'wx_123',
    );
    await tester.tap(find.text('发布出售').last);
    await tester.pumpAndSettle();

    expect(postProvider.createPostCalls, 1);
    expect(postProvider.lastContactType, 'wechat');
    expect(postProvider.lastContact, 'wx_123');
  });

  testWidgets('普通商品无图时阻止发布并显示图片必填提示', (tester) async {
    final postProvider = _FakePostProvider();
    await tester.pumpWidget(_buildMarketForm(postProvider: postProvider));
    await tester.pumpAndSettle();

    await fillRequiredMarketFields(tester);
    await tester.tap(find.text('发布出售').last);
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 2));

    expect(postProvider.createPostCalls, 0);
    expect(
      find.byKey(const ValueKey('market-image-required-error')),
      findsOneWidget,
    );
    expect(find.text('请至少上传 1 张商品图片'), findsOneWidget);
  });

  for (final (type, label) in [('lost', '发布失物'), ('found', '发布招领')]) {
    testWidgets('$label无图时提示物品图片必填', (tester) async {
      final postProvider = _FakePostProvider();
      await tester.pumpWidget(_buildMarketForm(
        postProvider: postProvider,
        form: MarketPublishForm(defaultPostType: type),
      ));
      await tester.pumpAndSettle();

      expect(find.text('物品图片（至少 1 张）'), findsOneWidget);
      await tester.tap(find.text(label).last);
      await tester.pumpAndSettle();
      await tester.pump(const Duration(seconds: 2));

      expect(postProvider.createPostCalls, 0);
      expect(find.text('请至少上传 1 张物品图片'), findsOneWidget);
    });
  }

  testWidgets('曝光帖子无图仍可提交', (tester) async {
    final postProvider = _FakePostProvider();
    await tester.pumpWidget(
      _buildMarketForm(
        postProvider: postProvider,
        form: const MarketPublishForm(defaultPostType: 'exposure'),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('证据图片（选填）'), findsOneWidget);
    await tester.enterText(
      find.byWidgetPredicate(
        (widget) => widget is TextField && widget.minLines == 4,
      ),
      '请核实这条曝光说明',
    );
    await tester.tap(find.text('提交曝光').last);
    await tester.pumpAndSettle();

    expect(postProvider.createPostCalls, 1);
    expect(postProvider.lastFileIds, isNull);
  });

  testWidgets('办事发布校验七天上限并提交实际时长', (tester) async {
    final posts = _FakePostProvider();
    await tester.pumpWidget(_buildMarketForm(
      postProvider: posts,
      form: const MarketPublishForm(defaultPostType: 'proxy'),
    ));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextFormField).at(0), '搬两箱书');
    await tester.enterText(find.byType(TextFormField).at(1), '15');
    final duration = find.byKey(const ValueKey('market-task-duration'));
    final description = find.byWidgetPredicate(
      (widget) => widget is TextField && widget.minLines == 4,
    );
    await tester.ensureVisible(description);
    await tester.enterText(description, '从宿舍搬到图书馆');
    await addLocalImage(tester);
    await tester.ensureVisible(duration);
    await tester.enterText(duration, '169');
    FocusManager.instance.primaryFocus?.unfocus();
    await tester.tap(find.text('发布办事').last);
    await tester.pumpAndSettle();
    expect(find.text('请输入 1 至 168 小时'), findsOneWidget);
    expect(posts.createPostCalls, 0);
    await tester.enterText(duration, '36');
    await tester.pumpAndSettle();
    expect(find.text('请输入 1 至 168 小时'), findsNothing);
    FocusManager.instance.primaryFocus?.unfocus();
    await tester.tap(find.text('发布办事').last);
    await tester.pumpAndSettle();
    expect(posts.createPostCalls, 1);
    expect(posts.lastMarketDurationHours, 36);
  });

  testWidgets('输入账号但未选择类型时阻止提交', (tester) async {
    final postProvider = _FakePostProvider();
    await tester.pumpWidget(_buildMarketForm(postProvider: postProvider));
    await tester.pumpAndSettle();

    await fillRequiredMarketFields(tester);
    await tester.ensureVisible(
      find.byKey(const ValueKey('market-contact-value')),
    );
    await tester.enterText(
      find.byKey(const ValueKey('market-contact-value')),
      'wx_123',
    );
    await tester.tap(find.text('发布出售').last);
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 2));

    expect(postProvider.createPostCalls, 0);
    expect(find.text('请选择联系方式类型'), findsOneWidget);
  });

  testWidgets('选择类型但未输入账号时阻止提交', (tester) async {
    final postProvider = _FakePostProvider();
    await tester.pumpWidget(_buildMarketForm(postProvider: postProvider));
    await tester.pumpAndSettle();

    await fillRequiredMarketFields(tester);
    await selectContactType(tester, '微信');
    await tester.tap(find.text('发布出售').last);
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 2));

    expect(postProvider.createPostCalls, 0);
    expect(find.text('请输入微信号'), findsWidgets);
  });

  testWidgets('编辑商品时回填已选择的描述选项', (tester) async {
    final post = Post(
      id: 1,
      title: '显示器',
      content: '成色很好',
      boardId: 2,
      authorId: 1,
      postType: 'sell',
      price: 99,
      marketTags: const ['自提', '可小刀'],
      createdAt: DateTime(2026, 7, 3),
    );

    await tester.pumpWidget(
      _buildMarketForm(form: MarketPublishForm(editingPost: post)),
    );
    await tester.pumpAndSettle();

    expect(tester.widget<Text>(find.text('自提')).style?.color,
        const Color(0xFFFF7A45));
    expect(tester.widget<Text>(find.text('可小刀')).style?.color,
        const Color(0xFFFF7A45));
    expect(tester.widget<Text>(find.text('急出')).style?.color,
        const Color(0xFF747B82));
  });

  testWidgets('编辑商品时回填联系方式类型和账号', (tester) async {
    final post = Post(
      id: 2,
      title: '显示器',
      content: '成色很好',
      boardId: 2,
      authorId: 1,
      postType: 'sell',
      price: 99,
      contactType: 'wechat',
      contact: 'wx_123',
      createdAt: DateTime(2026, 7, 3),
    );

    await tester.pumpWidget(
      _buildMarketForm(form: MarketPublishForm(editingPost: post)),
    );
    await tester.pumpAndSettle();

    final selector = tester.widget<DropdownButtonFormField<String>>(
      find.byKey(const ValueKey('market-contact-type')),
    );
    final input = tester.widget<TextFormField>(
      find.byKey(const ValueKey('market-contact-value')),
    );
    expect(selector.initialValue, 'wechat');
    expect(input.controller?.text, 'wx_123');
  });

  testWidgets('只修改联系方式类型也会触发草稿保护', (tester) async {
    final post = Post(
      id: 3,
      title: '显示器',
      content: '成色很好',
      boardId: 2,
      authorId: 1,
      postType: 'sell',
      price: 99,
      contactType: 'wechat',
      contact: '123456789',
      createdAt: DateTime(2026, 7, 3),
    );

    await tester.pumpWidget(
      _buildMarketForm(form: MarketPublishForm(editingPost: post)),
    );
    await tester.pumpAndSettle();
    await selectContactType(tester, 'QQ');
    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();

    expect(find.text('放弃编辑？'), findsOneWidget);
  });

  testWidgets('编辑商品保留已有图片时可以保存', (tester) async {
    final postProvider = _FakePostProvider();
    final post = Post(
      id: 4,
      title: '显示器',
      content: '成色很好',
      boardId: 2,
      authorId: 1,
      postType: 'sell',
      price: 99,
      images: [PostImage(id: 40, postId: 4, fileId: 400)],
      createdAt: DateTime(2026, 7, 3),
    );

    await tester.pumpWidget(
      _buildMarketForm(
        postProvider: postProvider,
        form: MarketPublishForm(editingPost: post),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('保存修改').last);
    await tester.pumpAndSettle();

    expect(postProvider.updatePostCalls, 1);
    expect(postProvider.lastFileIds, [400]);
  });

  testWidgets('编辑商品删除最后一张图片时阻止保存', (tester) async {
    final postProvider = _FakePostProvider();
    final post = Post(
      id: 5,
      title: '显示器',
      content: '成色很好',
      boardId: 2,
      authorId: 1,
      postType: 'sell',
      price: 99,
      images: [PostImage(id: 50, postId: 5, fileId: 500)],
      createdAt: DateTime(2026, 7, 3),
    );

    await tester.pumpWidget(
      _buildMarketForm(
        postProvider: postProvider,
        form: MarketPublishForm(editingPost: post),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byIcon(Icons.close));
    await tester.pump();
    await tester.tap(find.text('保存修改').last);
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 2));

    expect(postProvider.updatePostCalls, 0);
    expect(
      find.byKey(const ValueKey('market-image-required-error')),
      findsOneWidget,
    );
  });
  testWidgets('提交时把发起账号的会话边界带给图片上传和写入', (tester) async {
    final auth = _FakeAuthProvider(accountSessionEpoch: 7);
    final postProvider = _FakePostProvider();
    await tester
        .pumpWidget(_buildMarketForm(postProvider: postProvider, auth: auth));
    await tester.pumpAndSettle();

    await fillRequiredMarketFields(tester);
    await addLocalImage(tester);
    await tester.tap(find.text('发布出售').last);
    await tester.pumpAndSettle();

    expect(postProvider.createPostCalls, 1);
    expect(postProvider.lastSession, isNotNull);
    expect(postProvider.lastSession!.accountId, 1);
    expect(postProvider.lastSession!.accountSessionEpoch, 7);
    // 拦截器靠这两个字段在发送前确认仍是发起操作的那个会话。
    expect(postProvider.lastSession!.requestExtra, <String, dynamic>{
      'expectedAuthUserId': 1,
      'expectedAuthSessionEpoch': 7,
    });
  });

  testWidgets('图片上传期间切换账号后，旧发布流程不再写入帖子', (tester) async {
    final auth = _FakeAuthProvider();
    final postProvider = _FakePostProvider()
      ..uploadDelay = const Duration(milliseconds: 40)
      ..onUpload = () => auth.switchAccount();
    await tester
        .pumpWidget(_buildMarketForm(postProvider: postProvider, auth: auth));
    await tester.pumpAndSettle();

    await fillRequiredMarketFields(tester);
    await addLocalImage(tester);
    await tester.tap(find.text('发布出售').last);
    await tester.pump(const Duration(milliseconds: 120));
    // 不能 pumpAndSettle：被中断的上传会把图片留在 uploading 态，
    // 网格里的进度指示器是无限动画，settle 永远等不到。
    await tester.pump();

    expect(auth.accountSessionEpoch, 4, reason: '夹具确实完成了切号');
    expect(postProvider.createPostCalls, 0);
    expect(postProvider.updatePostCalls, 0);

    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('发布进行中返回不会无声离开，需要明确取消', (tester) async {
    final postProvider = _FakePostProvider()
      ..uploadDelay = const Duration(seconds: 5);
    await tester.pumpWidget(_buildMarketForm(postProvider: postProvider));
    await tester.pumpAndSettle();

    await fillRequiredMarketFields(tester);
    await addLocalImage(tester);
    await tester.tap(find.text('发布出售').last);
    await tester.pump();

    await tester.tap(find.byType(BackButton));
    await tester.pump();
    await tester.pump();
    expect(find.text('取消本次发布？'), findsOneWidget);

    await tester.tap(find.text('继续发布'));
    await tester.pump();
    await tester.pump();
    expect(find.byType(MarketPublishForm), findsOneWidget);

    // 选择继续后原流程应当跑完，而不是被那次返回打断。
    await tester.pump(const Duration(seconds: 6));
    await tester.pumpAndSettle();
    expect(postProvider.createPostCalls, 1);
  });

  testWidgets('发布进行中确认取消后不再继续提交', (tester) async {
    final postProvider = _FakePostProvider()
      ..uploadDelay = const Duration(seconds: 5);
    await tester.pumpWidget(_buildMarketForm(postProvider: postProvider));
    await tester.pumpAndSettle();

    await fillRequiredMarketFields(tester);
    await addLocalImage(tester);
    await tester.tap(find.text('发布出售').last);
    await tester.pump();

    await tester.tap(find.byType(BackButton));
    await tester.pump();
    await tester.pump();
    await tester.tap(find.text('取消发布'));
    await tester.pump();
    await tester.pump(const Duration(seconds: 6));
    await tester.pumpAndSettle();

    expect(postProvider.createPostCalls, 0);
  });

  testWidgets('未完成学生认证时阻止发布，且不把缺认证说成毕业', (tester) async {
    final auth = _FakeAuthProvider(
      user: User(
        id: 1,
        studentId: '123456',
        nickname: '仅本机连接',
        avatar: '',
        createdAt: DateTime(2026, 1, 1),
        studentVerified: false,
        eduAuthorized: false,
        eduBound: false,
      ),
    );
    final postProvider = _FakePostProvider();
    await tester
        .pumpWidget(_buildMarketForm(postProvider: postProvider, auth: auth));
    await tester.pumpAndSettle();

    await fillRequiredMarketFields(tester);
    await addLocalImage(tester);
    await tester.tap(find.text('发布出售').last);
    await tester.pumpAndSettle();

    expect(postProvider.createPostCalls, 0);
    expect(postProvider.updatePostCalls, 0);
  });

  testWidgets('缓存未认证但服务端已核验时刷新资格后可发布', (tester) async {
    final auth = _FakeAuthProvider(user: User(
      id: 1, studentId: '', nickname: '旧缓存', avatar: '',
      createdAt: DateTime(2026, 1, 1),
    ));
    auth.onRefresh = () async {
      auth.currentUser = _FakeAuthProvider._verifiedUser(1);
    };
    final posts = _FakePostProvider();
    await tester.pumpWidget(_buildMarketForm(postProvider: posts, auth: auth));
    await tester.pumpAndSettle();
    await fillRequiredMarketFields(tester);
    await addLocalImage(tester);
    await tester.tap(find.text('发布出售').last);
    await tester.pumpAndSettle();
    expect(posts.createPostCalls, 1);
  });

  testWidgets('资格刷新期间切号不以新账号发布', (tester) async {
    final pending = Completer<void>();
    final auth = _FakeAuthProvider(user: User(
      id: 1, studentId: '', nickname: '旧缓存', avatar: '',
      createdAt: DateTime(2026, 1, 1),
    ))..onRefresh = () => pending.future;
    final posts = _FakePostProvider();
    await tester.pumpWidget(_buildMarketForm(postProvider: posts, auth: auth));
    await tester.pumpAndSettle();
    await fillRequiredMarketFields(tester);
    await addLocalImage(tester);
    await tester.tap(find.text('发布出售').last);
    await tester.pump();
    auth.switchAccount();
    pending.complete();
    await tester.pumpAndSettle();
    expect(posts.createPostCalls, 0);
  });

  testWidgets('资格刷新期间取消发布后迟到响应不能继续提交', (tester) async {
    final pending = Completer<void>();
    final auth = _FakeAuthProvider(user: User(
      id: 1, studentId: '', nickname: '旧缓存', avatar: '',
      createdAt: DateTime(2026, 1, 1),
    ));
    auth.onRefresh = () async {
      await pending.future;
      auth.currentUser = _FakeAuthProvider._verifiedUser(1);
    };
    final posts = _FakePostProvider();
    await tester.pumpWidget(_buildMarketForm(postProvider: posts, auth: auth));
    await tester.pumpAndSettle();
    await fillRequiredMarketFields(tester);
    await addLocalImage(tester);
    await tester.tap(find.text('发布出售').last);
    await tester.pump();
    await tester.tap(find.byType(BackButton));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.text('取消发布'));
    await tester.pump();
    pending.complete();
    await tester.pumpAndSettle();
    expect(posts.createPostCalls, 0);
  });
}
