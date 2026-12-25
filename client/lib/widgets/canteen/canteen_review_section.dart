import '../app_choice_chip.dart';
import '../grouped_list_row.dart';
import '../settings/campus_segmented_control.dart';
import 'package:shenliyuan/widgets/app_surface_transition.dart';
import 'package:shenliyuan/widgets/app_popup_menu.dart';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:cached_network_image/cached_network_image.dart';

import '../../config/api_constants.dart';
import '../../screens/image_viewer_screen.dart';
import '../../theme/app_motion.dart';
import '../../utils/app_feedback.dart';
import '../../utils/canteen_review_date.dart';
import 'canteen_empty_state.dart';
import 'canteen_status_image.dart';
import 'canteen_theme.dart';
import 'package:shenliyuan/widgets/motion/image_viewer_route.dart';

/// 商家评价区（presentational）。
/// 所有评价状态（sort/filter/data/loading）由父级持有，本组件只渲染并回调。
/// 评价项之间用 divider，不套独立卡片。
class CanteenReviewSection extends StatelessWidget {
  final List<Map<String, dynamic>> reviews;
  final int reviewCount;
  final String sort; // 'best' | 'latest'
  final String filter; // 'all' | 'with_image' | 'high' | 'low'
  final int dataVersion; // 每次成功刷新 +1，作为 AnimatedSwitcher key
  final bool isRefreshing;
  final bool isVoting;
  final int? currentUserId;
  final ValueChanged<String> onSortChanged;
  final ValueChanged<String> onFilterChanged;
  final Future<void> Function(int ratingId, String source, String vote) onVote;
  final bool canWriteReview;
  final int? latestReviewId;
  final VoidCallback? onEditLatestReview;
  final Future<void> Function(int reviewId, String source)? onReport;
  final Future<bool> Function(int reviewId, String source)? onDelete;
  final VoidCallback? onOpenHistory;
  final void Function(int dishId, String dishName)? onOpenDish;

  /// 还有未加载的评价时显示“加载更多”；[onLoadMore] 为空表示不分页（旧服务端）。
  final bool hasMore;
  final bool isLoadingMore;
  final VoidCallback? onLoadMore;

