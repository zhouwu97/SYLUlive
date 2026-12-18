part of 'competition_center_screen.dart';

class _CompetitionCenterController extends ChangeNotifier {
  bool _disposed = false;
  bool get _active => !_disposed;
  void _change(VoidCallback update) {
    update();
    notifyListeners();
  }

  static const int _pageSize = 20;

  final _searchController = TextEditingController();
  final _scrollController = ScrollController();
  List<CompetitionCategory> _categories = [];
  List<CompetitionEvent> _events = [];
  List<CompetitionCandidateGroup> _candidateGroups = [];
  CompetitionCatalogSummary _candidateCatalog =
      const CompetitionCatalogSummary();
  final Set<int> _joinedEventIds = {};
  final Set<int> _addingEventIds = {};
  Timer? _searchDebounce;
  bool _categoriesLoading = true;
  bool _overviewLoading = true;
  bool _eventsLoading = true;
  bool _stateLoading = false;
  bool _loadingMore = false;
  String? _categoriesError;
  String? _overviewError;
  String? _eventsError;
  String? _stateError;
  int _deadlineSoonCount = 0;
  int _registrationPendingCount = 0;
  int _eventTotal = 0;
  int _currentPage = 1;
  int _requestSerial = 0;
  int _dashboardRequestSerial = 0;
  int _stateRequestSerial = 0;
  bool _hasMore = false;
  bool _profileReady = false;

  /// 候选接口返回的空结果原因（profile_incomplete / cluster_unmapped / no_candidate）。
  /// 没有它时「没匹配到」与「画像没准备好」在前端长得一模一样，都只是一片空白。
  String? _candidateReasonCode;

  /// 画像就绪还缺哪些字段，用于给出可操作的引导。
  List<String> _candidateMissingFields = const [];

  /// 候选接口不可用（404/5xx）时为 true：必须显式提示并允许切回全部，
  /// 而不是把失败伪装成「没有符合条件的比赛」。
  bool _candidateUnavailable = false;
  String? _categorySlug;
  final Set<String> _recommendations = {};
  final Set<String> _recognitions = {};
  final Set<String> _sources = {};
  int? _calendarCount;
  CompetitionDashboardSummary? _competitionDashboard;
  bool _dashboardLoading = false;
  String? _dashboardError;
  int? _sessionGeneration;

  String _studentFocusFilter = 'all';

  /// 候选链路埋点。只上报、不参与任何判定，失败静默。
  late CompetitionSignalService _signals;
  String _candidateAlgorithmVersion = '';

  final AuthProvider auth;
  final CompetitionRepository repository;
  _CompetitionCenterController(this.auth)
      : repository = CompetitionRepository(auth.dio) {
    DomainChangeBus.instance.addListener(_handleDomainChange);
    _signals = CompetitionSignalService(auth.dio);
    _searchController.addListener(_onSearchChanged);
    _scrollController.addListener(_onScroll);
    _loadAll();
  }

  void sessionChanged(int generation) {
    if (_sessionGeneration == null) {
      _sessionGeneration = generation;
    } else if (_sessionGeneration != generation) {
      _sessionGeneration = generation;
      _dashboardRequestSerial++;
      _stateRequestSerial++;
      _competitionDashboard = null;
      _dashboardError = null;
      _calendarCount = null;
      _profileReady = false;
      _joinedEventIds.clear();
      _addingEventIds.clear();
      _loadUserState();
      _loadCompetitionDashboard();
    }
  }

  @override
  void dispose() {
    DomainChangeBus.instance.removeListener(_handleDomainChange);
    _searchDebounce?.cancel();
    _searchController.removeListener(_onSearchChanged);
    _searchController.dispose();
    _scrollController.dispose();
    _disposed = true;
    super.dispose();
  }

  void _handleDomainChange() {
    if (!_active ||
        DomainChangeBus.instance.lastChange != DomainChange.competitionPlan) {
      return;
    }
    unawaited(_loadUserState());
    unawaited(_loadCompetitionDashboard());
  }

  Future<void> _loadAll() async {
    await Future.wait([
      _loadCategories(),
      _loadOverview(),
      _loadEvents(reset: true),
      _loadUserState(),
      _loadCompetitionDashboard(),
    ]);
  }

