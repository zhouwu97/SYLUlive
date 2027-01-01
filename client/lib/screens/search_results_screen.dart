import 'package:shenliyuan/widgets/app_card.dart';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../config/api_constants.dart';
import '../models/post.dart';
import '../models/user.dart';
import '../providers/auth_provider.dart';
import '../providers/theme_provider.dart';
import '../theme/app_theme_tokens.dart';
import '../widgets/app_choice_chip.dart';
import '../widgets/grouped_list_row.dart';
import '../widgets/settings/campus_segmented_control.dart';
import '../widgets/cached_avatar.dart';
import '../widgets/glass_container.dart';
import '../widgets/global_background_wrapper.dart';
import '../widgets/community_post_card.dart';
import '../utils/app_feedback.dart';
import '../utils/post_route.dart';
import 'user_home_screen.dart';
import 'package:shenliyuan/widgets/motion/app_refresh_indicator.dart';
import 'package:shenliyuan/theme/app_icons.dart';

class SearchResultsScreen extends StatefulWidget {
  final String query;
  final int boardId;

  const SearchResultsScreen({super.key, this.query = '', this.boardId = 1});

  @override
  State<SearchResultsScreen> createState() => _SearchResultsScreenState();
}

class _SearchResultsScreenState extends State<SearchResultsScreen> {
  static const int _pageSize = 20;

  late final TextEditingController _searchController;
  final FocusNode _searchFocusNode = FocusNode();
  final ScrollController _scrollController = ScrollController();
  AuthProvider? _authProvider;
  int? _accountId;
  int? _sessionGeneration;
  int _requestVersion = 0;
  CancelToken? _cancelToken;
  String _query = '';
  String _type = 'posts';
  String _sort = 'relevance';
  List<Post> _posts = [];
  List<User> _users = [];
  int _page = 1;
  int _total = 0;
  bool _isLoading = true;
  bool _isLoadingMore = false;
  bool _hasMore = true;
  String? _error;
  bool _hasInputError = false;

  /// 从搜索图标进来、还没输入过关键词。
  late bool _idle = widget.query.trim().isEmpty;

  @override
  void initState() {
    super.initState();
    _query = widget.query.trim();
    _searchController = TextEditingController(text: _query);
    _scrollController.addListener(_handleScroll);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final auth = context.watch<AuthProvider>();
    if (identical(auth, _authProvider) &&
        _accountId == auth.user?.id &&
        _sessionGeneration == auth.sessionGeneration) {
      return;
    }
    _authProvider = auth;
    _accountId = auth.user?.id;
    _sessionGeneration = auth.sessionGeneration;
    _search();
  }

  @override
  void dispose() {
    _requestVersion++;
    _cancelToken?.cancel();
    _searchController.dispose();
    _searchFocusNode.dispose();
    _scrollController
      ..removeListener(_handleScroll)
      ..dispose();
    super.dispose();
  }

  void _handleScroll() {
    if (!_scrollController.hasClients) return;
    if (_scrollController.position.pixels >=
        _scrollController.position.maxScrollExtent - 400) {
      _loadMore();
    }
  }

  Future<void> _submitSearch(String raw) async {
    final next = raw.trim();
    FocusScope.of(context).unfocus();
    setState(() {
      _query = next;
      _idle = false;
    });
    await _search();
  }

  Future<void> _changeType(String type) async {
    if (_type == type) return;
    setState(() {
      _type = type;
      _sort = 'relevance';
    });
    await _search();
  }

  Future<void> _changeSort(String sort) async {
    if (_sort == sort) return;
    setState(() => _sort = sort);
    await _search();
  }

  Future<void> _search() async {
    if (!mounted) return;
    final version = ++_requestVersion;
    _cancelToken?.cancel();
    _cancelToken = CancelToken();
    final inputError = _validateQuery();
    setState(() {
      _isLoading = inputError == null;
      _isLoadingMore = false;
      _error = inputError;
      _hasInputError = inputError != null;
      _page = 1;
      _total = 0;
      _hasMore = inputError == null;
      _posts = [];
      _users = [];
    });
    if (inputError == null) await _fetchPage(1, version);
  }

  String? _validateQuery() {
    if (_query.isEmpty) return '请输入搜索内容';
    final length = _query.runes.length;
    if (length > 64) return '搜索内容最多 64 个字符';
    if (RegExp(r'^[%_*?\\]+$').hasMatch(_query)) {
      return '搜索内容不能只包含通配符';
    }
    return null;
  }

  Future<void> _loadMore() async {
    if (_isLoading || _isLoadingMore || !_hasMore || _error != null) return;
    setState(() => _isLoadingMore = true);
    await _fetchPage(_page + 1, _requestVersion);
  }

