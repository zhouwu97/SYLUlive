import 'dart:convert';
import 'dart:typed_data';
import 'dart:async';
import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show MethodChannel;
import 'package:dio/dio.dart';
import 'package:cookie_jar/cookie_jar.dart';
import 'package:path_provider/path_provider.dart';

import 'package:flutter/foundation.dart' show kIsWeb;

import '../models/user.dart';
import '../services/reply_submission_store.dart';
import '../services/account_session_cleanup_coordinator.dart';
import '../platform/contracts/secure_store.dart';
import '../platform/contracts/system_notification_client.dart';
import '../platform/contracts/push_client.dart';
import '../utils/app_feedback.dart';
import '../utils/app_navigator.dart';
import '../services/keep_alive_service.dart';
import '../services/diagnostic_log_service.dart';
import '../services/diagnostic_dio_interceptor.dart';
import '../services/forbidden_recovery_router.dart';
import '../widgets/auth_expired_overlay.dart';
import 'package:shenliyuan/platform/contracts/preferences_store.dart';
import '../platform/app_platform.dart';
import '../services/push_settings_service.dart';

enum AuthState {
  unknown,
  loading,
  authenticated,
  guest,
  recovering,
  recoveryFailed,
  expired
}

/// 认证结果，包含成功状态和错误信息
class AuthResult {
  final bool success;
  final String? errorMessage;
  final int? statusCode;
  final String? errorCode;
  final int? retryAfterSeconds;

  const AuthResult(
      {required this.success,
      this.errorMessage,
      this.statusCode,
      this.errorCode,
      this.retryAfterSeconds});

  factory AuthResult.success() => const AuthResult(success: true);

  factory AuthResult.failure(String message,
          {int? statusCode, String? errorCode, int? retryAfterSeconds}) =>
      AuthResult(
          success: false,
          errorMessage: message,
          statusCode: statusCode,
          errorCode: errorCode,
          retryAfterSeconds: retryAfterSeconds);
}

/// 注册时提交的法律文件确认。服务端会校验并持久化每份文件的同意记录。
class RegistrationConsents {
  final bool userAgreementAccepted;
  final bool privacyPolicyAccepted;
  final bool communityRulesAccepted;
  final bool minorProtectionAccepted;
  final bool contentComplaintAccepted;
  final bool sdkDisclosureAccepted;
  final bool eduDataConsentAccepted;

  const RegistrationConsents({
    required this.userAgreementAccepted,
    required this.privacyPolicyAccepted,
    required this.communityRulesAccepted,
    required this.minorProtectionAccepted,
    required this.contentComplaintAccepted,
    required this.sdkDisclosureAccepted,
    this.eduDataConsentAccepted = false,
  });

  Map<String, bool> toJson() => {
        'user_agreement_accepted': userAgreementAccepted,
        'privacy_policy_accepted': privacyPolicyAccepted,
        'community_rules_accepted': communityRulesAccepted,
        'minor_protection_accepted': minorProtectionAccepted,
        'content_complaint_accepted': contentComplaintAccepted,
        'sdk_disclosure_accepted': sdkDisclosureAccepted,
        'edu_data_consent_accepted': eduDataConsentAccepted,
      };
}

class StoredAuthCredentials {
  final String? token;
  final String? refreshToken;
  final DateTime? accessTokenExpiresAt;
  final DateTime? refreshTokenExpiresAt;
  final String? userJson;

  const StoredAuthCredentials(
      {this.token,
      this.refreshToken,
      this.accessTokenExpiresAt,
      this.refreshTokenExpiresAt,
      this.userJson});
}

abstract interface class PreferenceStore {
  String? getString(String key);

  Future<bool> setString(String key, String value);

  Future<bool> remove(String key);
}

class AuthCredentialConsistencyException implements Exception {
  final String message;
  final Object operationError;
  final Object rollbackError;

  const AuthCredentialConsistencyException({
    required this.message,
    required this.operationError,
    required this.rollbackError,
  });

  @override
  String toString() => message;
}

abstract interface class AuthCredentialStore {
  Future<StoredAuthCredentials> read();

  Future<void> write({required String token, required String userJson});

  Future<void> clear();
}

abstract interface class SessionAuthCredentialStore
    implements AuthCredentialStore {
  Future<void> writeSession(
      {required String token,
      required String userJson,
      String? refreshToken,
      DateTime? accessTokenExpiresAt,
      DateTime? refreshTokenExpiresAt});
}

class PreferenceAuthCredentialStore implements SessionAuthCredentialStore {
  static const _tokenKey = 'auth_token';
  static const _userKey = 'auth_user';
  static const _refreshKey = 'auth_refresh_token';
  static const _accessExpiryKey = 'auth_access_expires_at';
  static const _refreshExpiryKey = 'auth_refresh_expires_at';

  final PreferenceStore _preferences;

  const PreferenceAuthCredentialStore(this._preferences);

  @override
  Future<StoredAuthCredentials> read() async {
    return StoredAuthCredentials(
      token: _preferences.getString(_tokenKey),
      refreshToken: _preferences.getString(_refreshKey),
      accessTokenExpiresAt:
          DateTime.tryParse(_preferences.getString(_accessExpiryKey) ?? ''),
      refreshTokenExpiresAt:
          DateTime.tryParse(_preferences.getString(_refreshExpiryKey) ?? ''),
      userJson: _preferences.getString(_userKey),
    );
  }

  @override
  Future<void> write({required String token, required String userJson}) async {
    await writeSession(token: token, userJson: userJson);
  }

  @override
  Future<void> writeSession(
      {required String token,
      required String userJson,
      String? refreshToken,
      DateTime? accessTokenExpiresAt,
      DateTime? refreshTokenExpiresAt}) async {
    final oldToken = _preferences.getString(_tokenKey);
    final oldUserJson = _preferences.getString(_userKey);
    final oldRefresh = _preferences.getString(_refreshKey);
    final oldAccessExpiry = _preferences.getString(_accessExpiryKey);
    final oldRefreshExpiry = _preferences.getString(_refreshExpiryKey);
    try {
      await _setString(_tokenKey, token, '写入认证令牌失败');
      await _setString(_userKey, userJson, '写入认证用户失败');
      if (refreshToken != null) {
        await _setString(_refreshKey, refreshToken, '写入刷新令牌失败');
      }
      if (accessTokenExpiresAt != null) {
        await _setString(_accessExpiryKey,
            accessTokenExpiresAt.toIso8601String(), '写入令牌有效期失败');
      }
      if (refreshTokenExpiresAt != null) {
        await _setString(_refreshExpiryKey,
            refreshTokenExpiresAt.toIso8601String(), '写入刷新有效期失败');
      }
    } catch (error, stackTrace) {
      try {
        await _restore(_tokenKey, oldToken);
        await _restore(_userKey, oldUserJson);
        await _restore(_refreshKey, oldRefresh);
        await _restore(_accessExpiryKey, oldAccessExpiry);
        await _restore(_refreshExpiryKey, oldRefreshExpiry);
      } catch (rollbackError) {
        throw AuthCredentialConsistencyException(
          message: '回滚认证信息失败，持久化凭据可能不一致',
          operationError: error,
          rollbackError: rollbackError,
        );
      }
      Error.throwWithStackTrace(error, stackTrace);
    }
  }

  @override
  Future<void> clear() async {
    final oldToken = _preferences.getString(_tokenKey);
    final oldUserJson = _preferences.getString(_userKey);
    try {
      await _remove(_tokenKey, '删除认证令牌失败');
      await _remove(_userKey, '删除认证用户失败');
      await _preferences.remove(_refreshKey);
      await _preferences.remove(_accessExpiryKey);
      await _preferences.remove(_refreshExpiryKey);
    } catch (error, stackTrace) {
      try {
        await _restore(_tokenKey, oldToken);
        await _restore(_userKey, oldUserJson);
      } catch (rollbackError) {
        throw AuthCredentialConsistencyException(
          message: '回滚认证清理失败，持久化凭据可能不一致',
          operationError: error,
          rollbackError: rollbackError,
        );
      }
      Error.throwWithStackTrace(error, stackTrace);
    }
  }

  Future<void> _setString(String key, String value, String message) async {
    if (!await _preferences.setString(key, value)) {
      throw StateError(message);
    }
  }

  Future<void> _remove(String key, String message) async {
    if (!await _preferences.remove(key)) throw StateError(message);
  }

  Future<void> _restore(String key, String? value) async {
    final restored = value == null
        ? await _preferences.remove(key)
        : await _preferences.setString(key, value);
    if (!restored) throw StateError('回滚偏好设置失败: $key');
  }
}

/// 通过鸿蒙 Asset Store Kit 持久化登录令牌。
///
/// 原生端不设置“卸载后保留”标记，删除应用会一并清除这些凭据。
class _PlatformAuthCredentialStore implements SessionAuthCredentialStore {
  static const _tokenKey = 'auth_token';
  static const _userKey = 'auth_user';
  static const _refreshKey = 'auth_refresh_token';
  static const _accessExpiryKey = 'auth_access_expires_at';
  static const _refreshExpiryKey = 'auth_refresh_expires_at';

  final AppSecretStore _store = AppSecretStore.current();
  Future<AppPreferencesStore> get _prefs => AppPreferencesStore.getInstance();

  @override
  Future<StoredAuthCredentials> read() async {
    final prefs = await _prefs;
    return StoredAuthCredentials(
      token: await _store.read(_tokenKey),
      refreshToken: await _store.read(_refreshKey),
      accessTokenExpiresAt:
          DateTime.tryParse(prefs.getString(_accessExpiryKey) ?? ''),
      refreshTokenExpiresAt:
          DateTime.tryParse(prefs.getString(_refreshExpiryKey) ?? ''),
      userJson: prefs.getString(_userKey),
    );
  }

  @override
  Future<void> write({required String token, required String userJson}) async {
    await writeSession(token: token, userJson: userJson);
  }

  @override
  Future<void> writeSession(
      {required String token,
      required String userJson,
      String? refreshToken,
      DateTime? accessTokenExpiresAt,
      DateTime? refreshTokenExpiresAt}) async {
    final prefs = await _prefs;
    final oldToken = await _readOldCredentialForRollback(_tokenKey);
    final oldUserJson = prefs.getString(_userKey);
    final oldRefresh = await _readOldCredentialForRollback(_refreshKey);
    final oldAccessExpiry = prefs.getString(_accessExpiryKey);
    final oldRefreshExpiry = prefs.getString(_refreshExpiryKey);
    try {
      await _store.write(_tokenKey, token);
      if (!await prefs.setString(_userKey, userJson)) {
        throw StateError('用户信息持久化失败');
      }
      if (refreshToken != null) await _store.write(_refreshKey, refreshToken);
      if (accessTokenExpiresAt != null &&
          !await prefs.setString(
              _accessExpiryKey, accessTokenExpiresAt.toIso8601String())) {
        throw StateError('令牌有效期持久化失败');
      }
      if (refreshTokenExpiresAt != null &&
          !await prefs.setString(
              _refreshExpiryKey, refreshTokenExpiresAt.toIso8601String())) {
        throw StateError('刷新有效期持久化失败');
      }
    } catch (error, stackTrace) {
      try {
        await _restore(_tokenKey, oldToken);
        await _restore(_refreshKey, oldRefresh);
        if (oldUserJson == null) {
          if (!await prefs.remove(_userKey)) {
            throw StateError('回滚用户信息删除失败');
          }
        } else if (!await prefs.setString(_userKey, oldUserJson)) {
          throw StateError('回滚用户信息修改失败');
        }
        if (oldAccessExpiry == null) {
          if (!await prefs.remove(_accessExpiryKey)) {
            throw StateError('回滚令牌有效期删除失败');
          }
        } else if (!await prefs.setString(_accessExpiryKey, oldAccessExpiry)) {
          throw StateError('回滚令牌有效期修改失败');
        }
        if (oldRefreshExpiry == null) {
          if (!await prefs.remove(_refreshExpiryKey)) {
            throw StateError('回滚刷新有效期删除失败');
          }
        } else if (!await prefs.setString(
            _refreshExpiryKey, oldRefreshExpiry)) {
          throw StateError('回滚刷新有效期修改失败');
        }
      } catch (rollbackError) {
        throw AuthCredentialConsistencyException(
          message: '回滚认证信息失败，持久化凭据可能不一致',
          operationError: error,
          rollbackError: rollbackError,
        );
      }
      Error.throwWithStackTrace(error, stackTrace);
    }
  }

