part of '../admin_teacher_governance_screen.dart';

abstract class _GovernanceListTab extends StatefulWidget {
  const _GovernanceListTab({required this.revision});
  final int revision;
}

// 每个标签独立持有查询与分页位置。输入一变就作废旧请求，包含防抖等待期间。
abstract class _GovernanceListState<W extends _GovernanceListTab, T>
    extends State<W> with AutomaticKeepAliveClientMixin<W> {
  final _scroll = ScrollController();
  final List<T> _items = [];
  bool _loading = false;
  bool _loadingMore = false;
  bool _hasMore = true;
  String? _error;
  int _page = 0;
  int? _cursor;
  Timer? _debounce;
  CancelToken? _request;

  @override
  bool get wantKeepAlive => true;
  Future<GovernancePageResult<T>> _fetch(
      Dio dio, CancelToken token, int page, int? cursor);
  String get _failure;
  Widget _content(bool isDark);
  void _received(List<T> rows) {}
  @override
  void initState() {
    super.initState();
    _scroll.addListener(() {
      if (_scroll.position.extentAfter < 200 && _error == null) {
        _load(loadMore: true);
      }
    });
    _load();
  }

  @override
  void didUpdateWidget(covariant W oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.revision != widget.revision) _load();
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _request?.cancel();
    _scroll.dispose();
    super.dispose();
  }

  void _scheduleSearch() {
    _debounce?.cancel();
    _request?.cancel();
    _debounce = Timer(const Duration(milliseconds: 300), _load);
  }

  Future<void> _load({bool loadMore = false}) async {
    if (loadMore &&
        (!_hasMore ||
            _loading ||
            _loadingMore ||
            (_debounce?.isActive ?? false))) {
      return;
    }
    _debounce?.cancel();
    _request?.cancel();
    final token = _request = CancelToken();
    final page = loadMore ? _page + 1 : 1;
    setState(() {
      _loadingMore = loadMore;
      _loading = !loadMore;
      _error = null;
    });
    try {
      final next = await _fetch(context.read<AuthProvider>().dio, token, page,
          loadMore ? _cursor : null);
      if (!mounted || token.isCancelled) return;
      setState(() {
        if (!loadMore) _items.clear();
        _items.addAll(next.items);
        _cursor = next.nextCursor;
        _page = page;
        _hasMore = next.hasMore;
        _received(next.items);
        _loading = _loadingMore = false;
      });
    } catch (error) {
      if (!mounted || token.isCancelled) return;
      setState(() {
        _loading = _loadingMore = false;
        if (!loadMore) _items.clear();
        _error = GovernanceApiErrorMapper.format(error, fallback: _failure);
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    return _content(Theme.of(context).brightness == Brightness.dark);
  }
}

// 课程和别名均为单选查询。输入一变就取消当前查询并清空候选，防抖期间不能选到旧目标。
abstract class _GovernancePickerState<W extends StatefulWidget, T>
    extends State<W> {
  final _controller = TextEditingController();
  Timer? _debounce;
  CancelToken? _request;
  List<T> _options = const [];
  bool _isLoading = false;
  String? _error;

  String get _resource;
  Map<String, dynamic> get _filters => const {};
  T _decode(Map<String, dynamic> data);

  @override
  void dispose() {
    _debounce?.cancel();
    _request?.cancel();
    _controller.dispose();
    super.dispose();
  }

  void _search({bool debounce = false}) {
    _debounce?.cancel();
    _request?.cancel();
    setState(() {
      _options = const [];
      _isLoading = true;
      _error = null;
    });
    if (debounce) {
      _debounce = Timer(const Duration(milliseconds: 300), _load);
    } else {
      _load();
    }
  }

  Future<void> _load() async {
    final query = _controller.text.trim();
    final token = _request = CancelToken();
    try {
      final page = await readGovernancePage(
          context.read<AuthProvider>().dio, _resource, _decode,
          token: token,
          params: {..._filters, if (query.isNotEmpty) 'q': query});
      if (!mounted || token.isCancelled) return;
      setState(() {
        _options = page.items;
        _isLoading = false;
      });
    } catch (error) {
      if (!mounted || token.isCancelled) return;
      setState(() {
        _isLoading = false;
        _error = GovernanceApiErrorMapper.format(error, fallback: '搜索失败');
      });
    }
  }
}
