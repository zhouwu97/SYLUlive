import 'dart:math' as math;

import 'package:flutter/foundation.dart' show precisionErrorTolerance;
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';

import '../../theme/app_theme_tokens.dart';
import '../../utils/app_navigator.dart';
import '../../utils/responsive_util.dart';
import 'theme_presentation.dart';
import 'themed_wallpaper_layer.dart';

/// 沉浸页头的 hero 位置登记。
///
/// hero 图画在页面背景层里（顶栏、搜索框、内容都叠在它上面），内容区只放一个锚点。
/// 锚点在每次滚动后的下一帧报告自己在屏幕上的底边位置，背景层据此让 hero 跟随内容
/// 视差上移并淡出。背景层不是内容的父级，所以用这个单例在两者之间传递位置。
class ThemeHeroController extends ChangeNotifier {
  ThemeHeroController._();

  static final ThemeHeroController instance = ThemeHeroController._();

  final Map<String, _ThemeHeroAnchorState> _anchors = {};
  final Map<String, double> _bottom = {};
  final Map<String, double> _restBottom = {};
  bool _measureScheduled = false;
  bool _removedAnchor = false;

  /// 锚点底边相对主路由的纵坐标，排除上方全局试用条。
  double? bottomOf(String slot) => _bottom[slot];

  /// 锚点静止（未滚动）时的底边位置，作为 hero 的完整高度。
  double? restBottomOf(String slot) => _restBottom[slot];

  void _register(String slot, _ThemeHeroAnchorState anchor) {
    _anchors[slot] = anchor;
    scheduleMeasure();
  }

  void _unregister(String slot, _ThemeHeroAnchorState anchor) {
    if (_anchors[slot] != anchor) return;
    _anchors.remove(slot);
    _bottom.remove(slot);
    _restBottom.remove(slot);
    _removedAnchor = true;
    scheduleMeasure();
  }

  /// 滚动或布局变化后调用；同一帧内多次调用只测量一次。
  void scheduleMeasure() {
    if (_measureScheduled || (_anchors.isEmpty && !_removedAnchor)) return;
    _measureScheduled = true;
    SchedulerBinding.instance.addPostFrameCallback((_) {
      _measureScheduled = false;
      var changed = _removedAnchor;
      _removedAnchor = false;
      for (final entry in _anchors.entries) {
        final measured = entry.value._measure();
        if (measured == null) continue;
        final (bottom, scrolled) = measured;
        // 静止位置 = 当前位置 + 已滚动距离；直接由滚动偏移推出，不受切页动画的瞬时位移影响。
        final rest = bottom + scrolled;
        // 页头完全离开后，视差和状态栏遮罩都已定格。保持坐标最新，
        // 只有滚回可见范围或布局改变时才触发页头重建。
        final previous = _bottom[entry.key];
        final previousRest = _restBottom[entry.key];
        if (previous == null ||
            previousRest == null ||
            (previousRest - rest).abs() > precisionErrorTolerance ||
            (previous != bottom &&
                math.max(previous, bottom) > 0)) {
          changed = true;
        }
        _bottom[entry.key] = bottom;
        _restBottom[entry.key] = rest;
      }
      if (changed) notifyListeners();
    });
  }
}

/// 内容区里的锚点：不占高度，放在页头信息的正下方，告诉背景层页头到哪里结束。
class ThemeHeroAnchor extends StatefulWidget {
  const ThemeHeroAnchor({super.key, required this.slot});

  final String slot;

  @override
  State<ThemeHeroAnchor> createState() => _ThemeHeroAnchorState();
}

class _ThemeHeroAnchorState extends State<ThemeHeroAnchor> {
  @override
  void initState() {
    super.initState();
    ThemeHeroController.instance._register(widget.slot, this);
  }

