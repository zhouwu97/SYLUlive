part of '../shuitie_screen.dart';

extension _ServiceDrawer on _ShuitieScreenState {
  void _openMessages() {
    final auth = context.read<AuthProvider>();
    if (!auth.isLoggedIn) {
      Navigator.pushNamed(context, '/login');
      return;
    }
    if (!PrivateChatPolicy.enabled) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text(PrivateChatPolicy.disabledHint)),
      );
      return;
    }
    Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => const ChatListScreen()),
    );
  }

  void _openWaterSectionDirectoryKeepingPanel() {
    _openPageKeepingPanel(const WaterSectionDirectoryScreen());
  }

  void _openWaterSectionKeepingPanel(WaterSection section) {
    _openPageKeepingPanel(WaterCategoryFeedRoute.fromSection(section));
  }

  /// 打开页面但不关闭校园服务侧边栏：直接在 rootNavigator 上 push，
  /// 返回时露出下方仍在的侧边栏。与社区版块入口行为一致。
  void _openPageKeepingPanel(Widget page) {
    Navigator.of(context, rootNavigator: true).push(_panelRoute(page));
  }

  /// 侧边栏只占屏宽 86%，页面一旦带透明度过渡（含系统预测返回松手后的
  /// 淡出），侧边栏、遮罩和首页会透过页面叠出残影；因此整页不透明地横向
  /// 滑入滑出。
  Route<T> _panelRoute<T>(Widget page) {
    return PageRouteBuilder<T>(
      transitionDuration: AppMotion.page,
      reverseTransitionDuration: AppMotion.page,
      pageBuilder: (_, __, ___) => page,
      transitionsBuilder: (context, animation, _, child) {
        if (AppMotion.reducedMotion(context)) return child;
        return SlideTransition(
          position: Tween<Offset>(
            begin: const Offset(1, 0),
            end: Offset.zero,
          ).animate(CurvedAnimation(
            parent: animation,
            curve: AppMotion.incoming,
            reverseCurve: AppMotion.outgoing,
          )),
          child: child,
        );
      },
    );
  }

  void _openCheckInCalendar() {
    final auth = context.read<AuthProvider>();
    final page = auth.isLoggedIn
        ? CheckInCalendarScreen(autoCheckIn: !_feed.checkedIn)
        : const LoginScreen();
    Navigator.of(context, rootNavigator: true)
        .push(MaterialPageRoute(builder: (_) => page))
        .then((_) {
      if (mounted && auth.isLoggedIn) {
        unawaited(_feed.ensureCheckinStatusLoaded(force: true));
      }
    });
  }

  /// 打开成绩页（保留侧边栏），未登录时先去登录页。
  void _openGradeKeepingPanel() {
    final auth = context.read<AuthProvider>();
    _openPageKeepingPanel(auth.isLoggedIn && auth.user != null
        ? const EduGradeScreen()
        : const LoginScreen());
  }

  Future<void> _openHomeServicePanel() async {
    final auth = context.read<AuthProvider>();
    final needsCheckinLoad = auth.isLoggedIn && !_feed.checkinStatusLoaded;
    if (needsCheckinLoad) {
      unawaited(_feed.ensureCheckinStatusLoaded());
    }

    final themeProvider = context.read<ThemeProvider>();
    final isCustomMode = !themeProvider.isCleanBackgroundMode;
    final reduceMotion = AppMotion.reducedMotion(context);

    await showGeneralDialog(
      context: context,
      useRootNavigator: true,
      barrierDismissible: true,
      barrierLabel: '关闭校园服务',
      barrierColor: Colors.black.withValues(alpha: isCustomMode ? 0.22 : 0.28),
      transitionDuration: reduceMotion ? Duration.zero : AppMotion.overlay,
      pageBuilder: (dialogContext, animation, _) {
        final width = MediaQuery.sizeOf(dialogContext).width;

        final panel = Material(
          color: Colors.transparent,
          child: SizedBox(
            width: (width * 0.86).clamp(0.0, 390.0),
            height: double.infinity,
            child: StatefulBuilder(
              builder: (dialogCtx, setDialogState) {
                _feed.onCheckinStatusUpdated = () {
                  if (dialogCtx.mounted) {
                    setDialogState(() {});
                  }
                };
                return HomeServiceDrawer(
                  checkedIn: _feed.checkedIn,
                  streakDays: _feed.streakDays,
                  checkInLoading: _feed.checkinStatusLoading && auth.isLoggedIn,
                  checkInError: _feed.checkinStatusError && auth.isLoggedIn,
                  onRetryCheckIn: () =>
                      _feed.ensureCheckinStatusLoaded(force: true),
                  showCheckInDot: _feed.showCheckInDot,
                  announcements: _feed.announcements,
                  unreadAnnouncements: _feed.unreadAnnouncements,
                  waterSections:
                      context.read<WaterSectionProvider>().activeSections,
                  onCheckIn: () {
                    _closePanelThenOpen(dialogContext, _openCheckInCalendar);
                  },
                  onOpenToolbox: () {
                    _openPageKeepingPanel(const ToolboxScreen());
                  },
                  onOpenAnnouncements: _openAnnouncements,
                  onOpenCompetitions: () {
                    _openPageKeepingPanel(const CompetitionCenterScreen());
                  },
                  onOpenGrades: () {
                    _openGradeKeepingPanel();
                  },
                  onOpenExamSchedule: () {
                    _openPageKeepingPanel(const ExamScheduleScreen());
                  },
                  onOpenFeedback: () {
                    _openPageKeepingPanel(const FeedbackCenterScreen());
                  },
                  onOpenWaterSectionDirectory: () {
                    _openWaterSectionDirectoryKeepingPanel();
                  },
                  onOpenWaterSection: (WaterSection section) {
                    _openWaterSectionKeepingPanel(section);
                  },
                );
              },
            ),
          ),
        );

        // 按侧栏自身宽度滑动，卡片材质在过渡中保持稳定。
        return Align(
          alignment: Alignment.centerLeft,
          child: reduceMotion
              ? panel
              : SlideTransition(
                  position: Tween<Offset>(
                    begin: const Offset(-1, 0),
                    end: Offset.zero,
                  ).chain(CurveTween(curve: AppMotion.incoming)).animate(
                        animation,
                      ),
                  child: panel,
                ),
        );
      },
      transitionBuilder: (_, __, ___, child) => child,
    );
    _feed.onCheckinStatusUpdated = null;
  }

  Future<void> _openAnnouncements() async {
    await Navigator.of(context, rootNavigator: true).push(
      _panelRoute<void>(
        AnnouncementScreen(onAnnouncementRead: _handleAnnouncementRead),
      ),
    );
    if (mounted) await _feed.loadAnnouncements();
  }

  void _handleAnnouncementRead(int announcementId) {
    if (!mounted) return;
    _redraw(() {
      _feed.unreadAnnouncements
          .removeWhere((item) => item.id == announcementId);
    });
  }

  void _closePanelThenOpen(BuildContext dialogContext, VoidCallback openPage) {
    Navigator.of(dialogContext, rootNavigator: true).pop();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) openPage();
    });
  }
}
