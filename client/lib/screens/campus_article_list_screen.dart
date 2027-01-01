import '../widgets/app_choice_chip.dart';
import '../widgets/campus/campus_news_list.dart';
import '../widgets/grouped_list_row.dart';
import '../widgets/app_page_background.dart';
import '../widgets/app_card.dart';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';

import '../app_bootstrap.dart';
import '../models/campus_article.dart';
import '../services/campus_article_service.dart';
import '../utils/app_feedback.dart';
import '../widgets/campus/campus_theme.dart';
import 'campus_article_detail_screen.dart';
import '../theme/app_theme_tokens.dart';
import '../theme/app_haptics.dart';
import 'package:shenliyuan/widgets/motion/loading_motion.dart';
import 'package:shenliyuan/widgets/motion/app_refresh_indicator.dart';
import '../widgets/fading_app_bar.dart';
import 'package:shenliyuan/theme/app_icons.dart';

/// 全部校园资讯列表页。
///
/// 支持分类筛选（全部 / 教务通知 / 教务公告）和分页加载。
class CampusArticleListScreen extends StatefulWidget {
  /// 用于测试注入的可选 Service。生产环境传 null，内部使用 getSharedDio()。
  final CampusArticleService? service;

  const CampusArticleListScreen({super.key, this.service});

  @override
  State<CampusArticleListScreen> createState() =>
      _CampusArticleListScreenState();
}

/// 分类筛选选项。
class _CategoryFilter {
  final String label;
  final String? slug;

  const _CategoryFilter({required this.label, this.slug});
}

const _categoryFilters = [
  _CategoryFilter(label: '全部'),
  _CategoryFilter(label: '教务通知', slug: 'jwtz'),
  _CategoryFilter(label: '教务公告', slug: 'jwgg'),
  _CategoryFilter(label: '比赛通知', slug: 'competition'),
];

class _CampusArticleListScreenState extends State<CampusArticleListScreen> {
  late CampusArticleService _service;
  late ScrollController _scrollController;

  // 当前选中的分类
  int _selectedFilterIndex = 0;

  // 文章列表
  List<CampusArticleSummary> _articles = [];
  int _currentPage = 1;
  bool _hasMore = true;

  // 状态
  bool _isLoading = false; // 首次加载 / 刷新
  bool _isLoadingMore = false; // 分页加载
  String? _errorMessage; // 首次加载错误（分页错误用 snackbar）

  // 防止分类切换后旧请求覆盖新状态
  int _requestToken = 0;

  @override
  void initState() {
    super.initState();
    _service = widget.service ?? CampusArticleService(getSharedDio());
    _scrollController = ScrollController();
    _scrollController.addListener(_onScroll);
    _loadFirstPage();
  }

  @override
  void dispose() {
    _scrollController.removeListener(_onScroll);
    _scrollController.dispose();
    super.dispose();
  }

  void _onScroll() {
    if (_scrollController.position.pixels >=
            _scrollController.position.maxScrollExtent - 200 &&
        !_isLoading &&
        !_isLoadingMore &&
        _hasMore &&
        _errorMessage == null) {
      _loadMore();
    }
  }

  /// 当前分类的 slug。
  String? get _currentCategorySlug =>
      _categoryFilters[_selectedFilterIndex].slug;

  /// 加载第一页（首次加载或刷新）。
  Future<void> _loadFirstPage() async {
    final token = ++_requestToken;
    setState(() {
      _isLoading = true;
      _isLoadingMore = false; // 切换分类时清除可能残留的分页加载标记
      _errorMessage = null;
      _articles = [];
      _currentPage = 1;
      _hasMore = true;
    });

    try {
      final page = await _service.getArticles(
        page: 1,
        categorySlug: _currentCategorySlug,
      );
      if (!mounted || token != _requestToken) return;
      setState(() {
        _articles = page.items;
        _hasMore = page.hasMore;
        _isLoading = false;
      });
    } on CampusArticleServiceException catch (e) {
      if (!mounted || token != _requestToken) return;
      setState(() {
        _errorMessage = e.message;
        _isLoading = false;
      });
    } on DioException catch (e) {
      if (!mounted || token != _requestToken) return;
      setState(() {
        _errorMessage = AppFeedback.dioErrorMessage(
          e,
          serviceName: '校园资讯',
          fallback: '加载失败',
        );
        _isLoading = false;
      });
    } catch (e) {
      if (!mounted || token != _requestToken) return;
      setState(() {
        _errorMessage = '加载失败';
        _isLoading = false;
      });
    }
  }

