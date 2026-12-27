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

import '../features/agent/agent_api.dart';
import '../features/agent/agent_store.dart';
import '../features/article_editor/article_editor_controller.dart';
import '../features/dorm_devices/laundry_controller.dart';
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

part 'auth_contracts.dart';
part 'auth_credentials.dart';
part 'auth_session_cleanup.dart';
part 'auth_session_recovery.dart';
part 'auth_session_interceptor.dart';
part 'auth_account_operations.dart';

class AuthProvider extends _AuthSession with _AccountOperations {
  /// 后台任务仅使用仍在有效期内的账号，不刷新登录或触发账号清理。
  static Future<String?> storedBackgroundUser() async {
    final credentials = await _PlatformAuthCredentialStore().read();
    final expires = credentials.accessTokenExpiresAt;
    if (credentials.token?.isNotEmpty != true ||
        credentials.userJson == null ||
        expires == null ||
        !expires.isAfter(DateTime.now())) {
      return null;
    }
    final user = User.fromJson(jsonDecode(credentials.userJson!));
    return user.legalConsentsActive && !user.legalConsentsRequired
        ? user.id.toString()
        : null;
  }

  AuthProvider(
    super.dio, {
    super.credentialStore,
    super.loadStoredAuth,
    super.onAuthenticated,
    super.sessionCleanupCoordinator,
    super.onForbiddenRecovery,
    super.onCommunityRulesRequired,
  });
}

abstract class _AuthSession extends ChangeNotifier {
  late final _cleanup = _SessionCleanup(this, notifyListeners);
  late final _recovery = _SessionRecovery(this, notifyListeners);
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

  _AuthSession(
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
    _installSessionInterceptor();
    if (loadStoredAuth) {
      WidgetsBinding.instance.addPostFrameCallback(
        (_) => initializeStoredAuth(),
      );
    }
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
        await _cleanup._clearLocalSession(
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
        // 过期清理失败时保留内存会话（_cleanup._clearLocalSession 语义），此处只防
        // 该后台任务产生未处理异常，失败详情已记录 auth_session_clear_failed。
        debugPrint('401 过期清理本地凭据失败: $error');
      }
    }).whenComplete(() => _sessionExpiryFuture = null);
    return _sessionExpiryFuture!;
  }

  Future<void> initializeStoredAuth() {
    return _initializationFuture ??= _recovery.load();
  }

  /// 同进程重试冷启动登录恢复。仅在上次恢复因安全存储临时故障未决时执行；
  /// 恢复成功后进入 authenticated，再次临时失败会重新回到未决状态。
  Future<void> retryPendingStorageRecovery() async {
    if (!_storageRecoveryPending) return;
    _storageRecoveryPending = false;
    _initializationFuture = null;
    await initializeStoredAuth();
  }

  void _applyAuthHeader() {
    if (_token != null && _token!.isNotEmpty) {
      _dio.options.headers['Authorization'] = 'Bearer $_token';
    } else {
      _dio.options.headers.remove('Authorization');
    }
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
      await _cleanup._clearConsentDependentLocalData(candidate.user);
    }
  }

  /// 先使旧账号的飞行请求失去提交资格，再开始写入新会话。
  int _beginAccountSessionTransition() {
    _accountSessionTransitioning = true;
    return ++_accountSessionEpoch;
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
          await _cleanup._clearPreviousAccountState();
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
      await _cleanup._clearConsentDependentLocalData(candidate.user);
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
    await _cleanup._clearLocalSession(
      clearPushAlias: true,
      closeAccountContext: false,
      expectedGeneration: expectedGeneration,
      expectedToken: expectedToken,
      expectedAccountEpoch: expectedEpoch,
    );
  }

  Future<AuthResult> deleteAccount(String password) async {
    final account = _user?.id;
    if (!isLoggedIn || account == null) {
      return AuthResult.failure('当前未登录');
    }
    final epoch = _accountSessionEpoch;
    _isLoading = true;
    notifyListeners();
    try {
      await _dio.delete(
        '/user/account',
        data: {'password': password, 'confirmed': true},
        options: _sessionBoundOptions(epoch, account),
      );
      try {
        await LaundryController.eraseHistory(account);
      } catch (error) {
        debugPrint('清理本机洗衣记录失败: ${error.runtimeType}');
      }
      try {
        await AgentStore(account).clearAll();
      } catch (error) {
        debugPrint('清理助手记忆失败: ${error.runtimeType}');
      }
      await _cleanup._clearLocalSession(
        clearPushAlias: true,
        expectedGeneration: _sessionGeneration,
        expectedToken: _token,
        expectedAccountEpoch: epoch,
      );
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
      await _cleanup._clearConsentDependentLocalData(nextUser);
      notifyListeners();
    } catch (e) {
      debugPrint('同步授权受限状态失败: $e');
    } finally {
      _applyingConsentRestriction = false;
    }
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
}
