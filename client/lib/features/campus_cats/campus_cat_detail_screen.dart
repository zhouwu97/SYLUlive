import 'package:flutter/material.dart';

import '../../screens/image_viewer_screen.dart';
import '../../theme/app_colors.dart';
import '../../theme/app_radius.dart';
import '../../theme/app_spacing.dart';
import '../../theme/app_theme_style.dart';
import '../../theme/app_theme_tokens.dart';
import '../../utils/app_feedback.dart';
import '../../widgets/app_card.dart';
import '../../widgets/app_page_background.dart';
import '../../widgets/campus/campus_theme.dart';
import '../../widgets/responsive_content.dart';
import 'campus_cats_atlas_screen.dart';
import 'campus_cats_client.dart';

/// 单只校园猫的公开档案与已确认目击时间线详情页。
class CampusCatDetailScreen extends StatefulWidget {
  final int catId;
  final CampusCatSummary? initialCat;
  final CampusCatsClient? client;

  const CampusCatDetailScreen({
    super.key,
    required this.catId,
    this.initialCat,
    this.client,
  });

  @override
  State<CampusCatDetailScreen> createState() => _CampusCatDetailScreenState();
}

class _CampusCatDetailScreenState extends State<CampusCatDetailScreen> {
  late CampusCatsClient _client;

  CampusCatDetailData? _detail;
  String? _errorMessage;
  String? _withdrawnMessage;
  String? _unconfiguredMessage;
  bool _isLoading = true;
  int _requestGeneration = 0;
  bool _openingPhoto = false;