  @override
  void didUpdateWidget(ThemeHeroAnchor oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.slot != widget.slot) {
      ThemeHeroController.instance._unregister(oldWidget.slot, this);
      ThemeHeroController.instance._register(widget.slot, this);
    }
  }

  @override
  void dispose() {
    ThemeHeroController.instance._unregister(widget.slot, this);
    super.dispose();
  }

  /// 试用横条在 Navigator 外部，占据的高度不能再算进页头和吸顶切片。
  (double, double)? _measure() {
    if (!mounted) return null;
    final box = context.findRenderObject();
    if (box is! RenderBox || !box.hasSize || !box.attached) return null;
    final position = Scrollable.maybeOf(context)?.position;
    final scrolled = position != null && position.hasPixels
        ? math.max(0.0, position.pixels)
        : 0.0;
    final viewport = Navigator.maybeOf(context, rootNavigator: true)
        ?.context
        .findRenderObject();
    final bottom =
        box.localToGlobal(Offset(0, box.size.height), ancestor: viewport).dy;
    return (bottom, scrolled);
  }

  @override
  Widget build(BuildContext context) =>
      SizedBox(key: ValueKey('theme-hero-anchor-${widget.slot}'));
}

/// 把垂直滚动转成锚点重新测量。挂在主壳上，覆盖校园、我两个页签的滚动视图。
class ThemeHeroScrollListener extends StatelessWidget {
  const ThemeHeroScrollListener({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    return NotificationListener<ScrollNotification>(
      onNotification: (notification) {
        if (notification.metrics.axis == Axis.vertical) {
          ThemeHeroController.instance.scheduleMeasure();
        }
        return false;
      },
      child: NotificationListener<SizeChangedLayoutNotification>(
        onNotification: (_) {
          ThemeHeroController.instance.scheduleMeasure();
          return false;
        },
        child: child,
      ),
    );
  }
}

/// 背景层中的沉浸 hero。只在主壳当前页签对应的槽位为 immersive 且有页头背景或贴纸时绘制。
class ThemeHeroPane extends StatelessWidget {
  const ThemeHeroPane({super.key, required this.slot, required this.child});

  final String slot;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final immersive = ResponsiveUtil.useSideNavigation(context) &&
        ThemeHeaderFrame.immersiveEnabled(context, inHeroPane: true) &&
        ThemeHeaderResolved.of(context, slot).hasDecoration;
    return Stack(
      fit: StackFit.expand,
      children: [
        if (immersive)
          ClipRect(
            key: ValueKey('theme-hero-pane-$slot'),
            child: LayoutBuilder(
              builder: (context, constraints) => Stack(children: [
                ThemeHeroLayer(slot: slot, width: constraints.maxWidth),
              ]),
            ),
          ),
        KeyedSubtree(key: ValueKey('theme-hero-content-$slot'), child: child),
        if (immersive)
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            child: ThemeStatusBarScrim(slot: slot),
          ),
      ],
    );
  }
}

class ThemeHeroLayer extends StatelessWidget {
  const ThemeHeroLayer({super.key, this.slot, this.width});

  final String? slot;

  /// 分栏时 hero 所在栏的宽度；缺省为整屏宽。
  final double? width;

  /// hero 高度：盖住页头信息后继续向下延伸一段用于渐隐，不占用页面布局。
  /// 延伸量按页头图常用的 2.6:1 取，尽量露出完整画面。
  static double heightFor(double width, double contentHeight) =>
      contentHeight + (width / 2.6 - contentHeight).clamp(56.0, 120.0);

  static double scrollOpacity(double scrolled, double height) {
    final progress = (scrolled / (height * 0.7)).clamp(0.0, 1.0);
    return 1.0 - Curves.easeIn.transform(progress);
  }

  static String? slotForTab(int tab) => switch (tab) {
        3 => 'campus',
        4 => 'me',
        _ => null,
      };

  @override
  Widget build(BuildContext context) {
    final paneSlot = slot;
    if (paneSlot != null) return _buildSlot(context, paneSlot);
    if (ResponsiveUtil.useSideNavigation(context)) {
      return const SizedBox.shrink();
    }
    return ValueListenableBuilder<int>(
      valueListenable: currentHomeTabIndex,
      builder: (context, tab, _) {
        final slot = slotForTab(tab);
        if (slot == null) return const SizedBox.shrink();
        return _buildSlot(context, slot);
      },
    );
  }

