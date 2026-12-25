import 'package:shenliyuan/utils/app_feedback.dart';
import 'package:shenliyuan/widgets/app_bottom_sheet.dart';
import '../../widgets/app_card.dart';
import 'dart:async';
import '../../config/team_recruitment_availability.dart';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../widgets/app_page_background.dart';
import '../../providers/team_recruitment_provider.dart';
import '../../providers/auth_provider.dart';
import '../../widgets/team/team_recruitment_card.dart';
import '../../widgets/team/team_ui_tokens.dart';
import 'my_team_recruitments_screen.dart';
import 'team_recruitment_create_screen.dart';
import 'team_recruitment_detail_screen.dart';
import '../../theme/app_colors.dart';
import 'package:shenliyuan/widgets/motion/loading_motion.dart';
import 'package:shenliyuan/widgets/motion/app_refresh_indicator.dart';
import '../../widgets/fading_app_bar.dart';

class TeamRecruitmentCenterScreen extends StatefulWidget {
  const TeamRecruitmentCenterScreen({super.key});

  @override
  State<TeamRecruitmentCenterScreen> createState() =>
      _TeamRecruitmentCenterScreenState();
}

class TeamRecruitmentUnavailableScreen extends StatelessWidget {
  const TeamRecruitmentUnavailableScreen({super.key});

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: FadingAppBar(child: AppBar(title: const Text('组队'))),
        body: const Center(child: Text(teamRecruitmentUnavailableMessage)),
      );
}

