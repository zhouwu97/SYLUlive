part of 'agent_tools.dart';

/// 每次发送只创建一份，复用进行中的请求和已经选定的本轮数据。
class _SchoolReads {
  _SchoolReads(this.tools, this.budget);
  final AgentTools tools;
  final AgentBudget budget;
  final _refreshes = <String, Future<String?>>{};
  final _prompted = <String>{};
  final _terms = <String, GradeCacheEntry>{};
  CreditRequirementCacheEntry? _credits;
  ErkeSnapshot? _erke;
  ErkeRepository? _erkeRepo;
  final _extraErkeYears = <String, Future<ErkeToolYear?>>{};
  Future<({EduAcademicSituation? data, DateTime? cachedAt})>? _situation;
  String? _physicalYear;
  final _years = <String, Future<Data?>>{};
  Future<bool>? _login;

  /// 成绩和学分要求共用教务会话，每轮只弹一次登录。
  Future<bool>? _academicLogin;

  String get student => tools.student;
  String get uid => tools.user.toString();
  bool get active => tools._canReadPersonal && budget.active;

  void _check() {
    if (!active) throw const AiEndpointException('会话已结束');
  }

  Future<Data> read(String name, Data args, AgentStep step) async {
    void progress(String detail) {
      step.detail = detail;
      tools.onProgress();
    }

    final began = budget.elapsed;
    final sources = schoolSources[name]!;
    final errors = await Future.wait(
        [for (final source in sources) _snapshot(source, progress)]);
    _check();
    final result = await _result(name, args, errors, began);
    _check();
    return result;
  }

  // 成功后本轮使用同一份快照。失败只有在调用方再次明确查询时重试，
  // 已询问登录的来源不能反复弹窗。
  Future<String?> _snapshot(
      String source, ValueChanged<String> progress) async {
    final request =
        _refreshes.putIfAbsent(source, () => _refresh(source, progress));
    var keep = false;
    try {
      final error = await request;
      // 衍生计算沿用已经交付的本机快照及其刷新错误，避免两种口径混算。
      keep = error == null ||
          _prompted.contains(source) ||
          switch (source) {
            'grades' => _terms.isNotEmpty,
            'credit_requirements' => _credits != null,
            'erke' => _erke != null,
            _ => false,
          };
      return error;
    } finally {
      if (!keep && identical(_refreshes[source], request)) {
        _refreshes.remove(source);
      }
    }
  }

  // 毕业要求同时读取两个系统。弹窗依次显示，等待用户不占用工具时限。
  Future<bool> _prompt(Future<bool> Function() open) async {
    if (_login != null) await _login;
    _check();
    // 等用户填写密码的时间不计入本轮耗时。
    final watches = [tools.turn.watch, tools.turn.steps.last.watch];
    for (final watch in watches) {
      watch.stop();
    }
    try {
      return await (_login = budget.userWait(open()));
    } finally {
      _login = null;
      for (final watch in watches) {
        watch.start();
      }
    }
  }

  Future<String?> _refresh(String source, ValueChanged<String> progress) async {
    String? error;
    try {
      if (source == 'grades' || source == 'credit_requirements') {
        error = await _academic(source, progress);
      } else {
        error = await _withPassword(source, progress);
      }
    } on TimeoutException {
      error = '学校超时';
    } catch (_) {
      error = '学校拉取失败';
    }
    _check();
    if (source == 'grades' && error != null) {
      await _cachedGrades();
    } else if (source == 'credit_requirements' && error != null) {
      _credits = await tools.edu.restoreCachedCreditRequirements();
    } else if (source == 'erke' && student.isNotEmpty) {
      final store = ErkeCacheStore(appUserId: uid, sourceAccountId: student);
      try {
        _erke = await store.loadSnapshot();
      } finally {
        await store.close();
      }
      if (_erke?.isPartial == true) error ??= '第二课堂部分更新失败';
    }
    return error;
  }

