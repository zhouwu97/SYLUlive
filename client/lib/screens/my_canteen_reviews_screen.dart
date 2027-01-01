import 'package:shenliyuan/theme/app_theme_tokens.dart';
import 'package:shenliyuan/widgets/app_popup_menu.dart';
import 'package:flutter/material.dart';
import '../widgets/app_page_background.dart';
import '../utils/canteen_review_date.dart';
import 'package:provider/provider.dart';

import '../config/api_constants.dart';
import '../models/canteen_review.dart';
import '../providers/auth_provider.dart';
import '../providers/canteen_provider.dart';
import '../utils/app_feedback.dart';
import '../widgets/app_page_app_bar.dart';
import '../widgets/canteen/canteen_status_image.dart';
import '../widgets/canteen/canteen_theme.dart';
import 'canteen_detail_screen.dart';
import 'canteen_review_editor_screen.dart';
import 'canteen_review_history_screen.dart';
import 'canteen_screen.dart';
import 'my_canteen_contributions_screen.dart';
import '../widgets/app_card.dart';
import 'package:shenliyuan/widgets/motion/loading_motion.dart';
import 'package:shenliyuan/widgets/motion/app_refresh_indicator.dart';
import 'package:shenliyuan/widgets/motion/collapse_removal.dart';
import '../widgets/fading_app_bar.dart';
import 'package:shenliyuan/theme/app_icons.dart';

class MyCanteenReviewsScreen extends StatefulWidget {
  final bool embedded;
  final VoidCallback? onReviewsChanged;

  const MyCanteenReviewsScreen(
      {super.key, this.embedded = false, this.onReviewsChanged});

  @override
  State<MyCanteenReviewsScreen> createState() => _MyCanteenReviewsScreenState();
}