  Widget _buildSlot(BuildContext context, String slot) {
    // 切换页签后重新测量一次，保活页签的锚点位置可能在后台变化过。
    ThemeHeroController.instance.scheduleMeasure();
    final resolved = ThemeHeaderResolved.of(context, slot);
    if (!resolved.hasDecoration) {
      return const SizedBox.shrink();
    }
    return ListenableBuilder(
      listenable: ThemeHeroController.instance,
      builder: (context, _) {
        final controller = ThemeHeroController.instance;
        final bottom = controller.bottomOf(slot);
        final rest = controller.restBottomOf(slot);
        if (bottom == null || rest == null || rest <= 0) {
          return const SizedBox.shrink();
        }
        final heroHeight =
            heightFor(width ?? MediaQuery.sizeOf(context).width, rest);
        final scrolled = (rest - bottom).clamp(0.0, heroHeight);
        // 视差：hero 以内容一半的速度上移；滚过 hero 高度的 70% 时完全淡出。
        final opacity = scrollOpacity(scrolled, heroHeight);
        if (opacity <= 0.01) return const SizedBox.shrink();
        return Positioned(
          left: 0,
          right: 0,
          top: MediaQuery.disableAnimationsOf(context) ? 0 : -scrolled * 0.5,
          height: heroHeight,
          child: Opacity(
            opacity: opacity,
            child: ThemeHeroArt(
              slot: slot,
              resolved: resolved,
              height: heroHeight,
              contentHeight: rest,
            ),
          ),
        );
      },
    );
  }
}

/// 校园、我两页没有吸顶顶栏：内容滚过 hero 后在状态栏后面补一条页面底色，
/// 卡片不会直接压在状态栏图标下面。首页顶栏自带底色，不用这里。
class ThemeStatusBarScrim extends StatelessWidget {
  const ThemeStatusBarScrim({super.key, this.slot});

  final String? slot;

  @override
  Widget build(BuildContext context) {
    final inset = MediaQuery.paddingOf(context).top;
    if (inset <= 0) return const SizedBox.shrink();
    final paneSlot = slot;
    if (paneSlot != null) return _buildSlot(context, paneSlot, inset);
    return ValueListenableBuilder<int>(
      valueListenable: currentHomeTabIndex,
      builder: (context, tab, _) {
        final slot = switch (tab) {
          3 => 'campus',
          4 => 'me',
          _ => null,
        };
        if (slot == null) return const SizedBox.shrink();
        return _buildSlot(context, slot, inset);
      },
    );
  }

  Widget _buildSlot(BuildContext context, String slot, double inset) {
    return ListenableBuilder(
      listenable: ThemeHeroController.instance,
      builder: (context, _) {
        final controller = ThemeHeroController.instance;
        final bottom = controller.bottomOf(slot);
        final rest = controller.restBottomOf(slot);
        if (bottom == null || rest == null || rest <= inset) {
          return const SizedBox.shrink();
        }
        // 锚点底边（信息卡上沿）离状态栏还剩 48 像素时开始补底色。
        final t = ((inset + 48 - bottom) / 48).clamp(0.0, 1.0);
        if (t <= 0) return const SizedBox.shrink();
        final background = AppThemeTokens.of(context).background;
        return IgnorePointer(
          child: SizedBox(
            height: inset,
            width: double.infinity,
            child: ColoredBox(
              color: background.withValues(alpha: 0.94 * t),
            ),
          ),
        );
      },
    );
  }
}

/// 页头图本体。只画图，不参与排版：上半段压一层淡底色保证文字可读，
/// 从页头信息中部开始变透明，露出后面真正的页面底色或壁纸，不留接缝。
class ThemeHeroArt extends StatelessWidget {
  const ThemeHeroArt({
    super.key,
    required this.slot,
    required this.resolved,
    required this.height,
    required this.contentHeight,
    this.barColor,
  });

  final String slot;
  final ThemeHeaderResolved resolved;
  final double height;

  /// 页头信息占用的高度，图在这之后渐隐到完全透明。
  final double contentHeight;

  /// 首页传入顶栏底色：图的下半段直接垫着分类和图标，底色要压重一些。
  final Color? barColor;

