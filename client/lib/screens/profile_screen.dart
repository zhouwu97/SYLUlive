import '../widgets/app_page_background.dart';
import '../features/theme_pack/theme_presentation.dart';
import '../features/theme_pack/theme_hero_layer.dart';
import '../features/theme_pack/theme_workshop_screen.dart';
import '../theme/app_palette.dart';
import '../theme/app_theme_tokens.dart';
import 'package:shenliyuan/widgets/app_dialog.dart';
import 'dart:async';
import 'package:dio/dio.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import '../theme/app_theme_style.dart';
import '../widgets/app_card.dart';
import 'package:flutter/services.dart' show SystemUiOverlayStyle, Uint8List;
import 'package:image_picker/image_picker.dart';
import 'package:image_cropper/image_cropper.dart';
import 'package:provider/provider.dart';

import '../widgets/responsive_content.dart';
import '../widgets/profile_detail_layout.dart';
import '../models/startup_destination.dart';
import '../models/user.dart';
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
import '../widgets/glass_container.dart';
import '../widgets/cached_avatar.dart';
import 'image_viewer_screen.dart';
import '../config/api_constants.dart';
import '../config/private_chat_policy.dart';
import 'edu_screen.dart';

import 'my_content_screen.dart';
import 'chat_list_screen.dart';
import 'admin_panel_screen.dart';
import 'court_hub_screen.dart';
import 'super_admin_screen.dart';
import 'admin_members_screen.dart';

import 'notifications_screen.dart';
import 'likes_received_screen.dart';
import 'settings_screen.dart';
import 'settings/appearance_settings_screen.dart';
import 'feedback/feedback_center_screen.dart';
import 'feedback/feedback_create_screen.dart';
import 'admin/admin_feedback_screen.dart';
import 'user_home_screen.dart';
import 'social_list_screen.dart';
import 'browsing_history_screen.dart';

bool _canPreviewAvatarGif(Uint8List bytes) {
  if (bytes.length < 10) return false;
  final signature = String.fromCharCodes(bytes.take(6));
  if (signature != 'GIF87a' && signature != 'GIF89a') return false;
  final width = bytes[6] | (bytes[7] << 8);
  final height = bytes[8] | (bytes[9] << 8);
  return width > 0 && width <= 512 && height > 0 && height <= 512;
}

class _AnimatedAvatarPreview extends StatefulWidget {
  const _AnimatedAvatarPreview({required this.bytes, required this.save});

  final Uint8List bytes;
  final Future<AuthResult> Function() save;

  @override
  State<_AnimatedAvatarPreview> createState() => _AnimatedAvatarPreviewState();
}

class _AnimatedAvatarPreviewState extends State<_AnimatedAvatarPreview> {
  bool _ready = false;
  bool _saving = false;
  String? _error;

  Future<void> _save() async {
    setState(() {
      _saving = true;
      _error = null;
    });
    final result = await widget.save();
    if (!mounted) return;
    if (result.success) {
      Navigator.pop(context, true);
      return;
    }
    setState(() {
      _saving = false;
      _error = result.errorMessage ?? '头像更新失败，请重试';
    });
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: !_saving,
      child: AppAlertDialog(
        title: const Text('预览动态头像'),
        scrollable: true,
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ClipOval(
              child: Image.memory(
                widget.bytes,
                width: 112,
                height: 112,
                fit: BoxFit.cover,
                semanticLabel: '动态头像预览',
                errorBuilder: (_, __, ___) => const Text('GIF 无法预览，请重新选择'),
                frameBuilder: (_, child, frame, synchronous) {
                  if (frame == null && !synchronous) {
                    return const SizedBox.square(
                      dimension: 112,
                      child: Center(child: CircularProgressIndicator()),
                    );
                  }
                  if (!_ready) {
                    WidgetsBinding.instance.addPostFrameCallback((_) {
                      if (mounted && !_ready) setState(() => _ready = true);
                    });
                  }
                  return child;
                },
              ),
            ),
            if (_error case final error?)
              Padding(
                padding: const EdgeInsets.only(top: 12),
                child: Text(error,
                    style:
                        TextStyle(color: Theme.of(context).colorScheme.error)),
              ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: _saving ? null : () => Navigator.pop(context),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: _ready && !_saving ? _save : null,
            child: Text(_saving ? '保存中…' : '保存头像'),
          ),
        ],
      ),
    );
  }
}