  Future<void> _loadCompetitionDashboard() async {
    final request = ++_dashboardRequestSerial;

    if (!auth.isLoggedIn) {
      if (_active) {
        _change(() {
          _competitionDashboard = null;
          _dashboardLoading = false;
          _dashboardError = null;
        });
      }
      return;
    }
    if (_active) {
      _change(() {
        _dashboardLoading = true;
        _dashboardError = null;
      });
    }
    try {
      final response = await repository.dashboard();
      if (!_active || request != _dashboardRequestSerial) return;
      _change(() {
        _competitionDashboard = CompetitionDashboardSummary.fromJson(
          Map<String, dynamic>.from(response.data as Map),
        );
        _dashboardLoading = false;
      });
    } catch (error) {
      if (!_active || request != _dashboardRequestSerial) return;
      _change(() {
        _dashboardLoading = false;
        _dashboardError = error is DioException
            ? AppFeedback.dioErrorMessage(error, fallback: '竞赛档案加载失败')
            : '竞赛档案数据解析失败';
      });
    }
  }

  void _onSearchChanged() {
    if (_active) _change(() {});
    _searchDebounce?.cancel();
    _searchDebounce = Timer(const Duration(milliseconds: 400), () {
      _loadEvents(reset: true);
    });
  }

  void _submitSearch() {
    _searchDebounce?.cancel();
    _loadEvents(reset: true);
  }

  void _onScroll() {
    if (_scrollController.position.extentAfter < 320 &&
        _hasMore &&
        !_eventsLoading &&
        !_loadingMore) {
      _loadEvents(reset: false);
    }
  }

  Future<void> _loadCategories() async {
    if (_active) {
      _change(() {
        _categoriesLoading = true;
        _categoriesError = null;
      });
    }
    try {
      final response = await repository.categories();
      if (!_active) return;
      _change(() {
        _categories = ((response.data as List?) ?? [])
            .map((e) => CompetitionCategory.fromJson(e))
            .toList();
        _categoriesLoading = false;
      });
    } catch (error) {
      if (!_active) return;
      _change(() {
        _categoriesLoading = false;
        _categoriesError = error is DioException
            ? AppFeedback.dioErrorMessage(error, fallback: '分类加载失败')
            : '分类数据解析失败';
      });
    }
  }

  Future<void> _loadOverview() async {
    if (_active) {
      _change(() {
        _overviewLoading = true;
        _overviewError = null;
      });
    }
    try {
      final response = await repository.overview();
      final data = Map<String, dynamic>.from(response.data as Map);
      if (!_active) return;
      _change(() {
        _deadlineSoonCount =
            (data['deadline_soon_count'] as num?)?.toInt() ?? 0;
        _registrationPendingCount = ((data['registration_pending_count'] ??
                    data['time_pending_count']) as num?)
                ?.toInt() ??
            0;
        _overviewLoading = false;
      });
    } catch (error) {
      if (!_active) return;
      _change(() {
        _overviewLoading = false;
        _overviewError = error is DioException
            ? AppFeedback.dioErrorMessage(error, fallback: '统计加载失败')
            : '统计数据解析失败';
      });
    }
  }

  Future<void> _loadUserState() async {
    final request = ++_stateRequestSerial;

    if (!auth.isLoggedIn) {
      if (_active) {
        _change(() {
          _calendarCount = null;
          _profileReady = false;
          _stateError = null;
          _joinedEventIds.clear();
        });
      }
      return;
    }
    if (_active) _change(() => _stateLoading = true);
    try {
      final response = await repository.userState();
      final data = Map<String, dynamic>.from(response.data as Map);
      final joined = ((data['joined_event_ids'] as List?) ?? []).map(
        (value) => (value as num).toInt(),
      );
      if (!_active || request != _stateRequestSerial) return;
      _change(() {
        _calendarCount = (data['calendar_count'] as num?)?.toInt() ?? 0;
        _profileReady = data['profile_ready'] == true;
        _joinedEventIds
          ..clear()
          ..addAll(joined);
        _stateLoading = false;
        _stateError = null;
        // 刻意不再自动切回「全部」：静默切换会让用户以为自己点错了，
        // 也看不到任何解释。保持选中，由候选提示区给出明确的未就绪引导。
      });
    } catch (error) {
      if (_active && request == _stateRequestSerial) {
        _change(() {
          _stateLoading = false;
          _stateError = error is DioException
              ? AppFeedback.dioErrorMessage(error, fallback: '计划状态加载失败')
              : '计划状态解析失败';
        });
      }
    }
  }

