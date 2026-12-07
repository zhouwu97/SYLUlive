import 'package:shenliyuan/widgets/app_surface_transition.dart';
import 'package:shenliyuan/widgets/app_card.dart';
import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:dio/dio.dart';
import 'package:provider/provider.dart';
import '../providers/auth_provider.dart';
import '../services/publish_session_scope.dart';
import '../widgets/security_session_guard.dart';
import 'admin_reports_screen.dart';
import 'admin_candidates_screen.dart';
import 'admin_review_tasks_screen.dart';
import 'admin_canteen_review_screen.dart';
import 'admin_featured_applications_screen.dart';
import 'admin_logs_screen.dart';
import 'admin_announcements_screen.dart';
import 'admin_water_sections_screen.dart';
import 'admin_water_icon_review_screen.dart';
import 'admin_canteen_operations_screen.dart';
import 'exam_papers/admin_exam_papers_screen.dart';
import 'shuitie_screen.dart';
import 'admin_ai_metrics_screen.dart';
import 'admin_appeal_review_screen.dart';
import 'admin_teacher_governance_screen.dart';
import 'admin_security_center_screen.dart';
import '../models/security_event.dart';
import '../widgets/global_background_wrapper.dart';
import '../widgets/glass_container.dart';
import '../features/emoji/presentation/emoji_submissions_screen.dart';
import '../features/emoji/presentation/emoji_creator_screen.dart';
import '../features/theme_pack/admin_theme_review_screen.dart';

class AdminPanelScreen extends StatefulWidget {
  const AdminPanelScreen({super.key});

  @override
  State<AdminPanelScreen> createState() => _AdminPanelScreenState();
}

class _AdminPanelScreenState extends State<AdminPanelScreen> {
  bool _isLoading = true;