class _MyCanteenReviewsScreenState extends State<MyCanteenReviewsScreen>
    with AutomaticKeepAliveClientMixin<MyCanteenReviewsScreen> {
  final ScrollController _scrollController = ScrollController();
  List<CanteenReviewEvent> _items = const [];
  String? _cursor;
  bool _loading = true;
  bool _loadingMore = false;
  final _removing = <String>{};
  String? _error;
  int? _accountSessionEpoch;
  int _requestSerial = 0;

  @override
  bool get wantKeepAlive => widget.embedded;

  @override
  void initState() {
    super.initState();
    _scrollController.addListener(_onScroll);
  }

  @override
  void dispose() {
    _scrollController
      ..removeListener(_onScroll)
      ..dispose();
    super.dispose();
  }

  void _syncSession(AuthProvider auth) {
    final epoch = auth.accountSessionEpoch;
    if (_accountSessionEpoch == epoch) return;
    _accountSessionEpoch = epoch;
    _requestSerial++;
    _items = const [];
    _cursor = null;
    _loading = auth.isLoggedIn;
    _loadingMore = false;
    _error = null;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && auth.accountSessionEpoch == epoch) _reload();
    });
  }

  void _onScroll() {
    if (_scrollController.position.extentAfter < 480 && !_loadingMore) {
      _loadMore();
    }
  }

  Future<void> _reload() async {
    if (!mounted) return;
    final auth = context.read<AuthProvider>();
    final request = ++_requestSerial;
    if (!auth.isLoggedIn) {
      if (mounted) {
        setState(() {
          _items = const [];
          _cursor = null;
          _loading = false;
          _error = null;
        });
      }
      return;
    }
    final epoch = auth.accountSessionEpoch;
    final provider = context.read<CanteenProvider>();
    setState(() {
      _error = null;
      _loading = _items.isEmpty;
      _loadingMore = false;
    });
    try {
      final page = await provider.loadMyCanteenReviews();
      if (!mounted ||
          auth.accountSessionEpoch != epoch ||
          request != _requestSerial) {
        return;
      }
      setState(() {
        if (page != null) _items = page.items;
        _cursor = page?.nextCursor;
        _loading = false;
        _error = page == null ? provider.errorMessage ?? '食堂评价加载失败，请重试' : null;
      });
      if (page != null) widget.onReviewsChanged?.call();
    } catch (_) {
      if (!mounted ||
          auth.accountSessionEpoch != epoch ||
          request != _requestSerial) {
        return;
      }
      setState(() {
        _loading = false;
        _error = '食堂评价加载失败，请重试';
      });
    }
  }

  Future<void> _loadMore() async {
    if (_loading || _loadingMore || _cursor == null) return;
    final auth = context.read<AuthProvider>();
    if (!auth.isLoggedIn) return;
    final epoch = auth.accountSessionEpoch;
    final request = _requestSerial;
    setState(() => _loadingMore = true);
    try {
      final page = await context.read<CanteenProvider>().loadMyCanteenReviews(
            cursor: _cursor,
          );
      if (!mounted ||
          auth.accountSessionEpoch != epoch ||
          request != _requestSerial) {
        return;
      }
      setState(() {
        if (page != null) {
          _items = [..._items, ...page.items];
          _cursor = page.nextCursor;
        }
        _loadingMore = false;
      });
    } catch (_) {
      if (!mounted ||
          auth.accountSessionEpoch != epoch ||
          request != _requestSerial) {
        return;
      }
      setState(() => _loadingMore = false);
    }
  }

  Future<void> _openCanteen(CanteenReviewEvent item) async {
    final canteen = item.canteen;
    if (canteen == null) return;
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => CanteenDetailScreen(
          canteenId: canteen.id,
          canteenName: canteen.name,
        ),
      ),
    );
    if (mounted) await _reload();
  }

  Future<void> _openHistory(CanteenReviewEvent item) async {
    final canteen = item.canteen;
    final userId = context.read<AuthProvider>().user?.id;
    if (canteen == null || userId == null) return;
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => CanteenReviewHistoryScreen(
          canteenId: canteen.id,
          canteenName: canteen.name,
          userId: userId,
          isOwn: true,
        ),
      ),
    );
    if (mounted) await _reload();
  }

  Future<void> _edit(CanteenReviewEvent item) async {
    final canteen = item.canteen;
    if (!item.canEdit || canteen == null) return;
    final auth = context.read<AuthProvider>();
    final epoch = auth.accountSessionEpoch;
    final contextData =
        await context.read<CanteenProvider>().loadReviewEditContext(item.id);
    if (!mounted || auth.accountSessionEpoch != epoch) return;
    if (contextData == null) {
      AppFeedback.error('评价编辑内容加载失败，请刷新后重试', context: context);
      return;
    }
    final result = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) => CanteenReviewEditorScreen(
          canteenId: canteen.id,
          canteenName: canteen.name,
          canteenImage: canteen.image,
          mode: CanteenReviewEditorMode.edit,
          existingReview: contextData,
        ),
      ),
    );
    if (result == true && mounted) await _reload();
  }

  Future<void> _delete(CanteenReviewEvent item) async {
    final source = item.source == 'legacy' ? 'legacy' : 'v2';
    final id = source == 'legacy' ? item.legacyRatingId : item.id;
    if (id == null || id <= 0) return;
    final auth = context.read<AuthProvider>();
    final epoch = auth.accountSessionEpoch;
    final key = '$source:$id';
    final confirmed = await AppFeedback.confirmDanger(
      context,
      title: '删除这条评价？',
      message: '删除后将从菜品评价中移除，历史记录不会再参与评分统计。',
      confirmText: '删除',
    );
    if (!confirmed || !mounted || auth.accountSessionEpoch != epoch) return;
    final result = await context.read<CanteenProvider>().deleteReview(
          id: id,
          source: source,
        );
    if (!mounted || auth.accountSessionEpoch != epoch) return;
    if (!result.success) {
      AppFeedback.error(result.errorMessage ?? '删除失败，请稍后重试', context: context);
      return;
    }
    setState(() => _removing.add(key));
    AppFeedback.success('评价已删除', context: context);
    await Future<void>.delayed(CollapseRemoval.duration);
    if (!mounted || auth.accountSessionEpoch != epoch) return;
    setState(() => _items = _items.where((entry) {
          final entrySource = entry.source == 'legacy' ? 'legacy' : 'v2';
          final entryId = entrySource == 'legacy'
              ? entry.legacyRatingId ?? entry.id
              : entry.id;
          return '$entrySource:$entryId' != key;
        }).toList());
    await _reload();
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    _syncSession(context.watch<AuthProvider>());
    if (widget.embedded) {
      return AppRefreshIndicator(
          onRefresh: _reload,
          child: _buildBody(Theme.of(context).brightness == Brightness.dark));
    }
    return AppPageBackground(builder: _buildPageWithBackground);
  }

  Widget _buildPageWithBackground(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Scaffold(
      backgroundColor: AppPageBackground.color(context, CanteenTheme.pageBg(isDark)),
      appBar: FadingAppBar(child: AppPageAppBar(
        title: const Text('我的菜品评价'),
        actions: [
          IconButton(
            tooltip: '我的食堂贡献',
            icon: const Icon(AppIcons.box),
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute(
                builder: (_) => const MyCanteenContributionsScreen(),
              ),
            ),
          ),
        ],
      )),
      body: AppRefreshIndicator(
        onRefresh: _reload,
        child: _buildBody(isDark),
      ),
    );
  }

  Widget _buildBody(bool isDark) {
    if (!context.read<AuthProvider>().isLoggedIn) {
      return ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.all(16),
          children: [
            SizedBox(
                height: 360,
                child: Center(
                    child: AppContentSurface.card(
                        child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: Column(mainAxisSize: MainAxisSize.min, children: [
                    const Text('登录后查看食堂评价'),
                    const SizedBox(height: 16),
                    FilledButton(
                        onPressed: () =>
                            Navigator.of(context).pushNamed('/login'),
                        child: const Text('去登录')),
                  ]),
                )))),
          ]);
    }
    if (_loading) {
      return ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 32),
        children: List.generate(3, (_) => _buildSkeleton(isDark)),
      );
    }
    if (_error != null) {
      return ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.all(16),
        children: [
          SizedBox(
            height: 360,
            child: Center(
              child: AppContentSurface.card(
                  child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(mainAxisSize: MainAxisSize.min, children: [
                  Text(_error!, textAlign: TextAlign.center),
                  const SizedBox(height: 16),
                  FilledButton(onPressed: _reload, child: const Text('重新加载')),
                ]),
              )),
            ),
          ),
        ],
      );
    }
    if (_items.isEmpty) {
      return ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.all(16),
        children: [
          SizedBox(
            height: 420,
            child: Center(
              child: AppContentSurface.card(
                  child: Padding(
                padding:
                    const EdgeInsets.symmetric(horizontal: 24, vertical: 24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(AppIcons.review,
                        size: 42,
                        color: CanteenTheme.textTertiaryColor(isDark)),
                    const SizedBox(height: 16),
                    Text('还没有菜品评价',
                        style: TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w700,
                          color: CanteenTheme.textPrimaryColor(isDark),
                        )),
                    const SizedBox(height: 8),
                    Text(
                      '体验过学校商家后，\n可以留下真实感受给其他同学参考。',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        height: 1.5,
                        color: CanteenTheme.textSecondaryColor(isDark),
                      ),
                    ),
                    const SizedBox(height: 20),
                    FilledButton(
                      onPressed: () => Navigator.of(context).push(
                        MaterialPageRoute(
                            builder: (_) => const CanteenScreen()),
                      ),
                      child: const Text('去看看商家'),
                    ),
                  ],
                ),
              )),
            ),
          ),
        ],
      );
    }
    return ListView.builder(
      controller: _scrollController,
      physics: const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
      itemCount: _items.length + 1 + (_loadingMore ? 1 : 0),
      itemBuilder: (context, index) {
        if (index == 0) {
          return Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: Text(
              '按评价时间倒序',
              style: TextStyle(
                fontSize: 13,
                color: CanteenTheme.textSecondaryColor(isDark),
              ),
            ),
          );
        }
        final itemIndex = index - 1;
        if (itemIndex >= _items.length) {
          return const Padding(
            padding: EdgeInsets.all(16),
            child: Center(
                child: SizedBox.square(
                    dimension: 18,
                    child: CircularProgressIndicator(strokeWidth: 2))),
          );
        }
        return Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: _buildReviewCard(_items[itemIndex], isDark),
        );
      },
    );
  }

  Widget _buildSkeleton(bool isDark) {
    final color = CanteenTheme.surfaceMutedBg(isDark);
    return Container(
      height: 224,
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: CanteenTheme.surfaceBg(isDark),
        borderRadius: BorderRadius.circular(CanteenTheme.radiusLg),
      ),
      child: SkeletonPulse(child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(children: [
            Container(width: 52, height: 52, color: color),
            const SizedBox(width: 12),
            Expanded(child: Container(height: 16, color: color))
          ]),
          const SizedBox(height: 20),
          Container(width: 120, height: 16, color: color),
          const SizedBox(height: 14),
          Container(width: double.infinity, height: 12, color: color),
          const SizedBox(height: 8),
          Container(width: 220, height: 12, color: color),
          const Spacer(),
          Container(width: 140, height: 12, color: color),
        ],
      )),
    );
  }

  Widget _buildReviewCard(CanteenReviewEvent item, bool isDark) {
    final legacy = item.source == 'legacy';
    return CollapseRemoval(
      removing: _removing.contains(legacy
          ? 'legacy:${item.legacyRatingId ?? item.id}'
          : 'v2:${item.id}'),
      child: _buildReviewCardContent(item, isDark),
    );
  }

  Widget _buildReviewCardContent(CanteenReviewEvent item, bool isDark) {
    final canteen = item.canteen;
    final date = formatCanteenReviewDate(item.createdAt, item.updatedAt);
    return AppCardSurface(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: CanteenTheme.surfaceBg(isDark),
        borderRadius: BorderRadius.circular(CanteenTheme.radiusLg),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          InkWell(
            onTap: canteen == null ? null : () => _openCanteen(item),
            borderRadius: BorderRadius.circular(CanteenTheme.radiusMd),
            child: Row(
              children: [
                if (canteen != null)
                  ClipRRect(
                    borderRadius: BorderRadius.circular(CanteenTheme.radiusMd),
                    child: SizedBox(
                      width: 52,
                      height: 52,
                      child: CanteenStatusImage(
                        imageUrl: ApiConstants.fullUrl(canteen.image),
                        variant: 'thumb',
                        offline: canteen.isOffline,
                        errorWidget: (_, __, ___) => ColoredBox(
                          color: CanteenTheme.surfaceMutedBg(isDark),
                          child: Icon(AppIcons.market,
                              color: CanteenTheme.textTertiaryColor(isDark)),
                        ),
                      ),
                    ),
                  ),
                if (canteen != null) const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(canteen?.name ?? '未知商家',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w700,
                            color: CanteenTheme.textPrimaryColor(isDark),
                          )),
                      const SizedBox(height: 4),
                      Text(
                        canteen?.isOffline == true ? '已下架' : '当前营业',
                        style: TextStyle(
                          fontSize: 11,
                          color: canteen?.isOffline == true
                              ? CanteenTheme.textTertiaryColor(isDark)
                              : CanteenTheme.textSecondaryColor(isDark),
                        ),
                      ),
                    ],
                  ),
                ),
                if (canteen != null)
                  Icon(AppIcons.right,
                    size: 20,
                    color: AppThemeTokens.of(context).chevron),
              ],
            ),
          ),
          const SizedBox(height: 14),
          Row(
            children: [
              const Icon(AppIcons.starFill,
                  size: 17, color: CanteenTheme.star),
              const SizedBox(width: 4),
              Text(item.overallScore.toStringAsFixed(1),
                  style: const TextStyle(fontWeight: FontWeight.w700)),
              Expanded(child: Text(date,
                  textAlign: TextAlign.end,
                  style: TextStyle(
                    fontSize: 12,
                    color: CanteenTheme.textTertiaryColor(isDark),
                  ))),
            ],
          ),
          const SizedBox(height: 10),
          if (item.source != 'legacy' && item.dimensions.isComplete)
            Wrap(
              spacing: 8,
              runSpacing: 6,
              children: [
                _scoreChip('味道', item.dimensions.taste, isDark),
                _scoreChip('性价比', item.dimensions.value, isDark),
                _scoreChip('排队', item.dimensions.queue, isDark),
                _scoreChip('卫生', item.dimensions.hygiene, isDark),
                _scoreChip('服务', item.dimensions.service, isDark),
              ],
            )
          else
            Text(
              item.source == 'legacy' ? '旧版星级评价' : '未提供五维评分',
              style: TextStyle(
                fontSize: 12,
                color: CanteenTheme.textSecondaryColor(isDark),
              ),
            ),
          if (item.comment.trim().isNotEmpty) ...[
            const SizedBox(height: 12),
            Text(item.comment,
                maxLines: 6,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 14,
                  height: 1.5,
                  color: CanteenTheme.textPrimaryColor(isDark),
                )),
          ],
          if (item.images.isNotEmpty) ...[
            const SizedBox(height: 10),
            SizedBox(
              height: 68,
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                itemCount: item.images.length,
                separatorBuilder: (_, __) => const SizedBox(width: 8),
                itemBuilder: (_, index) => ClipRRect(
                  borderRadius: BorderRadius.circular(CanteenTheme.radiusSm),
                  child: CanteenStatusImage(
                    imageUrl: item.images[index],
                    variant: 'thumb',
                    width: 68,
                    height: 68,
                    fit: BoxFit.cover,
                  ),
                ),
              ),
            ),
          ],
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: Text(
                  item.canEdit ? '最近一次 · 可修改' : '历史评价',
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: item.canEdit
                        ? CanteenTheme.accentStrongColor(isDark)
                        : CanteenTheme.textSecondaryColor(isDark),
                  ),
                ),
              ),
              if (item.canEdit && canteen != null)
                TextButton(
                  onPressed: () => _openHistory(item),
                  child: const Text('历史评价'),
                ),
              AppPopupMenuButton<String>(
                tooltip: '评价操作',
                onSelected: (value) {
                  if (value == 'edit') _edit(item);
                  if (value == 'delete') _delete(item);
                },
                itemBuilder: (_) => [
                  if (item.canEdit)
                    const PopupMenuItem(value: 'edit', child: Text('修改这条评价')),
                  if (item.canDelete)
                    const PopupMenuItem(
                      value: 'delete',
                      child:
                          Text('删除这条评价', style: TextStyle(color: Colors.red)),
                    ),
                ],
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _scoreChip(String label, int score, bool isDark) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: CanteenTheme.surfaceMutedBg(isDark),
        borderRadius: BorderRadius.circular(CanteenTheme.radiusSm),
      ),
      child: Text('$label $score',
          style: TextStyle(
            fontSize: 11,
            color: CanteenTheme.textSecondaryColor(isDark),
          )),
    );
  }

}
