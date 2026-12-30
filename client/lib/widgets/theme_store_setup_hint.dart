import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../features/theme_pack/theme_store_screen.dart';
import '../providers/theme_provider.dart';
import 'setup_hint_card.dart';

/// 首次使用时的主题商城引导，复用底栏首次提示的延迟展示与防重复逻辑。
class ThemeStoreSetupHint extends StatefulWidget {
  const ThemeStoreSetupHint({
    super.key,
    this.eligible = true,
    this.next = const SizedBox.shrink(),
  });

  final bool eligible;

  /// 这张提示看过之后再轮到的下一张，避免两张叠在一起。
  final Widget next;

  @override
  State<ThemeStoreSetupHint> createState() => _ThemeStoreSetupHintState();
}

class _ThemeStoreSetupHintState extends State<ThemeStoreSetupHint>
    with WidgetsBindingObserver {
  Timer? _delay;
  bool _visible = false;
  bool _dismissed = false;

  bool get _canShow =>
      widget.eligible &&
      (ModalRoute.of(context)?.isCurrent ?? true) &&
      (WidgetsBinding.instance.lifecycleState == null ||
          WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _delay?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  void _dismiss(ThemeProvider theme) {
    setState(() {
      _visible = false;
      _dismissed = true;
    });
    unawaited(theme.dismissThemeStoreSetupHint());
  }

  @override
  Widget build(BuildContext context) {
    final theme = context.watch<ThemeProvider>();
    if (!_canShow || theme.isInTrial) {
      _delay?.cancel();
      _delay = null;
      return const SizedBox.shrink();
    }
    if (!_visible &&
        !_dismissed &&
        theme.showThemeStoreSetupHint &&
        _delay == null) {
      // 等待启动路由与弹窗稳定后再展示，避免遮挡或误消费。
      _delay = Timer(const Duration(milliseconds: 800), () {
        _delay = null;
        if (!mounted || !_canShow || !theme.showThemeStoreSetupHint) return;
        setState(() => _visible = true);
        // 展示即落盘，进程被杀重启后不再重复弹出。
        unawaited(theme.markThemeStoreSetupHintSeen());
      });
    }
    if (!_visible) {
      return theme.showThemeStoreSetupHint
          ? const SizedBox.shrink()
          : widget.next;
    }
    return SetupHintCard(
      title: '发现主题商城',
      message: '在主题商城用 3 张补签卡购买喜欢的主题，前往主题仓库试用、切换和免费更新。',
      actionLabel: '逛商城',
      onDismiss: () => _dismiss(theme),
      onAction: () {
        _dismiss(theme);
        Navigator.of(context).push(MaterialPageRoute<void>(
            builder: (_) => const ThemeStoreScreen()));
      },
    );
  }
}
