import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shenliyuan/platform/contracts/preferences_store.dart';
import 'package:shenliyuan/providers/auth_provider.dart';

class _QueuedAuthAdapter implements HttpClientAdapter {
  final List<({int statusCode, Object? data})> _responses = [];

  void enqueue(int statusCode, Object? data) {
    _responses.add((statusCode: statusCode, data: data));
  }

  @override
  void close({bool force = false}) {}

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<List<int>>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    await requestStream?.drain<void>();
    if (_responses.isEmpty) throw StateError('缺少认证响应: ${options.path}');
    final response = _responses.removeAt(0);
    return ResponseBody.fromString(
      jsonEncode(response.data),
      response.statusCode,
      headers: {
        Headers.contentTypeHeader: ['application/json'],
      },
    );
  }
}

/// 使用真实平台凭据存储（AppSecretStore + AppPreferencesStore）构造 AuthProvider，
/// 墓碑读写只在平台路径下生效，因此墓碑回归测试必须走这里。
AuthProvider _platformProvider(HttpClientAdapter adapter,
    {required bool loadStoredAuth}) {
  final dio = Dio(BaseOptions(baseUrl: 'https://couqie.ccwu.cc/api'))
    ..httpClientAdapter = adapter;
  return AuthProvider(
    dio,
    loadStoredAuth: loadStoredAuth,
    onAuthenticated: () {},
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const secureStorageChannel =
      MethodChannel('plugins.it_nomads.com/flutter_secure_storage');
  const pathProviderChannel = MethodChannel('plugins.flutter.io/path_provider');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  final secureStore = <String, String>{};
  // 模拟 SecureStorage 删除失败（如 KeyStore 繁忙），用于验证退出墓碑闭环。
  var failDeletes = false;
  late String tempRoot;

  setUpAll(() async {
    tempRoot = (await Directory.systemTemp.createTemp('auth_tombstone_test_'))
        .path;
  });

  setUp(() {
    failDeletes = false;
    AppPreferencesStore.setMockInitialValues({});
    secureStore.clear();
    messenger.setMockMethodCallHandler(pathProviderChannel, (call) async {
      switch (call.method) {
        case 'getTemporaryDirectory':
        case 'getApplicationSupportDirectory':
        case 'getApplicationDocumentsDirectory':
          return tempRoot;
      }
      return null;
    });
    messenger.setMockMethodCallHandler(secureStorageChannel, (call) async {
      final args = Map<String, dynamic>.from(call.arguments as Map);
      final key = args['key'] as String?;
      switch (call.method) {
        case 'read':
          return secureStore[key];
        case 'write':
          secureStore[key!] = args['value'] as String;
          return null;
        case 'delete':
          if (failDeletes) {
            throw PlatformException(
              code: 'Exception encountered',
              message: 'delete',
              details: 'java.security.KeyStoreException: Keystore busy',
            );
          }
          secureStore.remove(key);
          return null;
        case 'deleteAll':
          secureStore.clear();
          return null;
        case 'containsKey':
          return secureStore.containsKey(key);
        case 'readAll':
          return secureStore;
      }
      return null;
    });
    messenger.setMockMethodCallHandler(
      const MethodChannel('shenliyuan/grade_reminders'),
      (_) async => null,
    );
    messenger.setMockMethodCallHandler(
      const MethodChannel('shenliyuan/private_message_notifications'),
      (_) async => null,
    );
    messenger.setMockMethodCallHandler(
      const MethodChannel('shenliyuan/notification_open'),
      (_) async => true,
    );
  });

  tearDown(() {
    messenger.setMockMethodCallHandler(secureStorageChannel, null);
    messenger.setMockMethodCallHandler(pathProviderChannel, null);
  });

  test('冷启动发现退出墓碑时进入 guest 并清除墓碑，重复冷启动不再随机登录', () async {
    AppPreferencesStore.setMockInitialValues({'auth_force_logged_out': true});
    final provider = _platformProvider(_QueuedAuthAdapter(), loadStoredAuth: true);

    await provider.initializeStoredAuth();

    expect(provider.authState, AuthState.guest);
    expect(provider.token, isNull);
    final prefs = await AppPreferencesStore.getInstance();
    expect(prefs.getBool('auth_force_logged_out'), isNot(true));

    // 再次冷启动：墓碑已删、无凭据 → 仍然是 guest，不出现随机登录。
    final second =
        _platformProvider(_QueuedAuthAdapter(), loadStoredAuth: true);
    await second.initializeStoredAuth();
    expect(second.authState, AuthState.guest);
    expect(second.token, isNull);
  });

  test('手动退出后重新登录，重启仍是登录态（墓碑被新会话清除）', () async {
    final adapter = _QueuedAuthAdapter();
    final provider = _platformProvider(adapter, loadStoredAuth: false);

    adapter.enqueue(200, {'token': 'token-1', 'user': _userJson(1)});
    final first = await provider.login('account', 'password');
    expect(first.success, isTrue, reason: first.errorMessage);
    expect(provider.authState, AuthState.authenticated);

    adapter.enqueue(200, {'success': true});
    await provider.logout();
    expect(provider.authState, AuthState.guest);
    final afterLogout = await AppPreferencesStore.getInstance();
    expect(afterLogout.getBool('auth_force_logged_out'), isTrue);

    adapter.enqueue(200, {'token': 'token-2', 'user': _userJson(1)});
    final second = await provider.login('account', 'password');
    expect(second.success, isTrue, reason: second.errorMessage);
    final afterRelogin = await AppPreferencesStore.getInstance();
    expect(afterRelogin.getBool('auth_force_logged_out'), isNot(true));

    final restarted =
        _platformProvider(_QueuedAuthAdapter(), loadStoredAuth: true);
    await restarted.initializeStoredAuth();
    expect(restarted.authState, AuthState.authenticated);
    expect(restarted.token, 'token-2');
  });

  test('401 强制退出后重新登录，重启不再落入 guest', () async {
    final adapter = _QueuedAuthAdapter();
    final provider = _platformProvider(adapter, loadStoredAuth: false);

    adapter.enqueue(200, {'token': 'token-1', 'user': _userJson(1)});
    final first = await provider.login('account', 'password');
    expect(first.success, isTrue, reason: first.errorMessage);

    adapter.enqueue(401, {'code': 'invalid_token', 'error': '凭据失效'});
    // 401 先返回，凭据与未确认评论在后台清理，完成时间取决于文件 I/O。
    final signedOut = Completer<void>();
    void onAuthChanged() {
      if (provider.authState == AuthState.guest && !signedOut.isCompleted) {
        signedOut.complete();
      }
    }

    provider.addListener(onAuthChanged);
    try {
      await expectLater(
        provider.dio.get('/protected'),
        throwsA(isA<DioException>()
            .having((e) => e.response?.statusCode, 'status', 401)),
      );
      await signedOut.future.timeout(const Duration(seconds: 5));
    } finally {
      provider.removeListener(onAuthChanged);
    }
    expect(provider.authState, AuthState.guest);
    final afterExpiry = await AppPreferencesStore.getInstance();
    expect(afterExpiry.getBool('auth_force_logged_out'), isTrue);

    adapter.enqueue(200, {'token': 'token-2', 'user': _userJson(1)});
    final second = await provider.login('account', 'password');
    expect(second.success, isTrue, reason: second.errorMessage);
    final afterRelogin = await AppPreferencesStore.getInstance();
    expect(afterRelogin.getBool('auth_force_logged_out'), isNot(true));

    final restarted =
        _platformProvider(_QueuedAuthAdapter(), loadStoredAuth: true);
    await restarted.initializeStoredAuth();
    expect(restarted.authState, AuthState.authenticated);
    expect(restarted.token, 'token-2');
  });

  test('退出时 Token 删除失败：墓碑优先写入，下次启动绝不复活旧账号', () async {
    final adapter = _QueuedAuthAdapter();
    final provider = _platformProvider(adapter, loadStoredAuth: false);

    adapter.enqueue(200, {'token': 'token-1', 'user': _userJson(1)});
    final first = await provider.login('account', 'password');
    expect(first.success, isTrue, reason: first.errorMessage);

    // 删除失败：退出抛出并保留内存会话，但墓碑已先行写入。
    failDeletes = true;
    await expectLater(provider.logout(), throwsA(isA<PlatformException>()));
    expect(provider.authState, AuthState.authenticated);
    expect(provider.token, 'token-1');
    final afterFailedLogout = await AppPreferencesStore.getInstance();
    expect(afterFailedLogout.getBool('auth_force_logged_out'), isTrue);
    expect(secureStore['auth_token'], 'token-1');

    // 删除持续失败时冷启动：清理失败、墓碑保留，旧会话不得恢复。
    failDeletes = true;
    final blockedRestart =
        _platformProvider(_QueuedAuthAdapter(), loadStoredAuth: true);
    await blockedRestart.initializeStoredAuth();
    expect(blockedRestart.authState, AuthState.guest);
    expect(blockedRestart.token, isNull);
    final blockedPrefs = await AppPreferencesStore.getInstance();
    expect(blockedPrefs.getBool('auth_force_logged_out'), isTrue);
    expect(secureStore['auth_token'], 'token-1');

    // 存储恢复后冷启动：清理成功且确认凭据不存在，才删除墓碑。
    failDeletes = false;
    final recoveredRestart =
        _platformProvider(_QueuedAuthAdapter(), loadStoredAuth: true);
    await recoveredRestart.initializeStoredAuth();
    expect(recoveredRestart.authState, AuthState.guest);
    expect(recoveredRestart.token, isNull);
    expect(secureStore.containsKey('auth_token'), isFalse);
    final recoveredPrefs = await AppPreferencesStore.getInstance();
    expect(recoveredPrefs.getBool('auth_force_logged_out'), isNot(true));
  });

  test('退出成功后冷启动确认凭据已不存在才删除墓碑', () async {
    final adapter = _QueuedAuthAdapter();
    final provider = _platformProvider(adapter, loadStoredAuth: false);

    adapter.enqueue(200, {'token': 'token-1', 'user': _userJson(1)});
    expect((await provider.login('account', 'password')).success, isTrue);
    adapter.enqueue(200, {'success': true});
    await provider.logout();
    expect(provider.authState, AuthState.guest);

    // 正常退出：凭据已清空，冷启动确认后删除墓碑，不会重复清理。
    final restarted =
        _platformProvider(_QueuedAuthAdapter(), loadStoredAuth: true);
    await restarted.initializeStoredAuth();
    expect(restarted.authState, AuthState.guest);
    final prefs = await AppPreferencesStore.getInstance();
    expect(prefs.getBool('auth_force_logged_out'), isNot(true));
    expect(secureStore.containsKey('auth_token'), isFalse);
  });
}

Map<String, dynamic> _userJson(int id) {
  return {
    'id': id,
    'student_id': '2026000$id',
    'nickname': '用户$id',
    'created_at': '2026-07-13T10:00:00Z',
    'legal_consents_active': true,
    'legal_consents_required': false,
  };
}