  Future<void> _loadEvents({required bool reset}) async {
    final request = ++_requestSerial;
    final nextPage = reset ? 1 : _currentPage + 1;
    if (_active) {
      _change(() {
        if (reset) {
          _eventsLoading = true;
          _eventsError = null;
          _events = [];
          _candidateGroups = [];
        } else {
          _loadingMore = true;
        }
      });
    }
    try {
      final isFit = _studentFocusFilter == 'fit';
      final response = await repository.events(
          isFit: isFit,
          filters: _queryParams(),
          page: nextPage,
          pageSize: _pageSize);
      final data = Map<String, dynamic>.from(response.data as Map);
      final candidateGroups = isFit
          ? ((data['groups'] as List?) ?? const [])
              .whereType<Map>()
              .map(
                (group) => CompetitionCandidateGroup.fromJson(
                  Map<String, dynamic>.from(group),
                ),
              )
              .toList(growable: false)
          : const <CompetitionCandidateGroup>[];
      final items = isFit
          ? candidateGroups.expand((group) => group.items).toList()
          : ((data['items'] as List?) ?? [])
              .map(
                (item) => CompetitionEvent.fromJson(
                  Map<String, dynamic>.from(item as Map),
                ),
              )
              .toList();
      final total = (data['total'] as num?)?.toInt() ?? items.length;
      final serverHasMore = data['has_more'] == true;
      final algorithmVersion =
          isFit ? data['algorithm_version']?.toString() ?? '' : '';
      final reasonCode = isFit ? data['reason_code']?.toString() : null;
      final missingFields = isFit
          ? ((data['missing_fields'] as List?) ?? const [])
              .map((value) => '$value')
              .toList(growable: false)
          : const <String>[];
      if (!_active || request != _requestSerial) return;
      _change(() {
        if (reset) {
          _events = items;
          _candidateGroups = candidateGroups;
        } else {
          final byId = {for (final event in _events) event.id: event};
          for (final event in items) {
            byId[event.id] = event;
          }
          _events = byId.values.toList();
          if (isFit) {
            _candidateGroups = _mergeCandidateGroups(
              _candidateGroups,
              candidateGroups,
            );
          }
        }
        if (!isFit) {
          _candidateGroups = [];
        } else {
          _candidateCatalog = CompetitionCatalogSummary.fromJson(
            data['catalog'] is Map
                ? Map<String, dynamic>.from(data['catalog'] as Map)
                : null,
          );
          _profileReady = data['profile_ready'] == true;
          _candidateReasonCode = reasonCode;
          _candidateMissingFields = missingFields;
          _candidateUnavailable = false;
          _candidateAlgorithmVersion = algorithmVersion;
        }
        _eventTotal = total;
        _currentPage = nextPage;
        // 候选接口由服务端给出 has_more（含总数与去重条数不一致的情况），
        // 客户端不要再自己推断；其余列表接口仍沿用「返回不足一页即到底」的兜底判断。
        _hasMore = isFit
            ? serverHasMore
            : items.length >= _pageSize && _events.length < total;
        _eventsLoading = false;
        _loadingMore = false;
        _eventsError = null;
      });
      // 曝光上报放在 setState 之后、且不 await：埋点不能影响列表呈现。
      if (isFit && items.isNotEmpty) {
        unawaited(
          _signals.recordImpressions(
            items,
            algorithmVersion: _candidateAlgorithmVersion,
          ),
        );
      }
    } catch (error) {
      if (!_active || request != _requestSerial) return;
      _change(() {
        _eventsLoading = false;
        _loadingMore = false;
        final isFit = _studentFocusFilter == 'fit';
        final statusCode =
            error is DioException ? error.response?.statusCode : null;
        // 候选接口在开关关闭的环境里根本没有注册（404），
        // 服务端异常时则是 5xx。这两种情况必须说「服务不可用」，
        // 不能让用户看到「暂时没有符合条件的比赛」而去反复调整筛选条件。
        final unavailable = isFit &&
            (statusCode == 404 ||
                statusCode == 500 ||
                statusCode == 502 ||
                statusCode == 503 ||
                statusCode == 504);
        if (isFit) {
          _candidateUnavailable = unavailable;
          _eventsError = unavailable
              ? '匹配服务暂不可用，可以先浏览全部比赛'
              : (error is DioException
                  ? AppFeedback.dioErrorMessage(error, fallback: '匹配服务加载失败')
                  : '比赛数据解析失败');
          return;
        }
        _eventsError = error is DioException
            ? AppFeedback.dioErrorMessage(error, fallback: '比赛加载失败')
            : '比赛数据解析失败';
      });
    }
  }

