part of 'auth_provider.dart';

class _SessionRecovery {
  _SessionRecovery(this._auth, this._notify);
  final _AuthSession _auth;
  final VoidCallback _notify;

  /// 判定启动读取异常是否为不可恢复的密文损坏；是则只清理认证命名空间并进入
  /// guest，让用户重新登录。清理失败时由 _auth._cleanup._clearCorruptedStoredAuth 写入墓碑，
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
    await _auth._cleanup._clearCorruptedStoredAuth();
    _auth._setAuthState(AuthState.guest);
    return true;
  }

  Future<void> _initCookieJar() async {
    if (!kIsWeb && _auth._cookieJar == null) {
      final appDocDir = await getApplicationDocumentsDirectory();
      final appDocPath = appDocDir.path;
      _auth._cookieJar = PersistCookieJar(
        ignoreExpires: true,
        storage: FileStorage('$appDocPath/.cookies/'),
      );
      // 完全关闭原生 Cookie 写入，仅保留清理逻辑
      await _auth._cookieJar!.deleteAll();
    }
  }

  Future<void> load() async {
    final stopwatch = Stopwatch()..start();
    var shouldClearCorruptedCredentials = false;
    _auth._setAuthState(AuthState.loading);
    try {
      AppPreferencesStore? prefs;
      if (_auth._usesPlatformCredentialStore) {
        await _initCookieJar();
        prefs = await AppPreferencesStore.getInstance();
        // Web 旧版密码位于偏好设置，启动即全量清理；原生端在读取到用户后
        // 以其学号删除历史安全存储键。
        await _auth._cleanup._clearLegacyEduPasswords(prefs, null);
      }

      if (prefs?.getBool('auth_force_logged_out') == true) {
        // 墓碑只在确认凭据真正不存在后才能删除：清理或确认失败时保留墓碑，
        // 下次启动继续重试，防止“退出后旧会话复活”。
        try {
          await _auth._cleanup._clearStoredAuth();
          final stored = await _auth._credentialStore.read();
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
        _auth._setAuthState(AuthState.guest);
      } else {
        StoredAuthCredentials stored;
        try {
          stored = await _auth._credentialStore.read();
        } catch (storageError) {
          // 密文与 KeyStore 密钥永久失配（如 Android 备份/换机后 BAD_DECRYPT）
          // 时重试不可能成功，直接清理认证凭据让用户重新登录。
          if (await _handleCorruptedAuthCiphertext(storageError, stopwatch)) {
            _auth._initialized = true;
            _notify();
            return;
          }
          debugPrint('安全存储首次读取异常: $storageError，将在 300ms 后重试');
          await Future.delayed(const Duration(milliseconds: 300));
          try {
            stored = await _auth._credentialStore.read();
          } catch (retryError) {
            if (await _handleCorruptedAuthCiphertext(retryError, stopwatch)) {
              _auth._initialized = true;
              _notify();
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
            _auth._storageRecoveryPending = true;
            _auth._setAuthState(AuthState.recoveryFailed);
            _auth._initialized = true;
            _notify();
            return;
          }
        }

        if (kIsWeb && stored.userJson != null) {
          // Web 端不恢复 JWT 文本，只用浏览器自动管理的 HttpOnly Cookie 验证会话。
          _auth._refreshToken = stored.refreshToken;
          _auth._accessTokenExpiresAt = stored.accessTokenExpiresAt;
          final response = await _auth._dio.get('/user/profile');
          var profileResponse = response;
          if ((response.statusCode != 200 || response.data is! Map) &&
              _auth._refreshToken != null) {
            // Cookie 会话过期时用安全存储中的刷新凭据恢复，再重新读取用户资料。
            if (await _auth.refreshSession()) {
              profileResponse = await _auth._dio.get('/user/profile');
            }
          }
          if (profileResponse.statusCode != 200 ||
              profileResponse.data is! Map) {
            await _auth._cleanup._clearStoredAuth();
            _auth._setAuthState(AuthState.guest);
          } else {
            final user =
                User.fromJson(Map<String, dynamic>.from(profileResponse.data));
            _auth._user = user;
            _auth._token = null;
            _auth._sessionGeneration++;
            _auth._accountSessionEpoch++;
            _auth._setAuthState(AuthState.authenticated);
            if (user.legalConsentsActive) {
              _auth._onAuthenticated();
            } else {
              await _auth._cleanup._clearConsentDependentLocalData(user);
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
          final candidate = _auth._authSessionCandidate(
            stored.token!,
            Map<String, dynamic>.from(decoded),
          );
          if (prefs != null) {
            await _auth._cleanup
                ._clearLegacyEduPasswords(prefs, candidate.user);
          }
          final restored = _AuthSessionCandidate(
              candidate.token, candidate.user,
              refreshToken: stored.refreshToken,
              accessTokenExpiresAt: stored.accessTokenExpiresAt,
              refreshTokenExpiresAt: stored.refreshTokenExpiresAt);
          _auth._commitAuthSession(restored);
          var restoredState = AuthState.authenticated;
          if (stored.accessTokenExpiresAt != null &&
              !stored.accessTokenExpiresAt!.isAfter(DateTime.now()) &&
              stored.refreshToken != null &&
              stored.refreshToken!.isNotEmpty) {
            _auth._setAuthState(AuthState.recovering);
            final refreshed = await _auth.refreshSession();
            if (refreshed) {
              restoredState = AuthState.authenticated;
            } else if (_auth._refreshTerminalFailure) {
              await _auth._cleanup._clearStoredAuth();
              _auth._token = null;
              _auth._refreshToken = null;
              _auth._user = null;
              restoredState = AuthState.expired;
            } else {
              // 网络错误时保留凭据，等待下一次请求或下次启动继续恢复。
              restoredState = AuthState.recoveryFailed;
            }
          }
          _auth._setAuthState(restoredState);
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
            _auth._onAuthenticated();
          } else if (restoredState == AuthState.authenticated) {
            await _auth._cleanup
                ._clearConsentDependentLocalData(candidate.user);
          }
        } else if (stored.token != null && stored.userJson == null) {
          _auth._setAuthState(AuthState.recovering);
          final recoveryState = await _recoverUserWithToken(stored.token!);
          _auth._setAuthState(recoveryState);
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
            await _auth._cleanup._clearStoredAuth();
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
            await _auth._cleanup._clearStoredAuth();
          }
          _auth._setAuthState(AuthState.guest);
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
        await _auth._cleanup._clearCorruptedStoredAuth();
      }
      _auth._setAuthState(AuthState.guest);
    }
    _auth._initialized = true;
    if (_auth._user?.legalConsentsActive ?? false) {
      await KeepAliveService.instance.syncAuthToken(_auth._token);
    }
    _notify();
  }

  Future<AuthState> _recoverUserWithToken(String token) async {
    final accountEpoch = _auth._accountSessionEpoch;
    final cancelToken = CancelToken();
    final budgetTimer = Timer(const Duration(seconds: 10), () {
      cancelToken.cancel('Auth recovery cumulative budget exceeded (10s)');
    });
    try {
      final dio = Dio(BaseOptions(
        baseUrl: _auth._dio.options.baseUrl,
        headers: {'Authorization': 'Bearer $token'},
        connectTimeout: const Duration(seconds: 10),
        receiveTimeout: const Duration(seconds: 10),
        sendTimeout: const Duration(seconds: 10),
      ));
      final response = await dio.get('/user/profile', cancelToken: cancelToken);
      if (response.statusCode == 200 && response.data != null) {
        final userJson = Map<String, dynamic>.from(response.data);
        final candidate = _auth._authSessionCandidate(token, userJson);
        await _auth._saveAuthCandidate(candidate,
            expectedAccountEpoch: accountEpoch);
        if (_auth._accountSessionEpoch != accountEpoch) {
          return AuthState.recoveryFailed;
        }
        _auth._commitAuthSession(candidate);
        _auth._onAuthenticated();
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
}