@visibleForTesting
({
  String privateSubtitle,
  bool showPrivateBadge,
  String? notificationSubtitle,
  bool showNotificationBadge,
}) profileMessageEntryState({
  required int unreadMessageCount,
  required int unreadNotificationCount,
}) {
  final showPrivateBadge = unreadMessageCount > 0;
  final showNotificationBadge = unreadNotificationCount > 0;
  return (
    privateSubtitle: showPrivateBadge ? '$unreadMessageCount条新私信' : '查看私信',
    showPrivateBadge: showPrivateBadge,
    notificationSubtitle:
        showNotificationBadge ? '$unreadNotificationCount条新通知' : null,
    showNotificationBadge: showNotificationBadge,
  );
}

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
    // 沉浸 hero 顶部压着一层页面底色，状态栏图标按底色明暗取色。
    final lightBackdrop = themeProvider.hasImmersiveHero('me')
        ? ThemeData.estimateBrightnessForColor(
                AppThemeTokens.of(context).background) ==
            Brightness.light
        : themeProvider.isCleanBackgroundMode && !isDark;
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
              CustomScrollView(
                physics: const BouncingScrollPhysics(),
                slivers: [
                  SliverToBoxAdapter(
                    child: SafeArea(
                      bottom: false,
                      child: Column(
                        children: [
                          _buildHeader(user, authProvider, isDark),
                          if (authProvider.isLoggedIn)
                            _buildSocialStatsSection(context, user, isDark),
                        ],
                      ),
                    ),
                  ),

                  // 管理入口（仅管理员可见）
                  if (user?.isAdmin == true)
                    SliverToBoxAdapter(
                      child: _buildAdminSection(context, user, isDark),
                    ),

                  if (authProvider.isLoggedIn)
                    SliverToBoxAdapter(
                      child: _buildCommunityParticipationSection(context, isDark),
                    ),

                  // 收到邀请（所有用户）
                  if (authProvider.isLoggedIn)
                    SliverToBoxAdapter(
                      child:
                          _buildInvitationSection(context, authProvider, isDark),
                    ),

                  // 教务版块（绑定状态 + 题库入口）
                  SliverToBoxAdapter(
                    child: _buildEduSection(context, authProvider, isDark),
                  ),

                  // 我的内容
                  SliverToBoxAdapter(
                    child: _buildMyContentSection(context, isDark),
                  ),

                  // 服务与支持
                  SliverToBoxAdapter(
                    child: _buildServiceAndSupportSection(context, isDark),
                  ),

                  // 设置区域
                  SliverToBoxAdapter(
                    child: _buildSettingsSection(
                      context,
                      themeProvider,
                      authProvider,
                      isDark,
                    ),
                  ),

                  SliverToBoxAdapter(
                    child: SizedBox(
                      height: MediaQuery.of(context).padding.bottom + 90,
                    ),
                  ),
                ],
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

    Widget buildAvatar({double dimension = 76, double radius = 36}) {
      return GestureDetector(
        onTap: () {
          if (hasSession) {
            _showAvatarOptions(context, authProvider);
          } else {
            Navigator.pushNamed(context, '/login');
          }
        },
        child: Container(
          width: dimension,
          height: dimension,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            border: Border.all(color: Colors.white, width: 2),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.1),
                blurRadius: 10,
                spreadRadius: 2,
              ),
            ],
          ),
          child: user?.avatar.isNotEmpty == true
              ? ClipOval(
                  child: GestureDetector(
                    onLongPress: user?.avatar.isNotEmpty == true
                        ? () => _showAvatarPreview(
                              context,
                              ApiConstants.fullUrl(user!.avatar),
                            )
                        : null,
                    child: CachedAvatar(
                      key: ValueKey(user?.id),
                      imageUrl: ApiConstants.fullUrl(user?.avatar ?? ''),
                      animationUrl: user?.avatarAnimationUrl ?? '',
                      radius: radius,
                      fallbackText: user?.nickname,
                    ),
                  ),
                )
              : _buildAvatarPlaceholder(user),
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
            color: Colors.orange.withValues(alpha: 0.15),
            borderRadius: BorderRadius.circular(6),
            border: Border.all(color: Colors.orange.withValues(alpha: 0.4)),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.wifi_off, size: 12, color: Colors.orange.shade700),
              const SizedBox(width: 4),
              Flexible(
                child: Text(
                  '网络异常，正在恢复 (点击重试)',
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w500,
                    color: Colors.orange.shade800,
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
              icon: Icons.military_tech,
              color: Color(user.levelColorValue),
              isDark: isDark,
            ),
          _buildTag(
            '诚信 ${user?.creditScore ?? 100}%',
            icon: Icons.verified_user,
            color: Colors.teal,
            isDark: isDark,
          ),
        ];

    Widget buildNicknameRow({required double fontSize}) {
      return GestureDetector(
        onTap: () {
          if (hasSession) {
            _showEditProfileDialog(context, authProvider);
          }
        },
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Flexible(
              child: Text(
                user?.nickname ?? '未登录',
                style: TextStyle(
                  fontSize: fontSize,
                  fontWeight: FontWeight.w700,
                  color: tokens.textPrimary,
                ),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            if (hasSession) ...[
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
    if (!resolved.isCustomized) {
      return Container(
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            buildAvatar(),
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
                          buildNicknameRow(fontSize: 22),
                          if (authProvider.hasRecoverableSession) ...[
                            const SizedBox(height: 6),
                            buildRecoverableBanner(),
                          ],
                          const SizedBox(height: 8),
                          if (collegeMajor.isNotEmpty) ...[
                            Text(
                              collegeMajor,
                              style: TextStyle(
                                fontSize: 12,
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
                        padding: const EdgeInsets.only(left: 8.0, right: 4.0),
                        child: Icon(
                          Icons.arrow_forward_ios,
                          size: 14,
                          color: tokens.textSecondary,
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ],
        ),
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
                                child: Icon(
                                  Icons.arrow_forward_ios,
                                  size: 14,
                                  color: tokens.textSecondary,
                                ),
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
                    child: Icon(
                      Icons.arrow_forward_ios,
                      size: 13,
                      color: tokens.textSecondary,
                    ),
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
    IconData? icon,
    required Color color,
    required bool isDark,
  }) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: color.withValues(alpha: isDark ? 0.2 : 0.15),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) ...[
            Icon(icon, size: 12, color: color),
            const SizedBox(width: 2),
          ],
          Text(
            text,
            style: TextStyle(
              fontSize: 11,
              color: color,
              fontWeight: FontWeight.w500,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSocialStatsSection(BuildContext context, user, bool isDark) {
    if (user == null) return const SizedBox();
    return GlassContainer(
      margin: const EdgeInsets.only(left: 16, right: 16, top: 8, bottom: 24),
      padding: const EdgeInsets.symmetric(vertical: 16),
      borderRadius: 20,
      blur: 12,
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceAround,
        children: [
          _buildSocialStatItem(
            _postCount?.toString() ?? '-',
            '我的内容',
            isDark,
            () async {
              await _openProfilePage(
                MaterialPageRoute(builder: (_) => const MyContentScreen()),
              );
              if (mounted) {
                await _fetchPostCount();
              }
            },
          ),
          _buildSocialStatItem(
            user.followingCount.toString(),
            '关注的人',
            isDark,
            () {
              _openProfilePage(
                MaterialPageRoute(
                  builder: (_) =>
                      SocialListScreen(userId: user.id, initialIndex: 0),
                ),
              );
            },
          ),
          _buildSocialStatItem(
            user.followersCount.toString(),
            '关注我的',
            isDark,
            () {
              _openProfilePage(
                MaterialPageRoute(
                  builder: (_) =>
                      SocialListScreen(userId: user.id, initialIndex: 1),
                ),
              );
            },
          ),
        ],
      ),
    );
  }

  Widget _buildSocialStatItem(
    String count,
    String label,
    bool isDark,
    VoidCallback onTap,
  ) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            count,
            style: TextStyle(
              fontSize: 20,
              fontWeight: FontWeight.w600,
              color: AppThemeTokens.of(context).textPrimary,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            label,
            style: TextStyle(
              fontSize: 12,
              color: AppThemeTokens.of(context).textPrimary,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildAvatarPlaceholder(user) {
    return Center(
      child: Text(
        user?.nickname?.substring(0, 1).toUpperCase() ?? '?',
        style: const TextStyle(
          fontSize: 48,
          fontWeight: FontWeight.bold,
          color: Colors.white,
        ),
      ),
    );
  }

  Widget _buildCommunityParticipationSection(
      BuildContext context, bool isDark) {
    final items = [
      _buildSettingsRow(
        child: _buildSettingsTile(
          icon: Icons.gavel_rounded,
          iconColor: AppThemeTokens.of(context).primary,
          title: '我的陪审',
          subtitle: '查看待处理与已参与的陪审案件',
          isDark: isDark,
          onTap: () => _openProfilePage(
            MaterialPageRoute(
                builder: (_) => const CourtHubScreen(initialTab: 0)),
          ),
        ),
      ),
      _buildSettingsRow(
        child: _buildSettingsTile(
          icon: Icons.assignment_outlined,
          iconColor: const Color(0xFF5D64C4), // theme: fixed 个人中心功能识别色
          title: '我的申诉',
          subtitle: '查看申诉与社区复核结果',
          isDark: isDark,
          onTap: () => _openProfilePage(
            MaterialPageRoute(
                builder: (_) => const CourtHubScreen(initialTab: 1)),
          ),
        ),
      ),
    ];
    return _buildSectionLayout(context, '社区参与', items, isDark);
  }

  Widget _buildAdminSection(BuildContext context, user, bool isDark) {
    return FutureBuilder<Map<String, int>>(
      future: _adminOverviewFuture,
      builder: (_, snap) {
        final overview =
            snap.data ?? const {'admin': 0, 'super': 0, 'feedback': 0};
        final adminTodo = overview['admin'] ?? 0;
        final superTodo = overview['super'] ?? 0;
        final feedbackTodo = overview['feedback'] ?? 0;
        final feedbackUnread = overview['feedbackUnread'] ?? 0;
        final items = [
          _buildAdminEntry(
            context: context,
            isDark: isDark,
            icon: Icons.confirmation_number_outlined,
            iconColor: Colors.teal,
            title: '工单管理',
            subtitle: feedbackUnread > 0
                ? '$feedbackUnread 个工单有新消息 · $feedbackTodo 条待办'
                : feedbackTodo > 0
                    ? '用户问题、建议与待处理反馈 · $feedbackTodo 条待办'
                    : '用户问题、建议与待处理反馈',
            badgeText: feedbackUnread > 0
                ? (feedbackUnread > 99 ? '99+' : '$feedbackUnread')
                : null,
            onTap: () {
              _openProfilePage(
                MaterialPageRoute(builder: (_) => const AdminFeedbackScreen()),
              ).then((_) {
                _refreshAdminOverview();
                _loadUnreadCount();
              });
            },
          ),
          _buildAdminEntry(
            context: context,
            isDark: isDark,
            icon: Icons.admin_panel_settings,
            iconColor: Colors.red,
            title: '管理处',
            subtitle:
                adminTodo > 0 ? '处理举报与社区治理 · $adminTodo 条待办' : '处理举报与社区治理',
            badgeText:
                adminTodo > 0 ? (adminTodo > 99 ? '99+' : '$adminTodo') : null,
            onTap: () {
              _openProfilePage(
                MaterialPageRoute(builder: (_) => const AdminPanelScreen()),
              ).then((_) {
                _refreshAdminOverview();
              });
            },
          ),
          if (user?.isSuperAdmin == true)
            _buildAdminEntry(
              context: context,
              isDark: isDark,
              icon: Icons.security,
              iconColor: Colors.deepPurple,
              title: '超级管理员',
              subtitle: superTodo > 0
                  ? '管理用户、审批管理员邀请 · $superTodo 条待办'
                  : '管理用户、审批管理员邀请',
              badgeText: superTodo > 0 ? '$superTodo' : null,
              onTap: () {
                _openProfilePage(
                  MaterialPageRoute(builder: (_) => const SuperAdminScreen()),
                );
              },
            ),
          _buildAdminEntry(
            context: context,
            isDark: isDark,
            icon: Icons.groups_2_outlined,
            iconColor: Colors.indigo,
            title: '管理人员',
            subtitle: '查看管理员与超级管理员列表',
            onTap: () {
              _openProfilePage(
                MaterialPageRoute(builder: (_) => const AdminMembersScreen()),
              );
            },
          ),
        ];

        return _buildSectionLayout(context, '管理员', items, isDark);
      },
    );
  }

  Widget _buildAdminEntry({
    required BuildContext context,
    required bool isDark,
    required IconData icon,
    required Color iconColor,
    required String title,
    required String subtitle,
    String? badgeText,
    required VoidCallback onTap,
  }) {
    return _buildSettingsTile(
      icon: icon,
      iconColor: iconColor,
      title: title,
      subtitle: subtitle,
      isDark: isDark,
      trailing: badgeText == null
          ? null
          : Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                  decoration: BoxDecoration(
                    color: Colors.red.withValues(alpha: 0.16),
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: Text(badgeText,
                      style: const TextStyle(
                        color: Colors.red,
                        fontWeight: FontWeight.w700,
                      )),
                ),
                const SizedBox(width: 6),
                const Icon(Icons.chevron_right),
              ],
            ),
      onTap: onTap,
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

  Widget _buildSectionLayout(
    BuildContext context,
    String title,
    List<Widget> items,
    bool isDark,
  ) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(left: 4, bottom: 10),
            child: ThemeSectionTitle(
              title,
              key: ValueKey('profile-section-$title'),
              style: TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w600,
                color: appContentSecondaryColor(
                    context, AppThemeTokens.of(context).textSecondary),
              ),
            ),
          ),
          _buildSettingsCard(
            isDark,
            children: [
              for (int i = 0; i < items.length; i++) ...[
                if (i > 0)
                  const AppCardDivider.inset(),
                items[i],
              ],
            ],
          ),
          const SizedBox(height: 8),
        ],
      ),
    );
  }

  Widget _buildMyContentSection(BuildContext context, bool isDark) {
    final messageProvider = context.watch<MessageProvider>();
    final unreadMessageCount = messageProvider.hasLoadedConversations
        ? messageProvider.unreadMessageCount
        : _unreadMessageCount;
    final messageEntryState = profileMessageEntryState(
      unreadMessageCount: unreadMessageCount,
      unreadNotificationCount: _unreadReplyCount,
    );
    final items = [
      // 私聊暂停开放期间不展示入口；恢复时把 PrivateChatPolicy.enabled 改回 true。
      if (PrivateChatPolicy.enabled)
        _buildSettingsRow(
          child: _buildSettingsTile(
            icon: Icons.chat_outlined,
            iconColor: const Color(0xFF10B981), // theme: fixed 个人中心功能识别色
            title: '私信',
            subtitle: messageEntryState.privateSubtitle,
            trailing: messageEntryState.showPrivateBadge
                ? Container(
                    width: 8,
                    height: 8,
                    margin: const EdgeInsets.only(right: 8),
                    decoration: const BoxDecoration(
                      color: Colors.red,
                      shape: BoxShape.circle,
                    ),
                  )
                : null,
            isDark: isDark,
            onTap: () {
              _openProfilePage(
                MaterialPageRoute(builder: (_) => const ChatListScreen()),
              ).then((_) {
                _loadUnreadCount();
              });
            },
          ),
        ),
      _buildSettingsRow(
        child: _buildSettingsTile(
          icon: Icons.notifications_active_outlined,
          iconColor: Colors.orange,
          title: '通知',
          subtitle: messageEntryState.notificationSubtitle,
          trailing: messageEntryState.showNotificationBadge
              ? Container(
                  width: 8,
                  height: 8,
                  margin: const EdgeInsets.only(right: 8),
                  decoration: const BoxDecoration(
                    color: Colors.red,
                    shape: BoxShape.circle,
                  ),
                )
              : null,
          isDark: isDark,
          onTap: () {
            _openProfilePage(
              MaterialPageRoute(builder: (_) => const NotificationsScreen()),
            ).then((_) {
              _loadUnreadCount();
            });
          },
        ),
      ),
      _buildSettingsRow(
        child: _buildSettingsTile(
          icon: Icons.favorite_outline,
          iconColor: AppThemeTokens.of(context).primary,
          title: '收到的赞',
          subtitle: '查看谁赞了我的帖子和评论',
          isDark: isDark,
          onTap: () => _openProfilePage(
            MaterialPageRoute(builder: (_) => const LikesReceivedScreen()),
          ),
        ),
      ),
      _buildSettingsRow(
        child: _buildSettingsTile(
          icon: Icons.history_rounded,
          iconColor: const Color(0xFF3B82F6), // theme: fixed 个人中心功能识别色
          title: '浏览记录',
          subtitle: '查看我看过的资讯与帖子',
          isDark: isDark,
          onTap: () => _openProfilePage(
            MaterialPageRoute(builder: (_) => const BrowsingHistoryScreen()),
          ),
        ),
      ),
      _buildSettingsRow(
        child: _buildSettingsTile(
          icon: Icons.restaurant_outlined,
          iconColor: const Color(0xFFD97706), // theme: fixed 个人中心功能识别色
          title: '食堂评价',
          subtitle: '查看与管理我的历史评价',
          isDark: isDark,
          onTap: () async {
            if (!context.read<AuthProvider>().isLoggedIn) {
              Navigator.pushNamed(context, '/login');
              return;
            }
            await _openProfilePage(
              MaterialPageRoute(builder: (_) => const MyContentScreen(initialTabIndex: 3)),
            );
            if (mounted) await _fetchPostCount();
          },
        ),
      ),
      _buildSettingsRow(
        child: _buildSettingsTile(
          icon: Icons.rate_review_outlined,
          iconColor: AppThemeTokens.of(context).primary,
          title: '学科评价',
          subtitle: '查看与管理我的学科评价',
          isDark: isDark,
          onTap: () async {
            await _openProfilePage(
              MaterialPageRoute(
                builder: (_) => const MyContentScreen(initialTabIndex: 2),
              ),
            );
            if (mounted) await _fetchPostCount();
          },
        ),
      ),
    ];
    return _buildSectionLayout(context, '我的内容', items, isDark);
  }

  Future<void> _openFeedback({bool create = false}) async {
    var auth = context.read<AuthProvider>();
    if (!auth.isLoggedIn || auth.user == null) {
      // 登录成功后继续进入原本要打开的工单页，未登录（取消登录）则停在原处。
      await Navigator.pushNamed(context, '/login');
      if (!mounted) return;
      auth = context.read<AuthProvider>();
      if (!auth.isLoggedIn || auth.user == null) return;
    }
    await _openProfilePage(
      MaterialPageRoute(
        builder: (_) => create
            ? const FeedbackCreateScreen(initialRouteName: '我的 / 创建工单')
            : const FeedbackCenterScreen(),
      ),
    );
    if (mounted) _loadUnreadCount();
  }

  Widget _buildServiceAndSupportSection(BuildContext context, bool isDark) {
    final items = [
      _buildSettingsRow(
        child: _buildSettingsTile(
          icon: Icons.bug_report_outlined,
          iconColor: AppThemeTokens.of(context).primary,
          title: '创建工单',
          subtitle: '反馈 Bug 或提交功能建议',
          isDark: isDark,
          onTap: () => _openFeedback(create: true),
        ),
      ),
      _buildSettingsRow(
        child: _buildSettingsTile(
          icon: Icons.chat_bubble_outline_rounded,
          iconColor: AppThemeTokens.of(context).primary,
          title: '我的工单',
          subtitle: '查看处理进度与管理员回复',
          trailing: _feedbackUnreadCount > 0
              ? Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 3,
                      ),
                      decoration: BoxDecoration(
                        color: Colors.red.withValues(alpha: 0.16),
                        borderRadius: BorderRadius.circular(999),
                      ),
                      child: Text(
                        '$_feedbackUnreadCount',
                        style: const TextStyle(
                          color: Colors.red,
                          fontWeight: FontWeight.w700,
                          fontSize: 12,
                        ),
                      ),
                    ),
                    const SizedBox(width: 6),
                    const Icon(Icons.chevron_right),
                  ],
                )
              : null,
          isDark: isDark,
          onTap: () => _openFeedback(),
        ),
      ),
    ];
    return _buildSectionLayout(context, '服务与支持', items, isDark);
  }

  Widget _buildEduSection(
    BuildContext context,
    AuthProvider authProvider,
    bool isDark,
  ) {
    final eduProvider = context.watch<EduProvider>();
    final items = [
      _buildSettingsRow(
        child: _buildSettingsTile(
          icon: Icons.school,
          iconColor: eduProvider.isBound ? Colors.green : Colors.grey,
          title: '教务',
          subtitle: eduProvider.isBound
              ? [eduProvider.studentId, eduProvider.college]
                  .where((value) => value.isNotEmpty)
                  .join(' | ')
              : '绑定后可查询课表、成绩',
          isDark: isDark,
          onTap: () {
            _openProfilePage(
              MaterialPageRoute(builder: (_) => const EduScreen()),
            );
          },
        ),
      ),
      _buildSettingsRow(
        child: _buildSettingsTile(
          icon: _startupDestination == StartupDestinationMode.timetable
              ? Icons.calendar_today
              : _startupDestination == StartupDestinationMode.lastPage
                  ? Icons.restore
                  : Icons.home_rounded,
          iconColor: AppThemeTokens.of(context).primary,
          title: '启动页面',
          subtitle: switch (_startupDestination) {
            StartupDestinationMode.home => '首页',
            StartupDestinationMode.timetable => '课表',
            StartupDestinationMode.lastPage => '上次退出页面',
          },
          isDark: isDark,
          onTap: () => _showStartupDestinationPicker(isDark),
        ),
      ),
    ];
    return _buildSectionLayout(context, '教务', items, isDark);
  }

  void _showStartupDestinationPicker(bool isDark) {
    final colors = Theme.of(context).colorScheme;
    showModalBottomSheet<void>(
      context: context,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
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
                      const BorderRadius.vertical(top: Radius.circular(16))),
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

  Widget _buildSettingsSection(
    BuildContext context,
    ThemeProvider themeProvider,
    AuthProvider authProvider,
    bool isDark,
  ) {
    final items = [
      _buildSettingsRow(
        child: _buildSettingsTile(
          icon: Icons.palette_outlined,
          iconColor: AppThemeTokens.of(context).primary,
          title: '个性主题',
          subtitle: themeProvider.currentAppearanceSummary,
          isDark: isDark,
          onTap: () {
            _openProfilePage(
              MaterialPageRoute(
                builder: (_) => ThemeWorkshopScreen(
                  deviceSettingsBuilder: (_) =>
                      const AppearanceSettingsScreen(),
                ),
              ),
            );
          },
        ),
      ),
      _buildSettingsRow(
        child: _buildSettingsTile(
          icon: Icons.settings,
          iconColor: Colors.blueGrey,
          title: '设置',
          subtitle: '主题外观、关于应用、账号设置等',
          isDark: isDark,
          onTap: () {
            _openProfilePage(
              MaterialPageRoute(builder: (_) => const SettingsScreen()),
            );
          },
        ),
      ),
    ];
    return _buildSectionLayout(context, '设置', items, isDark);
  }

  // removed update checker methods

  Widget _buildSettingsCard(bool isDark, {required List<Widget> children}) {
    return GlassContainer(
      padding: EdgeInsets.zero,
      borderRadius: 18,
      blur: 12,
      opacity: 0.15,
      child: Column(children: children),
    );
  }

  /// Section 内的单行内容。Surface 由 _buildSectionLayout 统一承载。
  Widget _buildSettingsRow({required Widget child}) {
    return child;
  }

  Widget _buildSettingsTile({
    required IconData icon,
    required Color iconColor,
    required String title,
    String? subtitle,
    Widget? trailing,
    required bool isDark,
    VoidCallback? onTap,
  }) {
    // 功能识别色随主题的识别色协调强度向主色相靠拢。
    final tint = AppThemeStyle.of(context).identity(iconColor);
    return Material(
      color: Colors.transparent,
      child: InkWell(
        key: ValueKey('profile-entry-$title'),
        onTap: onTap,
        borderRadius: BorderRadius.circular(12),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          child: Row(
            children: [
              Container(
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                  color: tint.withValues(alpha: 0.1),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Icon(icon, color: tint, size: 20),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      title,
                      style: TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w500,
                        color: AppThemeTokens.of(context).textPrimary,
                      ),
                    ),
                    if (subtitle != null) ...[
                      const SizedBox(height: 2),
                      Text(
                        subtitle,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: AppThemeTokens.of(context).textSecondary,
                          fontSize: 11,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              if (trailing != null) trailing,
              if (trailing == null && onTap != null)
                Icon(
                  Icons.chevron_right,
                  size: 18,
                  color: AppThemeTokens.of(context).textTertiary,
                ),
            ],
          ),
        ),
      ),
    );
  }

  void _showAvatarPreview(BuildContext context, String url) {
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => ImageViewerScreen(
          items: [avatarViewerItem(url)],
          initialIndex: 0,
        ),
      ),
    );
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
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(
                    content: Text(
                      result.success ? '更新成功' : (result.errorMessage ?? '更新失败'),
                    ),
                    backgroundColor: result.success ? Colors.green : Colors.red,
                  ),
                );
              }
            },
            child: const Text('保存'),
          ),
        ],
      ),
    );
    controller.dispose();
  }

  void _showAvatarOptions(BuildContext context, AuthProvider authProvider) {
    final user = authProvider.user!;
    final epoch = authProvider.accountSessionEpoch;
    final minLevel = user.avatarAnimationMinLevel;
    final canUploadGif = minLevel > 0 && user.level >= minLevel;

    bool isCurrent() =>
        context.mounted && authProvider.accountSessionEpoch == epoch;

    Future<void> pickAndUpload(ImageSource source) async {
      Navigator.pop(context);
      final image = await ImagePicker().pickImage(source: source);
      if (image == null || !isCurrent()) return;

      final cropped = await ImageCropper().cropImage(
        sourcePath: image.path,
        aspectRatio: const CropAspectRatio(ratioX: 1, ratioY: 1),
        maxWidth: 1024,
        maxHeight: 1024,
        compressQuality: 85,
        uiSettings: [
          AndroidUiSettings(
            toolbarTitle: '裁剪头像',
            toolbarColor: Colors.black,
            toolbarWidgetColor: Colors.white,
            statusBarLight: false,
            backgroundColor: Colors.black,
            initAspectRatio: CropAspectRatioPreset.square,
            lockAspectRatio: true,
          ),
          IOSUiSettings(
            title: '裁剪头像',
            aspectRatioLockEnabled: true,
            resetButtonHidden: true,
          ),
        ],
      );

      if (cropped == null || !isCurrent()) return;

      final avatarBytes = await cropped.readAsBytes();
      if (avatarBytes.length > 10 * 1024 * 1024) {
        if (context.mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text('头像大小不能超过 10MB'),
              backgroundColor: Colors.red,
            ),
          );
        }
        return;
      }

      if (!isCurrent()) return;
      final result = await authProvider.updateAvatar(avatarBytes);
      if (isCurrent()) _reportAvatarUpdate(result);
    }

    Future<void> pickGif() async {
      Navigator.pop(context);
      final Uint8List bytes;
      try {
        final result = await FilePicker.platform.pickFiles(
          type: FileType.custom,
          allowedExtensions: const ['gif'],
          withData: kIsWeb,
        );
        if (result == null || !isCurrent()) return;
        if (result.files.single.size > 3 * 1024 * 1024) {
          _reportAvatarUpdate(AuthResult.failure('GIF 头像不能超过 3 MiB'));
          return;
        }
        bytes = await result.xFiles.single.readAsBytes();
      } catch (_) {
        if (isCurrent()) {
          _reportAvatarUpdate(AuthResult.failure('读取 GIF 失败，请重新选择'));
        }
        return;
      }
      if (!context.mounted || !isCurrent()) return;
      if (!_canPreviewAvatarGif(bytes)) {
        _reportAvatarUpdate(AuthResult.failure('请选择最长边不超过 512 像素的 GIF'));
        return;
      }
      final saved = await showAppDialog<bool>(
        context: context,
        barrierDismissible: false,
        builder: (_) => _AnimatedAvatarPreview(
          bytes: bytes,
          save: () => isCurrent()
              ? authProvider.updateAvatar(bytes, animated: true)
              : Future.value(AuthResult.failure('账号已切换，请重新选择头像')),
        ),
      );
      if (saved == true && isCurrent()) {
        _reportAvatarUpdate(AuthResult.success());
      }
    }

    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (context) => AppCardSurface(
        padding: const EdgeInsets.all(20),
        decoration: BoxDecoration(
          color: Theme.of(context).scaffoldBackgroundColor,
          borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.photo),
              title: const Text('从相册选择'),
              onTap: () => pickAndUpload(ImageSource.gallery),
            ),
            ListTile(
              leading: const Icon(Icons.camera_alt),
              title: const Text('拍照'),
              onTap: () => pickAndUpload(ImageSource.camera),
            ),
            if (minLevel > 0)
              ListTile(
                leading: Icon(
                    canUploadGif ? Icons.gif_box_outlined : Icons.lock_outline),
                title: const Text('动态头像'),
                subtitle: Text(canUploadGif
                    ? 'GIF · 3 MiB · 最长边 512 像素 · 最多 60 帧'
                    : 'Lv.$minLevel 解锁 · ${user.exp}/${User.userLevelThresholds[minLevel - 1]} 经验'),
                enabled: canUploadGif,
                onTap: canUploadGif ? pickGif : null,
              ),
          ],
        ),
      ),
    );
  }

  void _reportAvatarUpdate(AuthResult result) {
    if (result.success) {
      context.read<MessageProvider>().loadConversations(silent: true);
    }
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content:
          Text(result.success ? '头像更新成功' : (result.errorMessage ?? '头像更新失败')),
      backgroundColor: result.success ? Colors.green : Colors.red,
    ));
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
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: _buildSettingsCard(
            isDark,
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
                        icon: const Icon(
                          Icons.check_circle,
                          color: Colors.green,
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
                              SnackBar(
                                content: Text(message),
                                backgroundColor: Colors.green,
                              ),
                            );
                            auth.refreshUser();
                            setState(() {});
                          }
                        },
                      ),
                      IconButton(
                        icon: const Icon(Icons.cancel, color: Colors.red),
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