  /// 加载下一页。
  Future<void> _loadMore() async {
    if (_isLoadingMore || !_hasMore) return;

    final token = _requestToken;
    setState(() {
      _isLoadingMore = true;
    });

    try {
      final nextPage = _currentPage + 1;
      final page = await _service.getArticles(
        page: nextPage,
        categorySlug: _currentCategorySlug,
      );
      if (!mounted || token != _requestToken) {
        // 旧请求被分类切换作废，不修改状态
        return;
      }

      // 按 id 去重
      final existingIds = _articles.map((a) => a.id).toSet();
      final newItems =
          page.items.where((a) => !existingIds.contains(a.id)).toList();

      setState(() {
        _articles.addAll(newItems);
        _currentPage = nextPage;
        _hasMore = page.hasMore;
        _isLoadingMore = false;
      });
    } on DioException catch (e) {
      if (!mounted || token != _requestToken) return;
      setState(() {
        _isLoadingMore = false;
      });
      if (mounted) {
        AppFeedback.showSnackBar(
          context,
          AppFeedback.dioErrorMessage(
            e,
            serviceName: '校园资讯',
            fallback: '加载更多失败',
          ),
          isError: true,
        );
      }
    } catch (e) {
      if (!mounted || token != _requestToken) return;
      setState(() {
        _isLoadingMore = false;
      });
    }
  }

  /// 切换分类筛选。
  void _switchFilter(int index) {
    if (index == _selectedFilterIndex) return;
    AppHaptics.tick();
    setState(() {
      _selectedFilterIndex = index;
    });
    _loadFirstPage();
  }

