import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter_cache_manager/flutter_cache_manager.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shenliyuan/widgets/settings/campus_segmented_control.dart';
import 'package:shenliyuan/providers/auth_provider.dart';
import 'package:shenliyuan/platform/contracts/preferences_store.dart';
import 'package:shenliyuan/providers/social_provider.dart';
import 'package:shenliyuan/providers/theme_provider.dart';
import 'package:shenliyuan/providers/water_section_provider.dart';
import 'package:shenliyuan/screens/user_home_screen.dart';
import 'package:shenliyuan/widgets/global_background_wrapper.dart';
import 'package:shenliyuan/widgets/community_post_card.dart';
import 'package:shenliyuan/theme/app_icons.dart';

class _ProfileRouteAdapter implements HttpClientAdapter {
  final requestedPaths = <String>[];
  final requests = <RequestOptions>[];
  final Map<String, dynamic>? profileResponse;
  final Completer<void>? marketGate;
  final List<Map<String, dynamic>> postsResponse;

  _ProfileRouteAdapter({
    this.profileResponse,
    this.marketGate,
    this.postsResponse = const [],
  });

  @override
  void close({bool force = false}) {}

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<List<int>>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    final route = options.uri.path;
    requestedPaths.add(route);
    requests.add(options);
    if (route == '/user/2/market-posts' && marketGate != null) {
      await marketGate!.future;
    }
    final statusCode = route == '/user/2' ||
            route == '/user/2/posts' ||
            route == '/user/2/market-posts' ||
            route == '/user/profile' ||
            route == '/user/background' ||
            route == '/upload'
        ? 200
        : 404;
    final response = switch (route) {
      '/upload' => {'url': 'http://example.com/new_bg.jpg'},
      '/user/2' => {
          'id': 2,
          'nickname': '女生用户',
          'legal_consents_active': true,
          'legal_consents_required': false,
          'avatar': '',
          'background': '',
          'exp': 0,
          'followers_count': 0,
          'following_count': 0,
          'total_likes_received': 0,
          'is_following': false,
        },
      '/user/profile' => options.method == 'PUT'
          ? {
              'id': 2,
              'student_id': '20260002',
              'nickname': '新名字',
              'gender': '',
              'legal_consents_active': true,
              'legal_consents_required': false,
              'created_at': '2026-07-15T00:00:00Z',
              'background': 'http://example.com/bg.jpg',
            }
          : profileResponse ??
              {
                'id': 2,
                'student_id': '20260002',
                'nickname': '女生用户',
                'gender': 'female',
                'legal_consents_active': true,
                'legal_consents_required': false,
                'created_at': '2026-07-15T00:00:00Z',
                'background': '',
              },
      '/user/background' => {
          'id': 2,
          'student_id': '20260002',
          'nickname': '新名字',
          'gender': '',
          'legal_consents_active': true,
          'legal_consents_required': false,
          'created_at': '2026-07-15T00:00:00Z',
          'background': 'http://example.com/new_bg.jpg',
        },
      '/user/2/posts' => postsResponse,
      '/user/2/market-posts' => {
          'items': <Object>[],
          'total': 0,
          'sold': 0,
        },
      _ => {'error': 'not found'},
    };
    return ResponseBody.fromString(
      jsonEncode(response),
      statusCode,
      headers: {
        Headers.contentTypeHeader: ['application/json'],
      },
    );
  }
}

class _MemoryAuthCredentialStore implements AuthCredentialStore {
  @override
  Future<void> clear() async {}

  @override
  Future<StoredAuthCredentials> read() async => const StoredAuthCredentials();

  @override
  Future<void> write({required String token, required String userJson}) async {}
}

class _EmptyCacheManager extends Fake implements BaseCacheManager {
  @override
  Stream<FileResponse> getFileStream(
    String url, {
    String? key,
    Map<String, String>? headers,
    bool withProgress = false,
  }) {
    return const Stream.empty();
  }
}