class _TeamRecruitmentCenterScreenState
    extends State<TeamRecruitmentCenterScreen> {
  String? _category;
  String? _status = 'recruiting';
  final _searchController = TextEditingController();
  final _scrollController = ScrollController();
  Timer? _searchDebounce;
  int _lastSessionVersion = -1;

  @override
  void initState() {
    super.initState();
    _scrollController.addListener(_onScroll);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final sessionVersion =
        context.watch<TeamRecruitmentProvider>().sessionVersion;
    if (_lastSessionVersion == sessionVersion) return;
    _lastSessionVersion = sessionVersion;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _load();
    });
  }

  @override
  void dispose() {
    _searchDebounce?.cancel();
    _searchController.dispose();
    _scrollController
      ..removeListener(_onScroll)
      ..dispose();
    super.dispose();
  }

  Future<void> _load() => context.read<TeamRecruitmentProvider>().loadPublic(
        category: _category,
        status: _status,
        keyword: _searchController.text,
      );

  void _onScroll() {
    if (_scrollController.position.extentAfter < 320) {
      context.read<TeamRecruitmentProvider>().loadMorePublic();
    }
  }

  void _onSearchChanged(String _) {
    _searchDebounce?.cancel();
    _searchDebounce = Timer(const Duration(milliseconds: 350), _load);
  }

  Future<void> _openCreate(TeamRecruitmentProvider provider) async {
    if (!context.read<AuthProvider>().isLoggedIn) {
      Navigator.pushNamed(context, '/login');
      return;
    }
    if (provider.viewState == TeamFeedViewState.unavailable) {
      AppFeedback.info('组队服务尚未部署，请更新服务器后重试', context: context);
      return;
    }
    final created = await Navigator.push<bool>(
      context,
      MaterialPageRoute(builder: (_) => const TeamRecruitmentCreateScreen()),
    );
    if (created == true && mounted) {
      _load();
    }
  }

  @override
  Widget build(BuildContext context) =>
      AppPageBackground(builder: _buildPageWithBackground);

  Widget _buildPageWithBackground(BuildContext context) {
    final provider = context.watch<TeamRecruitmentProvider>();
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final pageColor = TeamUiTokens.pageBg(isDark);
    final showEmptyAction = provider.viewState == TeamFeedViewState.empty;
    return Scaffold(
      backgroundColor: AppPageBackground.color(context, pageColor),
      appBar: FadingAppBar(child: AppBar(
        backgroundColor: AppPageBackground.color(context, pageColor),
        surfaceTintColor: Colors.transparent,
        scrolledUnderElevation: 0,
        centerTitle: true,
        title: const Text('组队大厅',),
        actions: [
          TextButton.icon(
            onPressed: () {
              if (!context.read<AuthProvider>().isLoggedIn) {
                Navigator.pushNamed(context, '/login');
                return;
              }
              Navigator.push(
                context,
                MaterialPageRoute(
                  builder: (_) => const MyTeamRecruitmentsScreen(),
                ),
              );
            },
            icon: Icon(Icons.person_outline_rounded,
                size: 18, color: TeamUiTokens.accent(isDark)),
            label: Text('我的',
                style: TextStyle(color: TeamUiTokens.accent(isDark))),
          ),
        ],
      )),
      floatingActionButton: showEmptyAction
          ? null
          : FloatingActionButton.extended(
              onPressed: () => _openCreate(provider),
              backgroundColor: AppColors.brandFill(isDark),
              foregroundColor: Colors.white,
              icon: const Icon(Icons.add_rounded),
              label: const Text('发起组队'),
            ),
      body: AppRefreshIndicator(
        color: TeamUiTokens.accent(isDark),
        onRefresh: _load,
        child: CustomScrollView(
          controller: _scrollController,
          physics: const AlwaysScrollableScrollPhysics(),
          slivers: [
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
              sliver: SliverToBoxAdapter(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _SearchBar(
                      controller: _searchController,
                      onChanged: _onSearchChanged,
                    ),
                    const SizedBox(height: 12),
                    _CategoryTabs(
                      current: _category,
                      onChanged: (value) {
                        setState(() => _category = value);
                        _load();
                      },
                    ),
                    const SizedBox(height: 12),
                    Row(
                      children: [
                        Expanded(
                          child: _StatusSegment(
                            current: _status,
                            onChanged: (value) {
                              setState(() => _status = value);
                              _load();
                            },
                          ),
                        ),
                        const SizedBox(width: 6),
                        IconButton(
                          tooltip: '更多筛选',
                          onPressed: _showMoreStatus,
                          icon: Icon(Icons.tune_rounded,
                              size: 20, color: TeamUiTokens.subtitle(isDark)),
                        ),
                        InkWell(
                          borderRadius: BorderRadius.circular(6),
                          onTap: _showSort,
                          child: Row(mainAxisSize: MainAxisSize.min, children: [
                            Icon(Icons.sort_rounded,
                                size: 15, color: TeamUiTokens.subtitle(isDark)),
                            const SizedBox(width: 3),
                            Text(
                                const {
                                      'recommended': '推荐',
                                      'latest': '最新',
                                      'deadline': '截止'
                                    }[provider.currentSort] ??
                                    '推荐',
                                style: TextStyle(
                                    fontSize: 12,
                                    color: TeamUiTokens.subtitle(isDark))),
                          ]),
                        ),
                      ],
                    ),
                    if (provider.viewState == TeamFeedViewState.content)
                      Padding(
                        padding: const EdgeInsets.only(top: 8),
                        child: Text('共 ${provider.publicTotal} 个招募',
                            style: TextStyle(
                                fontSize: 12,
                                color: TeamUiTokens.subtitle(isDark))),
                      ),
                    if (provider.refreshWarning != null) ...[
                      const SizedBox(height: 10),
                      _RefreshWarning(
                        message: provider.refreshWarning!,
                        onRetry: _load,
                      ),
                    ],
                  ],
                ),
              ),
            ),
            _buildContent(provider),
            const SliverPadding(padding: EdgeInsets.only(bottom: 108)),
          ],
        ),
      ),
    );
  }

  Widget _buildContent(TeamRecruitmentProvider provider) {
    switch (provider.viewState) {
      case TeamFeedViewState.initial:
      case TeamFeedViewState.loading:
        return const SliverPadding(
          padding: EdgeInsets.fromLTRB(16, 14, 16, 0),
          sliver: _TeamFeedSkeleton(),
        );
      case TeamFeedViewState.empty:
        final emptyTitle = switch (_status) {
          'recruiting' => '还没有正在招募的队伍',
          'deadline_soon' => '还没有即将截止的队伍',
          'full' => '还没有已满员的队伍',
          'closed' => '还没有已关闭的队伍',
          'expired' => '还没有已截止的队伍',
          _ => '还没有组队招募',
        };
        return SliverToBoxAdapter(
          child: _TeamFeedStateView(
            icon: Icons.groups_2_outlined,
            title: emptyTitle,
            description: '换个分类看看，或者发起新的组队',
            actionLabel: '发起组队',
            actionIcon: Icons.add_rounded,
            onAction: () => _openCreate(provider),
          ),
        );
      case TeamFeedViewState.unavailable:
        return SliverToBoxAdapter(
          child: _TeamFeedStateView(
            icon: Icons.rocket_launch_outlined,
            title: '组队服务暂未上线',
            description: kDebugMode
                ? '当前客户端已包含组队大厅，\nGET /api/team/recruitments · ${provider.publicStatusCode ?? 404}'
                : '当前客户端已包含组队大厅，\n服务器接口还没有完成部署。',
            actionLabel: '重新检测',
            actionIcon: Icons.refresh_rounded,
            onAction: _load,
          ),
        );
      case TeamFeedViewState.networkError:
        return SliverToBoxAdapter(
          child: _TeamFeedStateView(
            icon: Icons.wifi_off_rounded,
            title: '网络连接失败',
            description: '请检查网络后重新加载。',
            actionLabel: '重新加载',
            actionIcon: Icons.refresh_rounded,
            onAction: _load,
          ),
        );
      case TeamFeedViewState.serverError:
        return SliverToBoxAdapter(
          child: _TeamFeedStateView(
            icon: Icons.cloud_off_outlined,
            title: '组队服务暂时不可用',
            description: '服务器正在处理异常，请稍后重试。',
            actionLabel: '重新加载',
            actionIcon: Icons.refresh_rounded,
            onAction: _load,
          ),
        );
      case TeamFeedViewState.content:
        return SliverPadding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
          sliver: SliverList.separated(
            itemCount: provider.publicItems.length +
                (provider.isLoadingMore || provider.publicHasMore ? 1 : 0),
            itemBuilder: (_, index) {
              if (index >= provider.publicItems.length) {
                final loadMoreDark =
                    Theme.of(context).brightness == Brightness.dark;
                return Center(
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: provider.isLoadingMore
                        ? const CircularProgressIndicator()
                        : TextButton(
                            style: TextButton.styleFrom(
                                foregroundColor:
                                    TeamUiTokens.accent(loadMoreDark)),
                            onPressed: provider.loadMorePublic,
                            child: const Text('加载更多'),
                          ),
                  ),
                );
              }
              final item = provider.publicItems[index];
              return TeamRecruitmentCard(
                recruitment: item,
                onTap: () => Navigator.push(
                  context,
                  MaterialPageRoute(
                    builder: (_) =>
                        TeamRecruitmentDetailScreen(recruitmentId: item.id),
                  ),
                ),
              );
            },
            separatorBuilder: (_, __) => const SizedBox(height: 12),
          ),
        );
    }
  }

  void _showMoreStatus() {
    showAppModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (sheetContext) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          ListTile(
            title: const Text('全部状态'),
            onTap: () => _selectMoreStatus(sheetContext, null),
          ),
          ListTile(
            title: const Text('已关闭'),
            onTap: () => _selectMoreStatus(sheetContext, 'closed'),
          ),
          ListTile(
            title: const Text('已截止'),
            onTap: () => _selectMoreStatus(sheetContext, 'expired'),
          ),
        ]),
      ),
    );
  }

  void _showSort() {
    final sortDark = Theme.of(context).brightness == Brightness.dark;
    showAppModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (sheetContext) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          for (final option in const [
            ('推荐排序', 'recommended'),
            ('最新发布', 'latest'),
            ('临近截止', 'deadline')
          ])
            ListTile(
              title: Text(option.$1),
              trailing: context.read<TeamRecruitmentProvider>().currentSort ==
                      option.$2
                  ? Icon(Icons.check_rounded,
                      color: TeamUiTokens.accent(sortDark))
                  : null,
              onTap: () {
                Navigator.pop(sheetContext);
                context.read<TeamRecruitmentProvider>().loadPublic(
                      category: _category,
                      status: _status,
                      keyword: _searchController.text,
                      sort: option.$2,
                    );
              },
            ),
        ]),
      ),
    );
  }

  void _selectMoreStatus(BuildContext sheetContext, String? status) {
    Navigator.pop(sheetContext);
    setState(() => _status = status);
    _load();
  }
}

