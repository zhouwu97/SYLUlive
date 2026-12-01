import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../providers/auth_provider.dart';
import '../../theme/app_colors.dart';
import '../../theme/app_palette.dart';
import '../../theme/app_radius.dart';
import '../../theme/app_spacing.dart';
import '../../theme/app_theme_style.dart';
import '../../theme/app_theme_tokens.dart';
import '../../utils/app_feedback.dart';
import '../../widgets/app_cached_image.dart';
import '../../widgets/app_card.dart';
import '../../widgets/app_page_background.dart';
import '../../widgets/campus/campus_theme.dart';
import '../../widgets/responsive_content.dart';
import 'campus_cat_detail_screen.dart';
import 'campus_cats_ballot_screen.dart';
import 'campus_cats_recognition_screen.dart';
import 'campus_cats_review_screen.dart';
import 'campus_cats_client.dart';

/// 校园猫档案公开图鉴页。
class CampusCatsAtlasScreen extends StatefulWidget {
  final CampusCatsClient? client;

  const CampusCatsAtlasScreen({
    super.key,
    this.client,
  });

  @override
  State<CampusCatsAtlasScreen> createState() => _CampusCatsAtlasScreenState();
}

class _CampusCatsAtlasScreenState extends State<CampusCatsAtlasScreen> {
  late CampusCatsClient _client;
  final ScrollController _scrollController = ScrollController();

  CampusCatsHomeData? _data;
  String? _errorMessage;
  String? _unconfiguredMessage;
  bool _isLoading = true;
  int _requestGeneration = 0;

  @override
  void initState() {
    super.initState();
    _client = widget.client ?? CampusCatsClient();
    _loadHome();
  }

