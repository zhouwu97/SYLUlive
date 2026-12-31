import 'package:shenliyuan/widgets/app_bottom_sheet.dart';
import '../widgets/app_page_background.dart';
import '../features/theme_pack/theme_presentation.dart';
import '../features/theme_pack/theme_hero_layer.dart';
import '../features/theme_pack/theme_workshop_screen.dart';
import '../theme/app_palette.dart';
import '../theme/app_theme_tokens.dart';
import 'package:shenliyuan/widgets/app_dialog.dart';
import 'dart:async';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import '../theme/app_icon_tints.dart';
import '../theme/app_theme_style.dart';
import '../widgets/app_card.dart';
import 'package:flutter/services.dart' show SystemUiOverlayStyle;
import 'package:provider/provider.dart';

import '../widgets/responsive_content.dart';
import '../widgets/profile_detail_layout.dart';
import '../models/startup_destination.dart';
import '../services/app_resume_coordinator.dart';
import '../services/root_page_state_service.dart';
import '../services/course_evaluation_service.dart';
import '../utils/app_navigator.dart';

import '../providers/auth_provider.dart';
import '../providers/canteen_provider.dart';
import '../providers/theme_provider.dart';
import '../providers/edu_provider.dart';
import '../providers/message_provider.dart';
import '../utils/app_feedback.dart';
import '../widgets/glass_capsule.dart';
import '../widgets/glass_container.dart';
import '../widgets/settings/settings_tile.dart';
import '../widgets/cached_avatar.dart';
import 'image_viewer_screen.dart';
import '../config/api_constants.dart';
import '../config/private_chat_policy.dart';
import 'edu_screen.dart';
import 'profile/avatar_options.dart';

import 'my_content_screen.dart';
import 'chat_list_screen.dart';
import 'admin_panel_screen.dart';
import 'super_admin_screen.dart';
import 'admin_members_screen.dart';

import 'notifications_screen.dart';
import 'likes_received_screen.dart';
import 'settings_screen.dart';
import 'settings/appearance_settings_screen.dart';
import 'feedback/feedback_center_screen.dart';
import 'check_in_calendar_screen.dart';
import 'admin/admin_feedback_screen.dart';
import 'user_home_screen.dart';
import 'social_list_screen.dart';
import 'browsing_history_screen.dart';
import 'package:shenliyuan/widgets/motion/image_viewer_route.dart';
import '../widgets/app_art_icon.dart';

class ProfileScreen extends StatefulWidget {
  final bool isActive;

  const ProfileScreen({super.key, this.isActive = true});

  @override
  State<ProfileScreen> createState() => _ProfileScreenState();
}

class _ProfileScreenState extends State<ProfileScreen> {
  final _navigationKey = GlobalKey<ProfileDetailLayoutState>();
  int _unreadReplyCount = 0;
  int _unreadMessageCount = 0;
  int _feedbackUnreadCount = 0;
  int _unreadCountRequest = 0;
  StartupDestinationMode _startupDestination = StartupDestinationMode.home;
  int? _postCount;
  int _contentCountRequest = 0;
  Future<Map<String, int>>? _adminOverviewFuture;
  Future<Response<dynamic>>? _invitationsFuture;
  int? _loadedAccountSessionEpoch;
  VoidCallback? _unregisterResumeRefresh;

  @override
  void initState() {
    super.initState();
    currentHomeTabIndex.addListener(_handleHomeTabVisibilityChanged);
    _unregisterResumeRefresh =
        AppResumeCoordinator.instance.registerVisibleRefresh(
      _refreshAfterResume,
      isVisible: () => currentHomeTabIndex.value == 4,
    );
    WidgetsBinding.instance.addPostFrameCallback((_) {
      context.read<AuthProvider>().refreshUser();
      _loadUnreadCount();
      _loadPrefs();
      _fetchPostCount();
    });
  }

  @override
  void dispose() {
    currentHomeTabIndex.removeListener(_handleHomeTabVisibilityChanged);
    _unregisterResumeRefresh?.call();
    super.dispose();
  }