  const CanteenReviewSection({
    super.key,
    required this.reviews,
    required this.reviewCount,
    required this.sort,
    required this.filter,
    required this.dataVersion,
    required this.isRefreshing,
    required this.isVoting,
    this.currentUserId,
    required this.onSortChanged,
    required this.onFilterChanged,
    required this.onVote,
    this.canWriteReview = true,
    this.latestReviewId,
    this.onEditLatestReview,
    this.onReport,
    this.onDelete,
    this.onOpenHistory,
    this.onOpenDish,
    this.hasMore = false,
    this.isLoadingMore = false,
    this.onLoadMore,
  });

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // 标题和排序放在同一行
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 22, 16, 0),
          child: Row(
            children: [
              Expanded(
                child: Text.rich(
                  TextSpan(
                    text: '评价',
                    children: [
                      TextSpan(
                        text: '  $reviewCount 条',
                        style: TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w400,
                          color: CanteenTheme.textSecondaryColor(isDark),
                        ),
                      ),
                    ],
                  ),
                  style: TextStyle(
                    fontSize: 20,
                    fontWeight: FontWeight.w700,
                    color: CanteenTheme.textPrimaryColor(isDark),
                  ),
                ),
              ),
              SizedBox(
                width: 132,
                child: CampusSegmentedControl<String>(
                  items: const [
                    CampusSegmentItem(value: 'best', label: '综合'),
                    CampusSegmentItem(value: 'latest', label: '最新'),
                  ],
                  selectedValue: sort,
                  onSelectionChanged: (value) {
                    if (value != sort) onSortChanged(value);
                  },
                ),
              ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.only(top: 12),
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Row(
              children: [
                for (final (value, label) in const [
                  ('all', '全部'),
                  ('with_image', '有图'),
                  ('high', '高分'),
                  ('low', '低分'),
                ])
                  Padding(
                    padding: const EdgeInsets.only(right: 8),
                    child: AppChoiceChip(
                      label: Text(label),
                      selected: filter == value,
                      onSelected: (_) {
                        if (filter != value) onFilterChanged(value);
                      },
                    ),
                  ),
              ],
            ),
          ),
        ),
        // 刷新时评价区顶部 2px 细进度条（绝不整页 loading）。
        // 非刷新态保留 2px 占位高度（不显示条），避免布局跳变。
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 10, 20, 0),
          child: SizedBox(
            height: 2,
            child: isRefreshing
                ? ClipRRect(
                    borderRadius: BorderRadius.circular(CanteenTheme.radiusSm),
                    child: LinearProgressIndicator(
                      minHeight: 2,
                      color: CanteenTheme.accentColor(isDark),
                      backgroundColor: Colors.transparent,
                    ),
                  )
                : null,
          ),
        ),
        const SizedBox(height: 12),
        // 内容：180ms fade + translateY(4→0)
        AnimatedSwitcher(
          duration: AppMotion.fast,
          switchInCurve: AppMotion.standard,
          switchOutCurve: AppMotion.standard,
          transitionBuilder: (child, animation) {
            return AppSurfaceFadeTransition(
              opacity: animation,
              child: SlideTransition(
                position: Tween<Offset>(
                  begin: const Offset(0, 0.02),
                  end: Offset.zero,
                ).animate(animation),
                child: child,
              ),
            );
          },
          child: KeyedSubtree(
            key: ValueKey('reviews-$dataVersion'),
            child: reviews.isEmpty
                ? _buildEmpty(isDark)
                : Column(
                    children: [
                      for (var i = 0; i < reviews.length; i++) ...[
                        Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 16),
                          child: GroupedListRow(
                            first: i == 0,
                            last: i == reviews.length - 1,
                            child: _ReviewItem(
                              review: reviews[i],
                              isDark: isDark,
                              isVoting: isVoting,
                              isOwn: currentUserId != null &&
                                  currentUserId ==
                                      (reviews[i]['user_id'] as num?)?.toInt(),
                              onVote: onVote,
                              onReport: onReport,
                              onDelete: onDelete,
                              onOpenHistory: onOpenHistory,
                              onOpenDish: onOpenDish,
                              isLatestV2: latestReviewId != null &&
                                  (reviews[i]['review_source']?.toString() ??
                                          (reviews[i]['is_v2'] == true
                                              ? 'v2'
                                              : 'legacy')) ==
                                      'v2' &&
                                  (reviews[i]['id'] as num?)?.toInt() ==
                                      latestReviewId,
                              onEditLatestReview: onEditLatestReview,
                            ),
                          ),
                        ),
                      ],
                      if (onLoadMore != null && (hasMore || isLoadingMore))
                        Padding(
                          padding: const EdgeInsets.only(top: 8),
                          child: isLoadingMore
                              ? const Padding(
                                  padding: EdgeInsets.all(12),
                                  child: SizedBox(
                                    width: 20,
                                    height: 20,
                                    child: CircularProgressIndicator(
                                        strokeWidth: 2),
                                  ),
                                )
                              : TextButton.icon(
                                  onPressed: onLoadMore,
                                  style: TextButton.styleFrom(
                                    foregroundColor:
                                        CanteenTheme.accentStrongColor(isDark),
                                  ),
                                  icon: const Icon(Icons.expand_more_rounded,
                                      size: 18),
                                  label: const Text('加载更多评价'),
                                ),
                        ),
                    ],
                  ),
          ),
        ),
        const SizedBox(height: 8),
      ],
    );
  }

  Widget _buildEmpty(bool isDark) {
    if (filter != 'all') {
      final (title, subtitle) = switch (filter) {
        'with_image' => (
            '还没有带图评价',
            '这里暂时没有符合条件的内容\n试试切换到「全部」',
          ),
        'high' => ('暂无高分评价', '也许还没有同学给出 4 分以上评价'),
        'low' => ('暂无低分评价', '目前还没有明显踩雷反馈'),
        _ => ('还没有评价', ''),
      };
      return CanteenEmptyState(
        minHeight: 140,
        title: title,
        subtitle: subtitle,
        actionLabel: '查看全部评价',
        onAction: () => onFilterChanged('all'),
      );
    }
    return CanteenEmptyState(
      minHeight: 140,
      title: '还没有同学评价',
      subtitle: canWriteReview
          ? '吃过这家？说两句真实体验，给其他同学参考。'
          : '该店当前已下架，历史评价仅供参考。',
    );
  }
}