  Future<String?> _academic(
      String source, ValueChanged<String> progress) async {
    final grades = source == 'grades';
    final deadline = budget.elapsed + Duration(seconds: grades ? 25 : 15);
    var prompted = false;
    var skipped = false;
    Future<OperationResult<T>?> request<T>(
        Future<OperationResult<T>?> Function() fetch) async {
      // 学期列表与所有成绩请求共用截止点，登录后也不重新计时。
      Future<OperationResult<T>?> run() async {
        _check();
        final left = deadline - budget.elapsed;
        if (left <= Duration.zero) throw TimeoutException('学校超时');
        final result = await fetch().timeout(left);
        _check();
        return result;
      }

      final result = await run();
      const loginCodes = {
        'ACADEMIC_SESSION_NOT_READY',
        'ACADEMIC_DISCONNECTED',
        'CREDENTIALS_REQUIRED',
        'UNAUTHENTICATED',
        'SESSION_EXPIRED',
        'INVALID_CREDENTIALS',
        'CAPTCHA_REQUIRED',
        'CAPTCHA_EXPIRED',
        'ACADEMIC_AUTH_CREDENTIALMISSING',
        'ACADEMIC_AUTH_CREDENTIALREJECTED',
        'ACADEMIC_AUTH_SESSIONEXPIRED',
        'ACADEMIC_AUTH_CHALLENGEREQUIRED',
      };
      if (prompted || !loginCodes.contains(result?.errorCode?.toUpperCase())) {
        return result;
      }
      prompted = true;
      _prompted.add(source);
      progress('等待教务登录');
      if (!await _prompt(
          () => _academicLogin ??= tools.openAcademicLogin(student))) {
        skipped = true;
        return null;
      }
      progress('正在从教务拉取');
      return run();
    }

    if (!grades) {
      progress('正在从教务拉取学分要求');
      final result = await request(
          () => tools.edu.fetchCreditRequirements(forceRefresh: true));
      if (skipped) return '已跳过教务登录';
      if (result?.success != true) return '学分要求拉取失败';
      _credits = CreditRequirementCacheEntry(
          data: result!.data!, updatedAt: DateTime.now());
      return null;
    }
    progress('正在从教务拉取学期列表');
    final terms = await request(tools.edu.getAcademicTerms);
    if (skipped) return '已跳过教务登录';
    if (terms?.success != true || terms!.data!.isEmpty) return '学期列表获取失败';
    final list = terms.data!;
    var failed = 0;
    for (final (i, term) in list.indexed) {
      final year = term.localYear;
      final semester = term.localSemester;
      if (year == null || semester == null) {
        failed++;
        continue;
      }
      progress('正在从教务拉取 ${i + 1}/${list.length} 学期');
      final result = await request(() => tools.edu.fetchGrades(year, semester));
      if (skipped) return '已跳过教务登录';
      if (result?.success == true) {
        _terms['${year}_$semester'] =
            GradeCacheEntry(grades: result!.data!, updatedAt: DateTime.now());
      } else {
        failed++;
      }
    }
    return failed == 0 ? null : '$failed 个学期拉取失败';
  }

  Future<void> _cachedGrades() async {
    final store = AcademicCacheStore(
        appUserId: uid,
        sourceAccountId: student,
        identityNamespace: tools.edu.academicIdentityNamespace);
    try {
      final snapshot = await store.readSnapshot();
      _check();
      for (final term in snapshot?.terms.values ?? <AcademicTermSnapshot>[]) {
        _terms[term.termId] ??=
            tools.edu.getCachedGrades(term.year, term.semester) ??
                GradeCacheEntry(
                    grades: term.grades.map(EduGrade.fromJson).toList(),
                    updatedAt: term.fetchedAt);
      }
    } on PersonalSnapshotStoreException {
      // 密文损坏时仍可使用本次已取得的成绩和当前学期内存数据。
    } finally {
      await store.close();
    }
    _check();
    final schedule = tools.schedule;
    final entry = tools.edu
        .getCachedGrades(schedule.selectedYear, schedule.selectedSemester);
    if (entry != null) {
      _terms['${schedule.selectedYear}_${schedule.selectedSemester}'] ??= entry;
    }
  }

  /// 官方绩点和在读、未通过门数。成绩没拉到时不再请求学校，只看本机缓存。
  Future<({EduAcademicSituation? data, DateTime? cachedAt})> _loadSituation(
      bool live, Duration began) async {
    // 单个工具满 30 秒会中止整轮，成绩和官方绩点合计留在 27 秒内。
    final left = began + const Duration(seconds: 27) - budget.elapsed;
    if (live) {
      try {
        final result = await tools.edu
            .fetchAcademicSituation(forceRefresh: true)
            .timeout(left);
        _check();
        if (result.success) return (data: result.data, cachedAt: null);
      } on TimeoutException {
        _check();
      }
    }
    final cached = await tools.edu.restoreCachedAcademicSituation();
    return (data: cached?.data, cachedAt: cached?.updatedAt);
  }