  /// 读取旧凭据用于写失败回滚。
  ///
  /// 旧密文与 KeyStore 密钥永久失配时按“不存在”处理：删除坏条目并返回 null，
  /// 回滚路径会把该键继续视为空，保证服务器已验证的新登录不被坏密文阻塞；
  /// 临时存储故障继续向上抛出，保持失败关闭以避免误删。
  Future<String?> _readOldCredentialForRollback(String key) async {
    try {
      return await _store.read(key);
    } catch (error) {
      if (classifySecretStoreFailure(error) !=
          SecretStoreFailureKind.corruptedCiphertext) {
        rethrow;
      }
      try {
        await _store.delete(key);
      } catch (deleteError) {
        debugPrint('删除损坏的安全存储条目失败: $deleteError');
      }
      return null;
    }
  }

  @override
  Future<void> clear() async {
    final prefs = await _prefs;
    // 不再吞掉清理失败：调用方依赖异常区分“已清除”与“仍残留”，
    // 清理失败时由上层记录真实结果并写入退出墓碑，下次启动重试。
    await Future.wait([
      _store.delete(_tokenKey),
      _store.delete(_refreshKey),
      prefs.remove(_userKey),
      prefs.remove(_accessExpiryKey),
      prefs.remove(_refreshExpiryKey),
    ]);
  }

  Future<void> _restore(String key, String? value) async {
    if (value == null) {
      await _store.delete(key);
    } else {
      await _store.write(key, value);
    }
  }
}

class _AuthSessionCandidate {
  final String token;
  final User user;
  final String? refreshToken;
  final DateTime? accessTokenExpiresAt;
  final DateTime? refreshTokenExpiresAt;

  const _AuthSessionCandidate(this.token, this.user,
      {this.refreshToken,
      this.accessTokenExpiresAt,
      this.refreshTokenExpiresAt});

  _AuthSessionCandidate withUser(User nextUser) =>
      _AuthSessionCandidate(token, nextUser,
          refreshToken: refreshToken,
          accessTokenExpiresAt: accessTokenExpiresAt,
          refreshTokenExpiresAt: refreshTokenExpiresAt);
}

class AuthProvider extends ChangeNotifier {
  final Dio _dio;
  final AuthCredentialStore _credentialStore;
  final bool _usesPlatformCredentialStore;
  final VoidCallback _onAuthenticated;
  final AccountSessionCleanupCoordinator _sessionCleanupCoordinator;
  final void Function(ForbiddenRecoveryRoute route)? _onForbiddenRecovery;
  final Future<bool> Function()? _onCommunityRulesRequired;
  Future<bool>? _communityRulesRecoveryFuture;
  int? _communityRulesRecoveryEpoch;
  User? _user;
  String? _token;
  String? _refreshToken;
  DateTime? _accessTokenExpiresAt;
  Future<bool>? _refreshFuture;
  int? _refreshFutureEpoch;
  bool _refreshTerminalFailure = false;
  int? _refreshFailureEpoch;
  bool _isLoading = false;
  bool _initialized = false;
  bool _storageRecoveryPending = false;
  Future<void>? _initializationFuture;
  Future<void>? _sessionExpiryFuture;
  Future<void> _authMutationTail = Future<void>.value();
  int _sessionGeneration = 0;
  int _securitySessionGeneration = 0;
  int _accountSessionEpoch = 0;
  bool _accountSessionTransitioning = false;
  bool _applyingConsentRestriction = false;
  AuthState _authState = AuthState.unknown;
  ForbiddenRecoveryRoute? _lastForbiddenRecovery;

  User? get user => _user;
  String? get token => _token;
  AuthState get authState => _authState;
  bool get isLoading => _isLoading;
  bool get isLoggedIn => _authState == AuthState.authenticated;
  bool get hasRecoverableSession =>
      _user != null &&
      (_token != null || _refreshToken != null) &&
      (_authState == AuthState.recoveryFailed ||
          _authState == AuthState.recovering);
  bool get isInitialized => _initialized;
  ForbiddenRecoveryRoute? get lastForbiddenRecovery => _lastForbiddenRecovery;

  /// 冷启动登录恢复因安全存储临时故障未决。此状态下会话既不是 guest 也不是
  /// 已登录，UI 必须保持恢复等待，不能当作未登录渲染，否则下游教务/课表
  /// 上下文会被当作账号切换清空。
  bool get hasPendingStorageRecovery => _storageRecoveryPending;

  void _setAuthState(AuthState state) {
    if (_authState != state) {
      _authState = state;
      notifyListeners();
    }
  }

  int get sessionGeneration => _sessionGeneration;
  int get accountSessionEpoch => _accountSessionEpoch;
  Dio get dio => _dio;

  Future<bool> refreshSession() {
    if (_accountSessionTransitioning) return Future.value(false);
    final pending = _refreshFuture;
    final epoch = _accountSessionEpoch;
    final generation = _securitySessionGeneration;
    final profileGeneration = _sessionGeneration;
    if (pending != null && _refreshFutureEpoch == epoch) return pending;
    final refresh = _refreshToken;
    // Web 端首次登录只把刷新凭据放在 HttpOnly Cookie，中间层无法读取明文。
    // 只要当前仍有用户会话，就允许服务端从 Cookie 取凭据完成刷新。
    if ((refresh == null || refresh.isEmpty) && !(kIsWeb && _user != null)) {
      return Future.value(false);
    }
    _refreshTerminalFailure = false;
    _refreshFailureEpoch = null;
    final future = () async {
      final cancelToken = CancelToken();
      final budgetTimer = Timer(const Duration(seconds: 10), () {
        // 共享刷新任务只取消自身的请求，不绑定任何单个页面的取消令牌。
        cancelToken.cancel('Auth refresh cumulative budget exceeded (10s)');
      });
      try {
        final installationId = await PushSettingsService.installationId();
        final response = await _dio.post(
          '/refresh',
          data: refresh == null || refresh.isEmpty
              ? null
              : {'refresh_token': refresh},
          options: Options(
            headers: {
              if (installationId.isNotEmpty)
                'X-Installation-ID': installationId,
            },
            connectTimeout: const Duration(seconds: 10),
            sendTimeout: const Duration(seconds: 10),
            receiveTimeout: const Duration(seconds: 10),
            extra: const <String, dynamic>{
              'request_budget_ms': 10000,
              'disable_safe_retry': true,
            },
          ),
          cancelToken: cancelToken,
        );
        if (epoch != _accountSessionEpoch ||
            generation != _securitySessionGeneration ||
            response.data is! Map) {
          return false;
        }
        final candidate = _authSessionCandidateFromResponse(response.data);
        if (_user != null && candidate.user.id != _user!.id) {
          return false;
        }
        // 网络请求可并行，但凭据落盘与内存提交必须和登录共用同一队列，
        // 且在真正写入前再次确认仍属于原账号会话。
        return await _enqueueAuthMutation(() async {
          if (epoch != _accountSessionEpoch ||
              generation != _securitySessionGeneration) {
            return false;
          }
          // 服务端已轮换刷新凭据，普通资料更新不能使新凭据丢失；旧资料快照也不能回填。
          final next = profileGeneration != _sessionGeneration && _user != null
              ? candidate.withUser(_user!)
              : candidate;
          await _writeSessionCredentials(next);
          if (epoch != _accountSessionEpoch ||
              generation != _securitySessionGeneration) {
            return false;
          }
          _refreshToken = candidate.refreshToken ?? _refreshToken;
          _accessTokenExpiresAt =
              candidate.accessTokenExpiresAt ?? _accessTokenExpiresAt;
          _token = kIsWeb ? null : candidate.token;
          _user = next.user;
          _applyAuthHeader();
          if (_authState == AuthState.recovering ||
              _authState == AuthState.recoveryFailed) {
            _setAuthState(AuthState.authenticated);
          }
          return true;
        });
      } on DioException catch (error) {
        if (epoch != _accountSessionEpoch ||
            generation != _securitySessionGeneration) {
          return false;
        }
        final status = error.response?.statusCode;
        final responseBody = error.response?.data;
        final errorCode = responseBody is Map ? responseBody['code'] : null;
        if (status == 401 || status == 400) {
          _refreshTerminalFailure = true;
          _refreshFailureEpoch = epoch;
          DiagnosticLogService.instance.record(
            level: 'warning',
            source: '账号',
            type: '刷新凭据已终结',
            summary: '服务端拒绝了当前刷新凭据',
            detail: 'HTTP $status\ncode=${errorCode ?? "unknown"}',
            eventCode: 'auth_refresh_terminal_failure',
            category: 'auth',
            operation: 'refresh',
            result: 'failure',
            httpStatus: status,
            metadata: <String, Object?>{
              'statusCode': status,
              'errorCode': errorCode?.toString() ?? 'unknown',
              'sessionEpoch': epoch,
            },
          );
        } else {
          DiagnosticLogService.instance.record(
            level: 'info',
            source: '账号',
            type: '刷新临时网络故障',
            summary: '刷新请求网络抖动或超时，本地凭据未清除',
            detail: error.message ?? error.toString(),
            eventCode: 'auth_refresh_transient_failure',
            category: 'auth',
            operation: 'refresh',
            result: 'retry',
            httpStatus: status,
            metadata: <String, Object?>{
              'statusCode': status,
              'sessionEpoch': epoch,
              'errorType': error.type.toString(),
            },
          );
        }
        return false;
      } catch (error) {
        DiagnosticLogService.instance.record(
          level: 'info',
          source: '账号',
          type: '刷新未知异常',
          summary: '刷新过程中发生非网络异常，本地凭据未清除',
          detail: error.toString(),
          eventCode: 'auth_refresh_transient_failure',
          category: 'auth',
          operation: 'refresh',
          result: 'retry',
          metadata: <String, Object?>{
            'sessionEpoch': epoch,
          },
        );
        return false;
      } finally {
        budgetTimer.cancel();
      }
    }();
    _refreshFuture = future;
    _refreshFutureEpoch = epoch;
    return future.whenComplete(() {
      if (identical(_refreshFuture, future)) {
        _refreshFuture = null;
        _refreshFutureEpoch = null;
      }
    });
  }

  PersistCookieJar? _cookieJar;