class _CategoryTabs extends StatelessWidget {
  final String? current;
  final ValueChanged<String?> onChanged;
  const _CategoryTabs({required this.current, required this.onChanged});

  @override
  Widget build(BuildContext context) {
    const values = [
      ('全部', null),
      ('竞赛', 'competition'),
      ('项目', 'project'),
      ('学习', 'study'),
      ('活动', 'activity'),
      ('其他', 'other'),
    ];
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Row(
        children: values.map((value) {
          final selected = current == value.$2;
          return Padding(
            padding: const EdgeInsets.only(right: 6),
            child: InkWell(
              borderRadius: BorderRadius.circular(99),
              onTap: () => onChanged(value.$2),
              child: Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 13, vertical: 8),
                decoration: BoxDecoration(
                  color: selected
                      ? TeamUiTokens.accentSoft(isDark)
                      : Colors.transparent,
                  borderRadius: BorderRadius.circular(99),
                ),
                child: Text(value.$1,
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: selected ? FontWeight.w700 : FontWeight.w600,
                      color: selected
                          ? TeamUiTokens.accent(isDark)
                          : TeamUiTokens.subtitle(isDark),
                    )),
              ),
            ),
          );
        }).toList(growable: false),
      ),
    );
  }
}

class _StatusSegment extends StatelessWidget {
  final String? current;
  final ValueChanged<String?> onChanged;
  const _StatusSegment({
    required this.current,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    const values = [
      ('招募中', 'recruiting'),
      ('即将截止', 'deadline_soon'),
      ('已满员', 'full'),
    ];
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Row(children: [
      Expanded(
        child: AppCardSurface(
          height: 40,
          padding: const EdgeInsets.all(3),
          decoration: BoxDecoration(
            color: isDark
                ? Colors.white.withValues(alpha: 0.05)
                : const Color(0xFFF2F6F4),
            borderRadius: BorderRadius.circular(12),
          ),
          child: Row(
            children: values.map((value) {
              final selected = current == value.$2;
              return Expanded(
                child: InkWell(
                  borderRadius: BorderRadius.circular(9),
                  onTap: () => onChanged(selected ? null : value.$2),
                  child: Container(
                    key: selected
                        ? const ValueKey('team-status-selected-indicator')
                        : null,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: selected
                          ? TeamUiTokens.accentSoft(isDark)
                          : Colors.transparent,
                      borderRadius: BorderRadius.circular(9),
                    ),
                    child: Text(value.$1,
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight:
                              selected ? FontWeight.w700 : FontWeight.w600,
                          color: selected
                              ? TeamUiTokens.accent(isDark)
                              : TeamUiTokens.subtitle(isDark),
                        )),
                  ),
                ),
              );
            }).toList(growable: false),
          ),
        ),
      ),
    ]);
  }
}