  // Pending counts
  int? _reportsCount;
  int? _featuredCount;
  int? _reviewTasksCount; // 教师、专业、食堂与课程评价
  int? _adminTasksCount; // Invitations + Removals
  int? _examPapersCount; // Exam paper submissions
  int? _courtReviewCount;
  int? _securityCount;
  int? _themeCount;
  bool _hasLoadError = false;
  int _loadGeneration = 0;
  PublishSessionScope? _session;
  int? _observedEpoch;
  int? _observedUserId;
  String? _observedRole;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final auth = context.watch<AuthProvider>();
    if (_observedEpoch == auth.accountSessionEpoch &&
        _observedUserId == auth.user?.id &&
        _observedRole == auth.user?.role) {
      return;
    }
    _observedEpoch = auth.accountSessionEpoch;
    _observedUserId = auth.user?.id;
    _observedRole = auth.user?.role;
    _session = auth.isLoggedIn && auth.user?.isAdmin == true
        ? PublishSessionScope(
            accountId: auth.user!.id,
            accountSessionEpoch: auth.accountSessionEpoch)
        : null;
    _loadGeneration++;
    _reportsCount = _featuredCount = _reviewTasksCount = _adminTasksCount =
        _examPapersCount = _courtReviewCount = _securityCount = _themeCount = null;
    _hasLoadError = false;
    _isLoading = _session != null;
    final session = _session;
    if (session != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (_owns(session)) _loadCounts();
      });
    }
  }

  bool _owns(PublishSessionScope session) =>
      mounted &&
      SecuritySessionGuard.owns(context.read<AuthProvider>(), session,
          requireAdmin: true);

  Future<void> _loadCounts() async {
    final session = _session;
    if (session == null || !_owns(session)) return;
    final generation = ++_loadGeneration;
    setState(() => _isLoading = true);

    final dio = context.read<AuthProvider>().dio;

    Future<Response<dynamic>?> safeGet(String path,
        {Map<String, dynamic>? queryParameters}) async {
      try {
        return await dio
            .get(path,
                queryParameters: queryParameters,
                options: Options(extra: session.requestExtra))
            // 弱网下 Dio 自身还会重试，外层上限要留出重试时间，否则晚到的成功结果会被当成失败。
            .timeout(const Duration(seconds: 20));
      } catch (error) {
        debugPrint('[AdminPanel] pending count request failed: $path $error');
        return null;
      }
    }

    int? getCount(Response<dynamic>? response) {
      if (response == null) return null;
      final data = response.data;
      if (data is List) return data.length;
      if (data is Map) {
        final count = data['count'];
        if (count is num) return count.toInt();
        final items = data['items'];
        if (items is List) return items.length;
      }
      return null;
    }

    int? sumCounts(List<Response<dynamic>?> responses) {
      var total = 0;
      for (final response in responses) {
        final count = getCount(response);
        if (count == null) return null;
        total += count;
      }
      return total;
    }

    int? getSecurityCount(Response<dynamic>? response) {
      if (response == null || response.data is! Map) return null;
      // 走 SecurityOverview 的口径：有 actionable_high_count 就用它，旧后端才回退。
      // 手写读 active_high_count 会把已处置的审计流水（security_blocked_request 等）
      // 也算成待办，于是首页显示「安全事件 12」而安全中心里待处置是 0。
      return SecurityOverview.fromJson(
              Map<String, dynamic>.from(response.data as Map))
          .pendingHighCount;
    }

    var anyFailed = false;
    // 每组到了就先显示，不等最慢的那个请求。
    Future<void> load(List<Future<Response<dynamic>?>> requests,
        void Function(List<Response<dynamic>?> responses) apply) async {
      final responses = await Future.wait(requests);
      if (!_owns(session) || generation != _loadGeneration) return;
      if (responses.any((response) => response == null)) anyFailed = true;
      setState(() => apply(responses));
    }

    await Future.wait([
      load([safeGet('/reports', queryParameters: {'status': 'pending'})],
          (r) => _reportsCount = getCount(r[0])),
      load([safeGet('/admin/featured-applications')],
          (r) => _featuredCount = getCount(r[0])),
      load([
        safeGet('/teachers/pending'),
        safeGet('/majors/pending'),
        safeGet('/canteens/pending'),
        safeGet('/admin/course-evaluations/pending',
            queryParameters: {'limit': 50}),
      ], (r) => _reviewTasksCount = sumCounts(r)),
      load([
        safeGet('/admin/invitations/pending'),
        safeGet('/admin/removals/pending'),
      ], (r) => _adminTasksCount = sumCounts(r)),
      load([safeGet('/admin/exam-papers/pending-count')],
          (r) => _examPapersCount = getCount(r[0])),
      load([safeGet('/admin/appeals/review')],
          (r) => _courtReviewCount = getCount(r[0])),
      load([
        safeGet('/admin/security/overview', queryParameters: {'range': '24h'})
      ], (r) => _securityCount = getSecurityCount(r[0])),
      load([safeGet('/admin/themes', queryParameters: {'status': 'pending'})],
          (r) => _themeCount = getCount(r[0])),
    ]);

    if (!_owns(session) || generation != _loadGeneration) return;
    setState(() {
      _hasLoadError = anyFailed;
      _isLoading = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    if (_session == null) {
      return Scaffold(
          appBar: AppBar(title: const Text('管理员面板')),
          body: const Center(child: AppContentSurface.reading(child: Text('需要管理员权限，请返回'))));
    }
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final bottomSafe = MediaQuery.of(context).padding.bottom;

    return AnnotatedRegion<SystemUiOverlayStyle>(
        value: (isDark ? SystemUiOverlayStyle.light : SystemUiOverlayStyle.dark)
            .copyWith(
          statusBarColor: Colors.transparent,
          systemNavigationBarColor: Colors.transparent,
        ),
        child: Scaffold(
          backgroundColor: Colors.transparent,
          extendBodyBehindAppBar: true,
          appBar: AppBar(
            title: const Text('管理员面板'),
            backgroundColor: Colors.transparent,
            elevation: 0,
            actions: [
              IconButton(
                tooltip: 'AI 运营指标',
                icon: const Icon(Icons.insights_outlined),
                onPressed: () => Navigator.push(
                  context,
                  MaterialPageRoute(
                    builder: (_) => const AdminAIMetricsScreen(),
                  ),
                ),
              ),
            ],
            systemOverlayStyle: (isDark
                    ? SystemUiOverlayStyle.light
                    : SystemUiOverlayStyle.dark)
                .copyWith(
              statusBarColor: Colors.transparent,
              systemNavigationBarColor: Colors.transparent,
            ),
          ),
          body: Stack(
            children: [
              const Positioned.fill(child: CustomBackgroundLayer()),
              SafeArea(
                child: ListView(
                  physics: const BouncingScrollPhysics(),
                  padding: EdgeInsets.fromLTRB(16, 8, 16, bottomSafe + 24),
                  children: [
                    _buildPendingSection(isDark),
                    const SizedBox(height: 18),
                    _AdminSectionGroup(
                      title: '社区治理',
                      isDark: isDark,
                      children: [
                        _AdminActionPill(
                          icon: Icons.balance_outlined,
                          iconColor: Colors.blueGrey,
                          title: '历史申诉复核',
                          subtitle: '收尾退役前未结案的历史申诉',
                          isDark: isDark,
                          onTap: () => Navigator.push(
                                  context,
                                  MaterialPageRoute(
                                      builder: (_) =>
                                          const AdminAppealReviewScreen()))
                              .then((_) => _loadCounts()),
                        ),
                        _AdminActionPill(
                          icon: Icons.restaurant_outlined,
                          iconColor: Colors.green,
                          title: '食堂管理',
                          subtitle: '商家资料、展示标签、菜品与投稿审核',
                          isDark: isDark,
                          onTap: () => Navigator.push(
                            context,
                            MaterialPageRoute(
                                builder: (_) =>
                                    const AdminCanteenOperationsScreen()),
                          ).then((_) => _loadCounts()),
                        ),
                        _AdminActionPill(
                          icon: Icons.gavel,
                          iconColor: Colors.orange,
                          title: '举报处理',
                          subtitle: '内容投诉与违规处理',
                          isDark: isDark,
                          onTap: () => Navigator.push(
                                  context,
                                  MaterialPageRoute(
                                      builder: (_) =>
                                          const AdminReportsScreen()))
                              .then((_) => _loadCounts()),
                        ),
                        _AdminActionPill(
                          icon: Icons.forum_outlined,
                          iconColor: Colors.blue,
                          title: '水帖版块',
                          subtitle: '版主、标签、禁言与日志',
                          isDark: isDark,
                          onTap: () => Navigator.push(
                                  context,
                                  MaterialPageRoute(
                                      builder: (_) =>
                                          const AdminWaterSectionsScreen()))
                              .then((_) => _loadCounts()),
                        ),
                        _AdminActionPill(
                          icon: Icons.star_border,
                          iconColor: Colors.amber,
                          title: '精华申请',
                          subtitle: '内容推荐与审核',
                          isDark: isDark,
                          onTap: () => Navigator.push(
                                  context,
                                  MaterialPageRoute(
                                      builder: (_) =>
                                          const AdminFeaturedApplicationsScreen()))
                              .then((_) => _loadCounts()),
                        ),
                        _AdminActionPill(
                          icon: Icons.image_search,
                          iconColor: Colors.deepPurple,
                          title: '版块图标审核',
                          subtitle: '版主上传图标审核',
                          isDark: isDark,
                          onTap: () => Navigator.push(
                                  context,
                                  MaterialPageRoute(
                                      builder: (_) =>
                                          const AdminWaterIconReviewScreen()))
                              .then((_) => _loadCounts()),
                        ),
                        _AdminActionPill(
                          icon: Icons.history,
                          iconColor: Colors.teal,
                          title: '操作日志',
                          subtitle: '管理员处理记录',
                          isDark: isDark,
                          onTap: () => Navigator.push(
                                  context,
                                  MaterialPageRoute(
                                      builder: (_) => const AdminLogsScreen()))
                              .then((_) => _loadCounts()),
                        ),
                      ],
                    ),
                    _AdminSectionGroup(
                      title: '审核待办',
                      isDark: isDark,
                      children: [
                        _AdminActionPill(
                          icon: Icons.palette_outlined,
                          iconColor: Theme.of(context).colorScheme.primary,
                          title: '主题审核',
                          subtitle: _isLoading && _themeCount == null
                              ? '正在加载主题待办'
                              : _themeCount == null
                                  ? '主题待办加载失败，请刷新重试'
                                  : _themeCount! > 0
                                      ? '$_themeCount 个主题待审核'
                                      : '待审主题跨页试用、审核与下架管理',
                          isDark: isDark,
                          onTap: () => Navigator.push(
                            context,
                            MaterialPageRoute(
                              builder: (_) => const AdminThemeReviewScreen(),
                            ),
                          ).then((_) => _loadCounts()),
                        ),
                        _AdminActionPill(
                          icon: Icons.emoji_emotions_outlined,
                          iconColor: Theme.of(context).colorScheme.primary,
                          title: '表情包审核',
                          subtitle: '投稿预览、审核与已上架表情管理',
                          isDark: isDark,
                          onTap: () => Navigator.push(
                              context,
                              MaterialPageRoute(
                                  builder: (_) => const EmojiSubmissionsScreen(
                                      admin: true))).then((_) => _loadCounts()),
                        ),
                        _AdminActionPill(
                          icon: Icons.verified_user_outlined,
                          iconColor: Theme.of(context).colorScheme.primary,
                          title: '表情创作者审核',
                          subtitle: '申请开通、驳回与暂停创作权限',
                          isDark: isDark,
                          onTap: () => Navigator.push(
                                  context,
                                  MaterialPageRoute(
                                      builder: (_) =>
                                          const EmojiCreatorReviewScreen()))
                              .then((_) => _loadCounts()),
                        ),
                        _AdminActionPill(
                          icon: Icons.person_search,
                          iconColor: Colors.indigo,
                          title: '教师审核',
                          subtitle: '教师词条提交审核',
                          isDark: isDark,
                          onTap: () => Navigator.push(
                                  context,
                                  MaterialPageRoute(
                                      builder: (_) =>
                                          const AdminReviewTasksScreen()))
                              .then((_) => _loadCounts()),
                        ),
                        _AdminActionPill(
                          icon: Icons.auto_fix_high_outlined,
                          iconColor: Colors.teal,
                          title: '教师与课程治理',
                          subtitle: '查重候选、别名管理与实体合并',
                          isDark: isDark,
                          onTap: () => Navigator.push(
                                  context,
                                  MaterialPageRoute(
                                      builder: (_) =>
                                          const AdminTeacherGovernanceScreen()))
                              .then((_) => _loadCounts()),
                        ),
                        _AdminActionPill(
                          icon: Icons.library_books_outlined,
                          iconColor: Colors.deepOrange,
                          title: '试卷审核',
                          subtitle: '待审核与已发布试卷管理',
                          isDark: isDark,
                          onTap: () => Navigator.push(
                                  context,
                                  MaterialPageRoute(
                                      builder: (_) =>
                                          const AdminExamPapersScreen()))
                              .then((_) => _loadCounts()),
                        ),
                        _AdminActionPill(
                          icon: Icons.school_outlined,
                          iconColor: Colors.pink,
                          title: '专业审核',
                          subtitle: '专业信息提交审核',
                          isDark: isDark,
                          onTap: () => Navigator.push(
                                  context,
                                  MaterialPageRoute(
                                      builder: (_) =>
                                          const AdminReviewTasksScreen()))
                              .then((_) => _loadCounts()),
                        ),
                        _AdminActionPill(
                          icon: Icons.storefront_outlined,
                          iconColor: Colors.teal,
                          title: '食堂审核',
                          subtitle: '待审核商家提交',
                          isDark: isDark,
                          onTap: () => Navigator.push(
                                  context,
                                  MaterialPageRoute(
                                      builder: (_) =>
                                          const AdminCanteenReviewScreen()))
                              .then((_) => _loadCounts()),
                        ),
                      ],
                    ),
                    _AdminSectionGroup(
                      title: '管理员协作',
                      isDark: isDark,
                      children: [
                        _AdminActionPill(
                          icon: Icons.group_add_outlined,
                          iconColor: Colors.purple,
                          title: '管理员候选',
                          subtitle: '搜索并邀请普通用户',
                          isDark: isDark,
                          onTap: () => Navigator.push(
                                  context,
                                  MaterialPageRoute(
                                      builder: (_) =>
                                          const AdminCandidatesScreen()))
                              .then((_) => _loadCounts()),
                        ),
                        _AdminActionPill(
                          icon: Icons.how_to_reg,
                          iconColor: Colors.green,
                          title: '邀请 / 罢免',
                          subtitle: '管理员协作待办',
                          isDark: isDark,
                          onTap: () => Navigator.push(
                                  context,
                                  MaterialPageRoute(
                                      builder: (_) =>
                                          const AdminReviewTasksScreen()))
                              .then((_) => _loadCounts()),
                        ),
                      ],
                    ),
                    _AdminSectionGroup(
                      title: '系统运营',
                      isDark: isDark,
                      children: [
                        _AdminActionPill(
                          icon: Icons.shield_outlined,
                          iconColor: Colors.deepOrange,
                          title: '安全中心',
                          subtitle: '验证码、登录、刷屏与会话攻击',
                          isDark: isDark,
                          onTap: () => Navigator.push(
                            context,
                            MaterialPageRoute(
                                builder: (_) =>
                                    const AdminSecurityCenterScreen()),
                          ).then((_) => _loadCounts()),
                        ),
                        _AdminActionPill(
                          icon: Icons.campaign_outlined,
                          iconColor: Colors.redAccent,
                          title: '公告管理',
                          subtitle: '系统公告与通知',
                          isDark: isDark,
                          onTap: () => Navigator.push(
                                  context,
                                  MaterialPageRoute(
                                      builder: (_) =>
                                          const AdminAnnouncementsScreen()))
                              .then((_) => _loadCounts()),
                        ),
                        _AdminActionPill(
                          icon: Icons.card_giftcard,
                          iconColor: Colors.orange,
                          title: '签到弹窗预览',
                          subtitle: '预览用户签到成功的展示效果',
                          isDark: isDark,
                          onTap: () {
                            HapticFeedback.lightImpact();
                            showGeneralDialog(
                              context: context,
                              barrierDismissible: false,
                              barrierLabel: '签到成功',
                              barrierColor:
                                  Colors.black.withValues(alpha: 0.42),
                              transitionDuration:
                                  const Duration(milliseconds: 220),
                              pageBuilder: (_, __, ___) {
                                return const CheckInSuccessDialog(
                                  streakDays: 49,
                                  earnedExp: 15,
                                );
                              },
                              transitionBuilder: (_, animation, __, child) {
                                final curved = CurvedAnimation(
                                  parent: animation,
                                  curve: Curves.easeOutBack,
                                  reverseCurve: Curves.easeIn,
                                );

                                return AppSurfaceFadeTransition(
                                  opacity: animation,
                                  child: ScaleTransition(
                                    scale: Tween<double>(
                                      begin: 0.92,
                                      end: 1,
                                    ).animate(curved),
                                    child: child,
                                  ),
                                );
                              },
                            );
                          },
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
        ));
  }

  Widget _buildPendingSection(bool isDark) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(left: 4, bottom: 8, top: 4),
          child: Text(
            '待处理',
            style: TextStyle(
              fontSize: 15,
              fontWeight: FontWeight.bold,
              color: isDark ? Colors.white70 : Colors.black87,
            ),
          ),
        ),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            _AdminMetricPill(
              title: '举报',
              count: _reportsCount,
              isLoading: _isLoading,
              isDark: isDark,
              onTap: () => Navigator.push(
                      context,
                      MaterialPageRoute(
                          builder: (_) => const AdminReportsScreen()))
                  .then((_) => _loadCounts()),
            ),
            _AdminMetricPill(
              title: '精华',
              count: _featuredCount,
              isLoading: _isLoading,
              isDark: isDark,
              onTap: () => Navigator.push(
                      context,
                      MaterialPageRoute(
                          builder: (_) =>
                              const AdminFeaturedApplicationsScreen()))
                  .then((_) => _loadCounts()),
            ),
            _AdminMetricPill(
              title: '审核',
              count: _reviewTasksCount,
              isLoading: _isLoading,
              isDark: isDark,
              onTap: () => Navigator.push(
                      context,
                      MaterialPageRoute(
                          builder: (_) => const AdminReviewTasksScreen()))
                  .then((_) => _loadCounts()),
            ),
            _AdminMetricPill(
              title: '试卷',
              count: _examPapersCount,
              isLoading: _isLoading,
              isDark: isDark,
              onTap: () => Navigator.push(
                      context,
                      MaterialPageRoute(
                          builder: (_) => const AdminExamPapersScreen()))
                  .then((_) => _loadCounts()),
            ),
            _AdminMetricPill(
              title: '管理员待办',
              count: _adminTasksCount,
              isLoading: _isLoading,
              isDark: isDark,
              onTap: () => Navigator.push(
                      context,
                      MaterialPageRoute(
                          builder: (_) => const AdminReviewTasksScreen()))
                  .then((_) => _loadCounts()),
            ),
            _AdminMetricPill(
              title: '历史申诉',
              count: _courtReviewCount,
              isLoading: _isLoading,
              isDark: isDark,
              onTap: () => Navigator.push(
                      context,
                      MaterialPageRoute(
                          builder: (_) => const AdminAppealReviewScreen()))
                  .then((_) => _loadCounts()),
            ),
            _AdminMetricPill(
              title: '高危待处理',
              count: _securityCount,
              isLoading: _isLoading,
              isDark: isDark,
              onTap: () => Navigator.push(
                      context,
                      MaterialPageRoute(
                          builder: (_) => const AdminSecurityCenterScreen()))
                  .then((_) => _loadCounts()),
            ),
          ],
        ),
        if (_hasLoadError)
          Padding(
            padding: const EdgeInsets.only(top: 8, left: 4),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    '部分待处理数据暂不可用，数字不会以 0 代替。',
                    style: TextStyle(
                      fontSize: 12,
                      color: isDark ? Colors.orange[200] : Colors.orange[800],
                    ),
                  ),
                ),
                TextButton(
                  onPressed: _loadCounts,
                  child: const Text('重试'),
                ),
              ],
            ),
          ),
      ],
    );
  }
}