  AuthProvider(
    this._dio, {
    AuthCredentialStore? credentialStore,
    bool loadStoredAuth = true,
    VoidCallback? onAuthenticated,
    AccountSessionCleanupCoordinator? sessionCleanupCoordinator,
    void Function(ForbiddenRecoveryRoute route)? onForbiddenRecovery,
    Future<bool> Function()? onCommunityRulesRequired,
  })  : _credentialStore = credentialStore ?? _PlatformAuthCredentialStore(),
        _usesPlatformCredentialStore = credentialStore == null,
        _onAuthenticated = onAuthenticated ?? (() {}),
        _sessionCleanupCoordinator = sessionCleanupCoordinator ??
            AccountSessionCleanupCoordinator.instance,
        _onForbiddenRecovery = onForbiddenRecovery,
        _onCommunityRulesRequired = onCommunityRulesRequired {
    // 添加 401 拦截器：自动登出并提示重新登录
    _dio.interceptors.add(
      InterceptorsWrapper(
        onRequest: (options, handler) async {
          bool sessionExpectationChanged() {
            final expectedEpoch = options.extra['expectedAuthSessionEpoch'];
            if (expectedEpoch == null) return false;
            return expectedEpoch != _accountSessionEpoch ||
                options.extra['expectedAuthUserId'] != _user?.id;
          }

          if (sessionExpectationChanged()) {
            handler.reject(DioException(
              requestOptions: options,
              type: DioExceptionType.cancel,
              error: StateError('登录状态已变化'),
            ));
            return;
          }
          if (!options.path.endsWith('/refresh') &&
              !options.path.endsWith('/logout') &&
              _accessTokenExpiresAt != null &&
              _accessTokenExpiresAt!.difference(DateTime.now()) <
                  const Duration(minutes: 5) &&
              (_refreshToken != null || (kIsWeb && _user != null))) {
            await refreshSession();
          }
          if (sessionExpectationChanged()) {
            handler.reject(DioException(
              requestOptions: options,
              type: DioExceptionType.cancel,
              error: StateError('登录状态已变化'),
            ));
            return;
          }
          final token = _token;
          options.extra['authSessionEpoch'] = _accountSessionEpoch;
          options.extra['authSessionGeneration'] = _sessionGeneration;
          options.extra['authSecuritySessionGeneration'] =
              _securitySessionGeneration;
          options.extra['authTokenFingerprint'] = _tokenFingerprint(token);
          options.extra['authUserId'] = _user?.id;
          // Web 端凭据只存在 HttpOnly Cookie，内存中没有 JWT，因此用当前用户
          // 标记请求是否属于已认证会话，确保 Cookie 会话失效时能够收口。
          options.extra['requestHadAuth'] =
              (token != null && token.isNotEmpty) || (kIsWeb && _user != null);
          if (token != null && token.isNotEmpty) {
            // 将凭据写入本次请求，避免全局 headers 在异步切换会话时串值。
            options.headers['Authorization'] = 'Bearer $token';
          } else {
            options.headers.remove('Authorization');
          }
          handler.next(options);
        },
        onError: (error, handler) async {
          final status = error.response?.statusCode;
          final responseBody = error.response?.data;
          final errorCode = responseBody is Map ? responseBody['code'] : null;
          final rawPath = error.requestOptions.path;
          final uriPath = error.requestOptions.uri.path;

          final isEduApi = rawPath.startsWith('/edu/') ||
              uriPath.startsWith('/edu/') ||
              uriPath.startsWith('/api/edu/');

          final requestHadAuth =
              error.requestOptions.extra['requestHadAuth'] == true;
          final requestEpoch = error.requestOptions.extra['authSessionEpoch'];
          final requestFingerprint =
              error.requestOptions.extra['authTokenFingerprint'];
          final requestUserId = error.requestOptions.extra['authUserId'];
          final isCurrentSessionRequest = requestHadAuth &&
              requestEpoch == _accountSessionEpoch &&
              requestUserId == _user?.id &&
              requestFingerprint == _tokenFingerprint(_token);

          if (status == 401 && requestHadAuth) {
            if (isEduApi) {
              // 教务会话失效不导致 App 登录失效
              handler.next(error);
              return;
            }

            // 非教务接口，判定为 App 401
            final isTargetError = errorCode == 'invalid_token' ||
                errorCode == 'token_expired' ||
                errorCode == 'token_version_expired' ||
                errorCode == 'authentication_required' ||
                errorCode == 'role_changed' ||
                errorCode == 'session_revoked';

            if (!isTargetError || !isCurrentSessionRequest) {
              // 未分类业务 401，以及旧会话请求的 401，都不能清除当前会话。
              if (isTargetError && !isCurrentSessionRequest) {
                debugPrint(
                    '忽略旧会话 401: requestEpoch=$requestEpoch currentEpoch=$_accountSessionEpoch');
              }
              handler.next(error);
              return;
            }

            if (error.requestOptions.extra['authRefreshRetried'] != true &&
                !error.requestOptions.path.endsWith('/refresh') &&
                (_refreshToken != null || (kIsWeb && _user != null)) &&
                (error.requestOptions.data is! Stream ||
                    error.requestOptions.data is FormData)) {
              final refreshed = await refreshSession();
              final stillOriginalAccount =
                  requestEpoch == _accountSessionEpoch &&
                      requestUserId == _user?.id;
              if (refreshed && isLoggedIn && stillOriginalAccount) {
                final options = error.requestOptions;
                options.extra['authRefreshRetried'] = true;
                if (_token != null && _token!.isNotEmpty) {
                  options.headers['Authorization'] = 'Bearer $_token';
                } else {
                  // Web 端依赖刷新后的 HttpOnly Cookie，不能发送空 Bearer 头覆盖 Cookie。
                  options.headers.remove('Authorization');
                }
                if (options.data is FormData) {
                  options.data = (options.data as FormData).clone();
                  options.headers.remove(Headers.contentLengthHeader);
                }
                try {
                  handler.resolve(await _dio.fetch<dynamic>(options));
                } on DioException catch (retryError) {
                  handler.reject(retryError);
                }
                return;
              }
              if (!_refreshTerminalFailure ||
                  _refreshFailureEpoch != requestEpoch) {
                handler.next(error);
                return;
              }
            }

            debugPrint('检测到 App 401，自动登出');
            DiagnosticLogService.instance.record(
              level: 'warning',
              source: '账号',
              type: '登录状态已过期',
              summary: '服务器拒绝当前登录凭据，应用将退出登录',
              detail: 'HTTP 401\ncode=${errorCode ?? "unknown"}',
              eventCode: 'auth_token_expired',
              category: 'auth',
              operation: 'expire',
              result: 'failure',
              httpStatus: 401,
              route: normalizeDiagnosticRoute(error.requestOptions.uri.path),
              metadata: <String, Object?>{
                'errorCode': errorCode?.toString() ?? 'unknown',
              },
            );
            // 刷新等待期间可能已经切换账号；清理只允许作用于原始请求所属会话。
            if (requestEpoch != _accountSessionEpoch ||
                requestUserId != _user?.id ||
                requestFingerprint != _tokenFingerprint(_token)) {
              handler.next(error);
              return;
            }
            _expireCurrentSession(
              _sessionGeneration,
              _token,
              accountEpoch: requestEpoch,
              httpStatus: 401,
              errorCode: errorCode?.toString(),
            );
            // 重置 overlay 标记，允许再次弹出
            AuthExpiredManager.resetSessionFlag();
            // 延迟一帧弹出重新登录提示
            WidgetsBinding.instance.addPostFrameCallback((_) {
              _showAuthExpiredOverlay();
            });
          }
          if (status == 403 &&
              requestHadAuth &&
              isCurrentSessionRequest &&
              (_token != null || (kIsWeb && _user != null))) {
            _handleForbiddenRecovery(errorCode);
            if (errorCode == 'community_rules_required' &&
                error.requestOptions.extra['communityRulesRetried'] != true &&
                _onCommunityRulesRequired != null) {
              final epoch = _accountSessionEpoch;
              final token = _token;
              final accepted = await _requestCommunityRulesConfirmation();
              // 此 403 在业务处理前返回；稳定幂等键保证确认后恢复写操作不会重复创建。
              final options = error.requestOptions;
              final isLikeRequest =
                  RegExp(r'^(?:/api)?/(posts|replies)/\d+/like$')
                          .hasMatch(options.uri.path) &&
                      (options.method == 'POST' ||
                          options.method == 'DELETE') &&
                      options.data == null;
              final hasIdempotencyKey = options.headers.entries.any((entry) =>
                  entry.key.toLowerCase() == 'idempotency-key' &&
                  (entry.value?.toString().trim().isNotEmpty ?? false));
              final canReplay = isLikeRequest ||
                  (ForbiddenRecoveryRouter.canReplay(
                        method: options.method,
                        hasIdempotencyKey: hasIdempotencyKey,
                      ) &&
                      options.data is! Stream);
              if (accepted &&
                  canReplay &&
                  isLoggedIn &&
                  _accountSessionEpoch == epoch &&
                  _token == token &&
                  (_user?.legalConsentsActive ?? false)) {
                options.extra['communityRulesRetried'] = true;
                // Dio 的 FormData 发送后已 finalize，必须克隆才能恢复评论和表单请求。
                if (options.data is FormData) {
                  options.data = (options.data as FormData).clone();
                  options.headers.remove(Headers.contentLengthHeader);
                }
                try {
                  handler.resolve(await _dio.fetch<dynamic>(options));
                } on DioException catch (retryError) {
                  handler.reject(retryError);
                }
                return;
              }
            }
            handler.next(error);
            return;
          }
          handler.next(error);
        },
      ),
    );
    if (loadStoredAuth) {
      WidgetsBinding.instance.addPostFrameCallback(
        (_) => initializeStoredAuth(),
      );
    }
  }

  static String? _tokenFingerprint(String? token) {
    if (token == null || token.isEmpty) return null;
    return sha256.convert(utf8.encode(token)).toString().substring(0, 8);
  }

  Options _sessionBoundOptions(int accountEpoch, int userId) => Options(
        extra: <String, dynamic>{
          'expectedAuthSessionEpoch': accountEpoch,
          'expectedAuthUserId': userId,
        },
      );

  Future<T> _enqueueAuthMutation<T>(Future<T> Function() mutation) {
    final next = _authMutationTail.then((_) => mutation());
    _authMutationTail = next.then<void>((_) {}, onError: (_, __) {});
    return next;
  }

  Future<void> _expireCurrentSession(
    int generation,
    String? token, {
    required int accountEpoch,
    int? httpStatus,
    String? errorCode,
  }) {
    if (_sessionExpiryFuture != null) return _sessionExpiryFuture!;
    _sessionExpiryFuture = _enqueueAuthMutation(() async {
      if (_sessionGeneration != generation ||
          _accountSessionEpoch != accountEpoch ||
          _token != token) {
        return;
      }
      try {
        await _clearLocalSession(
          clearPushAlias: true,
          closeAccountContext: true,
          expectedGeneration: generation,
          expectedToken: token,
          expectedAccountEpoch: accountEpoch,
          skipMutationQueue: true,
          reason: 'token_expired_401',
          httpStatus: httpStatus ?? 401,
          errorCode: errorCode,
        );
      } catch (error) {
        // 过期清理失败时保留内存会话（_clearLocalSession 语义），此处只防
        // 该后台任务产生未处理异常，失败详情已记录 auth_session_clear_failed。
        debugPrint('401 过期清理本地凭据失败: $error');
      }
    }).whenComplete(() => _sessionExpiryFuture = null);
    return _sessionExpiryFuture!;
  }

  Future<void> initializeStoredAuth() {
    return _initializationFuture ??= _loadStoredAuth();
  }