  Future<void> _fetchPage(int page, int version) async {
    final auth = context.read<AuthProvider>();
    final sessionGeneration = auth.sessionGeneration;
    final accountId = auth.user?.id;
    final type = _type;
    bool isCurrent() =>
        mounted &&
        version == _requestVersion &&
        identical(auth, _authProvider) &&
        auth.sessionGeneration == sessionGeneration &&
        auth.user?.id == accountId;

    try {
      final response = await auth.dio.get(
        '/search',
        cancelToken: _cancelToken,
        queryParameters: {
          'q': _query,
          'type': _type,
          'sort': _sort,
          'page': page,
          'limit': _pageSize,
          'capabilities': 'poll_v1',
          if (_type == 'posts') 'board': widget.boardId,
        },
      );
      if (!isCurrent()) return;

      final items = (response.data['items'] as List?) ?? const [];
      final total = (response.data['total'] as num?)?.toInt() ?? items.length;
      // 先完整解析再提交，避免某条结果解析失败后留下半页数据。
      final posts = type == 'posts'
          ? items
              .map((item) =>
                  Post.fromJson(Map<String, dynamic>.from(item as Map)))
              .toList()
          : <Post>[];
      final users = type == 'users'
          ? items
              .map((item) =>
                  User.fromJson(Map<String, dynamic>.from(item as Map)))
              .toList()
          : <User>[];
      setState(() {
        _posts.addAll(posts);
        _users.addAll(users);
        _error = null;
        _total = total;
        _page = page;
        final loadedCount = _type == 'posts' ? _posts.length : _users.length;
        _hasMore = loadedCount < total && items.isNotEmpty;
        _isLoading = false;
        _isLoadingMore = false;
      });
    } catch (error) {
      if (!isCurrent()) return;
      setState(() {
        _error = error is DioException
            ? AppFeedback.dioErrorMessage(error, fallback: '搜索失败，请稍后重试')
            : '搜索结果暂时无法显示，请稍后重试';
        _isLoading = false;
        _isLoadingMore = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final themeProvider = context.watch<ThemeProvider>();
    final useCustomBackground = themeProvider.shouldShowCustomBackground;
    // 帖子结果铺在实色底上，和首页列表一致。
    final showsPosts = !_idle && _type == 'posts';
    final cleanLightMode = (!useCustomBackground || showsPosts) && !isDark;

    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: (cleanLightMode
              ? SystemUiOverlayStyle.dark
              : SystemUiOverlayStyle.light)
          .copyWith(
        statusBarColor: Colors.transparent,
        systemNavigationBarColor: Colors.transparent,
      ),
      child: Scaffold(
        backgroundColor: Colors.transparent,
        body: Stack(
          children: [
            Positioned.fill(
              child: showsPosts
                  ? ColoredBox(color: AppThemeTokens.of(context).card)
                  : const CustomBackgroundLayer(),
            ),
            SafeArea(
              child: Column(
                children: [
                  _buildTopBar(isDark),
                  if (!_idle) _buildFilters(),
                  Expanded(child: _buildResults(isDark)),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildTopBar(bool isDark) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 6, 16, 8),
      child: Row(
        children: [
          IconButton(
            tooltip: '返回',
            onPressed: () => Navigator.pop(context),
            icon: const BackButtonIcon(),
          ),
          const SizedBox(width: 6),
          Expanded(
            child: GlassContainer(
              borderRadius: 22,
              blur: 14,
              opacity: 0.88,
              child: TextField(
                key: const ValueKey('search-query-field'),
                controller: _searchController,
                focusNode: _searchFocusNode,
                autofocus: widget.query.trim().isEmpty,
                textInputAction: TextInputAction.search,
                onSubmitted: _submitSearch,
                textAlignVertical: TextAlignVertical.center,
                decoration: InputDecoration(
                  filled: false, border: InputBorder.none,
                  isDense: true,
                  contentPadding: EdgeInsets.zero,
                  prefixIconConstraints:
                      const BoxConstraints(minWidth: 44, minHeight: 44),
                  suffixIconConstraints:
                      const BoxConstraints(minWidth: 44, minHeight: 44),
                  hintText: '搜索用户 ID、昵称或帖子关键词',
                  prefixIcon: const Icon(AppIcons.search, size: 20),
                  suffixIcon: IconButton(
                    tooltip: '搜索',
                    icon: const Icon(AppIcons.arrowUp, size: 19),
                    onPressed: () => _submitSearch(_searchController.text),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildFilters() {
    final options = _type == 'posts'
        ? const [('relevance', '综合'), ('latest', '最新'), ('hot', '热门')]
        : const [('relevance', '综合'), ('newest', '最新注册')];

    return Padding(
      padding: const EdgeInsets.only(bottom: 4),
      child: Row(
        children: [
          Expanded(
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Row(
                children: [
                  for (final (value, label) in options)
                    Padding(
                      padding: const EdgeInsets.only(right: 8),
                      child: AppChoiceChip(
                        label: Text(label),
                        selected: _sort == value,
                        onSelected: (_) => _changeSort(value),
                      ),
                    ),
                ],
              ),
            ),
          ),
          SizedBox(
            width: 132,
            child: CampusSegmentedControl<String>(
              items: const [
                CampusSegmentItem(value: 'posts', label: '帖子'),
                CampusSegmentItem(value: 'users', label: '用户'),
              ],
              selectedValue: _type,
              onSelectionChanged: _changeType,
            ),
          ),
          const SizedBox(width: 16),
        ],
      ),
    );
  }

  Widget _buildResults(bool isDark) {
    if (_idle) {
      return Center(
        child: Text(
          '输入帖子内容、昵称或用户 ID',
          style: TextStyle(color: AppThemeTokens.of(context).textSecondary),
        ),
      );
    }
    if (_isLoading) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_error != null && _posts.isEmpty && _users.isEmpty) {
      return Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: GlassContainer(
            padding: const EdgeInsets.all(28),
            borderRadius: 20,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(AppIcons.warn, size: 48),
                const SizedBox(height: 12),
                Text(_error!, textAlign: TextAlign.center),
                const SizedBox(height: 14),
                FilledButton.tonal(
                  style: AppThemeTokens.of(context).tonalButton,
                  onPressed: _hasInputError
                      ? () => _searchFocusNode.requestFocus()
                      : _search,
                  child: Text(_hasInputError ? '修改关键词' : '重新搜索'),
                ),
              ],
            ),
          ),
        ),
      );
    }

    final itemCount = _type == 'posts' ? _posts.length : _users.length;
    if (itemCount == 0) {
      return Center(
        child: AppContentSurface.reading(
            child: Text(
          _type == 'posts' ? '没有找到相关帖子' : '没有找到相关用户',
          style: TextStyle(color: isDark ? Colors.white60 : Colors.black54),
        )),
      );
    }

    return AppRefreshIndicator(
      onRefresh: _search,
      child: ListView.builder(
        controller: _scrollController,
        physics: const AlwaysScrollableScrollPhysics(
          parent: BouncingScrollPhysics(),
        ),
        padding: EdgeInsets.fromLTRB(
            _type == 'posts' ? 0 : 16, 6, _type == 'posts' ? 0 : 16, 100),
        itemCount: itemCount + 2,
        itemBuilder: (context, index) {
          if (index == 0) {
            return Padding(
              padding:
                  EdgeInsets.fromLTRB(_type == 'posts' ? 20 : 4, 4, 16, 10),
              child: Text(
                '找到 $_total 条结果',
                style: TextStyle(
                  fontSize: 12,
                  color: isDark ? Colors.white54 : Colors.black54,
                ),
              ),
            );
          }
          if (index == itemCount + 1) {
            return Padding(
              padding: const EdgeInsets.symmetric(vertical: 16),
              child: Center(
                child: _isLoadingMore
                    ? const CircularProgressIndicator(strokeWidth: 2)
                    : _error != null
                        ? Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(_error!, textAlign: TextAlign.center),
                              TextButton(
                                onPressed: () {
                                  setState(() => _error = null);
                                  _loadMore();
                                },
                                child: const Text('重试加载更多'),
                              ),
                            ],
                          )
                        : Text(
                            _hasMore ? '' : '已显示全部结果',
                            style: TextStyle(
                              fontSize: 12,
                              color: isDark ? Colors.white38 : Colors.black38,
                            ),
                          ),
              ),
            );
          }
          return _type == 'posts'
              ? _buildPostItem(_posts[index - 1])
              : GroupedListRow(
                  first: index == 1,
                  last: index == itemCount,
                  child: _buildUserItem(_users[index - 1], isDark),
                );
        },
      ),
    );
  }

  Widget _buildPostItem(Post post) {
    return CommunityPostCard(
      post: post,
      onTap: () => Navigator.push(
          context, buildPostDetailRoute(post, isMarket: post.boardId == 2)),
    );
  }

  Widget _buildUserItem(User user, bool isDark) {
    return InkWell(
        onTap: () => Navigator.push(
              context,
              MaterialPageRoute(
                  builder: (_) => UserHomeScreen(userId: user.id)),
            ),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 10, 12),
          child: Row(
            children: [
              CachedAvatar(
                imageUrl: user.avatar.isEmpty
                    ? null
                    : ApiConstants.fullUrl(user.avatar),
                radius: 25,
                fallbackText: user.nickname,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      user.nickname.isEmpty ? '用户${user.id}' : user.nickname,
                      style: const TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      user.publicIdLabel,
                      style: TextStyle(
                        fontSize: 12,
                        color: isDark ? Colors.white60 : Colors.black54,
                      ),
                    ),
                    if (user.eduCollege.isNotEmpty)
                      Text(
                        '${user.eduCollege} ${user.eduMajor}'.trim(),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 12,
                          color: isDark ? Colors.white54 : Colors.black45,
                        ),
                      ),
                  ],
                ),
              ),
              Icon(AppIcons.right,
                    size: 20,
                    color: AppThemeTokens.of(context).chevron),
            ],
          ),
        ));
  }
}