// ── 单条评价 ───────────────────────────────────────────────

class _ReviewItem extends StatefulWidget {
  final Map<String, dynamic> review;
  final bool isDark;
  final bool isVoting;
  final bool isOwn;
  final bool isLatestV2;
  final Future<void> Function(int ratingId, String source, String vote) onVote;
  final VoidCallback? onEditLatestReview;
  final Future<void> Function(int reviewId, String source)? onReport;
  final Future<bool> Function(int reviewId, String source)? onDelete;
  final VoidCallback? onOpenHistory;
  final void Function(int dishId, String dishName)? onOpenDish;

  const _ReviewItem({
    required this.review,
    required this.isDark,
    required this.isVoting,
    required this.isOwn,
    this.isLatestV2 = false,
    required this.onVote,
    this.onEditLatestReview,
    this.onReport,
    this.onDelete,
    this.onOpenHistory,
    this.onOpenDish,
  });

  @override
  State<_ReviewItem> createState() => _ReviewItemState();
}

class _ReviewItemState extends State<_ReviewItem> {
  bool _deleting = false;

  Future<bool> _delete(int id, String source) async {
    if (_deleting || widget.onDelete == null) return false;
    setState(() => _deleting = true);
    final success = await widget.onDelete!(id, source);
    if (!success && mounted) setState(() => _deleting = false);
    return success;
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedOpacity(
      duration: AppMotion.fast,
      curve: AppMotion.outgoing,
      opacity: _deleting ? 0 : 1,
      child: AnimatedSlide(
        duration: AppMotion.fast,
        curve: AppMotion.outgoing,
        offset: _deleting ? const Offset(0, -0.02) : Offset.zero,
        child: _ReviewItemContent(
          review: widget.review,
          isDark: widget.isDark,
          isVoting: widget.isVoting,
          isOwn: widget.isOwn,
          isLatestV2: widget.isLatestV2,
          onVote: widget.onVote,
          onEditLatestReview: widget.onEditLatestReview,
          onReport: widget.onReport,
          onDelete: widget.onDelete == null ? null : _delete,
          onOpenHistory: widget.onOpenHistory,
          onOpenDish: widget.onOpenDish,
        ),
      ),
    );
  }
}

class _ReviewItemContent extends StatelessWidget {
  final Map<String, dynamic> review;
  final bool isDark;
  final bool isVoting;
  final bool isOwn;
  final bool isLatestV2;
  final Future<void> Function(int ratingId, String source, String vote) onVote;
  final VoidCallback? onEditLatestReview;
  final Future<void> Function(int reviewId, String source)? onReport;
  final Future<bool> Function(int reviewId, String source)? onDelete;
  final VoidCallback? onOpenHistory;
  final void Function(int dishId, String dishName)? onOpenDish;

  const _ReviewItemContent({
    required this.review,
    required this.isDark,
    required this.isVoting,
    required this.isOwn,
    this.isLatestV2 = false,
    required this.onVote,
    this.onEditLatestReview,
    this.onReport,
    this.onDelete,
    this.onOpenHistory,
    this.onOpenDish,
  });