class _AdminSectionGroup extends StatelessWidget {
  final String title;
  final bool isDark;
  final List<Widget> children;

  const _AdminSectionGroup({
    required this.title,
    required this.isDark,
    required this.children,
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(left: 4, top: 18, bottom: 8),
          child: Text(
            title,
            style: TextStyle(
              fontSize: 15,
              fontWeight: FontWeight.bold,
              color: isDark ? Colors.white70 : Colors.black87,
            ),
          ),
        ),
        ListView.separated(
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          padding: EdgeInsets.zero,
          itemCount: children.length,
          separatorBuilder: (context, index) => const SizedBox(height: 8),
          itemBuilder: (context, index) => children[index],
        ),
      ],
    );
  }
}

class _AdminActionPill extends StatefulWidget {
  final IconData icon;
  final Color iconColor;
  final String title;
  final String subtitle;
  final bool isDark;
  final VoidCallback onTap;

  const _AdminActionPill({
    required this.icon,
    required this.iconColor,
    required this.title,
    required this.subtitle,
    required this.isDark,
    required this.onTap,
  });

  @override
  State<_AdminActionPill> createState() => _AdminActionPillState();
}

class _AdminActionPillState extends State<_AdminActionPill> {
  bool _navigationPending = false;

  void _handleTap() {
    if (_navigationPending) return;
    setState(() => _navigationPending = true);
    widget.onTap();
    unawaited(Future<void>.delayed(const Duration(milliseconds: 450), () {
      if (mounted) setState(() => _navigationPending = false);
    }));
  }