  Future<List<String>?> _savedPasswords(String target) async {
    if (student.isEmpty || !active) return null;
    try {
      if (target == 'erke') {
        final saved = await DeviceCredentialStore().readErke(student);
        return saved == null ? null : [saved.casPassword, saved.erkePassword];
      }
      final saved = await PhysicalCredentialStore().read(student);
      return saved == null ? null : [saved];
    } catch (_) {
      // 安全存储读取失败时仍可手动登录，不清除原凭据。
      return null;
    }
  }

  Future<String?> _withPassword(
      String source, ValueChanged<String> progress) async {
    if (student.isEmpty) return '未获取到学号';
    final erke = source == 'erke';
    final label = erke ? '第二课堂' : '体测';
    Future<SyncLoginError?> fetch(List<String> passwords) async {
      _check();
      progress('正在从$label拉取');
      var expired = false;
      return _fetchWithPassword(source, passwords, () => active && !expired)
          .timeout(const Duration(seconds: 15), onTimeout: () {
        expired = true;
        throw TimeoutException('学校超时');
      });
    }

    final saved = await _savedPasswords(source);
    SyncLoginError? failure;
    if (saved != null) {
      failure = await fetch(saved);
      if (failure == null) return null;
      if (failure.field == null) return '$label拉取失败';
    }
    _check();
    _prompted.add(source);
    progress('等待$label登录');
    String? reason;
    final completed = await _prompt(() => tools.openSyncLogin(
            label,
            student,
            erke ? const ['统一认证密码', '第二课堂密码'] : const ['体测密码'],
            failure == SyncLoginError.cas || failure == SyncLoginError.physical,
            (passwords, save) async {
          try {
            final error = await fetch(passwords);
            if (error != null) {
              progress('等待$label登录');
              return error;
            }
          } on TimeoutException {
            reason = '学校超时';
            return null;
          }
          _check();
          try {
            if (erke) {
              final store = DeviceCredentialStore();
              if (save) {
                await store.writeErke(
                    student,
                    DeviceErkeCredentials(
                        casPassword: passwords.first,
                        erkePassword: passwords.last));
              } else {
                await store.deleteErke(student);
              }
            } else {
              final store = PhysicalCredentialStore();
              if (save) {
                await store.write(student, passwords.single);
              } else {
                await store.delete(student);
              }
            }
          } catch (_) {
            return save ? SyncLoginError.save : SyncLoginError.delete;
          }
          return null;
        }));
    return completed ? reason : '已跳过$label登录';
  }

  Future<SyncLoginError?> _fetchWithPassword(
      String source, List<String> passwords, bool Function() current) async {
    if (source == 'physical_tests') {
      final service = PhysicalDataSyncService();
      try {
        final result = await service.syncLatest(
            appUserId: uid,
            sourceAccountId: student,
            isCurrent: current,
            password: passwords.single);
        if (!result.success) {
          return switch (result.errorCode) {
            'physical_credential_invalid' => SyncLoginError.physical,
            'network_unavailable' => SyncLoginError.network,
            _ => SyncLoginError.failed,
          };
        }
        if (current()) {
          _physicalYear = result.year;
          // 同轮重查前读到的旧成绩或空记录不能作为刚同步的结果。
          _years.remove(result.year);
        }
      } finally {
        service.close();
      }
      return null;
    }
    final vpn = WebVpnService();
    final cache = ErkeCacheStore(appUserId: uid, sourceAccountId: student);
    try {
      final repo = ErkeRepository(
          vpnService: vpn, cacheStore: cache, isCurrent: current);
      if (!await repo.loginAndFetch(student, passwords.first, passwords.last)) {
        return switch (repo.failureCategory) {
          ErkeFetchFailureCategory.credentialInvalid => SyncLoginError.cas,
          ErkeFetchFailureCategory.erkeLoginFailed => SyncLoginError.erke,
          ErkeFetchFailureCategory.networkUnavailable => SyncLoginError.network,
          ErkeFetchFailureCategory.unknown => SyncLoginError.failed,
        };
      }
      if (current()) {
        // 保留本轮已有登录，只有指定未缓存学年时才追加学校查询。
        _erkeRepo = repo;
        unawaited(tools.cancel.whenCancel.then((_) async {
          repo.resetLiveSession();
          vpn.dispose();
          await cache.close();
        }));
      }
      return null;
    } finally {
      if (_erkeRepo == null) {
        vpn.dispose();
        await cache.close();
      }
    }
  }
}