void main() {
  setUpAll(() {
    HttpOverrides.global = _MockHttpOverrides();
  });

  tearDownAll(() {
    HttpOverrides.global = null;
  });
  testWidgets('个人主页滚动时封面和壁纸固定，资料和帖子仍滚动', (tester) async {
    AppPreferencesStore.setMockInitialValues({});
    const keepAliveChannel = MethodChannel('shenliyuan/keep_alive');
    const gradeReminderChannel = MethodChannel('shenliyuan/grade_reminders');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(keepAliveChannel, (call) async => true);
    messenger.setMockMethodCallHandler(
        gradeReminderChannel, (call) async => null);
    addTearDown(() {
      messenger.setMockMethodCallHandler(keepAliveChannel, null);
      messenger.setMockMethodCallHandler(gradeReminderChannel, null);
    });
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final dio = Dio(BaseOptions(baseUrl: 'https://example.test'));
    dio.httpClientAdapter = _ProfileRouteAdapter(
      postsResponse: List.generate(
          12,
          (i) => {
                'id': 100 + i,
                'title': '滚动测试帖 $i',
                'content': '',
                'board_id': 1,
                'author_id': 2,
                'created_at': '2026-07-15T00:00:00Z',
              }),
    );
    final auth = AuthProvider(dio,
        credentialStore: _MemoryAuthCredentialStore(),
        loadStoredAuth: false,
        onAuthenticated: () {});
    await auth.applyAuthPayload('token', {
      'id': 2,
      'student_id': '20260002',
      'nickname': '女生用户',
      'legal_consents_active': true,
      'legal_consents_required': false,
      'created_at': '2026-07-15T00:00:00Z',
    });
    final theme = ThemeProvider(loadOnStart: false);
    await theme.setBackgroundImage('morenbeijing.jpeg');
    await theme.setFrostedGlass(true);
    await tester.pumpWidget(MultiProvider(
      providers: [
        ChangeNotifierProvider<AuthProvider>.value(value: auth),
        ChangeNotifierProvider<SocialProvider>(
            create: (_) => SocialProvider(dio)),
        ChangeNotifierProvider<WaterSectionProvider>(
            create: (_) => WaterSectionProvider(dio)),
        ChangeNotifierProvider<ThemeProvider>.value(value: theme),
      ],
      child: const MaterialApp(home: UserHomeScreen(userId: 2)),
    ));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pump(const Duration(milliseconds: 100));
    final cover = find.descendant(
      of: find.byType(FlexibleSpaceBar),
      matching:
          find.byWidgetPredicate((w) => w is Image && w.image is AssetImage),
    );
    expect(cover, findsOneWidget);
    final wallpaper = find.byType(CustomBackgroundLayer);
    expect(wallpaper, findsOneWidget);
    final coverPosition = tester.getTopLeft(cover);
    final wallpaperRect = tester.getRect(wallpaper);
    final profilePosition = tester.getTopLeft(find.text('编辑资料'));
    final post = find.text('滚动测试帖 0');
    final postCard = find.ancestor(
        of: post, matching: find.byType(CommunityPostCard));
    final tabs = find.byType(TabBar);
    final tabSurface = find.byKey(const ValueKey('user-home-compact-tabs'));
    expect(tester.widget<TabBar>(tabs).dividerColor, Colors.transparent);
    expect(tester.widget<Material>(tabSurface).borderRadius,
        const BorderRadius.vertical(top: Radius.circular(22)));
    expect(tester.getRect(postCard).left, tester.getRect(tabs).left);
    expect(tester.getRect(postCard).right, tester.getRect(tabs).right);
    final postPosition = tester.getTopLeft(post);
    final nested =
        tester.widget<NestedScrollView>(find.byType(NestedScrollView));
    expect(nested.controller!.position.maxScrollExtent, greaterThan(120));
    for (final offset in [120.0, 200.0, 120.0, 0.0]) {
      nested.controller!.jumpTo(offset);
      await tester.pump();
      expect(tester.getTopLeft(cover), offsetMoreOrLessEquals(coverPosition));
      expect(tester.getRect(wallpaper), wallpaperRect);
      if (offset > 0) {
        expect(tester.getTopLeft(find.text('编辑资料')).dy,
            lessThan(profilePosition.dy));
        expect(tester.getTopLeft(post).dy, lessThan(postPosition.dy));
      }
      expect(tester.takeException(), isNull);
    }
    nested.controller!.jumpTo(nested.controller!.position.maxScrollExtent);
    await tester.pumpAndSettle();
    expect(tester.widget<Material>(tabSurface).borderRadius, BorderRadius.zero);
    await tester.tap(find.text('商品 0'));
    await tester.pumpAndSettle();
    expect(find.text('还没有集市记录'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
    auth.dispose();
    theme.dispose();
  });
  testWidgets('自己的主页刷新后保留登录态中的女性性别', (tester) async {
    const keepAliveChannel = MethodChannel('shenliyuan/keep_alive');
    const gradeReminderChannel = MethodChannel('shenliyuan/grade_reminders');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(keepAliveChannel, (call) async => true);
    messenger.setMockMethodCallHandler(
      gradeReminderChannel,
      (call) async => null,
    );
    addTearDown(() async {
      messenger.setMockMethodCallHandler(keepAliveChannel, null);
      messenger.setMockMethodCallHandler(gradeReminderChannel, null);
    });

    final dio = Dio(BaseOptions(baseUrl: 'https://example.test'));
    final adapter = _ProfileRouteAdapter();
    dio.httpClientAdapter = adapter;
    final auth = AuthProvider(
      dio,
      credentialStore: _MemoryAuthCredentialStore(),
      loadStoredAuth: false,
      onAuthenticated: () {},
    );
    await auth.applyAuthPayload('token', {
      'id': 2,
      'student_id': '20260002',
      'nickname': '女生用户',
      'gender': 'female',
      'legal_consents_active': true,
      'legal_consents_required': false,
      'created_at': '2026-07-15T00:00:00Z',
    });

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<AuthProvider>.value(value: auth),
          ChangeNotifierProvider<SocialProvider>(
            create: (_) => SocialProvider(dio),
          ),
        ],
        child: const MaterialApp(home: UserHomeScreen(userId: 2)),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pump(const Duration(milliseconds: 100));

    expect(find.byIcon(AppIcons.female), findsOneWidget);
    expect(find.byIcon(AppIcons.male), findsNothing);
    expect(adapter.requestedPaths, contains('/user/profile'));
    expect(adapter.requestedPaths, isNot(contains('/user/2')));
  }, timeout: const Timeout(Duration(seconds: 20)));

  testWidgets('商品请求挂起时个人主页帖子分区仍可先显示', (tester) async {
    const keepAliveChannel = MethodChannel('shenliyuan/keep_alive');
    const gradeReminderChannel = MethodChannel('shenliyuan/grade_reminders');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(keepAliveChannel, (call) async => true);
    messenger.setMockMethodCallHandler(
      gradeReminderChannel,
      (call) async => null,
    );
    addTearDown(() async {
      messenger.setMockMethodCallHandler(keepAliveChannel, null);
      messenger.setMockMethodCallHandler(gradeReminderChannel, null);
    });

    final marketGate = Completer<void>();
    final dio = Dio(BaseOptions(baseUrl: 'https://example.test'));
    dio.httpClientAdapter = _ProfileRouteAdapter(
      marketGate: marketGate,
      postsResponse: [
        {
          'id': 101,
          'title': '帖子先显示',
          'content': '',
          'board_id': 1,
          'author_id': 2,
          'created_at': '2026-07-15T00:00:00Z',
        },
      ],
    );
    final auth = AuthProvider(
      dio,
      credentialStore: _MemoryAuthCredentialStore(),
      loadStoredAuth: false,
      onAuthenticated: () {},
    );
    await auth.applyAuthPayload('token', {
      'id': 2,
      'student_id': '20260002',
      'nickname': '女生用户',
      'gender': 'female',
      'legal_consents_active': true,
      'legal_consents_required': false,
      'created_at': '2026-07-15T00:00:00Z',
    });

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<AuthProvider>.value(value: auth),
          ChangeNotifierProvider<SocialProvider>(
            create: (_) => SocialProvider(dio),
          ),
          ChangeNotifierProvider<WaterSectionProvider>(
            create: (_) => WaterSectionProvider(dio),
          ),
          ChangeNotifierProvider<ThemeProvider>(
            create: (_) => ThemeProvider(loadOnStart: false),
          ),
        ],
        child: const MaterialApp(home: UserHomeScreen(userId: 2)),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pump(const Duration(milliseconds: 100));

    expect(find.text('帖子先显示'), findsOneWidget);
    expect(marketGate.isCompleted, isFalse);

    marketGate.complete();
    await tester.pump(const Duration(milliseconds: 100));
  }, timeout: const Timeout(Duration(seconds: 20)));

  testWidgets('UserHomeScreen() 不传 userId 时也请求 /user/profile', (tester) async {
    const keepAliveChannel = MethodChannel('shenliyuan/keep_alive');
    const gradeReminderChannel = MethodChannel('shenliyuan/grade_reminders');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(keepAliveChannel, (call) async => true);
    messenger.setMockMethodCallHandler(
      gradeReminderChannel,
      (call) async => null,
    );
    addTearDown(() async {
      messenger.setMockMethodCallHandler(keepAliveChannel, null);
      messenger.setMockMethodCallHandler(gradeReminderChannel, null);
    });

    final dio = Dio(BaseOptions(baseUrl: 'https://example.test'));
    final adapter = _ProfileRouteAdapter();
    dio.httpClientAdapter = adapter;
    final auth = AuthProvider(
      dio,
      credentialStore: _MemoryAuthCredentialStore(),
      loadStoredAuth: false,
      onAuthenticated: () {},
    );
    await auth.applyAuthPayload('token', {
      'id': 2,
      'student_id': '20260002',
      'nickname': '女生用户',
      'gender': 'female',
      'legal_consents_active': true,
      'legal_consents_required': false,
      'created_at': '2026-07-15T00:00:00Z',
    });

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<AuthProvider>.value(value: auth),
          ChangeNotifierProvider<SocialProvider>(
            create: (_) => SocialProvider(dio),
          ),
        ],
        child: const MaterialApp(home: UserHomeScreen()),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pump(const Duration(milliseconds: 100));

    expect(adapter.requestedPaths, contains('/user/profile'));
    expect(adapter.requestedPaths, isNot(contains('/user/2')));
  });

  testWidgets('gender为空时男女图标都不显示，且编辑页默认选中保密并能保存不变性别的请求', (tester) async {
    const keepAliveChannel = MethodChannel('shenliyuan/keep_alive');
    const gradeReminderChannel = MethodChannel('shenliyuan/grade_reminders');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(keepAliveChannel, (call) async => true);
    messenger.setMockMethodCallHandler(
      gradeReminderChannel,
      (call) async => null,
    );
    addTearDown(() async {
      messenger.setMockMethodCallHandler(keepAliveChannel, null);
      messenger.setMockMethodCallHandler(gradeReminderChannel, null);
    });

    final dio = Dio(BaseOptions(baseUrl: 'https://example.test'));
    final adapter = _ProfileRouteAdapter(
      profileResponse: {
        'id': 2,
        'student_id': '20260002',
        'nickname': '未知性别用户',
        'gender': '',
        'legal_consents_active': true,
        'legal_consents_required': false,
        'created_at': '2026-07-15T00:00:00Z',
      },
    );
    dio.httpClientAdapter = adapter;
    final auth = AuthProvider(
      dio,
      credentialStore: _MemoryAuthCredentialStore(),
      loadStoredAuth: false,
      onAuthenticated: () {},
    );
    await auth.applyAuthPayload('token', {
      'id': 2,
      'student_id': '20260002',
      'nickname': '未知性别用户',
      'gender': '',
      'legal_consents_active': true,
      'legal_consents_required': false,
      'created_at': '2026-07-15T00:00:00Z',
    });

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<AuthProvider>.value(value: auth),
          ChangeNotifierProvider<SocialProvider>(
            create: (_) => SocialProvider(dio),
          ),
        ],
        child: const MaterialApp(home: UserHomeScreen()),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pump(const Duration(milliseconds: 100));

    expect(find.byIcon(AppIcons.female), findsNothing);
    expect(find.byIcon(AppIcons.male), findsNothing);

    // 打开编辑页
    await tester.tap(find.text('编辑资料'));
    await tester.pumpAndSettle();


    // 未知性别默认选中保密
    expect(
        tester
            .widget<CampusSegmentedControl<String>>(
                find.byType(CampusSegmentedControl<String>))
            .selectedValue,
        '');

    // 修改昵称
    await tester.enterText(find.byType(TextField).first, '新名字');
    await tester.pump();

    // 清空初始化时的 requests 记录
    adapter.requests.clear();

    // 点击保存
    await tester.tap(find.text('保存'));
    await tester.pump();
    await tester.pumpAndSettle();

    // 验证请求
    final profileRequests = adapter.requests
        .where((request) => request.uri.path == '/user/profile')
        .toList();

    expect(
      profileRequests.where((request) => request.method == 'PUT'),
      hasLength(1),
    );

    expect(
      profileRequests.where((request) => request.method == 'GET'),
      isEmpty,
    );

    final updateRequest = profileRequests.firstWhere((r) => r.method == 'PUT');
    final body = Map<String, dynamic>.from(updateRequest.data as Map);

    expect(body['nickname'], '新名字');
    expect(body['gender'], '');
    expect(body['gender'], isNot('male'));

    expect(auth.user?.nickname, '新名字');
    expect(auth.user?.gender, '');
    expect(find.text('新名字'), findsWidgets);
    expect(updateRequest.extra['expectedAuthUserId'], 2);

    // 旧编辑弹层属于打开时的会话，重新登录后不能用它继续保存。
    // 先等「资料已保存」提示收起，免得挡住底部的保存按钮。
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
    await tester.tap(find.text('编辑资料'));
    await tester.pumpAndSettle();
    await tester.runAsync(() => auth.applyAuthPayload('next-token', {
          'id': 2,
          'student_id': '20260002',
          'nickname': '重新登录后的资料',
          'legal_consents_active': true,
          'legal_consents_required': false,
          'created_at': '2026-07-15T00:00:00Z',
        }));
    await tester.pumpAndSettle();
    adapter.requests.clear();
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();
    expect(adapter.requests.where((r) => r.method == 'PUT'), isEmpty);
    expect(find.text('登录状态已变化，请关闭后重新编辑资料'), findsOneWidget);
    expect(auth.token, 'next-token');
  });

  testWidgets('背景更新响应写入登录态且页面立即使用新背景', (tester) async {
    const keepAliveChannel = MethodChannel('shenliyuan/keep_alive');
    const gradeReminderChannel = MethodChannel('shenliyuan/grade_reminders');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(keepAliveChannel, (call) async => true);
    messenger.setMockMethodCallHandler(
      gradeReminderChannel,
      (call) async => null,
    );
    addTearDown(() async {
      messenger.setMockMethodCallHandler(keepAliveChannel, null);
      messenger.setMockMethodCallHandler(gradeReminderChannel, null);
      HttpOverrides.global = null;
    });

    HttpOverrides.global = _MockHttpOverrides();

    final dio = Dio(BaseOptions(baseUrl: 'https://example.test'));
    final adapter = _ProfileRouteAdapter();
    dio.httpClientAdapter = adapter;
    final auth = AuthProvider(
      dio,
      credentialStore: _MemoryAuthCredentialStore(),
      loadStoredAuth: false,
      onAuthenticated: () {},
    );
    await auth.applyAuthPayload('token', {
      'id': 2,
      'student_id': '20260002',
      'nickname': '测试用户',
      'gender': 'male',
      'legal_consents_active': true,
      'legal_consents_required': false,
      'created_at': '2026-07-15T00:00:00Z',
      'background': '',
    });

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<AuthProvider>.value(value: auth),
          ChangeNotifierProvider<SocialProvider>(
            create: (_) => SocialProvider(dio),
          ),
        ],
        child: MaterialApp(
          home: UserHomeScreen(
            backgroundCacheManager: _EmptyCacheManager(),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pump(const Duration(milliseconds: 100));

    adapter.requests.clear();

    // 模拟背景接口返回完整用户资料，由认证状态统一提交。
    await auth.applyProfileResponse({
      'id': 2,
      'student_id': '20260002',
      'nickname': '新名字',
      'gender': '',
      'legal_consents_active': true,
      'legal_consents_required': false,
      'created_at': '2026-07-15T00:00:00Z',
      'background': 'http://example.com/new_bg.jpg',
      'background_preview_url': 'http://example.com/new_bg_v1_medium.jpg',
    });
    await tester.pump();

    expect(auth.user?.background, 'http://example.com/new_bg.jpg');
    expect(
      auth.user?.backgroundPreviewUrl,
      'http://example.com/new_bg_v1_medium.jpg',
    );
    expect(
      find.byWidgetPredicate(
        (widget) =>
            widget is CachedNetworkImage &&
            widget.imageUrl == 'http://example.com/new_bg_v1_medium.jpg',
      ),
      findsOneWidget,
    );

    final getRequests = adapter.requests.where(
      (request) =>
          request.method == 'GET' && request.uri.path == '/user/profile',
    );
    expect(getRequests, isEmpty);
  }, timeout: const Timeout(Duration(seconds: 15)));
}