  @override
  Widget build(BuildContext context) {
    final source = review['review_source']?.toString() ??
        (review['is_v2'] == true ? 'v2' : 'legacy');
    final id = (review['id'] as num?)?.toInt() ?? 0;
    final nickname = review['user_name']?.toString() ?? '匿名同学';
    final content = review['comment']?.toString() ?? '';
    final avatar = review['user_avatar']?.toString() ?? '';
    final rating = (review['star'] as num?)?.toDouble() ?? 0;
    final helpfulCount = (review['helpful_count'] as num?)?.toInt() ?? 0;
    final creditScore = (review['credit_score'] as num?)?.toInt() ?? 0;
    final unhelpfulCount = (review['unhelpful_count'] as num?)?.toInt() ?? 0;
    final myVote = review['my_vote']?.toString();
    final imgList = _parseImageList(review['images']);
    final tagLabels = _parseTagLabels(review['tags']);
    final dishDetails = _parseRecommendedDishDetails(review);
    final visibleDishDetails = dishDetails.where((dish) {
      final status = dish['status']?.toString() ?? '';
      return isOwn ||
          status.isEmpty ||
          status == 'active' ||
          status == 'pending';
    }).toList(growable: false);
    final dishPhotos = _parseDishPhotos(review['dish_photos'], isOwn);
    final dimensionScores = review['dimension_scores'] is Map
        ? Map<String, dynamic>.from(review['dimension_scores'] as Map)
        : const <String, dynamic>{};

    return Padding(
      key: ValueKey('$source:$id'),
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              _buildAvatar(avatar),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      nickname,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w600,
                        color: CanteenTheme.textPrimaryColor(isDark),
                      ),
                    ),
                    Text(
                      [
                        _reviewDate(review),
                        if (creditScore > 0) '诚信 $creditScore',
                      ].join(' · '),
                      style: TextStyle(
                        fontSize: 13,
                        color: CanteenTheme.textSecondaryColor(isDark),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              const Icon(Icons.star_rounded,
                  size: 17, color: CanteenTheme.star),
              const SizedBox(width: 3),
              Text(
                rating.toStringAsFixed(1),
                style: TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w700,
                  color: CanteenTheme.textPrimaryColor(isDark),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Text(
            content.trim().isNotEmpty ? content : '这位同学没有留下文字评价',
            style: TextStyle(
              fontSize: 15,
              height: 1.55,
              color: content.trim().isNotEmpty
                  ? CanteenTheme.textPrimaryColor(isDark)
                  : CanteenTheme.textSecondaryColor(isDark),
            ),
          ),
          if (imgList.isNotEmpty) ...[
            const SizedBox(height: 10),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (var index = 0; index < imgList.length; index++)
                  _buildReviewImage(context, imgList, index, isDark),
              ],
            ),
          ],
          if (dishPhotos.isNotEmpty) ...[
            const SizedBox(height: 10),
            _buildDishPhotoGallery(context, dishPhotos, isDark),
          ],
          if (dimensionScores.isNotEmpty) ...[
            const SizedBox(height: 10),
            Wrap(
              spacing: 12,
              runSpacing: 4,
              children: [
                _buildDimension('味道', dimensionScores['taste']),
                _buildDimension('性价比', dimensionScores['value']),
                _buildDimension('排队', dimensionScores['queue']),
                _buildDimension('卫生', dimensionScores['hygiene']),
                _buildDimension('服务', dimensionScores['service']),
              ],
            ),
          ],
          if (tagLabels.isNotEmpty) ...[
            const SizedBox(height: 8),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                for (var i = 0; i < tagLabels.take(3).length; i++)
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 3,
                    ),
                    decoration: BoxDecoration(
                      color: CanteenTheme.surfaceMutedBg(isDark),
                      borderRadius: BorderRadius.circular(6),
                    ),
                    child: Text(
                      tagLabels[i],
                      style: TextStyle(
                        fontSize: 11,
                        color: CanteenTheme.textSecondaryColor(isDark),
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                if (tagLabels.length > 3)
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 6,
                      vertical: 3,
                    ),
                    decoration: BoxDecoration(
                      color: CanteenTheme.surfaceMutedBg(isDark),
                      borderRadius: BorderRadius.circular(6),
                    ),
                    child: Text(
                      '+${tagLabels.length - 3}',
                      style: TextStyle(
                        fontSize: 11,
                        color: CanteenTheme.textTertiaryColor(isDark),
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
              ],
            ),
          ],
          if (visibleDishDetails.isNotEmpty) ...[
            const SizedBox(height: 8),
            _buildDishRecommendations(isDark, visibleDishDetails, isOwn),
          ],
          const SizedBox(height: 4),
          Row(
            children: [
              if (isOwn &&
                  review['history_count'] is num &&
                  (review['history_count'] as num).toInt() > 1 &&
                  onOpenHistory != null)
                InkWell(
                  onTap: onOpenHistory,
                  borderRadius: BorderRadius.circular(CanteenTheme.radiusSm),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 8),
                    child: Text(
                      '我的历史评价 ${(review['history_count'] as num).toInt()} ›',
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                        color: CanteenTheme.accentStrongColor(isDark),
                      ),
                    ),
                  ),
                ),
              if (!isOwn) ...[
                _buildVoteButton(
                  icon: Icons.thumb_up_alt_outlined,
                  iconSelected: Icons.thumb_up_alt_rounded,
                  label: '有用',
                  count: helpfulCount,
                  selected: myVote == 'up',
                  onTap: isVoting
                      ? null
                      : () => onVote(
                            id,
                            source,
                            myVote == 'up' ? 'none' : 'up',
                          ),
                ),
                const SizedBox(width: 14),
                _buildVoteButton(
                  icon: Icons.thumb_down_alt_outlined,
                  iconSelected: Icons.thumb_down_alt_rounded,
                  label: '没用',
                  count: unhelpfulCount,
                  selected: myVote == 'down',
                  onTap: isVoting
                      ? null
                      : () => onVote(
                            id,
                            source,
                            myVote == 'down' ? 'none' : 'down',
                          ),
                ),
              ],
              const Spacer(),
              if (!isOwn && onReport != null) ...[
                AppPopupMenuButton<String>(
                  tooltip: '更多操作',
                  padding: EdgeInsets.zero,
                  onSelected: (value) {
                    if (value == 'report') onReport!(id, source);
                  },
                  itemBuilder: (_) => const [
                    PopupMenuItem(value: 'report', child: Text('举报该评价')),
                  ],
                ),
              ],
              if (isOwn &&
                  ((isLatestV2 && onEditLatestReview != null) ||
                      onDelete != null))
                AppPopupMenuButton<String>(
                  tooltip: '评价操作',
                  padding: EdgeInsets.zero,
                  onSelected: (value) async {
                    if (value == 'edit' && onEditLatestReview != null) {
                      onEditLatestReview!();
                    }
                    if (value == 'delete') {
                      await _confirmDelete(context, id, source);
                    }
                  },
                  itemBuilder: (_) => [
                    if (isLatestV2 && onEditLatestReview != null)
                      const PopupMenuItem(
                        value: 'edit',
                        child: Text('修改这条评价'),
                      ),
                    const PopupMenuItem(
                      value: 'delete',
                      child: Text(
                        '删除这条评价',
                        style: TextStyle(color: Colors.red),
                      ),
                    ),
                  ],
                ),
            ],
          ),
        ],
      ),
    );
  }

  Future<void> _confirmDelete(
    BuildContext context,
    int id,
    String source,
  ) async {
    final confirmed = await AppFeedback.confirmDanger(
      context,
      title: '删除这条评价？',
      message: '删除后将从商家评价中移除，历史记录不会再参与评分统计。',
      confirmText: '删除',
    );
    if (!confirmed || onDelete == null) return;
    await onDelete!(id, source);
  }

  Widget _buildReviewImage(
    BuildContext context,
    List<String> images,
    int index,
    bool isDark,
  ) {
    final imageUrl = images[index];
    return InkWell(
      borderRadius: BorderRadius.circular(CanteenTheme.radiusSm),
      onTap: () => _openImageViewer(context, images, index),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(CanteenTheme.radiusSm),
        child: CanteenStatusImage(
          imageUrl: imageUrl,
          variant: 'thumb',
          width: 82,
          height: 82,
          fit: BoxFit.cover,
          placeholder: (context, url) => Container(
            color: CanteenTheme.surfaceMutedBg(isDark),
          ),
          errorWidget: (context, url, error) => Container(
            color: CanteenTheme.surfaceMutedBg(isDark),
            child: const Icon(Icons.broken_image, color: Colors.grey),
          ),
        ),
      ),
    );
  }

  Widget _buildDishPhotoGallery(
    BuildContext context,
    List<Map<String, dynamic>> photos,
    bool isDark,
  ) {
    final urls = photos
        .map((photo) => photo['image']?.toString().trim() ?? '')
        .where((url) => url.isNotEmpty)
        .toList(growable: false);
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        for (var index = 0; index < photos.length; index++)
          _buildDishPhotoTile(context, urls, photos[index], isDark),
      ],
    );
  }

  Widget _buildDishPhotoTile(
    BuildContext context,
    List<String> urls,
    Map<String, dynamic> photo,
    bool isDark,
  ) {
    final image = photo['image']?.toString().trim() ?? '';
    final dishName = photo['dish_name']?.toString().trim() ?? '菜品实拍';
    final status = photo['status']?.toString() ?? '';
    final statusLabel = switch (status) {
      'approved' => '',
      'pending' => ' · 审核中',
      'rejected' => ' · 未通过',
      'archived' => ' · 已归档',
      _ => '',
    };
    final imageIndex = urls.indexOf(image);
    final tile = SizedBox(
      width: 92,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(CanteenTheme.radiusSm),
            child: CanteenStatusImage(
              imageUrl: image,
              variant: 'thumb',
              width: 92,
              height: 82,
              fit: BoxFit.cover,
              placeholder: (context, url) => Container(
                color: CanteenTheme.surfaceMutedBg(isDark),
              ),
              errorWidget: (context, url, error) => Container(
                color: CanteenTheme.surfaceMutedBg(isDark),
                child: const Icon(Icons.broken_image, color: Colors.grey),
              ),
            ),
          ),
          const SizedBox(height: 3),
          Text(
            '$dishName$statusLabel',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 10,
              color: status == 'approved'
                  ? CanteenTheme.textSecondaryColor(isDark)
                  : CanteenTheme.textTertiaryColor(isDark),
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    );
    if (imageIndex < 0) return tile;
    return InkWell(
      borderRadius: BorderRadius.circular(CanteenTheme.radiusSm),
      onTap: () => _openImageViewer(context, urls, imageIndex),
      child: tile,
    );
  }

  void _openImageViewer(BuildContext context, List<String> images, int index) {
    final urls = images.map(ApiConstants.fullUrl).toList(growable: false);
    openImageViewer(context, ImageViewerScreen(imageUrls: urls, initialIndex: index));
  }

  Widget _buildDimension(String label, dynamic rawScore) {
    final score = rawScore is num
        ? rawScore.toDouble()
        : double.tryParse('$rawScore') ?? 0;
    return Text.rich(
      TextSpan(
        text: '$label ',
        children: [
          TextSpan(
            text: score.toStringAsFixed(1),
            style: TextStyle(
              fontWeight: FontWeight.w700,
              color: CanteenTheme.textPrimaryColor(isDark),
            ),
          ),
        ],
      ),
      style: TextStyle(
        fontSize: 13,
        color: CanteenTheme.textSecondaryColor(isDark),
      ),
    );
  }

  Widget _buildAvatar(String avatar) {
    return CircleAvatar(
      radius: 19,
      backgroundColor: CanteenTheme.surfaceMutedBg(isDark),
      backgroundImage: avatar.isNotEmpty
          ? CachedNetworkImageProvider(ApiConstants.fullUrl(avatar))
          : null,
      child: avatar.isEmpty
          ? Icon(
              Icons.person_rounded,
              size: 20,
              color: CanteenTheme.textTertiaryColor(isDark),
            )
          : null,
    );
  }

  Widget _buildVoteButton({
    required IconData icon,
    required IconData iconSelected,
    required String label,
    required int count,
    required bool selected,
    required VoidCallback? onTap,
  }) {
    return InkWell(
      borderRadius: BorderRadius.circular(CanteenTheme.radiusSm),
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              selected ? iconSelected : icon,
              size: 17,
              color: selected
                  ? CanteenTheme.accentColor(isDark)
                  : CanteenTheme.textSecondaryColor(isDark),
            ),
            const SizedBox(width: 5),
            Text(
              count > 0 ? '$label $count' : label,
              style: TextStyle(
                fontSize: 13,
                color: selected
                    ? CanteenTheme.accentColor(isDark)
                    : CanteenTheme.textSecondaryColor(isDark),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildDishRecommendations(
    bool isDark,
    List<Map<String, dynamic>> dishes,
    bool isOwn,
  ) {
    return Wrap(
      spacing: 6,
      runSpacing: 5,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        ...dishes.map((dish) {
          final name = dish['name']?.toString().trim() ?? '';
          final dishId = (dish['dish_id'] as num?)?.toInt() ?? 0;
          final status = dish['status']?.toString() ?? '';
          final isActive = status == 'active' && dishId > 0;
          final canOpen = isActive && onOpenDish != null;
          final isPending = status.isEmpty || status == 'pending';
          final label = isActive
              ? name
              : isPending
                  ? '$name · 待收录'
                  : '$name · 未收录';
          final reason = dish['reject_reason']?.toString().trim() ?? '';
          final chip = Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
            decoration: BoxDecoration(
              color: isActive
                  ? CanteenTheme.accentSoftColor(isDark)
                  : CanteenTheme.surfaceMutedBg(isDark),
              borderRadius: BorderRadius.circular(6),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  label,
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                    color: isActive
                        ? CanteenTheme.accentStrongColor(isDark)
                        : CanteenTheme.textTertiaryColor(isDark),
                  ),
                ),
                if (isOwn && !isActive && reason.isNotEmpty)
                  Text(
                    '原因：$reason',
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 10,
                      color: Colors.redAccent,
                    ),
                  ),
              ],
            ),
          );
          if (!canOpen) return chip;
          return InkWell(
            borderRadius: BorderRadius.circular(6),
            onTap: () => onOpenDish!(dishId, name),
            child: chip,
          );
        }),
      ],
    );
  }

  List<String> _parseImageList(dynamic rawImages) {
    if (rawImages is List) {
      return rawImages
          .map((item) => item.toString().trim())
          .where((item) => item.isNotEmpty)
          .toList();
    }
    final raw = rawImages?.toString().trim() ?? '';
    if (raw.isEmpty) return [];
    try {
      final decoded = jsonDecode(raw);
      if (decoded is List) {
        return decoded
            .map((item) => item.toString().trim())
            .where((item) => item.isNotEmpty)
            .toList();
      }
    } catch (e) {
      // ignore parsing error
    }
    return [];
  }

  List<Map<String, dynamic>> _parseDishPhotos(dynamic rawPhotos, bool isOwn) {
    if (rawPhotos is! List) return [];
    return rawPhotos
        .whereType<Map>()
        .map((item) => Map<String, dynamic>.from(item))
        .where((photo) {
      final image = photo['image']?.toString().trim() ?? '';
      final status = photo['status']?.toString() ?? '';
      return image.isNotEmpty && (isOwn || status == 'approved');
    }).toList(growable: false);
  }

  static const Map<String, String> _canteenTagMap = {
    'taste_good': '味道不错',
    'portion_enough': '分量足',
    'price_fair': '价格合适',
    'serving_fast': '出餐快',
    'queue_long': '排队久',
    'recommended_window': '推荐窗口',
    'clean': '卫生干净',
    'service_warm': '服务热情',
    'environment_clean': '环境整洁',
    'good_value': '性价比高',
  };

  List<String> _parseTagLabels(dynamic rawTags) {
    if (rawTags == null) return [];
    List<dynamic>? list;
    if (rawTags is List) {
      list = rawTags;
    } else if (rawTags.toString().trim().isNotEmpty) {
      try {
        final decoded = jsonDecode(rawTags.toString());
        if (decoded is List) list = decoded;
      } catch (_) {}
    }
    if (list == null) return [];
    return list
        .map((tag) => _canteenTagMap[tag.toString()] ?? tag.toString())
        .where((label) => label.trim().isNotEmpty)
        .toList();
  }

  List<String> _parseRecommendedDishNames(Map<String, dynamic> review) {
    final recs = review['recommended_dishes'];
    if (recs is List) {
      return recs
          .map((item) {
            if (item is Map) {
              return item['name']?.toString() ?? '';
            }
            return item.toString();
          })
          .where((name) => name.trim().isNotEmpty)
          .toList();
    }
    return [];
  }

  List<Map<String, dynamic>> _parseRecommendedDishDetails(
    Map<String, dynamic> review,
  ) {
    final rawDetails = review['recommended_dish_details'];
    if (rawDetails is List) {
      final details = rawDetails
          .whereType<Map>()
          .map((item) => Map<String, dynamic>.from(item))
          .where((item) => (item['name']?.toString().trim() ?? '').isNotEmpty)
          .toList(growable: false);
      if (details.isNotEmpty) return details;
    }

    // 兼容旧服务端：只有菜名时仍展示为不可点击的普通文字，避免把未知状态
    // 误当作已公开菜品。
    return _parseRecommendedDishNames(review)
        .map((name) => <String, dynamic>{'name': name})
        .toList(growable: false);
  }

  String _reviewDate(Map<String, dynamic> review) => formatCanteenReviewDate(
        DateTime.tryParse(review['created_at']?.toString() ?? ''),
        DateTime.tryParse(review['updated_at']?.toString() ?? ''),
      );
}