class _SearchBar extends StatelessWidget {
  final TextEditingController controller;
  final ValueChanged<String> onChanged;
  const _SearchBar({required this.controller, required this.onChanged});
  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return AppCardSurface(
      height: 44,
      decoration: BoxDecoration(color: Theme.of(context).colorScheme.surfaceContainerLowest,
        borderRadius: BorderRadius.circular(14)),
      child: TextField(
        controller: controller,
        onChanged: onChanged,
        textInputAction: TextInputAction.search,
        decoration: InputDecoration(
          hintText: '搜索竞赛、项目、技能或关键词',
          prefixIcon: const Icon(Icons.search_rounded),
          filled: false,
          fillColor: Theme.of(context).colorScheme.surfaceContainerLowest,
          border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(14),
              borderSide: BorderSide(color: TeamUiTokens.border(isDark))),
          enabledBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(14),
              borderSide: BorderSide(color: TeamUiTokens.border(isDark))),
          focusedBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(14),
              borderSide:
                  BorderSide(color: TeamUiTokens.accent(isDark), width: 1.5)),
          contentPadding: EdgeInsets.zero,
        ),
      ),
    );
  }
}

class _RefreshWarning extends StatelessWidget {
  final String message;
  final VoidCallback onRetry;
  const _RefreshWarning({required this.message, required this.onRetry});
  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
      decoration: BoxDecoration(
          color: const Color(0xFFFFF4DE),
          borderRadius: BorderRadius.circular(10)),
      child: Row(children: [
        Expanded(child: Text(message, style: const TextStyle(fontSize: 12))),
        TextButton(
            style: TextButton.styleFrom(
                foregroundColor: TeamUiTokens.accent(isDark)),
            onPressed: onRetry,
            child: const Text('重试'))
      ]),
    );
  }
}

