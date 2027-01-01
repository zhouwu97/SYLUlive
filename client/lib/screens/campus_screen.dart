import 'package:flutter/foundation.dart' show kIsWeb;
import '../platform/app_platform.dart';
import '../features/dorm_devices/dorm_devices_screen.dart';
import '../features/agent/agent_entry.dart';
import '../widgets/app_page_background.dart';
import '../features/theme_pack/theme_hero_layer.dart';
import '../features/campus_cats/campus_cats_screen.dart';
import '../theme/app_palette.dart';
import '../theme/app_theme_tokens.dart';
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../widgets/responsive_content.dart';
import '../app_bootstrap.dart';
import '../models/campus_article.dart';
import '../models/exam_schedule.dart';
import '../services/app_resume_coordinator.dart';
import '../services/campus_article_service.dart';
import '../services/exam_schedule_repository.dart';
import '../providers/course_schedule_provider.dart';
import '../providers/edu_provider.dart';
import '../providers/theme_provider.dart';
import '../theme/app_theme_style.dart';
import '../widgets/home_tab_reveal.dart';
import '../utils/app_feedback.dart';
import '../utils/campus_today.dart';
import '../utils/app_navigation.dart';
import '../utils/app_navigator.dart';

import '../widgets/campus/campus_header.dart';
import '../widgets/campus/campus_service_grid.dart';
import '../widgets/campus/campus_news_list.dart';
import '../widgets/campus/campus_today_card.dart';
import '../widgets/glass_capsule.dart';
import '../widgets/state_placeholder.dart';

import 'campus_article_detail_screen.dart';
import 'campus_article_list_screen.dart';
import 'campus_calendar_screen.dart';
import 'campus_map_tab_page.dart';
import 'scan_screen.dart';
import 'competition_center_screen.dart';
import 'edu_screen.dart';
import 'exam_schedule_screen.dart';
import 'canteen_screen.dart';
import 'campus_ranking_screen.dart';
import 'team/team_recruitment_center_screen.dart';
import 'toolbox_screen.dart';
import '../widgets/app_card.dart';
import 'package:shenliyuan/widgets/motion/loading_motion.dart';
import 'package:shenliyuan/widgets/motion/app_refresh_indicator.dart';
import 'package:shenliyuan/theme/app_icons.dart';

class CampusScreen extends StatefulWidget {
  /// 可选依赖仅用于测试；生产环境继续复用全局 Dio 与鉴权头。
  final CampusArticleService? articleService;

  /// 可选时钟注入仅用于测试；生产环境使用真实时间。
  final DateTime Function()? nowProvider;

  const CampusScreen({
    super.key,
    this.articleService,
    this.nowProvider,
  });

  @override
  State<CampusScreen> createState() => _CampusScreenState();
}

