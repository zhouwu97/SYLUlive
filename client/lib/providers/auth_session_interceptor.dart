part of 'auth_provider.dart';

extension _SessionInterceptor on _AuthSession {
  void _installSessionInterceptor() {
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
  }

  static String? _tokenFingerprint(String? token) {
    if (token == null || token.isEmpty) return null;
    return sha256.convert(utf8.encode(token)).toString().substring(0, 8);
  }
}