  /// 同进程重试冷启动登录恢复。仅在上次恢复因安全存储临时故障未决时执行；
  /// 恢复成功后进入 authenticated，再次临时失败会重新回到未决状态。
  Future<void> retryPendingStorageRecovery() async {
    if (!_storageRecoveryPending) return;
    _storageRecoveryPending = false;
    _initializationFuture = null;
    await initializeStoredAuth();
  }

  /// 判定启动读取异常是否为不可恢复的密文损坏；是则只清理认证命名空间并进入
  /// guest，让用户重新登录。清理失败时由 _clearCorruptedStoredAuth 写入墓碑，
  /// 下次启动重试。返回 false 表示异常不是密文损坏，调用方继续原恢复流程。
  Future<bool> _handleCorruptedAuthCiphertext(
    Object error,
    Stopwatch stopwatch,
  ) async {
    if (classifySecretStoreFailure(error) !=
        SecretStoreFailureKind.corruptedCiphertext) {
      return false;
    }
    DiagnosticLogService.instance.recordError(
      source: '账号',
      type: '安全存储凭据损坏',
      summary: '本地加密凭据无法解密，清理认证凭据后需重新登录',
      detail: error.toString(),
      eventCode: 'auth_credentials_crypto_corrupted',
      category: 'auth',
      operation: 'restore',
      result: 'failure',
      durationMs: stopwatch.elapsedMilliseconds,
    );
    await _clearCorruptedStoredAuth();
    _setAuthState(AuthState.guest);
    return true;
  }

  void _applyAuthHeader() {
    if (_token != null && _token!.isNotEmpty) {
      _dio.options.headers['Authorization'] = 'Bearer $_token';
    } else {
      _dio.options.headers.remove('Authorization');
    }
  }

  Future<void> _initCookieJar() async {
    if (!kIsWeb && _cookieJar == null) {
      final appDocDir = await getApplicationDocumentsDirectory();
      final appDocPath = appDocDir.path;
      _cookieJar = PersistCookieJar(
        ignoreExpires: true,
        storage: FileStorage('$appDocPath/.cookies/'),
      );
      // 完全关闭原生 Cookie 写入，仅保留清理逻辑
      await _cookieJar!.deleteAll();
    }
  }

  Future<void> _loadStoredAuth() async {
    final stopwatch = Stopwatch()..start();
    var shouldClearCorruptedCredentials = false;
    _setAuthState(AuthState.loading);
    try {
      AppPreferencesStore? prefs;
      if (_usesPlatformCredentialStore) {
        await _initCookieJar();
        prefs = await AppPreferencesStore.getInstance();
        // Web 旧版密码位于偏好设置，启动即全量清理；原生端在读取到用户后
        // 以其学号删除历史安全存储键。
        await _clearLegacyEduPasswords(prefs, null);
      }

      if (prefs?.getBool('auth_force_logged_out') == true) {
        // 墓碑只在确认凭据真正不存在后才能删除：清理或确认失败时保留墓碑，
        // 下次启动继续重试，防止“退出后旧会话复活”。
        try {
          await _clearStoredAuth();
          final stored = await _credentialStore.read();
          if (stored.token == null && stored.refreshToken == null) {
            await prefs!.remove('auth_force_logged_out');
          } else {
            debugPrint('退出墓碑清理后仍读取到本地凭据，保留墓碑');
          }
        } catch (error) {
          debugPrint('重试清理已退出会话的凭据失败: $error');
          DiagnosticLogService.instance.recordError(
            source: '账号',
            type: '退出墓碑清理失败',
            summary: '启动重试清理认证凭据失败，保留墓碑待下次启动重试',
            detail: error.toString(),
            eventCode: 'auth_tombstone_retry_clear_failed',
            category: 'auth',
            operation: 'restore',
            result: 'failure',
            durationMs: stopwatch.elapsedMilliseconds,
          );
        }
        _setAuthState(AuthState.guest);
      } else {
        StoredAuthCredentials stored;
        try {
          stored = await _credentialStore.read();
        } catch (storageError) {
          // 密文与 KeyStore 密钥永久失配（如 Android 备份/换机后 BAD_DECRYPT）
          // 时重试不可能成功，直接清理认证凭据让用户重新登录。
          if (await _handleCorruptedAuthCiphertext(storageError, stopwatch)) {
            _initialized = true;
            notifyListeners();
            return;
          }
          debugPrint('安全存储首次读取异常: $storageError，将在 300ms 后重试');
          await Future.delayed(const Duration(milliseconds: 300));
          try {
            stored = await _credentialStore.read();
          } catch (retryError) {
            if (await _handleCorruptedAuthCiphertext(retryError, stopwatch)) {
              _initialized = true;
              notifyListeners();
              return;
            }
            debugPrint('安全存储重试读取依然异常: $retryError');
            DiagnosticLogService.instance.recordError(
              source: '账号',
              type: '安全存储读取异常',
              summary: '本地安全存储暂时无法读取，未清理凭据',
              detail: retryError.toString(),
              eventCode: 'auth_restore_storage_failure',
              category: 'auth',
              operation: 'restore',
              result: 'failure',
              durationMs: stopwatch.elapsedMilliseconds,
            );
            // 同步清除原生保活 Token，避免前台恢复未决而后台仍按旧会话运行；
            // 同进程重试成功后会重新同步 Token。
            await KeepAliveService.instance.syncAuthToken(null);
            _storageRecoveryPending = true;
            _setAuthState(AuthState.recoveryFailed);
            _initialized = true;
            notifyListeners();
            return;
          }
        }

        if (kIsWeb && stored.userJson != null) {
          // Web 端不恢复 JWT 文本，只用浏览器自动管理的 HttpOnly Cookie 验证会话。
          _refreshToken = stored.refreshToken;
          _accessTokenExpiresAt = stored.accessTokenExpiresAt;
          final response = await _dio.get('/user/profile');
          var profileResponse = response;
          if ((response.statusCode != 200 || response.data is! Map) &&
              _refreshToken != null) {
            // Cookie 会话过期时用安全存储中的刷新凭据恢复，再重新读取用户资料。
            if (await refreshSession()) {
              profileResponse = await _dio.get('/user/profile');
            }
          }
          if (profileResponse.statusCode != 200 ||
              profileResponse.data is! Map) {
            await _clearStoredAuth();
            _setAuthState(AuthState.guest);
          } else {
            final user =
                User.fromJson(Map<String, dynamic>.from(profileResponse.data));
            _user = user;
            _token = null;
            _sessionGeneration++;
            _accountSessionEpoch++;
            _setAuthState(AuthState.authenticated);
            if (user.legalConsentsActive) {
              _onAuthenticated();
            } else {
              await _clearConsentDependentLocalData(user);
            }
          }
        } else if (stored.token != null && stored.userJson != null) {
          // 从这里开始只要解析或校验失败，就说明两项凭据已形成损坏组合。
          // 网络恢复失败（token-only）不走这条路径，避免误删可恢复会话。
          shouldClearCorruptedCredentials = true;
          final decoded = jsonDecode(stored.userJson!);
          if (decoded is! Map) {
            throw const FormatException('本地用户信息不是对象');
          }
          final candidate = _authSessionCandidate(
            stored.token!,
            Map<String, dynamic>.from(decoded),
          );
          if (prefs != null) {
            await _clearLegacyEduPasswords(prefs, candidate.user);
          }
          final restored = _AuthSessionCandidate(
              candidate.token, candidate.user,
              refreshToken: stored.refreshToken,
              accessTokenExpiresAt: stored.accessTokenExpiresAt,
              refreshTokenExpiresAt: stored.refreshTokenExpiresAt);
          _commitAuthSession(restored);
          var restoredState = AuthState.authenticated;
          if (stored.accessTokenExpiresAt != null &&
              !stored.accessTokenExpiresAt!.isAfter(DateTime.now()) &&
              stored.refreshToken != null &&
              stored.refreshToken!.isNotEmpty) {
            _setAuthState(AuthState.recovering);
            final refreshed = await refreshSession();
            if (refreshed) {
              restoredState = AuthState.authenticated;
            } else if (_refreshTerminalFailure) {
              await _clearStoredAuth();
              _token = null;
              _refreshToken = null;
              _user = null;
              restoredState = AuthState.expired;
            } else {
              // 网络错误时保留凭据，等待下一次请求或下次启动继续恢复。
              restoredState = AuthState.recoveryFailed;
            }
          }
          _setAuthState(restoredState);
          DiagnosticLogService.instance.record(
            level: 'info',
            source: '账号',
            type: '登录恢复成功',
            summary: restoredState == AuthState.authenticated
                ? '已从本地安全存储恢复登录状态'
                : '本地登录凭据待网络恢复',
            detail: '',
            eventCode: 'auth_session_restored',
            category: 'auth',
            operation: 'restore',
            result: 'success',
            durationMs: stopwatch.elapsedMilliseconds,
          );
          if (restoredState == AuthState.authenticated &&
              candidate.user.legalConsentsActive) {
            _onAuthenticated();
          } else if (restoredState == AuthState.authenticated) {
            await _clearConsentDependentLocalData(candidate.user);
          }
        } else if (stored.token != null && stored.userJson == null) {
          _setAuthState(AuthState.recovering);
          final recoveryState = await _recoverUserWithToken(stored.token!);
          _setAuthState(recoveryState);
          if (recoveryState == AuthState.expired) {
            DiagnosticLogService.instance.record(
              level: 'warning',
              source: '账号',
              type: '本地 Token 已过期',
              summary: '启动恢复登录时服务器拒绝了本地凭据',
              detail: '',
              eventCode: 'auth_restore_expired',
              category: 'auth',
              operation: 'restore',
              result: 'failure',
              durationMs: stopwatch.elapsedMilliseconds,
              httpStatus: 401,
            );
            await _clearStoredAuth();
          } else if (recoveryState == AuthState.recoveryFailed) {
            DiagnosticLogService.instance.record(
              level: 'warning',
              source: '账号',
              type: '登录恢复失败',
              summary: '暂时无法向服务器确认本地登录状态',
              detail: '',
              eventCode: 'auth_restore_failed',
              category: 'auth',
              operation: 'restore',
              result: 'retry',
              durationMs: stopwatch.elapsedMilliseconds,
            );
          }
        } else {
          if (stored.userJson != null) {
            await _clearStoredAuth();
          }
          _setAuthState(AuthState.guest);
        }
      }
    } catch (e) {
      debugPrint('解析本地认证信息失败: $e');
      DiagnosticLogService.instance.recordError(
        source: '账号',
        type: '认证缓存读取失败',
        summary: '本地登录信息损坏或无法读取',
        detail: e.toString(),
        eventCode: 'auth_cache_read_failed',
        category: 'auth',
        operation: 'restore',
        result: 'failure',
        durationMs: stopwatch.elapsedMilliseconds,
      );
      if (shouldClearCorruptedCredentials) {
        await _clearCorruptedStoredAuth();
      }
      _setAuthState(AuthState.guest);
    }
    _initialized = true;
    if (_user?.legalConsentsActive ?? false) {
      await KeepAliveService.instance.syncAuthToken(_token);
    }
    notifyListeners();
  }