  /// 打开文章详情。
  void _openDetail(CampusArticleSummary summary) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => CampusArticleDetailScreen(summary: summary),
      ),
    );
  }

  @override
  Widget build(BuildContext context) =>
      AppPageBackground(builder: _buildPageWithBackground);

  Widget _buildPageWithBackground(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final pageBackground = CampusTheme.pageBackground(context);

    return Theme(
      data: CampusTheme.withBrandAccent(theme),
      child: Scaffold(
        backgroundColor: AppPageBackground.color(context, pageBackground),
        appBar: FadingAppBar(child: AppBar(
          title: const Text('校园资讯'),
          backgroundColor: AppPageBackground.color(context, pageBackground),
          foregroundColor: isDark ? Colors.white : CampusTheme.text,
          elevation: 0,
          scrolledUnderElevation: 0,
          surfaceTintColor: Colors.transparent,
        )),
        body: SafeArea(
          child: Column(
            children: [
              const SizedBox(height: 4),
              // 分类筛选
              _buildFilterTabs(),
              const SizedBox(height: 8),
              // 列表
              Expanded(
                child: RevealAfterLoading(
                    loading: _isLoading, child: _buildListContent(isDark)),
              ),
            ],
          ),
        ),
      ),
    );
  }

  // ── 分类筛选标签 ───────────────────────────────────────────────

  Widget _buildFilterTabs() {
    return SizedBox(
      height: 40,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 16),
        itemCount: _categoryFilters.length,
        separatorBuilder: (_, __) => const SizedBox(width: 8),
        itemBuilder: (context, index) {
          final filter = _categoryFilters[index];
          final isSelected = index == _selectedFilterIndex;

          return AppChoiceChip(
            label: Text(filter.label),
            selected: isSelected,
            onSelected: (_) => _switchFilter(index),
          );
        },
      ),
    );
  }

  // ── 列表内容 ───────────────────────────────────────────────────

  Widget _buildListContent(bool isDark) {
    // 首次加载中
    if (_isLoading) {
      return _buildSkeletonList(isDark);
    }

    // 首次加载失败
    if (_errorMessage != null) {
      return _buildErrorState(isDark, _errorMessage!);
    }

    // 空数据
    if (_articles.isEmpty) {
      return _buildEmptyState(isDark);
    }

    // 正常列表
    return AppRefreshIndicator(
      onRefresh: _loadFirstPage,
      child: ListView.builder(
        controller: _scrollController,
        physics: const AlwaysScrollableScrollPhysics(
          parent: BouncingScrollPhysics(),
        ),
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 40),
        itemCount: _articles.length + 1, // +1 for loading more / end indicator
        itemBuilder: (context, index) {
          if (index == _articles.length) {
            return _buildLoadMoreIndicator(isDark);
          }
          final article = _articles[index];
          return GroupedListRow(
            first: index == 0,
            last: index == _articles.length - 1,
            child: CampusNewsRow(
              article: article,
              onTap: () => _openDetail(article),
            ),
          );
        },
      ),
    );
  }

  // ── 骨架屏 ─────────────────────────────────────────────────────

  Widget _buildSkeletonList(bool isDark) {
    final shimmerColor = isDark ? Colors.white10 : CampusTheme.softBorder;
    return ListView.builder(
      physics: const NeverScrollableScrollPhysics(),
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 40),
      itemCount: 6,
      itemBuilder: (context, index) {
        return Padding(
          padding: const EdgeInsets.only(bottom: 10),
          child: Container(
            height: 110,
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: isDark ? CampusTheme.darkCard : CampusTheme.card,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: shimmerColor),
            ),
            child: SkeletonPulse(child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  width: 60,
                  height: 16,
                  decoration: BoxDecoration(
                    color: shimmerColor,
                    borderRadius: BorderRadius.circular(6),
                  ),
                ),
                const SizedBox(height: 10),
                Container(
                  height: 16,
                  decoration: BoxDecoration(
                    color: shimmerColor,
                    borderRadius: BorderRadius.circular(6),
                  ),
                ),
                const SizedBox(height: 6),
                Container(
                  width: 200,
                  height: 16,
                  decoration: BoxDecoration(
                    color: shimmerColor,
                    borderRadius: BorderRadius.circular(6),
                  ),
                ),
              ],
            )),
          ),
        );
      },
    );
  }

  // ── 空状态 ─────────────────────────────────────────────────────

  Widget _buildEmptyState(bool isDark) {
    return Center(
      child: AppContentSurface.card(
          child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(
            AppIcons.inbox,
            size: 56,
            color: isDark ? Colors.white30 : CampusTheme.subText,
          ),
          const SizedBox(height: 12),
          Text(
            '暂无校园资讯',
            style: TextStyle(
              fontSize: 15,
              color: isDark ? Colors.white54 : CampusTheme.subText,
            ),
          ),
          const SizedBox(height: 16),
          TextButton(
            onPressed: _loadFirstPage,
            child: const Text('刷新'),
          ),
        ],
      )),
    );
  }

  // ── 错误状态 ───────────────────────────────────────────────────

  Widget _buildErrorState(bool isDark, String message) {
    return Center(
      child: AppContentSurface.card(
          child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(
              AppIcons.offline,
              size: 56,
              color: isDark ? Colors.white30 : CampusTheme.subText,
            ),
            const SizedBox(height: 12),
            Text(
              message,
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 14,
                color: isDark ? Colors.white70 : CampusTheme.subText,
              ),
            ),
            const SizedBox(height: 16),
            FilledButton.tonal(
              style: AppThemeTokens.of(context).tonalButton,
              onPressed: _loadFirstPage,
              child: const Text('点击重试'),
            ),
          ],
        ),
      )),
    );
  }

  // ── 加载更多 / 列表底部 ────────────────────────────────────────

  Widget _buildLoadMoreIndicator(bool isDark) {
    if (_isLoadingMore) {
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: 16),
        child: Center(
          child: SizedBox(
            width: 24,
            height: 24,
            child: CircularProgressIndicator(strokeWidth: 2.5),
          ),
        ),
      );
    }

    if (!_hasMore) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 16),
        child: Center(
          child: AppContentSurface.reading(
              child: Text(
            '没有更多了',
            style: TextStyle(
              fontSize: 12.5,
              color: isDark ? Colors.white30 : CampusTheme.subText,
            ),
          )),
        ),
      );
    }

    return const SizedBox.shrink();
  }
}
