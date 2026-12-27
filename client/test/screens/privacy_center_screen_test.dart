import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shenliyuan/platform/contracts/preferences_store.dart';
import 'package:shenliyuan/providers/auth_provider.dart';
import 'package:shenliyuan/screens/privacy_center_screen.dart';

class _PrivacyAdapter implements HttpClientAdapter {
  final requestedPaths = <String>[];

  @override
  void close({bool force = false}) {}

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<List<int>>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    await requestStream?.drain<void>();
    requestedPaths.add(options.path);
    throw StateError('未预期的隐私请求: ${options.path}');
  }
}

class _PrivacyStore implements AuthCredentialStore {
  @override
  Future<void> clear() async {}

  @override
  Future<StoredAuthCredentials> read() async => const StoredAuthCredentials();

  @override
  Future<void> write({required String token, required String userJson}) async {}
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  messenger.setMockMethodCallHandler(
    const MethodChannel('shenliyuan/keep_alive'),
    (_) async => true,
  );
  messenger.setMockMethodCallHandler(
    const MethodChannel('shenliyuan/grade_reminders'),
    (_) async => null,
  );
  messenger.setMockMethodCallHandler(
    const MethodChannel('shenliyuan/private_message_notifications'),
    (_) async => null,
  );

  testWidgets('正常模式保留数据权利，进入时不读取未展示的请求记录', (tester) async {
    await tester.binding.setSurfaceSize(const Size(800, 1800));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final adapter = _PrivacyAdapter();
    final provider =
        await _provider(active: true, required: false, adapter: adapter);
    await tester.pumpWidget(_screen(provider));
    await tester.pumpAndSettle();

    expect(find.text('查阅个人信息'), findsOneWidget);
    expect(find.text('导出个人数据'), findsOneWidget);
    expect(find.text('撤销全部同意'), findsNothing);
    expect(find.text('重新授权'), findsNothing);
    expect(adapter.requestedPaths, isEmpty);
  });

  testWidgets('受限模式保留数据权利、重新授权、注销和退出登录', (tester) async {
    await tester.binding.setSurfaceSize(const Size(800, 1800));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    // 撤回授权会清理本机的宿舍设备会话和空闲提醒。
    AppPreferencesStore.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
    messenger.setMockMethodCallHandler(
      const MethodChannel('shenliyuan/washer_watch'),
      (_) async => null,
    );
    final adapter = _PrivacyAdapter();
    final provider =
        await _provider(active: false, required: false, adapter: adapter);
    await tester.pumpWidget(_screen(provider, restricted: true));
    await tester.pumpAndSettle();

    expect(find.text('授权已撤销'), findsOneWidget);
    expect(find.text('查阅个人信息'), findsOneWidget);
    expect(find.text('导出个人数据'), findsOneWidget);
    expect(find.text('重新授权'), findsOneWidget);
    expect(find.text('撤销全部同意'), findsNothing);
    expect(find.byTooltip('退出登录'), findsOneWidget);
    expect(adapter.requestedPaths, isEmpty);
  });
}

Future<AuthProvider> _provider({
  required bool active,
  required bool required,
  required HttpClientAdapter adapter,
}) async {
  final dio = Dio(BaseOptions(baseUrl: 'https://sylulive.online/api'))
    ..httpClientAdapter = adapter;
  final provider = AuthProvider(
    dio,
    credentialStore: _PrivacyStore(),
    loadStoredAuth: false,
    onAuthenticated: () {},
  );
  await provider.applyAuthPayload('token', {
    'id': 1,
    'student_id': '20260001',
    'nickname': '测试用户',
    'created_at': '2026-07-18T00:00:00Z',
    'legal_consents_active': active,
    'legal_consents_required': required,
  });
  return provider;
}

Widget _screen(AuthProvider provider, {bool restricted = false}) {
  return ChangeNotifierProvider<AuthProvider>.value(
    value: provider,
    child: MaterialApp(home: PrivacyCenterScreen(restricted: restricted)),
  );
}