  Future<AuthState> _recoverUserWithToken(String token) async {
    final accountEpoch = _accountSessionEpoch;
    final cancelToken = CancelToken();
    final budgetTimer = Timer(const Duration(seconds: 10), () {
      cancelToken.cancel('Auth recovery cumulative budget exceeded (10s)');
    });
    try {
      final dio = Dio(BaseOptions(
        baseUrl: _dio.options.baseUrl,
        headers: {'Authorization': 'Bearer $token'},
        connectTimeout: const Duration(seconds: 10),
        receiveTimeout: const Duration(seconds: 10),
        sendTimeout: const Duration(seconds: 10),
      ));
      final response = await dio.get('/user/profile', cancelToken: cancelToken);
      if (response.statusCode == 200 && response.data != null) {
        final userJson = Map<String, dynamic>.from(response.data);
        final candidate = _authSessionCandidate(token, userJson);
        await _saveAuthCandidate(candidate, expectedAccountEpoch: accountEpoch);
        if (_accountSessionEpoch != accountEpoch) {
          return AuthState.recoveryFailed;
        }
        _commitAuthSession(candidate);
        _onAuthenticated();
        return AuthState.authenticated;
      }
    } on DioException catch (e) {
      if (e.response?.statusCode == 401) {
        debugPrint('恢复用户状态失败：Token已过期');
        return AuthState.expired;
      }
      debugPrint('恢复用户状态失败（网络错误等）: $e');
    } catch (e) {
      debugPrint('恢复用户状态失败: $e');
    } finally {
      budgetTimer.cancel();
    }
    return AuthState.recoveryFailed;
  }

  Future<void> _saveAuthCandidate(_AuthSessionCandidate candidate,
      {int? expectedAccountEpoch}) async {
    await _enqueueAuthMutation(() async {
      if (expectedAccountEpoch != null &&
          _accountSessionEpoch != expectedAccountEpoch) {
        return;
      }
      await _writeSessionCredentials(candidate);
      // 新会话完整落盘后清除旧的退出墓碑，防止下次冷启动被墓碑再次清掉。
      // 墓碑只在平台凭据存储路径下被启动逻辑读取，注入凭据存储（Web/测试）不涉及。
      if (_usesPlatformCredentialStore) {
        final prefs = await AppPreferencesStore.getInstance();
        if (prefs.containsKey('auth_force_logged_out') &&
            !await prefs.remove('auth_force_logged_out')) {
          throw StateError('清除认证退出墓碑失败');
        }
      }
    });
    if (candidate.user.legalConsentsActive) {
      await KeepAliveService.instance.syncAuthToken(candidate.token);
    } else {
      await _clearConsentDependentLocalData(candidate.user);
    }
  }

  /// 先使旧账号的飞行请求失去提交资格，再开始写入新会话。
  int _beginAccountSessionTransition() {
    _accountSessionTransitioning = true;
    return ++_accountSessionEpoch;
  }

  Future<void> _clearCorruptedStoredAuth() async {
    try {
      await _clearStoredAuth();
      DiagnosticLogService.instance.record(
        level: 'info',
        source: '账号',
        type: '认证缓存已清理',
        summary: '已清除损坏的本地登录信息',
        detail: '',
        eventCode: 'auth_corrupted_cache_cleared',
        category: 'auth',
        operation: 'restore',
        result: 'success',
      );
    } catch (error, stackTrace) {
      debugPrint('清除损坏认证缓存失败: $error');
      DiagnosticLogService.instance.recordError(
        source: '账号',
        type: '认证缓存清理失败',
        summary: '损坏的本地登录信息无法清除',
        detail: '$error\n\n$stackTrace',
        eventCode: 'auth_corrupted_cache_clear_failed',
        category: 'auth',
        operation: 'restore',
        result: 'failure',
      );
      await _writeForceLoggedOutTombstone();
    }
  }

  Future<void> _writeForceLoggedOutTombstone() async {
    try {
      final prefs = await AppPreferencesStore.getInstance();
      await prefs.setBool('auth_force_logged_out', true);
    } catch (error) {
      debugPrint('写入认证退出墓碑失败: $error');
    }
  }

  void _handleForbiddenRecovery(Object? errorCode) {
    final route = ForbiddenRecoveryRouter.resolve(errorCode);
    if (route == null) return;

    final previous = _lastForbiddenRecovery;
    _lastForbiddenRecovery = route;
    try {
      _onForbiddenRecovery?.call(route);
    } catch (error, stackTrace) {
      debugPrint('执行 403 UI 恢复回调失败: $error');
      debugPrintStack(stackTrace: stackTrace);
    }

    if (route.kind == ForbiddenRecoveryKind.communityRulesRequired) {
      // 社区规则是写操作门禁，不得伪造基础协议撤销或清空教务状态。
      notifyListeners();
    } else if (route.requiresConsent) {
      unawaited(
        _applyLegalConsentRestriction(required: route.consentIsRequired),
      );
    } else if (previous?.code != route.code) {
      // 管理员权限变化只通知 UI 收口，不把 403 错误升级为退出登录。
      notifyListeners();
    }

    DiagnosticLogService.instance.record(
      level: 'warning',
      source: '权限',
      type: '403 恢复路由',
      summary: '服务端返回受限访问，已进入对应恢复流程',
      detail: 'code=${route.code}',
      eventCode: 'auth_forbidden_recovery',
      category: 'auth',
      operation: 'recover_forbidden',
      result:
          route.requiresConsent ? 'consent_required' : 'admin_ui_restricted',
      httpStatus: 403,
      metadata: <String, Object?>{'errorCode': route.code},
    );
  }

  /// 页面完成对应恢复后调用，避免管理员旧状态一直被视为待处理。
  void clearForbiddenRecovery() {
    if (_lastForbiddenRecovery == null) return;
    _lastForbiddenRecovery = null;
    notifyListeners();
  }

  /// 清理旧版本在本机保存的教务密码。教务凭据只允许由服务端加密保管。
  Future<void> _clearLegacyEduPasswords(
    AppPreferencesStore preferences,
    User? user,
  ) async {
    final keys = preferences
        .getKeys()
        .where((key) => key.startsWith('edu_pwd_'))
        .toList(growable: false);
    await Future.wait(keys.map(preferences.remove));

    if (kIsWeb || user == null) return;
    final secretStore = AppSecretStore.current();
    final identifiers = <String>{
      user.studentId.trim(),
      user.eduStudentId.trim(),
    }..removeWhere((value) => value.isEmpty);
    await Future.wait(
      identifiers
          .map((identifier) => secretStore.delete('edu_pwd_$identifier')),
    );
  }

  _AuthSessionCandidate _authSessionCandidate(
    Object? rawToken,
    Map<String, dynamic> userJson,
  ) {
    if (rawToken != null && rawToken is! String) {
      throw const FormatException('认证令牌无效');
    }
    if (!kIsWeb && (rawToken is! String || rawToken.trim().isEmpty)) {
      throw const FormatException('认证令牌无效');
    }
    return _AuthSessionCandidate(
      rawToken is String ? rawToken : '',
      User.fromJson(userJson),
    );
  }

  _AuthSessionCandidate _authSessionCandidateFromResponse(Object? data) {
    if (data is! Map) throw const FormatException('认证响应不是对象');
    final rawUser = data['user'];
    if (rawUser is! Map) throw const FormatException('认证用户不是对象');
    final candidate = _authSessionCandidate(
      data['token'],
      Map<String, dynamic>.from(rawUser),
    );
    return _AuthSessionCandidate(candidate.token, candidate.user,
        refreshToken: data['refresh_token']?.toString(),
        accessTokenExpiresAt:
            DateTime.tryParse(data['expires_at']?.toString() ?? ''),
        refreshTokenExpiresAt:
            DateTime.tryParse(data['refresh_expires_at']?.toString() ?? ''));
  }

  Future<void> _writeSessionCredentials(_AuthSessionCandidate candidate) {
    final store = _credentialStore;
    // Web 端刷新接口会同时返回 JWT 以兼容原生客户端，但浏览器仍只保留 Cookie。
    final persistedToken = kIsWeb ? '' : candidate.token;
    if (store is SessionAuthCredentialStore) {
      return store.writeSession(
        token: persistedToken,
        userJson: jsonEncode(candidate.user.toJson()),
        refreshToken: candidate.refreshToken ?? _refreshToken,
        accessTokenExpiresAt: candidate.accessTokenExpiresAt,
        refreshTokenExpiresAt: candidate.refreshTokenExpiresAt,
      );
    }
    return store.write(
        token: persistedToken, userJson: jsonEncode(candidate.user.toJson()));
  }

  void _commitAuthSession(_AuthSessionCandidate candidate,
      {bool accountEpochAlreadyAdvanced = false}) {
    // 浏览器不把 JWT 留在持久化层，也不把它重新放进 Authorization 头；
    // 服务端 Set-Cookie 的 HttpOnly 会话负责后续请求认证。
    _token = kIsWeb ? null : candidate.token;
    _refreshToken = candidate.refreshToken ?? _refreshToken;
    _accessTokenExpiresAt =
        candidate.accessTokenExpiresAt ?? _accessTokenExpiresAt;
    _user = candidate.user;
    _lastForbiddenRecovery = null;
    _sessionGeneration++;
    if (!accountEpochAlreadyAdvanced) _accountSessionEpoch++;
    _applyAuthHeader();
  }

  Future<void> _saveAndCommitAuthSession(
    _AuthSessionCandidate candidate, {
    bool prefetchWallpaper = false,
  }) async {
    var accountEpoch = _beginAccountSessionTransition();
    try {
      await _enqueueAuthMutation(() async {
        // 退出清理可能排在登录提交前；清理完成后以当前空会话代次接管写入。
        if (_accountSessionEpoch != accountEpoch) {
          if (_user == null && _token == null) {
            accountEpoch = _accountSessionEpoch;
          } else {
            return;
          }
        }
        await _writeSessionCredentials(candidate);
        if (_usesPlatformCredentialStore) {
          final prefs = await AppPreferencesStore.getInstance();
          if (prefs.containsKey('auth_force_logged_out') &&
              !await prefs.remove('auth_force_logged_out')) {
            throw StateError('清除认证退出墓碑失败');
          }
        }
        if (_user != null && _user!.id != candidate.user.id) {
          await _sessionCleanupCoordinator.closeCurrentSession();
          await _clearPreviousAccountState();
        }
        // 凭据落盘、旧上下文清理和内存会话切换处于同一认证提交队列。
        _commitAuthSession(candidate, accountEpochAlreadyAdvanced: true);
        _setAuthState(AuthState.authenticated);
      });
    } finally {
      _accountSessionTransitioning = false;
    }
    if (_accountSessionEpoch != accountEpoch && _user != null) {
      throw StateError('登录会话已变化');
    }
    if (candidate.user.legalConsentsActive) {
      await KeepAliveService.instance.syncAuthToken(candidate.token);
    } else {
      await _clearConsentDependentLocalData(candidate.user);
    }
    if (prefetchWallpaper && candidate.user.legalConsentsActive) {
      _onAuthenticated();
    }
  }

  /// 解析 Dio 异常并返回友好的错误信息。
  String _parseDioError(DioException e) {
    debugPrint(
      '认证请求失败: type=${e.type}, status=${e.response?.statusCode}',
    );
    return AppFeedback.dioErrorMessage(e, fallback: '操作失败，请稍后再试');
  }

  int? _parseRetryAfterSeconds(DioException e) {
    final raw = e.response?.headers.value('retry-after');
    final seconds = int.tryParse(raw ?? '');
    return seconds != null && seconds > 0 ? seconds : null;
  }