  @override
  void didUpdateWidget(covariant ProfileScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.isActive && !oldWidget.isActive) {
      _loadUnreadCount();
      _fetchPostCount();
      _refreshAdminOverview();
    }
  }

  void _handleHomeTabVisibilityChanged() {
    if (mounted) setState(() {});
    if (mounted && currentHomeTabIndex.value == 4) {
      _refreshAdminOverview();
    }
  }

  Future<void> _refreshAdminOverview() async {
    if (!mounted) return;
    final auth = context.read<AuthProvider>();
    final future =
        auth.user?.isAdmin == true ? _loadAdminOverview(auth, auth.user) : null;
    setState(() {
      _adminOverviewFuture = future;
    });
    await future;
  }

  Future<void> _fetchPostCount() async {
    final auth = context.read<AuthProvider>();
    if (!auth.isLoggedIn || auth.user == null) return;

    final requestEpoch = auth.accountSessionEpoch;
    final requestUserId = auth.user!.id;
    final canteens = context.read<CanteenProvider>();
    final request = ++_contentCountRequest;
    bool isCurrent() => mounted && request == _contentCountRequest &&
        auth.accountSessionEpoch == requestEpoch && auth.user?.id == requestUserId;

    try {
      final counts = await CourseEvaluationService(auth.dio).loadContentCounts(requestUserId, isCurrent: isCurrent);
      final canteenCount = await canteens.countMyCanteenReviews(isCurrent: isCurrent);
      if (!isCurrent()) return;
      if (canteenCount == null) throw StateError('食堂评价数量读取失败');
      if (isCurrent()) {
        setState(() {
          _postCount = counts.total + canteenCount;
        });
      }
    } catch (e) {
      if (isCurrent()) debugPrint('刷新我的内容数量失败: $e');
    }
  }

  void _loadPrefs() {
    final tp = context.read<ThemeProvider>();
    if (mounted) {
      setState(() {
        _startupDestination = tp.startupDestination;
      });
    }
  }

  Future<void> _loadUnreadCount() async {
    if (!mounted) return;
    final auth = context.read<AuthProvider>();
    if (!auth.isLoggedIn) return;
    final epoch = auth.accountSessionEpoch;
    final accountId = auth.user?.id;
    final request = ++_unreadCountRequest;
    bool isCurrent() => mounted && request == _unreadCountRequest &&
        auth.accountSessionEpoch == epoch && auth.user?.id == accountId;
    try {
      final repliesFuture = auth.dio.get('/user/notifications/unread_count');
      final feedbackFuture = auth.dio.get('/feedback/tickets/unread-count');
      // 私聊暂停开放期间不再请求 /messages/unread_count：该接口会返回 410，
      // 而 Future.wait 的失败会连带打断同批次的回复未读与反馈未读数。
      if (!PrivateChatPolicy.enabled) {
        final responses = await Future.wait([repliesFuture, feedbackFuture]);
        if (!isCurrent()) return;
        setState(() {
          _unreadReplyCount = responses[0].data['count'] ?? 0;
          _unreadMessageCount = 0;
          _feedbackUnreadCount = responses[1].data?['unread_count'] ?? 0;
        });
        return;
      }
      final responses = await Future.wait([
        repliesFuture,
        auth.dio.get('/messages/unread_count'),
        feedbackFuture,
      ]);
      if (!isCurrent()) return;
      final replyResp = responses[0];
      final messageResp = responses[1];
      final feedbackResp = responses[2];
      if (replyResp.statusCode == 200 && messageResp.statusCode == 200) {
        setState(() {
          _unreadReplyCount = replyResp.data['count'] ?? 0;
          _unreadMessageCount = messageResp.data['count'] ?? 0;
          _feedbackUnreadCount = feedbackResp.data?['unread_count'] ?? 0;
        });
      }
    } catch (_) {}
  }

  Future<void> _refreshAfterResume() async {
    final auth = context.read<AuthProvider>();
    if (!auth.isLoggedIn) return;
    await Future.wait<void>([
      auth.refreshUser(),
      _loadUnreadCount(),
      _fetchPostCount(),
      _refreshAdminOverview(),
    ]);
    if (mounted) _loadPrefs();
  }

  @override
  Widget build(BuildContext context) {
    final authProvider = context.watch<AuthProvider>();
    final themeProvider = context.watch<ThemeProvider>();
    final user = authProvider.user;

    if (_loadedAccountSessionEpoch != authProvider.accountSessionEpoch) {
      _loadedAccountSessionEpoch = authProvider.accountSessionEpoch;
      _contentCountRequest++;
      _postCount = null;
      _unreadReplyCount = 0;
      _unreadMessageCount = 0;
      _feedbackUnreadCount = 0;
      _adminOverviewFuture =
          user?.isAdmin == true ? _loadAdminOverview(authProvider, user) : null;
      _invitationsFuture = authProvider.isLoggedIn
          ? authProvider.dio.get('/user/invitations')
          : null;
      if (authProvider.isLoggedIn) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted ||
              context.read<AuthProvider>().accountSessionEpoch !=
                  _loadedAccountSessionEpoch) {
            return;
          }
          _fetchPostCount();
          _loadUnreadCount();
        });
      }
    }

    final isDark = Theme.of(context).brightness == Brightness.dark;
    // 照片和沉浸 hero 顶部都压着一层页面底色，状态栏图标按底色明暗取色。
    final lightBackdrop = ThemeData.estimateBrightnessForColor(
            AppThemeTokens.of(context).background) ==
        Brightness.light;
    final overlayStyle = (lightBackdrop
            ? SystemUiOverlayStyle.dark
            : SystemUiOverlayStyle.light)
        .copyWith(
      statusBarColor: Colors.transparent,
      systemNavigationBarColor: Colors.transparent,
    );

    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: overlayStyle,
      child: Scaffold(
        backgroundColor:
            context.watch<ThemeProvider?>()?.hasImmersiveHero('me') == true
                ? Colors.transparent
                : AppPageBackground.color(
                    context, AppThemeTokens.of(context).background),
        body: ProfileDetailLayout(
          key: _navigationKey,
          isActive: widget.isActive && currentHomeTabIndex.value == 4,
          navigationScope: (
            authProvider.accountSessionEpoch,
            authProvider.user?.id,
            authProvider.isLoggedIn,
            authProvider.user?.role,
          ),
          master: ThemeHeroPane(
            slot: 'me',
            child: ResponsiveContent(
              child: Stack(
            children: [
              // 内容
              // 滚动内容止于状态栏下沿，避免和系统图标叠在一起。
              SafeArea(
                bottom: false,
                child: CustomScrollView(
                physics: const BouncingScrollPhysics(),
                slivers: [
                  SliverToBoxAdapter(
                    child: Column(
                      children: [
                        _buildTopBar(),
                        _buildHeader(user, authProvider, isDark),
                        if (authProvider.isLoggedIn)
                          _buildSocialStatsSection(context, user),
                      ],
                    ),
                  ),

                  // 收到邀请（所有用户）
                  if (authProvider.isLoggedIn)
                    SliverToBoxAdapter(
                      child:
                          _buildInvitationSection(context, authProvider, isDark),
                    ),
                  SliverToBoxAdapter(child: _buildMyContentSection(context)),
                  SliverToBoxAdapter(child: _buildEduSection(context)),
                  SliverToBoxAdapter(
                    child: _buildPersonalSection(themeProvider),
                  ),
                  if (user?.isAdmin == true)
                    SliverToBoxAdapter(child: _buildAdminSection(user)),
                  SliverToBoxAdapter(child: _buildSupportSection()),

                  SliverToBoxAdapter(
                    child: SizedBox(
                      height: MediaQuery.of(context).padding.bottom + 90,
                    ),
                  ),
                ],
              ),
              ),
            ],
          ))),
        ),
      ),
    );
  }

  Future<T?> _openProfilePage<T extends Object?>(Route<T> route) =>
      _navigationKey.currentState!.open(route);

  Widget _buildHeader(user, AuthProvider authProvider, bool isDark) {
    final hasSession =
        authProvider.isLoggedIn || authProvider.hasRecoverableSession;
    final edu = context.watch<EduProvider>();
    final collegeMajor = '${edu.college} ${edu.major}'.trim();
    final tokens = AppThemeTokens.of(context);
    final shape = AppShape.of(context);

    // 主题页头里的头像压在图上，用白边托住；默认页头是纯色底，不加边。
    Widget buildAvatar({
      double dimension = 72,
      double radius = 36,
      bool framed = true,
    }) {
      return GestureDetector(
        onTap: () {
          if (hasSession) {
            showAvatarOptions(context);
          } else {
            Navigator.pushNamed(context, '/login');
          }
        },
        child: Container(
          width: dimension,
          height: dimension,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            border: framed ? Border.all(color: Colors.white, width: 2) : null,
          ),
          child: ClipOval(
            child: GestureDetector(
              onLongPress: user?.avatar.isNotEmpty == true
                  ? () => _showAvatarPreview(
                        context,
                        ApiConstants.fullUrl(user!.avatar),
                      )
                  : null,
              child: CachedAvatar(
                key: ValueKey(user?.id),
                imageUrl: user?.avatar.isNotEmpty == true
                    ? ApiConstants.fullUrl(user!.avatar)
                    : null,
                animationUrl: user?.avatarAnimationUrl ?? '',
                radius: radius,
                fallbackText: user?.nickname,
              ),
            ),
          ),
        ),
      );
    }

    void openUserHomeOrLogin() {
      if (hasSession) {
        _openProfilePage(
          MaterialPageRoute(builder: (_) => const UserHomeScreen()),
        );
      } else {
        Navigator.pushNamed(context, '/login');
      }
    }

    Widget buildRecoverableBanner() {
      return GestureDetector(
        onTap: () => authProvider.refreshSession(),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
          decoration: BoxDecoration(
            color: AppThemeTokens.of(context).warning.withValues(alpha: 0.15),
            borderRadius: BorderRadius.circular(6),
            border: Border.all(color: AppThemeTokens.of(context).warning.withValues(alpha: 0.4)),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.wifi_off, size: 12, color: AppThemeTokens.of(context).warning),
              const SizedBox(width: 4),
              Flexible(
                child: Text(
                  '网络异常，正在恢复 (点击重试)',
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w500,
                    color: AppThemeTokens.of(context).warning,
                  ),
                ),
              ),
            ],
          ),
        ),
      );
    }

    List<Widget> buildTags() => [
          if (user != null)
            _buildTag(
              user.levelLabel.startsWith('Lv')
                  ? user.levelLabel
                  : 'Lv.${user.levelLabel}',
              color: Color(user.levelColorValue),
              isDark: isDark,
            ),
          _buildTag(
            '诚信 ${user?.creditScore ?? 100}%',
            color: null,
            isDark: isDark,
          ),
        ];

    Widget buildNicknameRow({
      required double fontSize,
      bool editable = true,
    }) {
      return GestureDetector(
        onTap: hasSession && editable
            ? () => _showEditProfileDialog(context, authProvider)
            : null,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Flexible(
              child: PhotoTextGlow(child: Text(
                user?.nickname ?? '未登录',
                style: AppThemeStyle.of(context).title(TextStyle(
                  fontSize: fontSize,
                  fontWeight: FontWeight.w700,
                  color: tokens.textPrimary,
                )),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              )),
            ),
            if (hasSession && editable) ...[
              const SizedBox(width: 6),
              Icon(
                Icons.edit,
                size: 16,
                color: tokens.textSecondary,
              ),
            ],
          ],
        ),
      );
    }

    final resolved = ThemeHeaderResolved.of(context, 'me');
    if (!resolved.usesInfoCard) {
      final header = Container(
        padding: const EdgeInsets.fromLTRB(20, 4, 16, 8),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            buildAvatar(framed: false),
            const SizedBox(width: 16),
            Expanded(
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: openUserHomeOrLogin,
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          buildNicknameRow(fontSize: 24, editable: false),
                          if (authProvider.hasRecoverableSession) ...[
                            const SizedBox(height: 6),
                            buildRecoverableBanner(),
                          ],
                          const SizedBox(height: 2),
                          if (collegeMajor.isNotEmpty) ...[
                            Text(
                              collegeMajor,
                              style: TextStyle(
                                fontSize: 14,
                                color: tokens.textSecondary,
                              ),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                            const SizedBox(height: 6),
                          ],
                          Wrap(
                            spacing: 8,
                            runSpacing: 4,
                            children: buildTags(),
                          ),
                        ],
                      ),
                    ),
                    if (hasSession)
                      Padding(
                        padding: const EdgeInsets.only(left: 8),
                        child: Icon(Icons.chevron_right_rounded,
                    size: 20,
                    color: AppThemeTokens.of(context).chevron),
                      ),
                  ],
                ),
              ),
            ),
          ],
        ),
      );
      return ThemeHeaderFrame(
        slot: 'me',
        defaultBuilder: (_) => header,
        standardInfoBuilder: (_, __) => header,
        compactInfoBuilder: (_, __) => header,
      );
    }

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
      child: ThemeHeaderFrame(
        slot: 'me',
        defaultBuilder: (_) => const SizedBox.shrink(),
        standardInfoBuilder: (_, layout) {
          final wrapAlign = switch (layout.alignment) {
            'center' => WrapAlignment.center,
            'end' => WrapAlignment.end,
            _ => WrapAlignment.start,
          };
          final details = Column(
            crossAxisAlignment: layout.crossAxisAlignment,
            mainAxisSize: MainAxisSize.min,
            children: [
              buildNicknameRow(fontSize: 20),
              if (authProvider.hasRecoverableSession) ...[
                const SizedBox(height: 6),
                buildRecoverableBanner(),
              ],
              if (collegeMajor.isNotEmpty) ...[
                const SizedBox(height: 6),
                Text(
                  collegeMajor,
                  textAlign: layout.textAlign,
                  style: TextStyle(
                    fontSize: 12,
                    color: tokens.textSecondary,
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ],
              const SizedBox(height: 6),
              Wrap(
                spacing: 8,
                runSpacing: 4,
                alignment: wrapAlign,
                children: buildTags(),
              ),
            ],
          );
          return AppCardSurface(
            blur: 0,
            surfaceOpacity: 1,
            themeArt: false,
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: tokens.card,
              borderRadius: BorderRadius.circular(shape.lg),
              border: Border.all(color: tokens.cardBorder),
            ),
            child: layout.alignment == 'center'
                ? Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: [
                      buildAvatar(dimension: 68, radius: 32),
                      const SizedBox(height: 10),
                      GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onTap: openUserHomeOrLogin,
                        child: details,
                      ),
                    ],
                  )
                : Row(
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: layout.alignment == 'end'
                        ? [
                            if (hasSession)
                              Padding(
                                padding: const EdgeInsets.only(right: 8),
                                child: Icon(
                                  Icons.arrow_back_ios_new,
                                  size: 13,
                                  color: tokens.textSecondary,
                                ),
                              ),
                            Expanded(
                              child: GestureDetector(
                                behavior: HitTestBehavior.opaque,
                                onTap: openUserHomeOrLogin,
                                child: details,
                              ),
                            ),
                            const SizedBox(width: 14),
                            buildAvatar(dimension: 68, radius: 32),
                          ]
                        : [
                            buildAvatar(dimension: 68, radius: 32),
                            const SizedBox(width: 14),
                            Expanded(
                              child: GestureDetector(
                                behavior: HitTestBehavior.opaque,
                                onTap: openUserHomeOrLogin,
                                child: details,
                              ),
                            ),
                            if (hasSession)
                              Padding(
                                padding: const EdgeInsets.only(left: 8),
                                child: Icon(Icons.chevron_right_rounded,
                    size: 18,
                    color: AppThemeTokens.of(context).chevron),
                              ),
                          ],
                  ),
          );
        },
        compactInfoBuilder: (_, layout) {
          final wrapAlign = switch (layout.alignment) {
            'center' => WrapAlignment.center,
            'end' => WrapAlignment.end,
            _ => WrapAlignment.start,
          };
          return AppCardSurface(
            blur: 0,
            surfaceOpacity: 1,
            themeArt: false,
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            decoration: BoxDecoration(
              color: tokens.card,
              borderRadius: BorderRadius.circular(shape.lg),
              border: Border.all(color: tokens.cardBorder),
            ),
            child: Row(
              children: [
                buildAvatar(dimension: 48, radius: 22),
                const SizedBox(width: 12),
                Expanded(
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: openUserHomeOrLogin,
                    child: Align(
                      alignment: layout.boxAlignment,
                      child: Wrap(
                        spacing: 8,
                        runSpacing: 4,
                        alignment: wrapAlign,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          buildNicknameRow(fontSize: 16),
                          if (collegeMajor.isNotEmpty)
                            Text(
                              collegeMajor,
                              style: TextStyle(
                                fontSize: 11.5,
                                color: tokens.textSecondary,
                              ),
                            ),
                          ...buildTags(),
                          if (authProvider.hasRecoverableSession)
                            buildRecoverableBanner(),
                        ],
                      ),
                    ),
                  ),
                ),
                if (hasSession)
                  Padding(
                    padding: const EdgeInsets.only(left: 6),
                    child: Icon(Icons.chevron_right_rounded,
                    size: 18,
                    color: AppThemeTokens.of(context).chevron),
                  ),
              ],
            ),
          );
        },
      ),
    );
  }

  Widget _buildTag(
    String text, {
    required Color? color,
    required bool isDark,
  }) {
    // 正常状态不加颜色，写成普通灰字。
    if (color == null) {
      return PhotoTextGlow(child: Text(
        text,
        style: TextStyle(
            fontSize: 12,
            color: AppThemeTokens.of(context).textSecondary),
      ));
    }
    final (background, foreground) = AppIconTints.tone(color, isDark);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(6),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            text,
            style: TextStyle(
              fontSize: 12,
              color: foreground,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    );
  }

  /// 顶部右侧的设置入口，滚动列表底部也有同名入口。
  Widget _buildTopBar() => Padding(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
        child: Align(
          alignment: Alignment.centerRight,
          child: GlassCapsule(
            child: GlassCapsuleButton(
              tooltip: '打开设置',
              icon: const Icon(Icons.settings_rounded, size: 22),
              onPressed: _openSettings,
            ),
          ),
        ),
      );

  Widget _buildSocialStatsSection(BuildContext context, user) {
    if (user == null) return const SizedBox();
    final divider = SizedBox(
      height: 32,
      child: VerticalDivider(
        width: 1,
        thickness: .5,
        color: AppThemeTokens.of(context).divider,
      ),
    );
    void openSocial(int index) => _openProfilePage(
          MaterialPageRoute(
            builder: (_) =>
                SocialListScreen(userId: user.id, initialIndex: index),
          ),
        );
    return GlassContainer(
      margin: const EdgeInsets.fromLTRB(16, 10, 16, 0),
      padding: const EdgeInsets.symmetric(vertical: 14),
      borderRadius: AppShape.of(context).lg,
      child: Row(
        children: [
          Expanded(
            child: _buildSocialStatItem(
              _postCount?.toString() ?? '-',
              '我的内容',
              () => _openMyContent(),
            ),
          ),
          divider,
          Expanded(
            child: _buildSocialStatItem(
                user.followingCount.toString(), '关注', () => openSocial(0)),
          ),
          divider,
          Expanded(
            child: _buildSocialStatItem(
                user.followersCount.toString(), '粉丝', () => openSocial(1)),
          ),
        ],
      ),
    );
  }

  Widget _buildSocialStatItem(String count, String label, VoidCallback onTap) {
    final tokens = AppThemeTokens.of(context);
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            count,
            style: TextStyle(
              fontSize: 21,
              height: 1.25,
              fontWeight: FontWeight.w700,
              color: tokens.textPrimary,
            ),
          ),
          const SizedBox(height: 2),
          Text(
            label,
            style: TextStyle(
              fontSize: 13,
              color: appContentSecondaryColor(context, tokens.textSecondary),
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _openMyContent({int? tab}) async {
    await _openProfilePage(
      MaterialPageRoute(builder: (_) => MyContentScreen(initialTabIndex: tab)),
    );
    if (mounted) await _fetchPostCount();
  }

  void _openSettings() =>
      _openProfilePage(MaterialPageRoute(builder: (_) => const SettingsScreen()));

  /// 需要登录的入口先去登录页。
  bool _ensureLogin() {
    if (context.read<AuthProvider>().isLoggedIn) return true;
    Navigator.pushNamed(context, '/login');
    return false;
  }

  Widget _buildAdminSection(user) {
    return FutureBuilder<Map<String, int>>(
      future: _adminOverviewFuture,
      builder: (_, snap) {
        final overview =
            snap.data ?? const {'admin': 0, 'super': 0, 'feedback': 0};
        String? todo(int? count) => (count ?? 0) > 0 ? '$count 条待办' : null;
        final feedbackUnread = overview['feedbackUnread'] ?? 0;
        return _buildSectionLayout('管理', [
          _row(
            AppArt.ticket,
            '工单管理',
            value: feedbackUnread > 0
                ? '$feedbackUnread 条新消息'
                : todo(overview['feedback']),
            onTap: () => _openProfilePage(
              MaterialPageRoute(builder: (_) => const AdminFeedbackScreen()),
            ).then((_) {
              _refreshAdminOverview();
              _loadUnreadCount();
            }),
          ),
          _row(
            AppArt.admin,
            '管理处',
            value: todo(overview['admin']),
            onTap: () => _openProfilePage(
              MaterialPageRoute(builder: (_) => const AdminPanelScreen()),
            ).then((_) => _refreshAdminOverview()),
          ),
          if (user?.isSuperAdmin == true)
            _row(
              AppArt.crown,
              '超级管理员',
              value: todo(overview['super']),
              onTap: () => _openProfilePage(
                MaterialPageRoute(builder: (_) => const SuperAdminScreen()),
              ),
            ),
          _row(
            AppArt.members,
            '管理人员',
            onTap: () => _openProfilePage(
              MaterialPageRoute(builder: (_) => const AdminMembersScreen()),
            ),
          ),
        ]);
      },
    );
  }

  Future<Map<String, int>> _loadAdminOverview(
    AuthProvider auth,
    dynamic user,
  ) async {
    Future<List<dynamic>> loadList(String path) async {
      try {
        final response = await auth.dio.get(path);
        return (response.data as List?) ?? [];
      } catch (_) {
        return const [];
      }
    }

    Future<int> loadCount(String path,
        {Map<String, dynamic>? queryParameters}) async {
      try {
        final response =
            await auth.dio.get(path, queryParameters: queryParameters);
        final data = response.data;
        if (data is List) return data.length;
        if (data is Map) {
          final count = data['count'];
          if (count is num) return count.toInt();
          final items = data['items'] ?? data['reviews'];
          if (items is List) return items.length;
        }
      } catch (_) {
        // 单类请求失败不阻断其他已确认待办的提醒。
      }
      return 0;
    }

    // 入口覆盖管理处的审核队列，兼容列表、分页列表和计数接口。
    final counts = await Future.wait<int>([
      loadCount('/reports', queryParameters: {'status': 'pending'}),
      loadCount('/admin/featured-applications'),
      loadCount('/teachers/pending'),
      loadCount('/majors/pending'),
      loadCount('/canteens/pending'),
      loadCount('/admin/course-evaluations/pending',
          queryParameters: {'limit': 50}),
      loadCount('/admin/exam-papers/pending-count'),
      loadCount('/admin/themes', queryParameters: {'status': 'pending'}),
      loadCount('/admin/water/section-icon-reviews',
          queryParameters: {'status': 'pending'}),
      loadList('/admin/invitations/pending')
          .then((items) => items.where((i) => i['my_vote'] != true).length),
      loadList('/admin/removals/pending')
          .then((items) => items.where((r) => r['can_vote'] == true).length),
    ]);
    final adminCount = counts.fold<int>(0, (total, count) => total + count);

    var superCount = 0;
    if (user?.isSuperAdmin == true) {
      final superInvitations = await loadList('/super/invitations/pending');
      superCount = superInvitations.where((i) => i['my_vote'] != true).length;
    }

    var feedbackPendingCount = 0;
    var feedbackUnreadCount = 0;
    try {
      final feedbackStatsResp =
          await auth.dio.get('/admin/feedback/tickets/stats');
      if (feedbackStatsResp.data != null) {
        feedbackPendingCount =
            (feedbackStatsResp.data['pending_count'] as num?)?.toInt() ?? 0;
        feedbackUnreadCount =
            ((feedbackStatsResp.data['unread_count'] ??
                        feedbackStatsResp.data['unviewed_count']) as num?)
                    ?.toInt() ??
                0;
      }
    } catch (_) {}

    return {
      'admin': adminCount,
      'super': superCount,
      'feedback': feedbackPendingCount,
      'feedbackUnread': feedbackUnreadCount,
    };
  }

  Widget _buildSectionLayout(String title, List<Widget> items) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (title.isNotEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 7),
              child: PhotoTextGlow(child: ThemeSectionTitle(
                title,
                key: ValueKey('profile-section-$title'),
                style: TextStyle(
                  fontSize: 13,
                  color: !PhotoTextGlow.isActive(context)
                      ? appContentSecondaryColor(
                          context, AppThemeTokens.of(context).textSecondary)
                      : AppThemeTokens.of(context).textPrimary,
                ),
              )),
            ),
          _buildSettingsCard(children: SettingsTile.divided(items)),
        ],
      ),
    );
  }

  Widget _row(
    AppArt art,
    String title, {
    String? value,
    int badge = 0,
    required VoidCallback onTap,
  }) =>
      SettingsTile(
        key: ValueKey('profile-entry-$title'),
        art: art,
        title: title,
        value: value,
        badge: badge,
        onTap: onTap,
      );

  Widget _buildMyContentSection(BuildContext context) {
    final messageProvider = context.watch<MessageProvider>();
    return _buildSectionLayout('', [
      // 私聊暂停开放期间不展示入口；恢复时把 PrivateChatPolicy.enabled 改回 true。
      if (PrivateChatPolicy.enabled)
        _row(
          AppArt.chat,
          '私信',
          badge: messageProvider.hasLoadedConversations
              ? messageProvider.unreadMessageCount
              : _unreadMessageCount,
          onTap: () => _openProfilePage(
            MaterialPageRoute(builder: (_) => const ChatListScreen()),
          ).then((_) => _loadUnreadCount()),
        ),
      _row(
        AppArt.notify,
        '通知',
        badge: _unreadReplyCount,
        onTap: () => _openProfilePage(
          MaterialPageRoute(builder: (_) => const NotificationsScreen()),
        ).then((_) => _loadUnreadCount()),
      ),
      _row(
        AppArt.like,
        '收到的赞',
        onTap: () => _openProfilePage(
          MaterialPageRoute(builder: (_) => const LikesReceivedScreen()),
        ),
      ),
      _row(
        AppArt.history,
        '浏览记录',
        onTap: () => _openProfilePage(
          MaterialPageRoute(builder: (_) => const BrowsingHistoryScreen()),
        ),
      ),
      _row(
        AppArt.review,
        '我的评价',
        value: '食堂、学科',
        onTap: () {
          // 学科评价和食堂评价是「我的内容」里相邻的两个标签。
          if (_ensureLogin()) _openMyContent(tab: 2);
        },
      ),
    ]);
  }

  Future<void> _openFeedback() async {
    var auth = context.read<AuthProvider>();
    if (!auth.isLoggedIn || auth.user == null) {
      // 登录成功后继续进入原本要打开的工单页，未登录（取消登录）则停在原处。
      await Navigator.pushNamed(context, '/login');
      if (!mounted) return;
      auth = context.read<AuthProvider>();
      if (!auth.isLoggedIn || auth.user == null) return;
    }
    await _openProfilePage(
      MaterialPageRoute(builder: (_) => const FeedbackCenterScreen()),
    );
    if (mounted) _loadUnreadCount();
  }

  Widget _buildSupportSection() => _buildSectionLayout('支持', [
        _row(
          AppArt.support,
          '我的工单',
          badge: _feedbackUnreadCount,
          onTap: _openFeedback,
        ),
        _row(
          AppArt.settings,
          '设置',
          onTap: _openSettings,
        ),
      ]);

  Widget _buildEduSection(BuildContext context) {
    final edu = context.watch<EduProvider>();
    return _buildSectionLayout('教务', [
      _row(
        AppArt.edu,
        '教务',
        value: edu.isBound ? '已连接' : '未连接',
        onTap: () => _openProfilePage(
          MaterialPageRoute(builder: (_) => const EduScreen()),
        ),
      ),
      _row(
        AppArt.checkin,
        '签到日历',
        onTap: () {
          if (!_ensureLogin()) return;
          _openProfilePage(
            MaterialPageRoute(builder: (_) => const CheckInCalendarScreen()),
          );
        },
      ),
    ]);
  }

  Widget _buildPersonalSection(ThemeProvider themeProvider) =>
      _buildSectionLayout('个性化', [
        _row(
          AppArt.appearance,
          '个性主题',
          value: themeProvider.canCustomizeCardMaterial
              ? themeProvider.appearance.singleThemeName ?? '自定义'
              : '默认',
          onTap: () => _openProfilePage(
            MaterialPageRoute(
              builder: (_) => ThemeWorkshopScreen(
                deviceSettingsBuilder: (_) => const AppearanceSettingsScreen(),
              ),
            ),
          ),
        ),
        _row(
          AppArt.launch,
          '启动页面',
          value: switch (_startupDestination) {
            StartupDestinationMode.home => '首页',
            StartupDestinationMode.timetable => '课表',
            StartupDestinationMode.lastPage => '上次退出页面',
          },
          onTap: _showStartupDestinationPicker,
        ),
      ]);

  void _showStartupDestinationPicker() {
    final colors = Theme.of(context).colorScheme;
    showAppModalBottomSheet<void>(
      context: context,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
      ),
      backgroundColor: Colors.transparent,
      builder: (sheetContext) {
        return StatefulBuilder(
          builder: (sheetContext, setSheetState) {
            Widget buildOption(
              StartupDestinationMode mode,
              String title,
              String subtitle,
              IconData icon,
            ) {
              final selected = _startupDestination == mode;
              return ListTile(
                leading: Icon(icon,
                    color: selected
                        ? AppThemeTokens.of(context).primary
                        : colors.onSurfaceVariant),
                title: Text(title,
                    style: TextStyle(
                        fontWeight:
                            selected ? FontWeight.w600 : FontWeight.normal)),
                subtitle: Text(subtitle,
                    style: TextStyle(
                        fontSize: 12, color: colors.onSurfaceVariant)),
                trailing: selected
                    ? Icon(Icons.check_rounded,
                        color: AppThemeTokens.of(context).primary, size: 20)
                    : null,
                onTap: () async {
                  try {
                    final provider = context.read<ThemeProvider>();
                    final auth = context.read<AuthProvider>();
                    final userId = auth.user?.id;
                    await provider.setStartupDestination(mode);
                    if (!mounted || auth.user?.id != userId) return;
                    if (mode == StartupDestinationMode.lastPage) {
                      if (userId != null && userId > 0) {
                        await RootPageStateStore.instance.saveLastPage(
                          RestorablePageState(
                            type: RestorablePageType.rootTab,
                            arguments: <String, dynamic>{
                              'index': currentHomeTabIndex.value,
                            },
                            accountId: userId,
                          ),
                        );
                      }
                    }
                    if (!mounted) return;
                    if (!sheetContext.mounted) return;
                    setSheetState(() {});
                    setState(() => _startupDestination = mode);
                    Navigator.pop(sheetContext);
                    AppFeedback.success('修改成功', context: context);
                  } catch (_) {
                    if (mounted) {
                      AppFeedback.error('修改失败，请重试', context: context);
                    }
                  }
                },
              );
            }

            return AppCardSurface(
              decoration: BoxDecoration(
                  color: colors.surface,
                  borderRadius:
                      const BorderRadius.vertical(top: Radius.circular(28))),
              child: SafeArea(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
                      child: Text(
                        '启动页面',
                        style: TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w600,
                          color: colors.onSurface,
                        ),
                      ),
                    ),
                    buildOption(
                      StartupDestinationMode.home,
                      '首页',
                      '每次启动进入校园首页',
                      Icons.home_rounded,
                    ),
                    buildOption(
                      StartupDestinationMode.timetable,
                      '课表',
                      '每次启动直接进入当前课表',
                      Icons.calendar_today,
                    ),
                    buildOption(
                      StartupDestinationMode.lastPage,
                      '上次退出页面',
                      '重新打开 App 时恢复退出前所在页面',
                      Icons.restore,
                    ),
                    const SizedBox(height: 8),
                  ],
                ),
              ),
            );
          },
        );
      },
    );
  }

  Widget _buildSettingsCard({required List<Widget> children}) {
    return GlassContainer(
      padding: EdgeInsets.zero,
      borderRadius: AppShape.of(context).lg,
      child: Column(children: children),
    );
  }

  void _showAvatarPreview(BuildContext context, String url) {
    openImageViewer(context, ImageViewerScreen(
          items: [avatarViewerItem(url)],
          initialIndex: 0,
        ));
  }

  Future<void> _showEditProfileDialog(
    BuildContext context,
    AuthProvider authProvider,
  ) async {
    final controller = TextEditingController(text: authProvider.user?.nickname);
    await showAppDialog(
      context: context,
      builder: (context) => AppAlertDialog(
        title: const Text('编辑资料'),
        content: TextField(
          controller: controller,
          decoration: const InputDecoration(labelText: '昵称'),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('取消'),
          ),
          ElevatedButton(
            onPressed: () async {
              final result = await authProvider.updateProfile(controller.text);
              if (context.mounted) {
                Navigator.pop(context);
                (result.success ? AppFeedback.success : AppFeedback.error)(
        result.success ? '更新成功' : (result.errorMessage ?? '更新失败'), context: context);
              }
            },
            child: const Text('保存'),
          ),
        ],
      ),
    );
    controller.dispose();
  }

  // ---- 邀请版块 ----
  Widget _buildInvitationSection(
    BuildContext context,
    AuthProvider auth,
    bool isDark,
  ) {
    return FutureBuilder(
      future: _invitationsFuture,
      builder: (_, snap) {
        if (!snap.hasData) return const SizedBox.shrink();
        final list = (snap.data!.data as List?) ?? [];
        if (list.isEmpty) return const SizedBox.shrink();
        return Padding(
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 0),
          child: _buildSettingsCard(
            children: [
              Padding(
                padding: const EdgeInsets.all(16),
                child: Text(
                  '收到管理员邀请',
                  style: TextStyle(
                    fontWeight: FontWeight.bold,
                    color: AppThemeTokens.of(context).textPrimary,
                  ),
                ),
              ),
              ...list.map(
                (inv) => ListTile(
                  leading: const Icon(Icons.person_add, color: Colors.blue),
                  title: Text('${inv['inviter']?['nickname'] ?? ''} 邀请你成为管理员'),
                  subtitle: Text(
                    '理由：${inv['reason'] ?? '未填写'}\n${(inv['inviter']?['role'] == 'super_admin') ? '同意后将直接成为管理员' : '同意后会进入管理员待办，满 3 票后生效'}',
                  ),
                  trailing: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      IconButton(
                        icon: Icon(
                          Icons.check_circle,
                          color: AppThemeTokens.of(context).success,
                        ),
                        onPressed: () async {
                          final messenger = ScaffoldMessenger.of(context);
                          final res = await auth.dio.post(
                            '/user/invitations/${inv['id']}/accept',
                          );
                          if (res.data is Map &&
                              res.data['token'] is String &&
                              res.data['user'] is Map<String, dynamic>) {
                            await auth.applyAuthPayload(
                              res.data['token'] as String,
                              res.data['user'] as Map<String, dynamic>,
                            );
                          }
                          final message =
                              (res.data is Map && res.data['message'] != null)
                                  ? res.data['message'].toString()
                                  : '已接受邀请';
                          if (mounted) {
                            messenger.showSnackBar(
                              SnackBar(content: Text(message)),
                            );
                            auth.refreshUser();
                            setState(() {});
                          }
                        },
                      ),
                      IconButton(
                        icon: Icon(Icons.cancel, color: AppThemeTokens.of(context).error),
                        onPressed: () async {
                          await auth.dio.post(
                            '/user/invitations/${inv['id']}/reject',
                          );
                          if (mounted) {
                            auth.refreshUser();
                            setState(() {});
                          }
                        },
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}