  @override
  Widget build(BuildContext context) {
    final bar = barColor;
    final wash = bar ?? AppThemeTokens.of(context).background;
    final rawBackground = resolved.background;
    final imagePath = rawBackground?['image'] as String?;
    final content = (contentHeight / height).clamp(0.0, 1.0);
    // 提前一点收完，边缘不留痕迹。
    final fadeStops = [0.0, content * 0.55, content, math.max(content, 0.96)];
    const fade = [0.0, 0.0, 0.45, 1.0];
    LinearGradient vertical(List<double> stops, List<Color> colors) =>
        LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          stops: stops,
          colors: colors,
        );

    Widget art = Stack(
      fit: StackFit.expand,
      children: [
        if (rawBackground != null && imagePath != null)
          ThemedWallpaperLayer(
            settings: <String, dynamic>{
              ...rawBackground,
              'portrait': imagePath,
              // hero 用渐隐处理边缘，不叠加整体遮罩。
              'scrim': 0.0,
            },
            imageProvider: resolved.assetResolver(imagePath),
          ),
        // 贴纸坐标按 hero 区域（整宽、整高）换算。
        if (resolved.stickers.isNotEmpty)
          ThemeHeaderDecorationArea(
            slot: '$slot-hero',
            layout: resolved.layout,
            background: null,
            stickers: resolved.stickers,
            assetResolver: resolved.assetResolver,
            transparent: true,
            boxHeight: height,
          ),
        DecoratedBox(
          decoration: BoxDecoration(
            gradient: vertical([
              0,
              content * 0.35,
              content * 0.75,
            ], [
              wash.withValues(alpha: 0.4),
              wash.withValues(alpha: bar == null ? 0.14 : 0.3),
              wash.withValues(alpha: bar == null ? 0.14 : 0.62),
            ]),
          ),
        ),
        // 首页后面就是纯色，直接盖同色渐变，滚动时不用离屏合成。
        if (bar != null)
          DecoratedBox(
            decoration: BoxDecoration(
              gradient: vertical(fadeStops,
                  [for (final t in fade) bar.withValues(alpha: t)]),
            ),
          ),
      ],
    );
    // 其余页面后面可能是壁纸，图本身要变透明。
    if (bar == null) {
      art = ShaderMask(
        blendMode: BlendMode.dstIn,
        shaderCallback: vertical(fadeStops, [
          for (final t in fade) Colors.black.withValues(alpha: 1 - t)
        ]).createShader,
        child: art,
      );
    }
    return ExcludeSemantics(
      child: IgnorePointer(
        child: RepaintBoundary(
          child: SizedBox(
            key: ValueKey('theme-hero-$slot'),
            height: height,
            child: art,
          ),
        ),
      ),
    );
  }
}

/// 首页的页头图。顶栏内的部分固定不动，顶栏以下的渐隐部分画在帖子后面，
/// 由页面按滚动距离淡出，所以拆成两段画。
class ThemeHomeHero extends StatelessWidget {
  const ThemeHomeHero({
    super.key,
    required this.width,
    required this.barHeight,
    required this.color,
    this.tail = false,
  });

  final double width;
  final double barHeight;
  final Color color;

  /// true 画顶栏以下的渐隐部分，false 只画顶栏内的部分；两者拼起来是同一张图。
  final bool tail;

  @override
  Widget build(BuildContext context) {
    final height = ThemeHeroLayer.heightFor(width, barHeight);
    return ClipRect(
      // 高度常带小数，末端 2 像素此时已完全盖住，裁掉免得边缘透出图的颜色。
      clipper: _HeroSlice(tail ? barHeight : 0, tail ? height - 2 : barHeight),
      child: OverflowBox(
        alignment: Alignment.topCenter,
        minHeight: height,
        maxHeight: height,
        child: ThemeHeroArt(
          slot: 'home',
          resolved: ThemeHeaderResolved.of(context, 'home'),
          height: height,
          contentHeight: barHeight,
          barColor: color,
        ),
      ),
    );
  }
}

class _HeroSlice extends CustomClipper<Rect> {
  const _HeroSlice(this.top, this.bottom);

  final double top;
  final double bottom;

  @override
  Rect getClip(Size size) => Rect.fromLTRB(0, top, size.width, bottom);

  @override
  bool shouldReclip(_HeroSlice old) => old.top != top || old.bottom != bottom;
}