  Future<AuthResult> register(
    String studentId,
    String password, {
    String? nickname,
    String? qq,
    RegistrationConsents? consents,
  }) async {
    _isLoading = true;
    notifyListeners();

    try {
      final data = <String, dynamic>{
        'student_id': studentId,
        'password': password,
      };
      if (nickname != null && nickname.isNotEmpty) {
        data['nickname'] = nickname;
      }
      if (qq != null && qq.isNotEmpty) {
        data['qq'] = qq;
      }
      if (consents != null) data.addAll(consents.toJson());
      final response = await _dio.post('/register', data: data);

      _isLoading = false;
      if (response.statusCode == 201) {
        final candidate = _authSessionCandidateFromResponse(response.data);
        await _saveAndCommitAuthSession(candidate, prefetchWallpaper: true);
        notifyListeners();
        return AuthResult.success();
      }
      // 未知状态码
      return AuthResult.failure('注册失败，服务器返回异常');
    } on DioException catch (e) {
      _isLoading = false;
      notifyListeners();
      final errorMsg = _parseDioError(e);
      debugPrint(
        '注册失败: type=${e.type}, status=${e.response?.statusCode}',
      );
      return AuthResult.failure(errorMsg);
    } catch (e) {
      _isLoading = false;
      notifyListeners();
      debugPrint('注册异常: ${e.runtimeType}');
      return AuthResult.failure('注册失败');
    }
  }

  Future<AuthResult> login(String account, String password) async {
    _isLoading = true;
    notifyListeners();

    try {
      final response = await _dio.post(
        '/login',
        data: {'account': account, 'password': password},
      );

      _isLoading = false;
      if (response.statusCode == 200) {
        final candidate = _authSessionCandidateFromResponse(response.data);
        await _saveAndCommitAuthSession(candidate, prefetchWallpaper: true);
        notifyListeners();
        return AuthResult.success();
      }
      return AuthResult.failure('登录失败，服务器返回异常');
    } on DioException catch (e) {
      _isLoading = false;
      notifyListeners();
      final errorMsg = _parseDioError(e);
      debugPrint(
        '登录失败: type=${e.type}, status=${e.response?.statusCode}',
      );
      return AuthResult.failure(
        errorMsg,
        statusCode: e.response?.statusCode,
        errorCode: e.response?.data is Map
            ? (e.response!.data as Map)['code']?.toString()
            : null,
      );
    } catch (e) {
      _isLoading = false;
      notifyListeners();
      debugPrint('登录异常: ${e.runtimeType}');
      return AuthResult.failure('登录失败');
    }
  }

  Future<void> logout() async {
    final expectedEpoch = _accountSessionEpoch;
    final expectedGeneration = _sessionGeneration;
    final expectedToken = _token;
    final expectedUserId = _user?.id;
    final expectedRefreshToken = _refreshToken;
    await _sessionCleanupCoordinator.closeCurrentSession();
    if (expectedUserId != null &&
        (expectedEpoch != _accountSessionEpoch ||
            expectedGeneration != _sessionGeneration ||
            expectedToken != _token ||
            expectedUserId != _user?.id)) {
      return;
    }
    try {
      await _dio.post('/logout',
          data: expectedRefreshToken == null
              ? null
              : <String, dynamic>{'refresh_token': expectedRefreshToken},
          options: expectedUserId == null
              ? null
              : _sessionBoundOptions(expectedEpoch, expectedUserId));
    } catch (e) {
      debugPrint('服务端登出异常: ${e.runtimeType}');
    }
    await _clearLocalSession(
      clearPushAlias: true,
      closeAccountContext: false,
      expectedGeneration: expectedGeneration,
      expectedToken: expectedToken,
      expectedAccountEpoch: expectedEpoch,
    );
  }

  Future<AuthResult> deleteAccount(String password) async {
    if (!isLoggedIn) {
      return AuthResult.failure('当前未登录');
    }
    _isLoading = true;
    notifyListeners();
    try {
      await _dio.delete(
        '/user/account',
        data: {'password': password, 'confirmed': true},
      );
      await _clearLocalSession(clearPushAlias: true);
      _isLoading = false;
      notifyListeners();
      return AuthResult.success();
    } on DioException catch (e) {
      _isLoading = false;
      notifyListeners();
      return AuthResult.failure(_parseDioError(e),
          statusCode: e.response?.statusCode);
    } catch (e) {
      _isLoading = false;
      notifyListeners();
      return AuthResult.failure('账号注销失败: $e');
    }
  }

  Future<bool> _requestCommunityRulesConfirmation() async {
    final epoch = _accountSessionEpoch;
    if (_communityRulesRecoveryEpoch == epoch &&
        _communityRulesRecoveryFuture != null) {
      return _communityRulesRecoveryFuture!;
    }
    // 并发受限请求共用结果；弹窗异常也统一返回取消，确保每个请求都能结束。
    final future = Future<bool>.sync(_onCommunityRulesRequired!).catchError(
      (Object error) {
        debugPrint('社区规则确认未完成: ${error.runtimeType}');
        return false;
      },
    );
    _communityRulesRecoveryEpoch = epoch;
    _communityRulesRecoveryFuture = future;
    try {
      return await future;
    } finally {
      if (identical(_communityRulesRecoveryFuture, future)) {
        _communityRulesRecoveryFuture = null;
        _communityRulesRecoveryEpoch = null;
      }
    }
  }

  /// 只有用户在社区规则界面明确勾选后才调用独立确认接口。
  Future<AuthResult> acceptCommunityRules() async {
    if (!isLoggedIn) return AuthResult.failure('当前未登录');
    final epoch = _accountSessionEpoch;
    try {
      final response = await _dio.post(
        '/user/community-rules',
        data: {'accepted': true},
      );
      if (response.statusCode != 200) {
        return AuthResult.failure('社区规则确认失败，请稍后重试');
      }
      if (!isLoggedIn || _accountSessionEpoch != epoch) {
        return AuthResult.failure('登录状态已变化，请重新操作');
      }
      if (_lastForbiddenRecovery?.kind ==
          ForbiddenRecoveryKind.communityRulesRequired) {
        clearForbiddenRecovery();
      }
      return AuthResult.success();
    } on DioException catch (error) {
      return AuthResult.failure(_parseDioError(error),
          statusCode: error.response?.statusCode);
    } catch (error) {
      return AuthResult.failure('社区规则确认失败，请稍后重试');
    }
  }

  /// 确认最新法律文件，并以服务端返回的授权状态更新本地会话。
  Future<AuthResult> acceptRequiredLegalConsents({
    required bool includeEduDataConsent,
  }) async {
    if (!isLoggedIn) return AuthResult.failure('当前未登录');
    final epoch = _accountSessionEpoch;
    final userId = _user!.id;
    final securityGeneration = _securitySessionGeneration;
    _isLoading = true;
    notifyListeners();
    try {
      final response = await _dio.post(
        '/user/legal-consents',
        data: {
          'user_agreement_accepted': true,
          'privacy_policy_accepted': true,
          'edu_data_consent_accepted': includeEduDataConsent,
        },
        options: _sessionBoundOptions(epoch, userId),
      );
      final payload = response.data;
      if (response.statusCode != 200 ||
          payload is! Map ||
          payload['user'] is! Map) {
        return AuthResult.failure('协议确认失败，请稍后重试');
      }
      if (!isLoggedIn || _accountSessionEpoch != epoch) {
        return AuthResult.failure('登录状态已变化，请重新操作');
      }
      await _applyProfileResponseForSession(
        Map<String, dynamic>.from(payload['user'] as Map),
        accountEpoch: epoch,
        userId: userId,
        securityGeneration: securityGeneration,
      );
      return AuthResult.success();
    } on DioException catch (e) {
      return AuthResult.failure(
        _parseDioError(e),
        statusCode: e.response?.statusCode,
        errorCode: e.response?.data is Map
            ? (e.response!.data as Map)['code']?.toString()
            : null,
      );
    } catch (e) {
      return AuthResult.failure('协议确认失败: $e');
    } finally {
      // 响应格式异常等提前返回也必须释放提交态，否则后续确认会一直处于加载中。
      _isLoading = false;
      notifyListeners();
    }
  }

  /// 立即撤销全部法律文件授权，并保留当前会话办理隐私权利与账号注销。
  Future<AuthResult> withdrawLegalConsents(String password) async {
    if (!isLoggedIn) return AuthResult.failure('当前未登录');
    _isLoading = true;
    notifyListeners();
    try {
      await _dio.delete(
        '/user/privacy/consents',
        data: {'password': password, 'confirmed': true},
      );
      await _applyLegalConsentRestriction(required: false);
      _isLoading = false;
      notifyListeners();
      return AuthResult.success();
    } on DioException catch (e) {
      _isLoading = false;
      notifyListeners();
      return AuthResult.failure(
        _parseDioError(e),
        statusCode: e.response?.statusCode,
      );
    } catch (e) {
      _isLoading = false;
      notifyListeners();
      return AuthResult.failure('撤销同意失败: $e');
    }
  }

  Future<void> _applyLegalConsentRestriction({required bool required}) async {
    if (_applyingConsentRestriction || _user == null) return;
    if (!_user!.legalConsentsActive &&
        _user!.legalConsentsRequired == required) {
      return;
    }
    _applyingConsentRestriction = true;
    final currentUser = _user!;
    try {
      final userJson = Map<String, dynamic>.from(currentUser.toJson())
        ..['legal_consents_active'] = false
        ..['legal_consents_required'] = required;
      // 补签协议不会撤销服务端教务授权，必须保留它以展示专项授权勾选项。
      // 只有明确撤销同意时才同步清除教务状态。
      if (!required) {
        userJson
          ..['edu_bound'] = false
          ..['edu_authorized'] = false
          ..['edu_session_state'] = 'revoked';
      }
      final nextUser = User.fromJson(userJson);
      await _enqueueAuthMutation(() => _credentialStore.write(
            // Web 端只更新已持久化的用户快照，JWT 仍由 HttpOnly Cookie 管理。
            token: _token ?? '',
            userJson: jsonEncode(nextUser.toJson()),
          ));
      _user = nextUser;
      _sessionGeneration++;
      await _clearConsentDependentLocalData(currentUser);
      notifyListeners();
    } catch (e) {
      debugPrint('同步授权受限状态失败: $e');
    } finally {
      _applyingConsentRestriction = false;
    }
  }

  Future<void> _clearConsentDependentLocalData(User user) async {
    await KeepAliveService.instance.syncAuthToken(null);
    await _clearPushAlias();
  }

