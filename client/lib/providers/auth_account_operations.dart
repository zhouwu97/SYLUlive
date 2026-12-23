part of 'auth_provider.dart';

mixin _AccountOperations on _AuthSession {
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