  @override
  void didUpdateWidget(covariant CampusCatsAtlasScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.client != null && widget.client != oldWidget.client) {
      _client = widget.client!;
      _loadHome();
    }
  }

  @override
  void dispose() {
    _scrollController.dispose();
    super.dispose();
  }

  Future<void> _loadHome({bool isRefresh = false}) async {
    final generation = ++_requestGeneration;
    if (_data == null) {
      setState(() {
        _isLoading = true;
        _errorMessage = null;
        _unconfiguredMessage = null;
      });
    }

    try {
      final result = await _client.fetchHome();
      if (!mounted || generation != _requestGeneration) return;
      setState(() {
        _data = result;
        _errorMessage = null;
        _unconfiguredMessage = null;
        _isLoading = false;
      });
    } on CampusCatsUnconfiguredException catch (e) {
      if (!mounted || generation != _requestGeneration) return;
      setState(() {
        _data = null;
        _errorMessage = null;
        _unconfiguredMessage = e.message;
        _isLoading = false;
      });
    } on CampusCatsApiException catch (e) {
      if (!mounted || generation != _requestGeneration) return;
      if (_data != null && isRefresh) {
        AppFeedback.error(e.message, context: context);
        return;
      }
      setState(() {
        _errorMessage = e.message;
        _unconfiguredMessage = null;
        _isLoading = false;
      });
    } catch (_) {
      if (!mounted || generation != _requestGeneration) return;
      if (_data != null && isRefresh) {
        AppFeedback.error('刷新失败，请稍后重试', context: context);
        return;
      }
      setState(() {
        _errorMessage = '无法连接校园猫档案服务，请检查网络后重试';
        _unconfiguredMessage = null;
        _isLoading = false;
      });
    }
  }

  Future<void> _openCatDetail(CampusCatSummary cat) async {
    HapticFeedback.selectionClick();
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => CampusCatDetailScreen(
          catId: cat.id,
          initialCat: cat,
          client: _client,
        ),
      ),
    );
    // 详情页可能触发归档或审核，返回图鉴时重新读取统计与卡片。
    if (mounted) _loadHome();
  }

  void _openBallots() {
    final auth = context.read<AuthProvider?>();
    if (auth == null || !auth.isLoggedIn) {
      AppFeedback.info('登录后可参与待辨认猫咪的投票。', context: context);
      Navigator.of(context).pushNamed('/login');
      return;
    }
    Navigator.of(context).push(MaterialPageRoute<void>(
      builder: (_) => ChangeNotifierProvider<AuthProvider>.value(
        value: auth,
        child: const CampusCatsBallotScreen(),
      ),
    ));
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
          actions: [
            if (_client.isConfigured &&
                context.watch<AuthProvider?>()?.user?.isAdmin == true)
              IconButton(
                tooltip: '目击审核',
                icon: const Icon(Icons.fact_check_outlined),
                onPressed: () {
                  final auth = context.read<AuthProvider>();
                  Navigator.of(context).push(MaterialPageRoute<void>(
                    builder: (_) => ChangeNotifierProvider<AuthProvider>.value(
                      value: auth,
                      child: const CampusCatsReviewScreen(),
                    ),
                  ));
                },
              ),
            if (_client.baseUrl.isNotEmpty)
              IconButton(
                tooltip: '待辨认投票',
                icon: const Icon(Icons.how_to_vote_outlined),
                onPressed: _openBallots,
              ),
            if (_client.baseUrl.isNotEmpty)
              IconButton(
                tooltip: '拍照识猫',
                icon: const Icon(Icons.photo_camera_outlined),
                onPressed: () {
                  final auth = context.read<AuthProvider?>();
                  if (auth == null) {
                    AppFeedback.info('请从沈理校园的校园服务进入，以使用主账号识猫。',
                        context: context);
                    return;
                  }
                  Navigator.of(context).push(MaterialPageRoute<void>(
                    builder: (_) => ChangeNotifierProvider<AuthProvider>.value(
                      value: auth,
                      child: CampusCatsRecognitionScreen(atlas: _client),
                    ),
                  ));
                },
              ),
          ],
          title: const Text(
            '校园猫档案',
            style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800),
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
    if (_isLoading && _data == null) {
      return const _AtlasLoadingSkeleton();
    }

    if (_unconfiguredMessage != null && _data == null) {
      return _AtlasStateView(
        key: const ValueKey('campus-cats-atlas-unconfigured'),
        icon: Icons.pets_outlined,
        title: '校园猫档案服务暂未接入',
        subtitle: _unconfiguredMessage!,
        actionLabel: '返回',
        onAction: () => Navigator.of(context).maybePop(),
      );
    }

    if (_errorMessage != null && _data == null) {
      return _AtlasStateView(
        key: const ValueKey('campus-cats-atlas-error'),
        icon: Icons.cloud_off_rounded,
        title: '图鉴暂时无法连接',
        subtitle: _errorMessage!,
        actionLabel: '点击重试',
        onAction: _loadHome,
      );
    }

    final data = _data!;
    if (data.cats.isEmpty) {
      return RefreshIndicator(
        onRefresh: () => _loadHome(isRefresh: true),
        child: CustomScrollView(
          physics: const AlwaysScrollableScrollPhysics(
            parent: BouncingScrollPhysics(),
          ),
          slivers: [
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 28),
              sliver: SliverList(
                delegate: SliverChildListDelegate([
                  _CampusCatsStatsBanner(stats: data.stats),
                  const SizedBox(height: 16),
                  _AtlasStateCard(
                    key: const ValueKey('campus-cats-atlas-empty'),
                    icon: Icons.pets_rounded,
                    title: '还没有已建档的校园猫',
                    subtitle: '第一只猫通过核对建档后，照片和档案就会出现在这里。',
                    actionLabel: '重新读取',
                    onAction: _loadHome,
                  ),
                ]),
              ),
            ),
          ],
        ),
      );
    }

    return RefreshIndicator(
      onRefresh: () => _loadHome(isRefresh: true),
      child: CustomScrollView(
        key: const PageStorageKey<String>('campus-cats-atlas-scroll'),
        controller: _scrollController,
        physics: const AlwaysScrollableScrollPhysics(
          parent: BouncingScrollPhysics(),
        ),
        slivers: [
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 10),
            sliver: SliverList(
              delegate: SliverChildListDelegate([
                _CampusCatsStatsBanner(stats: data.stats),
                const SizedBox(height: 16),
                Row(
                  children: [
                    Expanded(
                      child: ThemeSectionTitle(
                        '猫咪图鉴',
                        style: TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w800,
                          color: AppThemeTokens.of(context).textPrimary,
                        ),
                      ),
                    ),
                    Text(
                      '共 ${data.cats.length} 只',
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
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 32),
            sliver: SliverLayoutBuilder(
              builder: (context, constraints) {
                if (constraints.crossAxisExtent >= 640) {
                  const gap = 12.0;
                  final itemWidth = (constraints.crossAxisExtent - gap) / 2;
                  return SliverToBoxAdapter(
                    child: Wrap(
                      spacing: gap,
                      runSpacing: gap,
                      children: [
                        for (final cat in data.cats)
                          SizedBox(
                            width: itemWidth,
                            child: _CampusCatAtlasCard(
                              cat: cat,
                              onTap: () => _openCatDetail(cat),
                            ),
                          ),
                      ],
                    ),
                  );
                }
                return SliverList(
                  delegate: SliverChildBuilderDelegate(
                    (context, index) {
                      final cat = data.cats[index];
                      return Padding(
                        padding: EdgeInsets.only(
                          bottom: index == data.cats.length - 1 ? 0 : 10,
                        ),
                        child: _CampusCatAtlasCard(
                          cat: cat,
                          onTap: () => _openCatDetail(cat),
                        ),
                      );
                    },
                    childCount: data.cats.length,
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

class _CampusCatsStatsBanner extends StatelessWidget {
  final CampusCatsStats stats;

  const _CampusCatsStatsBanner({required this.stats});

  @override
  Widget build(BuildContext context) {
    final tokens = AppThemeTokens.of(context);
    return AppCardSurface(
      decoration: CampusTheme.themedCardDecoration(context, softGreen: true),
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                Icons.pets_rounded,
                size: 18,
                color: tokens.primary,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  '沈阳理工校园猫公开档案',
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w700,
                    color: tokens.textPrimary,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          LayoutBuilder(
            builder: (context, constraints) {
              final metrics = [
                _StatMetric(label: '已建档', value: '${stats.cats}', unit: '只'),
                _StatMetric(
                  label: '近30天见过',
                  value: '${stats.active}',
                  unit: '只',
                ),
                _StatMetric(label: '待辨认', value: '${stats.pending}', unit: '条'),
              ];
              if (constraints.maxWidth < 260) {
                return Wrap(
                  spacing: 16,
                  runSpacing: 10,
                  children: metrics,
                );
              }
              return Row(
                children: [
                  for (var i = 0; i < metrics.length; i++) ...[
                    Expanded(child: metrics[i]),
                    if (i < metrics.length - 1)
                      Container(
                        width: 1,
                        height: 28,
                        margin: const EdgeInsets.symmetric(horizontal: 8),
                        color: tokens.divider,
                      ),
                  ],
                ],
              );
            },
          ),
        ],
      ),
    );
  }
}

class _StatMetric extends StatelessWidget {
  final String label;
  final String value;
  final String unit;

  const _StatMetric({
    required this.label,
    required this.value,
    required this.unit,
  });

  @override
  Widget build(BuildContext context) {
    final tokens = AppThemeTokens.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            fontSize: 12,
            color: tokens.textSecondary,
          ),
        ),
        const SizedBox(height: 4),
        Text.rich(
          TextSpan(
            children: [
              TextSpan(
                text: value,
                style: TextStyle(
                  fontSize: 19,
                  fontWeight: FontWeight.w800,
                  color: tokens.textPrimary,
                ),
              ),
              TextSpan(
                text: ' $unit',
                style: TextStyle(
                  fontSize: 12,
                  color: tokens.textSecondary,
                ),
              ),
            ],
          ),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
      ],
    );
  }
}

class _CampusCatAtlasCard extends StatelessWidget {
  final CampusCatSummary cat;
  final VoidCallback onTap;

  const _CampusCatAtlasCard({
    required this.cat,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final tokens = AppThemeTokens.of(context);
    final radius = BorderRadius.circular(AppShape.of(context).lg);
    final chips = buildCampusCatBadges(context, cat, compact: true);

    return Semantics(
      button: true,
      label: '${cat.name}，${cat.sightings}次目击',
      child: AppCardMaterial(
        key: ValueKey('campus-cat-card-${cat.id}'),
        color: tokens.card,
        borderRadius: radius,
        child: InkWell(
          borderRadius: radius,
          onTap: onTap,
          child: Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              borderRadius: radius,
              border: Border.all(color: tokens.cardBorder),
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                CampusCatPhoto(
                  primaryUrl: cat.listImageUrl,
                  fallbackUrl: cat.photoUrl,
                  width: 88,
                  height: 88,
                  borderRadius: AppRadius.md,
                  semanticLabel: '${cat.name}封面照',
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Expanded(
                            child: Text(
                              cat.name,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 16,
                                fontWeight: FontWeight.w800,
                                color: tokens.textPrimary,
                              ),
                            ),
                          ),
                          const SizedBox(width: 6),
                          Icon(
                            Icons.chevron_right_rounded,
                            size: 18,
                            color: tokens.textTertiary,
                          ),
                        ],
                      ),
                      const SizedBox(height: 4),
                      Text(
                        '${cat.coat.isNotEmpty ? cat.coat : '花色待补'} · ${cat.sightings} 次目击',
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w600,
                          color: tokens.textSecondary,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Row(
                        children: [
                          Icon(
                            Icons.place_outlined,
                            size: 14,
                            color: tokens.textTertiary,
                          ),
                          const SizedBox(width: 3),
                          Expanded(
                            child: Text(
                              cat.area.isNotEmpty ? cat.area : '区域待补',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 12,
                                color: tokens.textSecondary,
                              ),
                            ),
                          ),
                        ],
                      ),
                      if (chips.isNotEmpty) ...[
                        const SizedBox(height: 8),
                        Wrap(
                          spacing: 6,
                          runSpacing: 6,
                          children: chips,
                        ),
                      ],
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// 生成包含图标与文字的猫咪状态标签，避免仅靠颜色区分状态。
List<Widget> buildCampusCatBadges(
  BuildContext context,
  CampusCatSummary cat, {
  required bool compact,
}) {
  final tokens = AppThemeTokens.of(context);
  final badges = <Widget>[];

  final (careIcon, careFg, careBg) = switch (cat.careStatus) {
    'attention' => (
        Icons.health_and_safety_outlined,
        tokens.isDark ? AppColors.feedFeaturedTextDark : AppColors.warning,
        tokens.isDark
            ? AppColors.warningSurfaceDark
            : AppColors.warningSurfaceLight,
      ),
    'adopted' => (
        Icons.home_outlined,
        tokens.primary,
        tokens.primaryContainer,
      ),
    'memorial' => (
        Icons.auto_awesome_outlined,
        tokens.textSecondary,
        tokens.surfaceMuted,
      ),
    _ => (
        Icons.verified_outlined,
        tokens.isDark ? tokens.primary : AppColors.success,
        tokens.isDark
            ? AppColors.successSurfaceDark
            : AppColors.successSurfaceLight,
      ),
  };

  if (!compact || cat.careStatus != 'school') {
    badges.add(
      CampusCatStatusPill(
        icon: careIcon,
        label: cat.careStatusLabel,
        foreground: careFg,
        background: careBg,
      ),
    );
  }

  if (!compact || cat.neutered != 'unknown') {
    badges.add(
      CampusCatStatusPill(
        icon: cat.neutered == 'neutered'
            ? Icons.check_circle_outline_rounded
            : Icons.info_outline_rounded,
        label: cat.neuteredLabel,
        foreground: tokens.tagText,
        background: tokens.tagBackground,
      ),
    );
  }

  if (!compact || cat.sex != 'unknown') {
    badges.add(
      CampusCatStatusPill(
        icon: Icons.pets_outlined,
        label: cat.sexLabel,
        foreground: tokens.textSecondary,
        background: tokens.surfaceMuted,
      ),
    );
  }

  return badges;
}

class CampusCatStatusPill extends StatelessWidget {
  final IconData icon;
  final String label;
  final Color foreground;
  final Color background;

  const CampusCatStatusPill({
    super.key,
    required this.icon,
    required this.label,
    required this.foreground,
    required this.background,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(AppRadius.pill),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 12, color: foreground),
          const SizedBox(width: 4),
          Flexible(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w600,
                color: foreground,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// 公开校园猫档案图片组件：单张图片加载失败时仅在图片框内展示错误状态，不影响页面其余内容。
class CampusCatPhoto extends StatelessWidget {
  final String primaryUrl;
  final String? fallbackUrl;
  final double? width;
  final double? height;
  final double borderRadius;
  final String? semanticLabel;

  const CampusCatPhoto({
    super.key,
    required this.primaryUrl,
    this.fallbackUrl,
    this.width,
    this.height,
    this.borderRadius = AppRadius.md,
    this.semanticLabel,
  });

  @override
  Widget build(BuildContext context) {
    final primary = primaryUrl.trim();
    final fallback = fallbackUrl?.trim() ?? '';
    final resolvedPrimary = primary.isNotEmpty ? primary : fallback;
    final allowFallback =
        primary.isNotEmpty && fallback.isNotEmpty && fallback != primary;

    final dpr = MediaQuery.devicePixelRatioOf(context);
    final decodeW = _decodeSize(width, dpr);
    final decodeH = _decodeSize(height, dpr);

    Widget child;
    if (resolvedPrimary.isEmpty) {
      child = _buildFallbackBox(
        context,
        icon: Icons.pets_rounded,
        label: '暂无照片',
        isError: false,
      );
    } else {
      child = _buildNetwork(
        context,
        url: resolvedPrimary,
        fallbackUrl: allowFallback ? fallback : null,
        decodeWidth: decodeW,
        decodeHeight: decodeH,
      );
    }

    return Semantics(
      image: true,
      label: semanticLabel,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(borderRadius),
        child: SizedBox(
          width: width,
          height: height,
          child: child,
        ),
      ),
    );
  }

  Widget _buildNetwork(
    BuildContext context, {
    required String url,
    required String? fallbackUrl,
    required int? decodeWidth,
    required int? decodeHeight,
  }) {
    return AppCachedImage.public(
      imageUrl: url,
      width: width,
      height: height,
      fit: BoxFit.cover,
      memCacheWidth: decodeWidth,
      memCacheHeight: decodeHeight,
      placeholder: (context, _) => _buildLoadingPlaceholder(context),
      errorWidget: (context, failedUrl, error) {
        if (fallbackUrl != null && fallbackUrl.isNotEmpty) {
          return _buildNetwork(
            context,
            url: fallbackUrl,
            fallbackUrl: null,
            decodeWidth: decodeWidth,
            decodeHeight: decodeHeight,
          );
        }
        return _buildFallbackBox(
          context,
          key: ValueKey('campus-cat-photo-error-$failedUrl'),
          icon: Icons.broken_image_outlined,
          label: '照片暂不可用',
          isError: true,
        );
      },
    );
  }

  Widget _buildLoadingPlaceholder(BuildContext context) {
    final tokens = AppThemeTokens.of(context);
    return ColoredBox(
      color: tokens.surfaceMuted,
      child: Center(
        child: Icon(
          Icons.pets_outlined,
          size: 20,
          color: tokens.textTertiary,
        ),
      ),
    );
  }

  Widget _buildFallbackBox(
    BuildContext context, {
    Key? key,
    required IconData icon,
    required String label,
    required bool isError,
  }) {
    final tokens = AppThemeTokens.of(context);
    return ColoredBox(
      key: key,
      color: tokens.surfaceMuted,
      child: Padding(
        padding: const EdgeInsets.all(6),
        child: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                icon,
                size: 20,
                color: isError ? tokens.textSecondary : tokens.textTertiary,
              ),
              const SizedBox(height: 4),
              FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(
                  label,
                  maxLines: 1,
                  style: TextStyle(
                    fontSize: 11,
                    color: tokens.textSecondary,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  static int? _decodeSize(double? logical, double dpr) {
    if (logical == null || !logical.isFinite || logical <= 0) return 1080;
    final px = (logical * dpr).round();
    return px.clamp(1, 1440);
  }
}

class _AtlasLoadingSkeleton extends StatelessWidget {
  const _AtlasLoadingSkeleton();

  @override
  Widget build(BuildContext context) {
    final shimmer = AppThemeTokens.of(context).surfaceMuted;
    return Semantics(
      label: '正在加载校园猫档案',
      child: ListView(
        key: const ValueKey('campus-cats-atlas-loading'),
        physics: const NeverScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
        children: [
          AppCardSurface(
            decoration:
                CampusTheme.themedCardDecoration(context, softGreen: true),
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  width: 150,
                  height: 16,
                  decoration: BoxDecoration(
                    color: shimmer,
                    borderRadius: BorderRadius.circular(6),
                  ),
                ),
                const SizedBox(height: 14),
                Container(
                  height: 36,
                  decoration: BoxDecoration(
                    color: shimmer,
                    borderRadius: BorderRadius.circular(8),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),
          for (var i = 0; i < 3; i++) ...[
            AppCardSurface(
              decoration: CampusTheme.themedCardDecoration(context),
              padding: const EdgeInsets.all(12),
              child: Row(
                children: [
                  Container(
                    width: 88,
                    height: 88,
                    decoration: BoxDecoration(
                      color: shimmer,
                      borderRadius: BorderRadius.circular(AppRadius.md),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Container(
                          width: 96,
                          height: 18,
                          decoration: BoxDecoration(
                            color: shimmer,
                            borderRadius: BorderRadius.circular(6),
                          ),
                        ),
                        const SizedBox(height: 8),
                        Container(
                          width: 140,
                          height: 14,
                          decoration: BoxDecoration(
                            color: shimmer,
                            borderRadius: BorderRadius.circular(6),
                          ),
                        ),
                        const SizedBox(height: 8),
                        Container(
                          width: 110,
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
            const SizedBox(height: 10),
          ],
        ],
      ),
    );
  }
}

class _AtlasStateView extends StatelessWidget {
  final IconData icon;
  final String title;
  final String subtitle;
  final String actionLabel;
  final VoidCallback onAction;

  const _AtlasStateView({
    super.key,
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.actionLabel,
    required this.onAction,
  });

  @override
  Widget build(BuildContext context) {
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(AppSpacing.lg),
        child: _AtlasStateCard(
          icon: icon,
          title: title,
          subtitle: subtitle,
          actionLabel: actionLabel,
          onAction: onAction,
        ),
      ),
    );
  }
}

class _AtlasStateCard extends StatelessWidget {
  final IconData icon;
  final String title;
  final String subtitle;
  final String actionLabel;
  final VoidCallback onAction;

  const _AtlasStateCard({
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
    return AppCardSurface(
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
              color: appContentSecondaryColor(context, tokens.textSecondary),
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
    );
  }
}