  @override
  Widget build(BuildContext context) {
    return GlassContainer(
      onTap: _navigationPending ? null : _handleTap,
      height: 60,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      borderRadius: 20,
      child: Row(children: [
        Container(
            width: 38,
            height: 38,
            decoration: BoxDecoration(
                color: widget.iconColor.withValues(alpha: 0.12),
                shape: BoxShape.circle),
            child: Icon(widget.icon, color: widget.iconColor, size: 20)),
        const SizedBox(width: 12),
        Expanded(
            child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
              Text(widget.title,
                  style: TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
                      color: widget.isDark ? Colors.white : Colors.black87,
                      height: 1.1)),
              const SizedBox(height: 2),
              Text(widget.subtitle,
                  style: TextStyle(
                      fontSize: 11,
                      color: widget.isDark ? Colors.white54 : Colors.grey[600],
                      height: 1.1))
            ])),
        Icon(Icons.chevron_right,
            size: 20, color: widget.isDark ? Colors.white30 : Colors.grey[400])
      ]),
    );
  }
}

class _AdminMetricPill extends StatelessWidget {
  final String title;
  final int? count;
  final bool isLoading;
  final bool isDark;
  final VoidCallback onTap;

  const _AdminMetricPill({
    required this.title,
    required this.count,
    required this.isLoading,
    required this.isDark,
    required this.onTap,
  });

