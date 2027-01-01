import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../widgets/grouped_list_row.dart';
import '../widgets/app_page_background.dart';
import '../providers/canteen_provider.dart';
import '../widgets/app_page_app_bar.dart';
import '../widgets/canteen/canteen_empty_state.dart';
import '../widgets/canteen/canteen_status_image.dart';
import '../widgets/canteen/canteen_theme.dart';
import '../widgets/app_card.dart';
import 'package:shenliyuan/widgets/motion/app_refresh_indicator.dart';
import '../widgets/fading_app_bar.dart';
import 'package:shenliyuan/theme/app_icons.dart';

/// 食堂贡献追踪页：提交的商家、菜品候选和实拍共享服务端状态，不与评价列表混在一起。
class MyCanteenContributionsScreen extends StatefulWidget {
  const MyCanteenContributionsScreen({super.key});

  @override
  State<MyCanteenContributionsScreen> createState() =>
      _MyCanteenContributionsScreenState();
}

class _MyCanteenContributionsScreenState
    extends State<MyCanteenContributionsScreen> {
  bool _loading = true;
  bool _loadFailed = false;
  String? _loadError;
  List<Map<String, dynamic>> _items = const [];

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _reload());
  }

  Future<void> _reload() async {
    final provider = context.read<CanteenProvider>();
    if (mounted && _items.isEmpty) setState(() => _loading = true);
    final items = await provider.loadMyCanteenContributions();
    if (!mounted) return;
    setState(() {
      if (items != null) {
        _items = items;
        _loadFailed = false;
        _loadError = null;
      } else {
        _loadFailed = true;
        _loadError = provider.errorMessage ?? '贡献记录加载失败，请重试';
      }
      _loading = false;
    });
  }

  @override
  Widget build(BuildContext context) =>
      AppPageBackground(builder: _buildPageWithBackground);

  Widget _buildPageWithBackground(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Scaffold(
      backgroundColor:
          AppPageBackground.color(context, CanteenTheme.pageBg(isDark)),
      appBar: const FadingAppBar(child: AppPageAppBar(title: Text('我的食堂贡献'))),
      body: AppRefreshIndicator(
        onRefresh: _reload,
        child: _loading
            ? const Center(child: CircularProgressIndicator())
            : _loadFailed && _items.isEmpty
                ? ListView(
                    physics: const AlwaysScrollableScrollPhysics(),
                    children: [
                      const SizedBox(height: 170),
                      CanteenEmptyState(
                        minHeight: 160,
                        icon: AppIcons.offline,
                        title: '贡献记录加载失败',
                        subtitle: _loadError ?? '请检查网络后重试',
                        actionLabel: '重新加载',
                        onAction: _reload,
                      ),
                    ],
                  )
                : _items.isEmpty
                    ? ListView(
                        physics: const AlwaysScrollableScrollPhysics(),
                        children: const [
                          SizedBox(height: 220),
                          Center(
                              child: AppContentSurface.reading(
                                  child: Text('还没有商家、菜品或实拍贡献'))),
                        ],
                      )
                    : ListView.separated(
                        physics: const AlwaysScrollableScrollPhysics(),
                        padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
                        itemCount: _items.length + (_loadFailed ? 1 : 0),
                        separatorBuilder: (_, index) => SizedBox(
                            height: _loadFailed && index == 0 ? 10 : 0),
                        itemBuilder: (_, index) {
                          if (_loadFailed && index == 0) {
                            return _buildLoadErrorBanner(isDark);
                          }
                          final itemIndex = _loadFailed ? index - 1 : index;
                          return GroupedListRow(
                            first: itemIndex == 0,
                            last: itemIndex == _items.length - 1,
                            child: _buildItem(_items[itemIndex], isDark),
                          );
                        },
                      ),
      ),
    );
  }

  Widget _buildLoadErrorBanner(bool isDark) {
    return AppCardSurface(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: CanteenTheme.surfaceMutedBg(isDark),
        borderRadius: BorderRadius.circular(CanteenTheme.radiusSm),
      ),
      child: Row(
        children: [
          Icon(AppIcons.offline,
              size: 18, color: CanteenTheme.textTertiaryColor(isDark)),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              _loadError ?? '最新贡献加载失败，当前显示的是上次记录',
              style: TextStyle(
                fontSize: 12,
                color: CanteenTheme.textSecondaryColor(isDark),
              ),
            ),
          ),
          TextButton(onPressed: _reload, child: const Text('重试')),
        ],
      ),
    );
  }

  Widget _buildItem(Map<String, dynamic> item, bool isDark) {
    final status = item['status']?.toString() ?? 'pending';
    final reason = item['reject_reason']?.toString() ?? '';
    final image = item['image']?.toString() ?? '';
    final isPhoto = item['type'] == 'dish_photo';
    final isCanteen = item['type'] == 'canteen';
    final location = [
      item['location_area']?.toString() ?? '',
      item['location_floor']?.toString() ?? '',
    ].where((part) => part.isNotEmpty).join('·');
    final mergedName = item['merged_into_dish_name']?.toString().trim() ?? '';
    final statusLabel = switch (status) {
      'approved' when isCanteen && item['is_offline'] == true => '已收录 · 目前已下架',
      'approved' when isCanteen => '已收录',
      'approved' || 'active' => '已通过',
      'rejected' => '未通过',
      'archived' => '已归档',
      'merged' => mergedName.isEmpty ? '已合并' : '已合并至「$mergedName」',
      _ => '审核中',
    };
    final statusColor = status == 'rejected'
        ? Colors.redAccent
        : status == 'approved' || status == 'active'
            ? Colors.green
            : CanteenTheme.accentColor(isDark);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      child: Row(
        children: [
          if (image.isNotEmpty)
            ClipRRect(
              borderRadius: BorderRadius.circular(CanteenTheme.radiusSm),
              child: CanteenStatusImage(
                imageUrl: image,
                variant: 'thumb',
                width: 60,
                height: 60,
                fit: BoxFit.cover,
              ),
            )
          else
            Container(
              width: 60,
              height: 60,
              decoration: BoxDecoration(
                color: CanteenTheme.surfaceMutedBg(isDark),
                borderRadius: BorderRadius.circular(CanteenTheme.radiusSm),
              ),
              child: Icon(
                  isCanteen
                      ? AppIcons.market
                      : AppIcons.bowl,
                  color: CanteenTheme.textTertiaryColor(isDark)),
            ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  isCanteen
                      ? item['canteen_name']?.toString() ?? '未命名商家'
                      : '${item['dish_name'] ?? '未命名菜品'}${isPhoto ? ' · 实拍' : ''}',
                  style: TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w600,
                    color: CanteenTheme.textPrimaryColor(isDark),
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  isCanteen
                      ? ['提交的商家', if (location.isNotEmpty) location].join(' · ')
                      : item['canteen_name']?.toString() ?? '',
                  style: TextStyle(
                    fontSize: 13,
                    color: CanteenTheme.textSecondaryColor(isDark),
                  ),
                ),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 6,
                  children: [
                    Text(statusLabel,
                        style: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w700,
                            color: statusColor)),
                    if (reason.isNotEmpty)
                      Text('原因：$reason',
                          style: const TextStyle(
                              fontSize: 13, color: Colors.redAccent)),
                  ],
                ),
                if (status == 'rejected' || status == 'archived') ...[
                  const SizedBox(height: 6),
                  Text(
                    isCanteen
                        ? '可以按原因修改后重新提交这家店'
                        : isPhoto
                            ? '请从食堂评价重新关联菜品或实拍'
                            : '请从食堂评价重新关联菜品',
                    style: TextStyle(
                      fontSize: 13,
                      color: CanteenTheme.textSecondaryColor(isDark),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}
