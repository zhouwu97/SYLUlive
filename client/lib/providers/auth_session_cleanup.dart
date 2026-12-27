part of 'auth_provider.dart';

class _SessionCleanup {
  _SessionCleanup(this._auth, this._notify);
  final _AuthSession _auth;
  final VoidCallback _notify;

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

  Future<void> _clearConsentDependentLocalData(User user) async {
    // 补签期间暂停后台查询，确认新版协议后仍可用本账号的 U净 会话。
    await _clearLaundryConnection(user.id,
        keepSession: user.legalConsentsRequired);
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
        (_auth._sessionGeneration != expectedGeneration ||
            _auth._token != expectedToken ||
            (expectedAccountEpoch != null &&
                _auth._accountSessionEpoch != expectedAccountEpoch))) {
      return;
    }
    if (!skipMutationQueue) {
      await _auth._enqueueAuthMutation(() => _clearLocalSession(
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
    final hadSession = _auth._token != null || _auth._user != null;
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
          'sessionEpoch': expectedAccountEpoch ?? _auth._accountSessionEpoch,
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
        'sessionEpoch': expectedAccountEpoch ?? _auth._accountSessionEpoch,
      },
    );

    // 凭据清除成功后先使旧请求失效，避免清理期间重新写入外部会话。
    if (hadSession) _auth._accountSessionEpoch++;
    await _clearPreviousAccountState();
    _auth._token = null;
    _auth._refreshToken = null;
    _auth._accessTokenExpiresAt = null;
    _auth._user = null;
    _auth._lastForbiddenRecovery = null;
    if (_auth._authState != AuthState.expired) {
      _auth._setAuthState(AuthState.guest);
    }
    if (hadSession) _auth._sessionGeneration++;
    _auth._applyAuthHeader();
    _notify();

    if (closeAccountContext) {
      try {
        await _auth._sessionCleanupCoordinator.closeCurrentSession();
      } catch (e) {
        debugPrint('关闭账号上下文失败: $e');
      }
    }

    if (!kIsWeb && _auth._cookieJar != null) {
      try {
        await _auth._cookieJar!.deleteAll();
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

  Future<void> _clearLaundryConnection(int account,
      {bool keepSession = false}) async {
    if (!AppPlatforms.current.isAndroid && !AppPlatforms.current.isIOS) return;
    try {
      await LaundryController.clearConnection(account, keepSession: keepSession);
    } catch (error) {
      debugPrint('清理洗衣连接失败: ${error.runtimeType}');
    }
  }

  Future<void> _clearPreviousAccountState() async {
    final account = _auth._user?.id;
    if (account != null) {
      await _clearLaundryConnection(account);
      try {
        await AgentApiStore(account).clear();
      } catch (error) {
        debugPrint('清理助手接口失败: ${error.runtimeType}');
      }
      try {
        await ReplySubmissionStore.shared.clear(account);
      } catch (error) {
        debugPrint('清理未确认评论失败: ${error.runtimeType}');
      }
      try {
        await AgentStore(account).clearChats();
      } catch (error) {
        debugPrint('清理助手历史对话失败: ${error.runtimeType}');
      }
      try {
        await ArticleDraftStore.clearAccount(account);
      } catch (error) {
        debugPrint('清理文章草稿失败: $error');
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
    await _auth._credentialStore.clear();
    await KeepAliveService.instance.syncAuthToken(null);
  }
}