class _TeamFeedStateView extends StatelessWidget {
  final IconData icon;
  final String title;
  final String description;
  final String actionLabel;
  final IconData actionIcon;
  final VoidCallback onAction;
  const _TeamFeedStateView({
    required this.icon,
    required this.title,
    required this.description,
    required this.actionLabel,
    required this.actionIcon,
    required this.onAction,
  });
  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return AppContentSurface.card(child: Container(
      constraints:
          BoxConstraints(minHeight: MediaQuery.of(context).size.height * 0.5),
      alignment: Alignment.center,
      padding: const EdgeInsets.symmetric(horizontal: 24),
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        Container(
          width: 64,
          height: 64,
          decoration: BoxDecoration(
            color: TeamUiTokens.accentSoft(isDark),
            borderRadius: BorderRadius.circular(20),
          ),
          child: Icon(icon, size: 30, color: TeamUiTokens.accent(isDark)),
        ),
        const SizedBox(height: 16),
        Text(title,
            style: TextStyle(
                fontSize: 17,
                fontWeight: FontWeight.w700,
                color: TeamUiTokens.title(isDark))),
        const SizedBox(height: 8),
        Text(description,
            textAlign: TextAlign.center,
            style: TextStyle(
                height: 1.5,
                fontSize: 13,
                color: TeamUiTokens.subtitle(isDark))),
        const SizedBox(height: 20),
        FilledButton.icon(
            style: TeamUiTokens.primaryButtonStyle(isDark),
            onPressed: onAction,
            icon: Icon(actionIcon, size: 18),
            label: Text(actionLabel)),
      ]),
    ));
  }
}

class _TeamFeedSkeleton extends StatelessWidget {
  const _TeamFeedSkeleton();
  @override
  Widget build(BuildContext context) => SliverList.separated(
        itemCount: 3,
        itemBuilder: (_, __) => Container(
          height: 162,
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
              color: Colors.grey.withValues(alpha: 0.08),
              borderRadius: BorderRadius.circular(18)),
          child: const SkeletonPulse(child: _SkeletonLines()),
        ),
        separatorBuilder: (_, __) => const SizedBox(height: 12),
      );
}

class _SkeletonLines extends StatelessWidget {
  const _SkeletonLines();
  @override
  Widget build(BuildContext context) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _line(72),
          const SizedBox(height: 15),
          _line(190),
          const SizedBox(height: 10),
          _line(245),
          const Spacer(),
          _line(140),
        ],
      );
  Widget _line(double width) => Container(
      width: width,
      height: 12,
      decoration: BoxDecoration(
          color: Colors.white.withValues(alpha: 0.55),
          borderRadius: BorderRadius.circular(99)));
}
