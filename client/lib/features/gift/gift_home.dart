import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:shenliyuan/theme/app_icons.dart';
import 'package:provider/provider.dart';

import '../../platform/contracts/preferences_store.dart';
import '../../providers/auth_provider.dart';
import '../../providers/post_provider.dart';
import '../../screens/edu_screen.dart';
import '../../services/app_update_coordinator.dart';
import '../../services/publish_session_scope.dart';
import '../../theme/app_motion.dart';
import '../../widgets/security_session_guard.dart';
import 'gift_controller.dart';
import 'gift_repository.dart';
import 'gift_scene.dart';

/// 放在首页信息流那一栏，兼顾平板分栏与非路由形式的详情页。
class GiftHome extends StatelessWidget {
  const GiftHome({
    super.key,
    required this.sort,
    required this.hasDetail,
    required this.noticesReady,
    required this.fabVisible,
    required this.onSceneChanged,
  });

  final String sort;
  final bool hasDetail;
  final ValueListenable<int?> noticesReady;
  final ValueListenable<bool> fabVisible;
  final ValueChanged<bool> onSceneChanged;

  @override
  Widget build(BuildContext context) {
    final auth = context.watch<AuthProvider>();
    final user = auth.user;
    if (!auth.isLoggedIn || user == null) return const SizedBox.shrink();
    final epoch = auth.accountSessionEpoch;
    final feedReady = context.select<PostProvider, bool>(
      (posts) => posts.hasLoadedFor(1, sort: sort),
    );
    return Positioned(
      left: 16,
      bottom: MediaQuery.paddingOf(context).bottom + 16,
      child: _AccountGift(
        key: ValueKey((user.id, epoch)),
        auth: auth,
        session:
            PublishSessionScope(accountId: user.id, accountSessionEpoch: epoch),
        feedReady: feedReady,
        hasDetail: hasDetail,
        noticesReady: noticesReady,
        fabVisible: fabVisible,
        onSceneChanged: onSceneChanged,
      ),
    );
  }
}

class _AccountGift extends StatefulWidget {
  const _AccountGift({
    required super.key,
    required this.auth,
    required this.session,
    required this.feedReady,
    required this.hasDetail,
    required this.noticesReady,
    required this.fabVisible,
    required this.onSceneChanged,
  });

  final AuthProvider auth;
  final PublishSessionScope session;
  final bool feedReady, hasDetail;
  final ValueListenable<int?> noticesReady;
  final ValueListenable<bool> fabVisible;
  final ValueChanged<bool> onSceneChanged;

  @override
  State<_AccountGift> createState() => _AccountGiftState();
}

