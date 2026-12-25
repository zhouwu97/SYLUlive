import 'package:flutter/material.dart';

import 'app_page_background.dart';
import 'global_background_wrapper.dart';

/// 二级页顶栏：内容滚到下面时在边缘淡出，不会被顶栏齐刷刷切断。
///
/// 淡出带画在顶栏下沿之外，不占布局；停在顶部时不显示，首张卡片保持原样。
class FadingAppBar extends StatefulWidget implements PreferredSizeWidget {
  const FadingAppBar({super.key, required this.child});

  final PreferredSizeWidget child;

  @override
  Size get preferredSize => child.preferredSize;

  @override
  State<FadingAppBar> createState() => _FadingAppBarState();
}

class _FadingAppBarState extends State<FadingAppBar> {
  static const _extent = 16.0;

  ScrollNotificationObserverState? _observer;
  bool _scrolled = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _observer?.removeListener(_onScroll);
    _observer = ScrollNotificationObserver.maybeOf(context);
    _observer?.addListener(_onScroll);
  }

  @override
  void dispose() {
    _observer?.removeListener(_onScroll);
    super.dispose();
  }

  void _onScroll(ScrollNotification notification) {
    if (notification.depth != 0 || notification.metrics.axis != Axis.vertical) {
      return;
    }
    final scrolled = notification.metrics.extentBefore > 0;
    if (scrolled != _scrolled) setState(() => _scrolled = scrolled);
  }

  @override
  Widget build(BuildContext context) {
    final height =
        widget.preferredSize.height + MediaQuery.paddingOf(context).top;
    return Stack(
      fit: StackFit.passthrough,
      clipBehavior: Clip.none,
      children: [
        widget.child,
        if (_scrolled)
          Positioned(
            left: 0,
            right: 0,
            bottom: -_extent,
            height: _extent,
            child: IgnorePointer(child: _fade(context, height)),
          ),
      ],
    );
  }

  Widget _fade(BuildContext context, double headerHeight) {
    if (!AppPageBackground.showsWallpaper(context)) {
      final color = Scaffold.maybeOf(context)?.widget.backgroundColor ??
          Theme.of(context).scaffoldBackgroundColor;
      return DecoratedBox(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [color, color.withValues(alpha: 0)],
          ),
        ),
      );
    }
    // 壁纸页的顶栏是透明的，淡出带重画同一位置的背景，接缝处颜色一致。
    final size = MediaQuery.sizeOf(context);
    return ShaderMask(
      blendMode: BlendMode.dstIn,
      shaderCallback: (rect) => const LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [Colors.black, Colors.transparent],
      ).createShader(rect),
      child: ClipRect(
        child: OverflowBox(
          alignment: Alignment.topLeft,
          minWidth: size.width,
          maxWidth: size.width,
          minHeight: size.height,
          maxHeight: size.height,
          child: Transform.translate(
            offset: Offset(0, -headerHeight),
            child: const CustomBackgroundLayer(),
          ),
        ),
      ),
    );
  }
}