class _CampusScreenState extends State<CampusScreen>
    with AutomaticKeepAliveClientMixin, WidgetsBindingObserver {
  @override
  bool get wantKeepAlive => true;

  late CampusArticleService _articleService;

  // 最新文章
  CampusArticleSummary? _latestArticle;
  String? _latestError;
  bool _latestLoaded = false;

  // 今日卡片（UX-5）
  List<CampusTodayEntry> _todayEntries = [];
  bool _hasSchedule = true;
  List<CourseBlock> _cachedTodayCourses = const [];
  List<ExamModel> _cachedTodayExams = const [];
  Timer? _todayTimer;

  // 最近文章列表
  List<CampusArticleSummary> _recentArticles = [];
  String? _recentError;
  bool _recentLoaded = false;

  Future<void>? _loadFuture;
  int _loadGeneration = 0;
  VoidCallback? _unregisterResumeRefresh;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    final dio = getSharedDio();
    _articleService = widget.articleService ?? CampusArticleService(dio);
    _unregisterResumeRefresh =
        AppResumeCoordinator.instance.registerVisibleRefresh(
      () => _loadAll(force: true),
      isVisible: () => currentHomeTabIndex.value == 3,
    );
    _loadAll();
    _startTodayTimer();
  }

  @override
  void dispose() {
    _unregisterResumeRefresh?.call();
    WidgetsBinding.instance.removeObserver(this);
    _todayTimer?.cancel();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _startTodayTimer();
      _recomputeTodayItems();
    } else if (state == AppLifecycleState.inactive ||
        state == AppLifecycleState.paused ||
        state == AppLifecycleState.detached) {
      _todayTimer?.cancel();
      _todayTimer = null;
    }
  }

  void _startTodayTimer() {
    if (_todayTimer != null) return;
    _todayTimer = Timer.periodic(
      const Duration(minutes: 1),
      (_) => _recomputeTodayItems(),
    );
  }

  Future<void> _loadAll({bool force = false}) async {
    if (force) {
      _loadFuture = null;
      _cachedTodayCourses = const [];
      _cachedTodayExams = const [];
    }
    if (_loadFuture != null) return _loadFuture!;
    final generation = ++_loadGeneration;
    _loadFuture = Future.wait([
      _loadLatest(generation),
      _loadRecent(generation),
      _loadTodayItems(generation),
    ]).whenComplete(() {
      if (_loadGeneration == generation) {
        _loadFuture = null;
      }
    });
    return _loadFuture!;
  }

  Future<void> _loadLatest(int generation) async {
    try {
      final article = await _articleService.getLatestArticle();
      if (mounted && _loadGeneration == generation) {
        setState(() {
          _latestArticle = article;
          _latestError = null;
          _latestLoaded = true;
        });
      }
    } on CampusArticleServiceException catch (e) {
      _handleLoadError(e.message, generation, isLatest: true);
    } catch (e) {
      _handleLoadError('加载失败', generation, isLatest: true);
    }
  }

  Future<void> _loadRecent(int generation) async {
    try {
      // 并行请求：通用最新列表 + 比赛通知最新，保证比赛通知有曝光位
      final results = await Future.wait([
        _articleService.getArticles(page: 1, pageSize: 6),
        _articleService.getArticles(
          page: 1,
          pageSize: 1,
          categorySlug: 'competition',
        ),
      ]);

      final normalPage = results[0];
      final competitionPage = results[1];

      // 合并去重：如果比赛通知不在通用列表中，强制插入
      final normalIds = normalPage.items.map((a) => a.id).toSet();
      final missingCompetitions = competitionPage.items
          .where((a) => !normalIds.contains(a.id))
          .toList();

      final merged = <CampusArticleSummary>[
        ...normalPage.items,
        ...missingCompetitions,
      ];

      // 按发布日期排序
      merged.sort((a, b) => b.publishDate.compareTo(a.publishDate));

      if (mounted && _loadGeneration == generation) {
        setState(() {
          _recentArticles = merged;
          _recentError = null;
          _recentLoaded = true;
        });
      }
    } on CampusArticleServiceException catch (e) {
      _handleLoadError(e.message, generation, isLatest: false);
    } catch (e) {
      _handleLoadError('加载失败', generation, isLatest: false);
    }
  }

  void _handleLoadError(String message, int generation,
      {required bool isLatest}) {
    if (!mounted || _loadGeneration != generation) return;

    final hasOldData =
        isLatest ? _latestArticle != null : _recentArticles.isNotEmpty;
    if (hasOldData) {
      AppFeedback.error(
        '${isLatest ? '头条' : '资讯'}刷新失败: $message',
        context: context,
      );
    } else {
      setState(() {
        if (isLatest) {
          _latestError = message;
          _latestLoaded = true;
        } else {
          _recentError = message;
          _recentLoaded = true;
        }
      });
    }
  }

  // ── 今日卡片（UX-5）───────────────────────────────────────────────
  // 数据只来自已有 Provider / 本地缓存 / 已加载 Snapshot，禁止在 build 中
  // 发起网络请求；计时器只重算已缓存数据，不会在后台触发网络请求。
  DateTime _currentTime() => widget.nowProvider?.call() ?? DateTime.now();

  Future<void> _loadTodayItems(int generation) async {
    CourseScheduleProvider? schedule;
    try {
      schedule = context.read<CourseScheduleProvider>();
    } catch (_) {
      // 宿主未挂载课表 Provider 时，课程项独立降级隐藏。
    }

    if (schedule != null) {
      try {
        if (schedule.semesterStart == null) {
          await schedule.loadSemesterStart();
        }
        if (schedule.courses.isEmpty) {
          await schedule.loadCachedCoursesIfAvailable();
        }
        _hasSchedule = schedule.courses.isNotEmpty;
        final week = schedule.getAcademicWeek(_currentTime());
        _cachedTodayCourses = week == null
            ? const []
            : schedule.courses
                .where((course) => schedule!.isCourseActive(course, week))
                .toList(growable: false);
      } catch (_) {
        _cachedTodayCourses = const [];
      }
    } else {
      _cachedTodayCourses = const [];
    }

    try {
      _cachedTodayExams =
          (await ExamScheduleRepository().load()).toList(growable: false);
    } catch (_) {
      _cachedTodayExams = const [];
    }

    if (mounted && _loadGeneration == generation) {
      _recomputeTodayItems(generation: generation);
    }
  }

  void _recomputeTodayItems({int? generation}) {
    if (!mounted || (generation != null && generation != _loadGeneration)) {
      return;
    }
    final entries = buildCampusTodayEntries(
      now: _currentTime(),
      courses: _cachedTodayCourses,
      exams: _cachedTodayExams,
    );
    setState(() => _todayEntries = entries);
  }

  String _currentSemesterText() {
    final now = DateTime.now();
    if (now.month >= 9) {
      return '${now.year}—${now.year + 1}学年 · 第一学期';
    }
    return '${now.year - 1}—${now.year}学年 · 第二学期';
  }

  Future<void> _openPage(Widget page) async {
    await Navigator.of(
      context,
    ).push(MaterialPageRoute<void>(builder: (_) => page));
  }

  void _openArticleDetail(CampusArticleSummary article) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => CampusArticleDetailScreen(summary: article),
      ),
    );
  }

  /// 用于显示的"最新文章"——优先取 _latestArticle；
  /// 如果最新加载失败但列表成功，用列表第一条。
  CampusArticleSummary? get _displayLatest {
    if (_latestArticle != null) return _latestArticle;
    if (_latestError != null && _recentArticles.isNotEmpty) {
      return _recentArticles.first;
    }
    return null;
  }

  /// 用于显示的最近列表——排除最新文章的 id，避免重复。
  List<CampusArticleSummary> get _displayRecent {
    final latest = _displayLatest;
    if (latest == null) return _recentArticles;
    return _recentArticles.where((a) => a.id != latest.id).take(5).toList();
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    return Scaffold(
      // 壁纸和沉浸页头沿用外层绘制，简洁模式使用当前主题底色。
      backgroundColor:
          context.watch<ThemeProvider?>()?.hasImmersiveHero('campus') == true
              ? Colors.transparent
              : AppPageBackground.color(
                  context, AppThemeTokens.of(context).background),
      body: ThemeHeroPane(
        slot: 'campus',
        child: ResponsiveContent.page(
          child: SafeArea(
        bottom: false,
        child: AppRefreshIndicator(
          onRefresh: () => _loadAll(force: true),
          child: CustomScrollView(
            physics: const BouncingScrollPhysics(
              parent: AlwaysScrollableScrollPhysics(),
            ),
            slivers: [
              SliverPadding(
                padding: const EdgeInsets.fromLTRB(16, 14, 16, 0),
                sliver: SliverList(
                  delegate: SliverChildListDelegate([
                    HomeTabRevealItem(
                      index: 0,
                      child: CampusHeader(
                        semester: _currentSemesterText(),
                        date: widget.nowProvider?.call(),
                        action: GlassCapsule(
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              if (AppPlatforms.current.isAndroid ||
                                  AppPlatforms.current.isIOS)
                                GlassCapsuleButton(
                                  tooltip: '扫一扫',
                                  icon: const Icon(AppIcons.scan,
                                      size: 22),
                                  onPressed: () =>
                                      ScanScreen.open(Navigator.of(context)),
                                ),
                              GlassCapsuleButton(
                                tooltip: '打开校历',
                                icon: const Icon(AppIcons.cal,
                                    size: 22),
                                onPressed: () =>
                                    _openPage(const CampusCalendarScreen()),
                              ),
                              if (!kIsWeb) AgentEntry(refresh: _loadGeneration),
                            ],
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(height: 14),
                    if (!_hasSchedule &&
                        context.watch<EduProvider?>()?.isBound == false) ...[
                      CampusScheduleHint(
                          onTap: () => _openPage(const EduScreen())),
                      const SizedBox(height: 10),
                    ],
                    if (_todayEntries.isNotEmpty) ...[
                      HomeTabRevealItem(
                        index: 1,
                        child: CampusTodayCard(
                          entries: _todayEntries,
                          now: _currentTime(),
                          onCourseTap: () =>
                              unawaited(AppNavigation.openTimetable(context)),
                          onExamTap: () =>
                              _openPage(const ExamScheduleScreen()),
                        ),
                      ),
                      const SizedBox(height: 10),
                    ],
                    // 仅保留校园服务区域的 Root Tab Reveal；服务项自身不再
                    // 叠加 stagger、透明度和位移动画。
                    HomeTabRevealItem(
                      index: 2,
                      child: CampusServiceGrid(
                        onDormDevicesTap: AppPlatforms.current.isAndroid ||
                                AppPlatforms.current.isIOS
                            ? () => _openPage(const DormDevicesScreen())
                            : null,
                        onEduTap: () => _openPage(const EduScreen()),
                        onCanteenTap: () => _openPage(const CanteenScreen()),
                        onRateTap: () => _openPage(const CampusRankingScreen()),
                        onTeamTap: () =>
                            _openPage(const TeamRecruitmentCenterScreen()),
                        onCatsTap: () =>
                            _openPage(CampusCatsScreen(dio: getSharedDio())),
                        onMapTap: () => _openPage(const CampusMapTabPage()),
                        onCalendarTap: () =>
                            _openPage(const CampusCalendarScreen()),
                        onCompetitionTap: () =>
                            _openPage(const CompetitionCenterScreen()),
                        onToolboxTap: () => _openPage(const ToolboxScreen()),
                      ),
                    ),
                    const SizedBox(height: 14),
                    CampusSectionTitle(
                      '资讯',
                      action: TextButton(
                        onPressed: () =>
                            _openPage(const CampusArticleListScreen()),
                        child: const PhotoTextGlow(
                            child:
                                Text('全部', style: TextStyle(fontSize: 15))),
                      ),
                    ),
                  ]),
                ),
              ),
              SliverPadding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 126),
                sliver: SliverToBoxAdapter(
                  child: RevealAfterLoading(
                    loading: _displayLatest == null &&
                        _displayRecent.isEmpty &&
                        (!_latestLoaded || !_recentLoaded),
                    child: _buildNews(),
                  ),
                ),
              ),
            ],
          ),
        ),
      ))),
    );
  }

  // ── 资讯 ───────────────────────────────────────────────────────

  Widget _buildNews() {
    final latest = _displayLatest;
    final articles = [if (latest != null) latest, ..._displayRecent];
    if (articles.isNotEmpty) {
      return ThemeOrnamented(
        slot: 'campusNotice',
        child: CampusNewsList(articles: articles, onTap: _openArticleDetail),
      );
    }
    if (!_latestLoaded || !_recentLoaded) return const _NewsSkeleton();
    final error = _latestError ?? _recentError;
    return StatePlaceholder(
      icon: error == null ? AppIcons.inbox : AppIcons.offline,
      title: error ?? '暂无校园资讯',
      actionLabel: error == null ? null : '点击重试',
      onAction: error == null ? null : _loadAll,
      compact: true,
    );
  }
}

/// 资讯加载时的占位行。
class _NewsSkeleton extends StatelessWidget {
  const _NewsSkeleton();

  @override
  Widget build(BuildContext context) {
    final tokens = AppThemeTokens.of(context);
    Widget line(double? width, double height) => Container(
          width: width,
          height: height,
          decoration: BoxDecoration(
            color: tokens.surfaceMuted,
            borderRadius: BorderRadius.circular(6),
          ),
        );
    return AppCardSurface(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
      decoration: BoxDecoration(
        color: tokens.card,
        borderRadius: BorderRadius.circular(AppShape.of(context).lg),
      ),
      child: SkeletonPulse(child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (var i = 0; i < 4; i++) ...[
            line(null, 16),
            const SizedBox(height: 9),
            line(130, 12),
            const SizedBox(height: 22),
          ],
        ],
      )),
    );
  }
}