class _AccountGiftState extends State<_AccountGift>
    with WidgetsBindingObserver {
  late final _controller = GiftController(
      GiftRepository(widget.auth.dio, widget.session),
      isCurrent: () => _owns);
  GiftPrompt? _prompt;
  bool _wasVisible = false;
  bool _resumed = false;
  bool _loading = false;
  Timer? _delay;
  PageRoute<void>? _scene;

  bool get _owns =>
      mounted && SecuritySessionGuard.owns(widget.auth, widget.session);
  bool get _visible =>
      _owns &&
      _scene == null &&
      !widget.hasDetail &&
      TickerMode.valuesOf(context).enabled &&
      ModalRoute.isCurrentOf(context) == true &&
      _onScreen(WidgetsBinding.instance.lifecycleState);
  // 分屏失焦、下拉通知栏时首页仍可见，入口保持原样。
  static bool _onScreen(AppLifecycleState? state) =>
      state == AppLifecycleState.resumed || state == AppLifecycleState.inactive;
  bool get _authorized =>
      !_controller.available ||
      !_controller.campaign.test ||
      widget.auth.user?.isSuperAdmin == true;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _resumed = true;
    } else {
      _cancelDelay();
    }
    setState(() {});
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _cancelDelay();
    _controller.dispose();
    final old = _scene;
    if (old != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (old.isActive) old.navigator?.removeRoute(old);
      });
    }
    super.dispose();
  }

  void _cancelDelay() {
    _delay?.cancel();
    _delay = null;
  }

  Future<void> _load() async {
    if (!_visible || !widget.feedReady || _controller.busy) return;
    final update = context.read<AppUpdateCoordinator>();
    await update.startDeferredInitialCheck();
    if (!_owns) return;
    final store = await AppPreferencesStore.getInstance();
    if (!_owns) return;
    _prompt = GiftPrompt(store, widget.session.accountId);
    await _controller.refresh();
  }

  bool get _updatesDone {
    final u = context.read<AppUpdateCoordinator>();
    return !u.isPromptActive &&
        !u.isRequired &&
        !u.shouldPromptBeta &&
        !u.shouldPromptFailure &&
        !u.shouldPromptInstall &&
        !u.shouldPromptOptional;
  }

  bool get _canPresent =>
      _visible &&
      widget.feedReady &&
      widget.fabVisible.value &&
      _authorized &&
      _updatesDone &&
      widget.noticesReady.value == widget.session.accountSessionEpoch;

  bool get _auto =>
      _controller.available &&
      !_controller.refreshFailed &&
      WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed &&
      _authorized &&
      _prompt!.canShow(
        campaignId: _controller.campaign.id,
        now: DateTime.now(),
        homeVisible: _visible && widget.fabVisible.value,
        feedReady: widget.feedReady,
        updatesDone: _updatesDone,
        noticesDone:
            widget.noticesReady.value == widget.session.accountSessionEpoch,
        skinReady: !_controller.busy && !_controller.skinFailed,
      );

  Future<void> _open() async {
    _cancelDelay();
    if (!_canPresent || _controller.busy) return;
    if (!await _controller.prepareOpen() || !mounted || !_canPresent) return;
    final navigator = Navigator.of(context);
    final auth = widget.auth;
    final session = widget.session;
    final test = _controller.campaign.test;
    final route = PageRouteBuilder<void>(
      settings: const RouteSettings(name: '/gift'),
      opaque: false,
      transitionDuration: Duration.zero,
      reverseTransitionDuration: Duration.zero,
      pageBuilder: (_, __, ___) => SecuritySessionGuard(
        dialog: false,
        auth: auth,
        session: session,
        requireSuperAdmin: test,
        child: GiftScene(
            controller: _controller,
            onConnect: () async {
              if (!_owns) return;
              await navigator.push(
                  MaterialPageRoute<void>(builder: (_) => const EduScreen()));
              if (_owns) await auth.refreshUser();
            }),
      ),
    );
    _scene = route;
    final onSceneChanged = widget.onSceneChanged;
    final closed = navigator.push(route);
    onSceneChanged(true);
    unawaited(_prompt!.markShown(_controller.campaign.id, DateTime.now()));
    await closed;
    onSceneChanged(false);
    if (mounted) setState(() => _scene = null);
  }

  @override
  Widget build(BuildContext context) {
    final updates = context.watch<AppUpdateCoordinator>();
    return ListenableBuilder(
      listenable: Listenable.merge(
          [widget.noticesReady, widget.fabVisible, _controller]),
      builder: (context, _) {
        final visible = _visible && widget.feedReady;
        final entered = visible && !_wasVisible;
        _wasVisible = visible;
        if (visible && !_loading) {
          final check = _controller.shouldRefreshHome(
              entered: entered, resumed: _resumed);
          _resumed = false;
          if (check) {
            _loading = true;
            WidgetsBinding.instance.addPostFrameCallback((_) async {
              if (!mounted) return;
              await _load();
              if (mounted) setState(() => _loading = false);
            });
          }
        }
        if (_loading) {
          return _controller.loadingSkin &&
                  _visible &&
                  widget.fabVisible.value &&
                  !updates.isPromptActive
              ? _GiftPill(controller: _controller, onPressed: null)
              : const SizedBox.shrink();
        }
        if (_auto) {
          _delay ??= Timer(const Duration(milliseconds: 900), () {
            _delay = null;
            if (mounted && _auto) _open();
          });
          return const SizedBox.shrink();
        }
        _cancelDelay();
        if (!_visible ||
            !widget.fabVisible.value ||
            !_authorized ||
            (!_controller.available && !_controller.skinFailed) ||
            updates.isPromptActive) {
          return const SizedBox.shrink();
        }
        return _GiftPill(
            controller: _controller, onPressed: _canPresent ? _open : null);
      },
    );
  }
}

class _GiftPill extends StatelessWidget {
  const _GiftPill({required this.controller, required this.onPressed});
  final GiftController controller;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final closed = controller.skin['closed.webp'];
    final loading = controller.loadingSkin;
    final title = loading
        ? '礼盒加载中…'
        : controller.refreshFailed
            ? (controller.busy ? '加载中…' : '重试加载礼盒')
            : controller.entry == null
                ? '拆开礼盒'
                : '节日礼盒';
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: .6, end: 1),
      duration: AppMotion.reducedMotion(context)
          ? Duration.zero
          : const Duration(milliseconds: 420),
      curve: Curves.easeOutBack,
      builder: (_, value, child) => Transform.scale(scale: value, child: child),
      child: Material(
        elevation: 4,
        shadowColor: dark ? Colors.black : const Color(0x241b2440),
        color: dark ? const Color(0xff2b2f37) : Colors.white,
        shape: const StadiumBorder(),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onPressed,
          child: Container(
            height: 48,
            constraints: const BoxConstraints(maxWidth: 188),
            padding: const EdgeInsets.only(left: 8, right: 16),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              if (loading)
                const Padding(
                    padding: EdgeInsets.symmetric(horizontal: 6),
                    child: SizedBox.square(
                        dimension: 18,
                        child: CircularProgressIndicator(strokeWidth: 2)))
              else if (closed != null)
                Image.memory(closed,
                    height: 47, cacheHeight: 141, excludeFromSemantics: true)
              else
                const Icon(AppIcons.refresh, size: 22),
              const SizedBox(width: 6),
              Flexible(
                  child: Text(title,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                        color: dark
                            ? const Color(0xffeceef2)
                            : const Color(0xff191b1f),
                      ))),
            ]),
          ),
        ),
      ),
    );
  }
}