final Uint8List _transparentImage = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==',
);

class _MockHttpClientResponse extends Fake implements HttpClientResponse {
  @override
  int get statusCode => 200;
  @override
  int get contentLength => _transparentImage.length;
  @override
  HttpClientResponseCompressionState get compressionState =>
      HttpClientResponseCompressionState.notCompressed;
  @override
  StreamSubscription<List<int>> listen(void Function(List<int> event)? onData,
      {Function? onError, void Function()? onDone, bool? cancelOnError}) {
    return Stream<List<int>>.value(_transparentImage).listen(onData,
        onError: onError, onDone: onDone, cancelOnError: cancelOnError);
  }
}

class _MockHttpClientRequest extends Fake implements HttpClientRequest {
  @override
  Future<HttpClientResponse> close() async => _MockHttpClientResponse();
}

class _MockHttpClient extends Fake implements HttpClient {
  @override
  bool autoUncompress = true;
  @override
  Duration? connectionTimeout;
  @override
  Duration idleTimeout = const Duration(seconds: 15);
  @override
  int? maxConnectionsPerHost;
  @override
  String? userAgent;
  @override
  Future<HttpClientRequest> getUrl(Uri url) async => _MockHttpClientRequest();
  @override
  void close({bool force = false}) {}
}

class _MockHttpOverrides extends HttpOverrides {
  @override
  HttpClient createHttpClient(SecurityContext? context) {
    return _MockHttpClient();
  }
}