  /// 加载失败时 count 为 null，用 '!' 警告标识区分 spinner 和成功数字。
  bool get _hasFailed => !isLoading && count == null;

  @override
  Widget build(BuildContext context) {
    return GlassContainer(
      onTap: onTap,
      height: 36,
      padding: const EdgeInsets.symmetric(horizontal: 14),
      borderRadius: 18,
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        Text(title,
            style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w500,
                color: isDark ? Colors.white70 : Colors.black87)),
        const SizedBox(width: 6),
        Container(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
            decoration: BoxDecoration(
                color: _hasFailed
                    ? (isDark
                        ? Colors.orange.withValues(alpha: 0.3)
                        : Colors.orange[100])
                    : (isDark ? Colors.white24 : Colors.grey[200]),
                borderRadius: BorderRadius.circular(10)),
            // 数字已到就先显示，其余请求还在加载也不再转圈。
            child: isLoading && count == null
                ? const SizedBox(
                    width: 10,
                    height: 10,
                    child: CircularProgressIndicator(strokeWidth: 1.5))
                : Text(count?.toString() ?? '!',
                    style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.bold,
                        color: _hasFailed
                            ? (isDark ? Colors.orange[200] : Colors.orange[800])
                            : (isDark ? Colors.white : Colors.black54))))
      ]),
    );
  }
}