  /// 统一的本地会话清理
  ///
  /// [clearPushAlias] 为 true 时清理旧版本可能遗留的极光 Alias（手动退出 / 401）。
  Future<void> _clearLocalSession({
    required bool clearPushAlias,
    bool closeAccountContext = true,
    int? expectedGeneration,
    String? expectedToken,
    int? expectedAccountEpoch,
    bool skipMutationQueue = false,
    String reason = 'manual_logout',
    int? httpStatus,
    String? errorCode,
  }) async {
    if (expectedGeneration != null &&
        (_sessionGeneration != expectedGeneration ||
            _token != expectedToken ||
            (expectedAccountEpoch != null &&
                _accountSessionEpoch != expectedAccountEpoch))) {
      return;
    }
    if (!skipMutationQueue) {
      await _enqueueAuthMutation(() => _clearLocalSession(
            clearPushAlias: clearPushAlias,
            closeAccountContext: closeAccountContext,
            expectedGeneration: expectedGeneration,
            expectedToken: expectedToken,
            expectedAccountEpoch: expectedAccountEpoch,
            skipMutationQueue: true,
            reason: reason,
            httpStatus: httpStatus,
            errorCode: errorCode,
          ));
      return;
    }
    final hadSession = _token != null || _user != null;
    // 墓碑优先写入：即使凭据清理失败，下次启动也会再次清理并阻止旧会话复活；
    // 清理失败时保留内存会话（下方 rethrow），由调用方感知退出未完成。
    try {
      final prefs = await AppPreferencesStore.getInstance();
      await prefs.setBool('auth_force_logged_out', true);
    } catch (_) {}
    try {
      await _clearStoredAuth();
    } catch (error, stackTrace) {
      DiagnosticLogService.instance.recordError(
        source: '账号',
        type: '会话清理失败',
        summary: '本地凭据清理失败，已写入退出墓碑并保留当前会话等待重试',
        detail: '$error\n\n$stackTrace',
        eventCode: 'auth_session_clear_failed',
        category: 'auth',
        operation: 'clear',
        result: 'failure',
        metadata: <String, Object?>{
          'reason': reason,
          'sessionEpoch': expectedAccountEpoch ?? _accountSessionEpoch,
        },
      );
      rethrow;
    }

    // 记录清理审计日志
    DiagnosticLogService.instance.record(
      level: 'info',
      source: '账号',
      type: '会话已清理',
      summary: '本地会话已被清理',
      detail: 'reason=$reason\nstatus=$httpStatus\ncode=$errorCode',
      eventCode: 'auth_session_cleared',
      category: 'auth',
      operation: 'clear',
      result: 'success',
      httpStatus: httpStatus,
      metadata: <String, Object?>{
        'reason': reason,
        'httpStatus': httpStatus,
        'errorCode': errorCode,
        'sessionEpoch': expectedAccountEpoch ?? _accountSessionEpoch,
      },
    );

    // 认证凭据清除成功后再提交内存状态。
    await _clearPreviousAccountState();
    _token = null;
    _refreshToken = null;
    _accessTokenExpiresAt = null;
    _user = null;
    _lastForbiddenRecovery = null;
    if (_authState != AuthState.expired) {
      _setAuthState(AuthState.guest);
    }
    if (hadSession) {
      _sessionGeneration++;
      _accountSessionEpoch++;
    }
    _applyAuthHeader();
    notifyListeners();

    if (closeAccountContext) {
      try {
        await _sessionCleanupCoordinator.closeCurrentSession();
      } catch (e) {
        debugPrint('关闭账号上下文失败: $e');
      }
    }

    if (!kIsWeb && _cookieJar != null) {
      try {
        await _cookieJar!.deleteAll();
      } catch (_) {}
    }
    if (clearPushAlias) {
      await _clearPushAlias();
    }
  }

  /// 清理旧版极光 Alias，防止退出后仍收到前用户私信通知；新版本不再创建 Alias。
  Future<void> _clearPushAlias() async {
    try {
      await PushClient.current().clearAlias();
    } catch (e) {
      debugPrint('清除 JPush Alias 失败: ${e.runtimeType}');
    }
    try {
      await const MethodChannel('shenliyuan/private_message_notifications')
          .invokeMethod('clearAlias');
    } catch (e) {
      debugPrint('清除 JPush Alias 失败: ${e.runtimeType}');
    }
  }

  Future<void> _clearPreviousAccountState() async {
    final account = _user?.id;
    if (account != null) {
      try {
        await ReplySubmissionStore.shared.clear(account);
      } catch (error) {
        debugPrint('清理未确认评论失败: ${error.runtimeType}');
      }
    }
    if (!kIsWeb) {
      try {
        await const MethodChannel('shenliyuan/notification_open')
            .invokeMethod('clearPendingNotificationOpen');
      } catch (e) {
        debugPrint('清除账号通知点击队列失败: ${e.runtimeType}');
      }
    }
    try {
      await SystemNotificationClient.current().cancelAll();
    } catch (e) {
      debugPrint('清除账号本地通知失败: ${e.runtimeType}');
    }
  }

  Future<void> _clearStoredAuth() async {
    await _credentialStore.clear();
    await KeepAliveService.instance.syncAuthToken(null);
  }

  void _showAuthExpiredOverlay() {
    final context = appNavigatorKey.currentContext;
    if (context == null) return;
    AuthExpiredManager.show(
      context,
      onDismiss: () {},
      onRelogin: () {
        // 导航到登录页
        appNavigatorKey.currentState?.pushNamed('/login');
      },
    );
  }

  Future<AuthResult> updateProfile(String nickname) async {
    if (_user == null) return AuthResult.failure('当前未登录');
    final accountEpoch = _accountSessionEpoch;
    final userId = _user!.id;
    final securityGeneration = _securitySessionGeneration;
    try {
      final response = await _dio.put(
        '/user/profile',
        data: {'nickname': nickname},
        options: _sessionBoundOptions(accountEpoch, userId),
      );
      if (response.statusCode == 200) {
        await _applyProfileResponseForSession(
          Map<String, dynamic>.from(response.data),
          accountEpoch: accountEpoch,
          userId: userId,
          securityGeneration: securityGeneration,
        );
        return AuthResult.success();
      }
      return AuthResult.failure('更新资料失败');
    } on DioException catch (e) {
      final errorMsg = _parseDioError(e);
      debugPrint(
        '更新资料失败: type=${e.type}, status=${e.response?.statusCode}',
      );
      return AuthResult.failure(errorMsg);
    }
  }

  int _profileGeneration = 0;
  Future<void> _profileWriteTail = Future.value();

  /// 从服务器刷新当前用户信息（角色变更后调用）
  Future<void> refreshUser() async {
    if (_user == null) return;
    final generation = ++_profileGeneration;
    final accountEpoch = _accountSessionEpoch;
    final userId = _user!.id;
    final securityGeneration = _securitySessionGeneration;
    try {
      final response = await _dio.get('/user/profile');
      if (response.statusCode == 200) {
        await _enqueueProfileCommit(
          Map<String, dynamic>.from(response.data),
          generation,
          accountEpoch: accountEpoch,
          userId: userId,
          securityGeneration: securityGeneration,
        );
      }
    } on DioException catch (e) {
      debugPrint(
        '刷新用户信息失败: type=${e.type}, status=${e.response?.statusCode}',
      );
    }
  }

  Future<void> applyAuthPayload(
    String token,
    Map<String, dynamic> userJson,
  ) async {
    final candidate = _authSessionCandidate(token, userJson);
    await _saveAndCommitAuthSession(candidate, prefetchWallpaper: true);
    notifyListeners();
  }

  Future<void> applyProfileResponse(Map<String, dynamic> userJson,
      {RequestOptions? request}) async {
    if (request != null &&
        (request.extra['authSessionEpoch'] != _accountSessionEpoch ||
            request.extra['authUserId'] != _user?.id ||
            request.extra['authSecuritySessionGeneration'] !=
                _securitySessionGeneration)) {
      return;
    }
    if (_user == null) throw StateError('当前登录状态无效');
    await _applyProfileResponseForSession(
      userJson,
      accountEpoch: _accountSessionEpoch,
      userId: _user!.id,
      securityGeneration:
          request?.extra['authSecuritySessionGeneration'] as int?,
    );
  }

  Future<void> _applyProfileResponseForSession(
    Map<String, dynamic> userJson, {
    required int accountEpoch,
    required int userId,
    int? securityGeneration,
    bool savedAvatar = false,
  }) async {
    if (_accountSessionEpoch != accountEpoch ||
        _user?.id != userId ||
        (securityGeneration != null &&
            securityGeneration != _securitySessionGeneration)) {
      return;
    }
    final generation = ++_profileGeneration;
    await _enqueueProfileCommit(
      userJson,
      generation,
      accountEpoch: accountEpoch,
      userId: userId,
      securityGeneration: securityGeneration ?? _securitySessionGeneration,
      savedAvatar: savedAvatar,
    );
  }

  Future<void> _enqueueProfileCommit(
      Map<String, dynamic> userJson, int generation,
      {required int accountEpoch,
      required int userId,
      required int securityGeneration,
      bool savedAvatar = false}) {
    final commit = _profileWriteTail.then((_) async {
      // 已写入服务端的头像仍应应用。新发起的读取只有拿到资料后才会更新它。
      if (!savedAvatar && generation != _profileGeneration) return;
      await _commitProfileResponse(userJson,
          accountEpoch: accountEpoch,
          userId: userId,
          securityGeneration: securityGeneration,
          savedAvatar: savedAvatar);
    });

    // 提交失败不能阻断后续资料响应进入队列。
    _profileWriteTail = commit.then<void>(
      (_) {},
      onError: (_, __) {},
    );
    return commit;
  }

  Future<void> _commitProfileResponse(Map<String, dynamic> userJson,
      {required int accountEpoch,
      required int userId,
      required int securityGeneration,
      required bool savedAvatar}) async {
    final committed = await _enqueueAuthMutation(() async {
      // 校验必须紧邻持久化执行；排队期间可能已经完成账号切换。
      if (_accountSessionEpoch != accountEpoch ||
          _user?.id != userId ||
          securityGeneration != _securitySessionGeneration) {
        return false;
      }
      final nextUser = User.fromJson(
        savedAvatar ? {..._user!.toJson(), ...userJson} : userJson,
      );
      if (nextUser.id != userId) return false;
      try {
        await _credentialStore.write(
          token: _token ?? '',
          userJson: jsonEncode(nextUser.toJson()),
        );
      } catch (error) {
        if (!savedAvatar) rethrow;
        debugPrint('头像已保存，本机资料缓存写入失败: ${error.runtimeType}');
      }
      if (_accountSessionEpoch != accountEpoch ||
          _user?.id != userId ||
          securityGeneration != _securitySessionGeneration) {
        return false;
      }
      _commitUserSnapshot(nextUser);
      return true;
    });

    if (committed) notifyListeners();
  }

  void _commitUserSnapshot(User nextUser) {
    _user = nextUser;
    _sessionGeneration++;
    // 不修改 _accountSessionEpoch
  }

  Future<AuthResult> updateAvatar(Uint8List avatarBytes,
      {bool animated = false}) async {
    if (_user == null) return AuthResult.failure('当前未登录');
    final accountEpoch = _accountSessionEpoch;
    final userId = _user!.id;
    final securityGeneration = _securitySessionGeneration;
    try {
      final uploadFormData = FormData.fromMap({
        'file': MultipartFile.fromBytes(
          avatarBytes,
          filename: animated ? 'avatar.gif' : 'avatar.jpg',
        ),
      });
      final uploadResponse = await _dio.post(
        '/upload',
        data: uploadFormData,
        options: _sessionBoundOptions(accountEpoch, userId),
      );

      if (uploadResponse.statusCode != 200 ||
          uploadResponse.data['url'] == null) {
        return AuthResult.failure('头像上传失败');
      }

      final avatarUrl = uploadResponse.data['url'] as String;

      // 步骤2: 更新用户头像URL
      final response = await _dio.put(
        '/user/avatar',
        data: {'avatar': avatarUrl},
        options: _sessionBoundOptions(accountEpoch, userId),
      );
      if (response.statusCode != 200) return AuthResult.failure('更新头像失败');
      if (accountEpoch != _accountSessionEpoch || _user?.id != userId) {
        return AuthResult.failure('账号已切换，请重新选择头像');
      }
      final saved = response.data;
      if (saved is Map &&
          saved['avatar'] is String &&
          saved['avatar_animation_url'] is String) {
        await _applyProfileResponseForSession(
          {
            'avatar': saved['avatar'],
            'avatar_animation_url': saved['avatar_animation_url'],
          },
          accountEpoch: accountEpoch,
          userId: userId,
          securityGeneration: securityGeneration,
          savedAvatar: true,
        );
      } else {
        // 已提交的旧版接口只返回消息，读取资料失败时保留保存结果。
        try {
          await refreshUser();
        } catch (error) {
          debugPrint('头像已保存，刷新本机资料失败: ${error.runtimeType}');
        }
      }
      if (accountEpoch != _accountSessionEpoch || _user?.id != userId) {
        return AuthResult.failure('账号已切换，请重新选择头像');
      }
      return AuthResult.success();
    } on DioException catch (e) {
      final errorMsg = _parseDioError(e);
      debugPrint(
        '更新头像失败: type=${e.type}, status=${e.response?.statusCode}',
      );
      return AuthResult.failure(errorMsg);
    }
  }