  List<CompetitionCandidateGroup> _mergeCandidateGroups(
    List<CompetitionCandidateGroup> current,
    List<CompetitionCandidateGroup> incoming,
  ) {
    final order = <String>[
      'major_match',
      'college_match',
      'general_match',
    ];
    final byKey = <String, CompetitionCandidateGroup>{
      for (final group in current) group.key: group,
    };
    for (final group in incoming) {
      final previous = byKey[group.key];
      final items = <int, CompetitionEvent>{
        for (final item in previous?.items ?? const <CompetitionEvent>[])
          item.id: item,
      };
      for (final item in group.items) {
        items[item.id] = item;
      }
      byKey[group.key] = CompetitionCandidateGroup(
        key: group.key,
        label: group.label,
        count: group.count,
        items: items.values.toList()
          ..sort((a, b) => a.ruleOrder.compareTo(b.ruleOrder)),
      );
    }
    return [
      for (final key in order)
        if (byKey[key] != null) byKey[key]!,
    ];
  }

  Map<String, dynamic> _queryParams() {
    final params = <String, dynamic>{
      if (_searchController.text.trim().isNotEmpty)
        'keyword': _searchController.text.trim(),
      if (_categorySlug != null) 'category_slug': _categorySlug,
      if (BetaReleasePolicy.competitionRecommendations &&
          _recommendations.isNotEmpty)
        'recommendation_level': _recommendations.join(','),
      if (_recognitions.isNotEmpty)
        'school_recognition_status': _recognitions.join(','),
      if (_sources.isNotEmpty) 'source_channel': _sources.join(','),
    };

    switch (_studentFocusFilter) {
      case 'recommended':
        if (BetaReleasePolicy.competitionRecommendations &&
            _recommendations.isEmpty) {
          params['recommendation_level'] = 'S,A,B+';
        }
        break;
      case 'deadline':
        params['date_status'] = 'deadline_soon';
        break;
      case 'recognized':
        if (_recognitions.isEmpty) {
          params['school_recognition_status'] = 'recognized';
        }
        break;
      case 'fit':
        break;
      case 'pending':
        params['date_status'] = 'time_pending';
        break;
    }
    return params;
  }

  void _resetFilters() {
    _searchDebounce?.cancel();
    _searchController.clear();
    _searchDebounce?.cancel();
    _change(() {
      _categorySlug = null;
      _recommendations.clear();
      _recognitions.clear();
      _sources.clear();
      _studentFocusFilter = 'all';
    });
    _loadEvents(reset: true);
  }

  String get _filterSummary {
    final parts = <String>[];
    if (_categorySlug != null) {
      final category = _categories
          .where((item) => item.slug == _categorySlug)
          .cast<CompetitionCategory?>()
          .firstOrNull;
      if (category != null) parts.add(category.name);
    }
    if (BetaReleasePolicy.competitionRecommendations) {
      parts.addAll(_recommendations.map((e) => '$e推荐'));
    }
    parts.addAll(_recognitions.map(competitionRecognitionLabel));
    parts.addAll(_sources.map(_sourceLabel));
    if (parts.isEmpty) return '全部比赛';
    if (parts.length <= 3) return parts.join(' · ');
    return '已选 ${parts.length} 项';
  }

  void _switchToAllEvents() {
    _change(() {
      _studentFocusFilter = 'all';
      _candidateReasonCode = null;
      _candidateMissingFields = const [];
      _candidateUnavailable = false;
    });
    _loadEvents(reset: true);
  }

  Future<bool?> add(int eventId) async {
    final generation = auth.sessionGeneration;
    _change(() => _addingEventIds.add(eventId));
    try {
      final response = await repository.copyToCalendar(eventId);
      if (!_active || generation != auth.sessionGeneration) return null;
      final alreadyExists = response.data is Map &&
          (response.data as Map)['already_exists'] == true;
      _change(() {
        _joinedEventIds.add(eventId);
        if (!alreadyExists) {
          _calendarCount = (_calendarCount ?? 0) + 1;
        }
      });
      DomainChangeBus.instance.emit(DomainChange.competitionPlan);
      // 只在「真的新增」时记转化；重复点击导致 already_exists 不算一次转化。
      if (!alreadyExists) {
        CompetitionEvent? target;
        for (final item in _events) {
          if (item.id == eventId) {
            target = item;
            break;
          }
        }
        if (target != null) {
          unawaited(
            _signals.recordCalendarAdd(
              target,
              position: _events.indexOf(target),
              algorithmVersion: _candidateAlgorithmVersion,
            ),
          );
        }
      }
      return alreadyExists;
    } finally {
      if (_active && generation == auth.sessionGeneration) {
        _change(() => _addingEventIds.remove(eventId));
      }
    }
  }

  Future<void> applyFilters(_CompetitionFilterResult result) async {
    _change(() {
      _categorySlug = result.categorySlug;
      _recommendations
        ..clear()
        ..addAll(result.recommendations);
      _recognitions
        ..clear()
        ..addAll(result.recognitions);
      _sources
        ..clear()
        ..addAll(result.sources);
    });
    await _loadEvents(reset: true);
  }
}