  Future<void> _openPhoto(String url) async {
    if (url.isEmpty || _openingPhoto) return;
    final generation = _requestGeneration;
    setState(() => _openingPhoto = true);
    try {
      final bytes = await _client.fetchPublicPhoto(url);
      if (!mounted ||
          generation != _requestGeneration ||
          ModalRoute.of(context)?.isCurrent == false) {
        return;
      }
      await Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) =>
              ImageViewerScreen(items: [ImageViewerItem(bytes: bytes)]),
        ),
      );
    } on CampusCatsApiException catch (error) {
      if (mounted && generation == _requestGeneration) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(error.message)),
        );
      }
    } finally {
      if (mounted) setState(() => _openingPhoto = false);
    }
  }

  @override
  void initState() {
    super.initState();
    _client = widget.client ?? CampusCatsClient();
    _loadDetail();
  }

  @override
  void didUpdateWidget(covariant CampusCatDetailScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.catId != oldWidget.catId ||
        (widget.client != null && widget.client != oldWidget.client)) {
      _client = widget.client ?? _client;
      _detail = null;
      _loadDetail();
    }
  }

  Future<void> _loadDetail({bool isRefresh = false}) async {
    final generation = ++_requestGeneration;
    if (_detail == null) {
      setState(() {
        _isLoading = true;
        _errorMessage = null;
        _withdrawnMessage = null;
        _unconfiguredMessage = null;
      });
    }

    try {
      final result = await _client.fetchCatDetail(widget.catId);
      if (!mounted || generation != _requestGeneration) return;
      setState(() {
        _detail = result;
        _errorMessage = null;
        _withdrawnMessage = null;
        _unconfiguredMessage = null;
        _isLoading = false;
      });
    } on CampusCatsUnconfiguredException catch (e) {
      if (!mounted || generation != _requestGeneration) return;
      setState(() {
        _detail = null;
        _unconfiguredMessage = e.message;
        _withdrawnMessage = null;
        _errorMessage = null;
        _isLoading = false;
      });
    } on CampusCatWithdrawnException catch (e) {
      if (!mounted || generation != _requestGeneration) return;
      setState(() {
        _detail = null;
        _withdrawnMessage = e.message;
        _unconfiguredMessage = null;
        _errorMessage = null;
        _isLoading = false;
      });
    } on CampusCatsApiException catch (e) {
      if (!mounted || generation != _requestGeneration) return;
      if (_detail != null && isRefresh) {
        AppFeedback.error(e.message, context: context);
        return;
      }
      setState(() {
        _errorMessage = e.message;
        _withdrawnMessage = null;
        _unconfiguredMessage = null;
        _isLoading = false;
      });
    } catch (_) {
      if (!mounted || generation != _requestGeneration) return;
      if (_detail != null && isRefresh) {
        AppFeedback.error('刷新失败，请稍后重试', context: context);
        return;
      }
      setState(() {
        _errorMessage = '无法连接校园猫档案服务，请检查网络后重试';
        _withdrawnMessage = null;
        _unconfiguredMessage = null;
        _isLoading = false;
      });
    }
  }

  String get _appBarTitle {
    if (_withdrawnMessage != null) return '猫咪档案';
    return _detail?.cat.name ?? widget.initialCat?.name ?? '猫咪档案';
  }

  @override
  Widget build(BuildContext context) =>
      AppPageBackground(builder: _buildPageWithBackground);

  Widget _buildPageWithBackground(BuildContext context) {
    final theme = Theme.of(context);
    final tokens = AppThemeTokens.of(context);
    final pageBackground = CampusTheme.pageBackground(context);

    return Theme(
      data: CampusTheme.withBrandAccent(theme),
      child: Scaffold(
        backgroundColor: AppPageBackground.color(context, pageBackground),
        appBar: AppBar(
          leading: const BackButton(),
          title: Text(
            _appBarTitle,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800),
          ),
          centerTitle: true,
          backgroundColor: AppPageBackground.color(context, pageBackground),
          foregroundColor: tokens.textPrimary,
          elevation: 0,
          scrolledUnderElevation: 0,
          surfaceTintColor: Colors.transparent,
        ),
        body: ResponsiveContent.page(
          child: SafeArea(
            child: _buildBody(context),
          ),
        ),
      ),
    );
  }

  Widget _buildBody(BuildContext context) {
    if (_isLoading && _detail == null) {
      return const _CatDetailLoadingSkeleton();
    }

    if (_unconfiguredMessage != null && _detail == null) {
      return _CatDetailStateView(
        key: const ValueKey('campus-cat-detail-unconfigured'),
        icon: Icons.pets_outlined,
        title: '校园猫档案服务暂未接入',
        subtitle: _unconfiguredMessage!,
        actionLabel: '返回',
        onAction: () => Navigator.of(context).maybePop(),
      );
    }

    if (_withdrawnMessage != null) {
      return _CatDetailStateView(
        key: const ValueKey('campus-cat-detail-withdrawn'),
        icon: Icons.inventory_2_outlined,
        title: '档案不存在或已撤回',
        subtitle: _withdrawnMessage!,
        actionLabel: '返回图鉴',
        onAction: () => Navigator.of(context).maybePop(),
      );
    }

    if (_errorMessage != null && _detail == null) {
      return _CatDetailStateView(
        key: const ValueKey('campus-cat-detail-error'),
        icon: Icons.cloud_off_rounded,
        title: '档案读取失败',
        subtitle: _errorMessage!,
        actionLabel: '点击重试',
        onAction: _loadDetail,
      );
    }

    final detail = _detail!;
    final cat = detail.cat;
    final sightings = detail.sightings;

    return RefreshIndicator(
      onRefresh: () => _loadDetail(isRefresh: true),
      child: CustomScrollView(
        physics: const AlwaysScrollableScrollPhysics(
          parent: BouncingScrollPhysics(),
        ),
        slivers: [
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
            sliver: SliverList(
              delegate: SliverChildListDelegate([
                if (_openingPhoto) const LinearProgressIndicator(),
                _CatProfileCard(
                  cat: cat,
                  onPhoto: cat.detailCoverUrl.isEmpty
                      ? null
                      : () => _openPhoto(cat.detailCoverUrl),
                ),
                const SizedBox(height: 18),
                Row(
                  children: [
                    Expanded(
                      child: ThemeSectionTitle(
                        '目击时间线',
                        style: TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w800,
                          color: AppThemeTokens.of(context).textPrimary,
                        ),
                      ),
                    ),
                    Text(
                      '${sightings.length} 条',
                      style: TextStyle(
                        fontSize: 12.5,
                        color: AppThemeTokens.of(context).textSecondary,
                      ),
                    ),
                  ],
                ),
              ]),
            ),
          ),
          if (sightings.isEmpty)
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 32),
              sliver: SliverToBoxAdapter(
                child: AppCardSurface(
                  decoration: CampusTheme.themedCardDecoration(context),
                  padding: const EdgeInsets.all(24),
                  child: Center(
                    child: Text(
                      '暂无已确认的目击记录',
                      style: TextStyle(
                        fontSize: 13.5,
                        color: AppThemeTokens.of(context).textSecondary,
                      ),
                    ),
                  ),
                ),
              ),
            )
          else
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 32),
              sliver: SliverList(
                delegate: SliverChildBuilderDelegate(
                  (context, index) {
                    final sighting = sightings[index];
                    return Padding(
                      padding: EdgeInsets.only(
                        bottom: index == sightings.length - 1 ? 0 : 10,
                      ),
                      child: _CatSightingCard(
                        sighting: sighting,
                        onPhoto: sighting.photoUrl.isEmpty
                            ? null
                            : () => _openPhoto(sighting.photoUrl),
                      ),
                    );
                  },
                  childCount: sightings.length,
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _CatProfileCard extends StatelessWidget {
  final CampusCatSummary cat;
  final VoidCallback? onPhoto;

  const _CatProfileCard({required this.cat, required this.onPhoto});

  @override
  Widget build(BuildContext context) {
    final tokens = AppThemeTokens.of(context);
    final badges = buildCampusCatBadges(context, cat, compact: false);

    return AppCardSurface(
      decoration: CampusTheme.themedCardDecoration(context),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          ConstrainedBox(
            constraints: const BoxConstraints(maxHeight: 220),
            child: SizedBox(
              width: double.infinity,
              child: AspectRatio(
                aspectRatio: 16 / 10,
                child: GestureDetector(
                  onTap: onPhoto,
                  child: CampusCatPhoto(
                    primaryUrl: cat.detailCoverUrl,
                    fallbackUrl: cat.thumbnailUrl,
                    borderRadius: 0,
                    semanticLabel: '${cat.name}档案照片',
                  ),
                ),
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.baseline,
                  textBaseline: TextBaseline.alphabetic,
                  children: [
                    Expanded(
                      child: Text(
                        cat.name,
                        style: TextStyle(
                          fontSize: 20,
                          fontWeight: FontWeight.w800,
                          color: tokens.textPrimary,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Flexible(
                      child: Text(
                        '档案 #${cat.id} · ${cat.sightings} 次目击',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 12.5,
                          color: tokens.textSecondary,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: badges,
                ),
                const SizedBox(height: 14),
                const AppCardDivider(height: 1),
                const SizedBox(height: 12),
                _ProfileInfoRow(
                  label: '活动区域',
                  value: cat.area.isNotEmpty ? cat.area : '区域待补',
                ),
                _ProfileInfoRow(
                  label: '最近目击',
                  value: cat.lastSeenDateLabel,
                ),
                _ProfileInfoRow(
                  label: '外观特征',
                  value: cat.coat.isNotEmpty ? cat.coat : '待补充',
                ),
                if (cat.temperament.isNotEmpty)
                  _ProfileInfoRow(
                    label: '相处提示',
                    value: cat.temperament,
                  ),
                _ProfileInfoRow(
                  label: '品种核验',
                  value: cat.breedDisplay,
                ),
                _ProfileInfoRow(
                  label: '大家也叫它',
                  value:
                      cat.aliases.isNotEmpty ? cat.aliases.join('、') : '暂无其他称呼',
                  isLast: true,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _ProfileInfoRow extends StatelessWidget {
  final String label;
  final String value;
  final bool isLast;

  const _ProfileInfoRow({
    required this.label,
    required this.value,
    this.isLast = false,
  });

  @override
  Widget build(BuildContext context) {
    final tokens = AppThemeTokens.of(context);
    return Padding(
      padding: EdgeInsets.only(bottom: isLast ? 0 : 8),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          ConstrainedBox(
            constraints: const BoxConstraints(minWidth: 76),
            child: Text(
              label,
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w600,
                color: tokens.textSecondary,
              ),
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              value,
              style: TextStyle(
                fontSize: 13.5,
                height: 1.4,
                color: tokens.textPrimary,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _CatSightingCard extends StatelessWidget {
  final CampusCatSighting sighting;
  final VoidCallback? onPhoto;

  const _CatSightingCard({required this.sighting, required this.onPhoto});

  @override
  Widget build(BuildContext context) {
    final tokens = AppThemeTokens.of(context);
    final isConfirmed = sighting.status == 'confirmed';

    return AppCardSurface(
      key: ValueKey('campus-cat-sighting-${sighting.id}'),
      decoration: CampusTheme.themedCardDecoration(context),
      padding: const EdgeInsets.all(12),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          GestureDetector(
            onTap: onPhoto,
            child: CampusCatPhoto(
              primaryUrl: sighting.photoUrl,
              width: 72,
              height: 72,
              borderRadius: AppRadius.md,
              semanticLabel: '目击记录#${sighting.id}照片',
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Wrap(
                  spacing: 8,
                  runSpacing: 4,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text(
                      sighting.area.isNotEmpty ? sighting.area : '区域待补',
                      style: TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w700,
                        color: tokens.textPrimary,
                      ),
                    ),
                    CampusCatStatusPill(
                      icon: isConfirmed
                          ? Icons.verified_rounded
                          : Icons.schedule_rounded,
                      label: sighting.verificationLabel,
                      foreground: isConfirmed
                          ? (tokens.isDark ? tokens.primary : AppColors.success)
                          : tokens.textSecondary,
                      background: isConfirmed
                          ? (tokens.isDark
                              ? AppColors.successSurfaceDark
                              : AppColors.successSurfaceLight)
                          : tokens.surfaceMuted,
                    ),
                  ],
                ),
                const SizedBox(height: 4),
                Text(
                  sighting.observedDateLabel,
                  style: TextStyle(
                    fontSize: 12,
                    color: tokens.textSecondary,
                  ),
                ),
                if (sighting.note.isNotEmpty) ...[
                  const SizedBox(height: 6),
                  Text(
                    sighting.note,
                    style: TextStyle(
                      fontSize: 13,
                      height: 1.4,
                      color: tokens.textPrimary,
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

class _CatDetailLoadingSkeleton extends StatelessWidget {
  const _CatDetailLoadingSkeleton();

  @override
  Widget build(BuildContext context) {
    final shimmer = AppThemeTokens.of(context).surfaceMuted;
    return Semantics(
      label: '正在读取猫咪档案',
      child: ListView(
        key: const ValueKey('campus-cat-detail-loading'),
        physics: const NeverScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
        children: [
          AppCardSurface(
            decoration: CampusTheme.themedCardDecoration(context),
            clipBehavior: Clip.antiAlias,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                AspectRatio(
                  aspectRatio: 16 / 10,
                  child: ColoredBox(color: shimmer),
                ),
                Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Container(
                        width: 120,
                        height: 22,
                        decoration: BoxDecoration(
                          color: shimmer,
                          borderRadius: BorderRadius.circular(6),
                        ),
                      ),
                      const SizedBox(height: 12),
                      Container(
                        height: 14,
                        decoration: BoxDecoration(
                          color: shimmer,
                          borderRadius: BorderRadius.circular(6),
                        ),
                      ),
                      const SizedBox(height: 8),
                      Container(
                        width: 180,
                        height: 14,
                        decoration: BoxDecoration(
                          color: shimmer,
                          borderRadius: BorderRadius.circular(6),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _CatDetailStateView extends StatelessWidget {
  final IconData icon;
  final String title;
  final String subtitle;
  final String actionLabel;
  final VoidCallback onAction;

  const _CatDetailStateView({
    super.key,
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.actionLabel,
    required this.onAction,
  });

  @override
  Widget build(BuildContext context) {
    final tokens = AppThemeTokens.of(context);
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(AppSpacing.lg),
        child: AppCardSurface(
          width: double.infinity,
          decoration: CampusTheme.themedCardDecoration(context),
          padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 28),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 38, color: tokens.textTertiary),
              const SizedBox(height: 12),
              Text(
                title,
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w700,
                  color: tokens.textPrimary,
                ),
              ),
              const SizedBox(height: 6),
              Text(
                subtitle,
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 13,
                  height: 1.45,
                  color:
                      appContentSecondaryColor(context, tokens.textSecondary),
                ),
              ),
              const SizedBox(height: 16),
              FilledButton.tonal(
                onPressed: onAction,
                style: FilledButton.styleFrom(
                  minimumSize: const Size(112, 44),
                ),
                child: Text(actionLabel),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