  Future<AuthResult> changePassword(
    String oldPassword,
    String newPassword,
  ) async {
    if (!isLoggedIn || _user == null) return AuthResult.failure('请先登录');
    final accountEpoch = _accountSessionEpoch;
    final userId = _user!.id;
    try {
      final response = await _dio.post(
        '/change_password',
        data: {'old_password': oldPassword, 'new_password': newPassword},
        options: _sessionBoundOptions(accountEpoch, userId),
      );
      if (response.statusCode == 200) {
        final data = response.data;
        if (data is! Map || data['user'] is! Map) {
          return AuthResult.failure('密码已修改，但会话刷新失败，请重新登录');
        }
        if (!await _commitSecuritySession(data, accountEpoch, userId)) {
          return AuthResult.failure('登录状态已变化，请重新打开账号与安全');
        }
        return AuthResult.success();
      }
      return AuthResult.failure('修改密码失败');
    } on DioException catch (e) {
      final errorMsg = _parseDioError(e);
      debugPrint(
        '修改密码失败: type=${e.type}, status=${e.response?.statusCode}',
      );
      return AuthResult.failure(errorMsg);
    } catch (_) {
      return AuthResult.failure('会话更新失败，请使用新密码重新登录');
    }
  }

  /// 改密和邮箱换绑只替换发起请求的当前账号会话，不能把迟到的 A 响应当成登录。
  /// 与刷新令牌共用认证写队列；账号代次不变，令牌代次递增以隔离旧请求的 401。
  Future<bool> _commitSecuritySession(
      dynamic data, int accountEpoch, int userId) async {
    if (_accountSessionEpoch != accountEpoch || _user?.id != userId) {
      return false;
    }
    final candidate = _authSessionCandidateFromResponse(data);
    if (candidate.user.id != userId) throw StateError('账号安全响应不属于当前用户');
    final committed = await _enqueueAuthMutation(() async {
      if (_accountSessionEpoch != accountEpoch || _user?.id != userId) {
        return false;
      }
      await _writeSessionCredentials(candidate);
      if (_accountSessionEpoch != accountEpoch || _user?.id != userId) {
        return false;
      }
      _commitAuthSession(candidate, accountEpochAlreadyAdvanced: true);
      _securitySessionGeneration++;
      await KeepAliveService.instance.syncAuthToken(candidate.token);
      return true;
    });
    if (committed) notifyListeners();
    return committed;
  }

  Future<AuthResult> resetPasswordWithEdu(
    String studentId,
    String eduPassword,
    String newPassword,
  ) async =>
      AuthResult.failure('教务验证找回密码已关闭，请使用邮箱验证');

  /// 发送邮箱注册验证码。服务端使用统一文案，避免枚举现有账号。
  Future<AuthResult> requestEmailRegistrationCode(String email) async {
    try {
      final response = await _dio.post(
        '/register/email/code',
        data: {'email': email, 'purpose': 'register'},
      );
      if (response.statusCode == 200) {
        return AuthResult.success();
      }
      return AuthResult.failure('发送失败');
    } on DioException catch (e) {
      return AuthResult.failure(_parseDioError(e),
          statusCode: e.response?.statusCode,
          retryAfterSeconds: _parseRetryAfterSeconds(e));
    }
  }

  /// 通过已验证邮箱注册账号。邮箱账号尚未完成学生认证时仅可使用邮箱登录。
  Future<AuthResult> registerWithEmail(
    String email,
    String code,
    String password, {
    String? nickname,
    required RegistrationConsents consents,
  }) async {
    _isLoading = true;
    notifyListeners();
    try {
      final response = await _dio.post(
        '/register/email',
        data: {
          'email': email,
          'code': code,
          'password': password,
          ...consents.toJson(),
          if (nickname != null && nickname.isNotEmpty) 'nickname': nickname,
        },
      );
      _isLoading = false;
      if (response.statusCode == 201) {
        final candidate = _authSessionCandidateFromResponse(response.data);
        await _saveAndCommitAuthSession(candidate, prefetchWallpaper: true);
        notifyListeners();
        return AuthResult.success();
      }
      return AuthResult.failure('注册失败，服务器返回异常');
    } on DioException catch (e) {
      _isLoading = false;
      notifyListeners();
      return AuthResult.failure(_parseDioError(e));
    } catch (e) {
      _isLoading = false;
      notifyListeners();
      debugPrint('邮箱注册异常: ${e.runtimeType}');
      return AuthResult.failure('注册失败');
    }
  }

  /// 保留旧调用方的编译兼容性，但不再接受教务凭据或访问服务端。
  Future<AuthResult> verifyEdu(String studentId, String eduPassword) async =>
      AuthResult.failure('教务验证注册已关闭，请使用邮箱注册');

  Future<AuthResult> registerWithEdu(
    String studentId,
    String appPassword, {
    String? nickname,
    required String eduPassword,
    required RegistrationConsents consents,
  }) async =>
      AuthResult.failure('教务注册已关闭，请使用邮箱注册');

  /// 获取账号安全页私有资料，完整邮箱仅在此接口中返回。
  Future<Map<String, dynamic>?> getAccountSecurity() async {
    if (!isLoggedIn || _user == null) return null;
    final accountEpoch = _accountSessionEpoch;
    final userId = _user!.id;
    try {
      final response = await _dio.get('/user/account-security',
          options: _sessionBoundOptions(accountEpoch, userId));
      if (_accountSessionEpoch != accountEpoch || _user?.id != userId) {
        return null;
      }
      if (response.statusCode == 200 && response.data is Map) {
        return Map<String, dynamic>.from(response.data as Map);
      }
    } on DioException catch (error) {
      debugPrint('读取账号安全信息失败: ${error.response?.statusCode}');
    }
    return null;
  }

  Future<AuthResult> requestUserEmailCode(String email) async {
    if (!isLoggedIn || _user == null) return AuthResult.failure('请先登录');
    final accountEpoch = _accountSessionEpoch;
    final userId = _user!.id;
    try {
      await _dio.post(
        '/user/email/code',
        // 服务端按实际绑定状态推导用途，避免缓存资料滞后导致验证码用途错配。
        data: {'email': email},
        options: _sessionBoundOptions(accountEpoch, userId),
      );
      if (_accountSessionEpoch != accountEpoch || _user?.id != userId) {
        return AuthResult.failure('登录状态已变化，请重新打开账号与安全');
      }
      return AuthResult.success();
    } on DioException catch (error) {
      return AuthResult.failure(_parseDioError(error),
          statusCode: error.response?.statusCode,
          retryAfterSeconds: _parseRetryAfterSeconds(error));
    }
  }

  /// 绑定或修改邮箱后服务端会签发新令牌，必须原子替换本地会话。
  Future<AuthResult> updateUserEmail({
    required String email,
    required String code,
    required String password,
  }) async {
    if (!isLoggedIn || _user == null) return AuthResult.failure('请先登录');
    final accountEpoch = _accountSessionEpoch;
    final userId = _user!.id;
    try {
      final response = await _dio.put('/user/email',
          data: {
            'email': email,
            'code': code,
            'password': password,
          },
          options: _sessionBoundOptions(accountEpoch, userId));
      if (response.statusCode == 200) {
        if (!await _commitSecuritySession(
            response.data, accountEpoch, userId)) {
          return AuthResult.failure('登录状态已变化，请重新打开账号与安全');
        }
        return AuthResult.success();
      }
      return AuthResult.failure('更新邮箱失败');
    } on DioException catch (error) {
      return AuthResult.failure(_parseDioError(error),
          statusCode: error.response?.statusCode);
    } catch (_) {
      return AuthResult.failure('会话更新失败，请重新登录后检查邮箱状态');
    }
  }

  Future<AuthResult> removeUserEmail(String password) async {
    if (!isLoggedIn || _user == null) return AuthResult.failure('请先登录');
    final accountEpoch = _accountSessionEpoch;
    final userId = _user!.id;
    try {
      final response = await _dio.delete('/user/email',
          data: {'password': password},
          options: _sessionBoundOptions(accountEpoch, userId));
      if (response.statusCode == 200) {
        if (!await _commitSecuritySession(
            response.data, accountEpoch, userId)) {
          return AuthResult.failure('登录状态已变化，请重新打开账号与安全');
        }
        return AuthResult.success();
      }
      return AuthResult.failure('解除邮箱失败');
    } on DioException catch (error) {
      return AuthResult.failure(_parseDioError(error),
          statusCode: error.response?.statusCode);
    } catch (_) {
      return AuthResult.failure('会话更新失败，请重新登录后检查邮箱状态');
    }
  }

  Future<AuthResult> requestEmailPasswordResetCode(String email) async {
    try {
      await _dio.post('/password/email/code', data: {
        'email': email,
        'purpose': 'reset_password',
      });
      return AuthResult.success();
    } on DioException catch (error) {
      return AuthResult.failure(_parseDioError(error),
          statusCode: error.response?.statusCode,
          retryAfterSeconds: _parseRetryAfterSeconds(error));
    }
  }

  Future<AuthResult> resetPasswordWithEmail({
    required String email,
    required String code,
    required String newPassword,
  }) async {
    try {
      await _dio.post('/password/email/reset', data: {
        'email': email,
        'code': code,
        'new_password': newPassword,
      });
      return AuthResult.success();
    } on DioException catch (error) {
      return AuthResult.failure(_parseDioError(error),
          statusCode: error.response?.statusCode);
    }
  }

  /// 更新极光设备 RegistrationID 到后端
  Future<void> updateDeviceToken(String registrationId) async {
    if (!isLoggedIn || registrationId.isEmpty) return;
    try {
      await _dio.put(
        '/user/device_token',
        data: {'device_token': registrationId},
      );
    } catch (e) {
      debugPrint('更新设备Token失败: ${e.runtimeType}');
    }
  }

  /// 原子更新单活跃设备的远程推送设置。
  Future<AuthResult> updatePushSettings({
    required bool enabled,
    required String installationId,
    required String registrationId,
    required String noticeVersion,
    String? platform,
  }) async {
    if (!isLoggedIn) return AuthResult.failure('请先登录');
    try {
      await _dio.put(
        '/user/push-settings',
        data: {
          'enabled': enabled,
          'installation_id': installationId,
          'registration_id': registrationId,
          'notice_version': noticeVersion,
          'platform': platform ?? AppPlatforms.current.wireName,
        },
      );
      return AuthResult.success();
    } on DioException catch (error) {
      return AuthResult.failure(_parseDioError(error),
          statusCode: error.response?.statusCode);
    }
  }
}
