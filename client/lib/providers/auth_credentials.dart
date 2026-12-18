part of 'auth_provider.dart';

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
