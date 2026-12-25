import 'dart:math' as math;
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:timetable/campus_theme.dart' show AppPalette, AppThemeTokens;
import '../../widgets/app_card.dart';
import '../../widgets/opacity_safe_backdrop_filter.dart';
import 'agent_motion.dart';

class AgentStyle extends InheritedWidget {
  const AgentStyle({super.key, required this.wallpaper, required super.child});
  final bool wallpaper;
  static bool wall(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<AgentStyle>()?.wallpaper ??
      false;
  @override
  bool updateShouldNotify(AgentStyle oldWidget) =>
      wallpaper != oldWidget.wallpaper;

  static ThemeData plain(ThemeData theme) {
    final dark = theme.brightness == Brightness.dark;
    final p = AppPalette.defaults(theme.brightness).copyWith(
        primary: Color(dark ? 0xff7ab0ff : 0xff2a6feb),
        primaryContainer: Color(dark ? 0xff22314a : 0xffe4eefe),
        onPrimary: dark ? const Color(0xff0b1f3f) : Colors.white,
        fill: dark ? const Color(0xff2f6fe8) : null,
        onFill: dark ? Colors.white : null,
        textPrimary: Color(dark ? 0xfff2f4f3 : 0xff1c1c1e),
        textSecondary: Color(dark ? 0xffadaeb6 : 0xff5c5d66),
        textTertiary: Color(dark ? 0xff8f9099 : 0xff6c6d77),
        divider: Color(dark ? 0xff2c3036 : 0xffe5e5ea),
        surfaceMuted: Color(dark ? 0xff2a2e35 : 0xfff2f2f7),
        cardBorder: Color(dark ? 0xff33373d : 0xffe5e5ea),
        background: dark ? const Color(0xff14161a) : Colors.white,
        card: dark ? const Color(0xff1e2126) : Colors.white,
        surface: dark ? const Color(0xff1e2126) : Colors.white);
    return theme.copyWith(
        extensions: [
          ...theme.extensions.values.where((e) => e is! AppPalette),
          p
        ],
        scaffoldBackgroundColor: p.background,
        colorScheme: theme.colorScheme.copyWith(
            primary: p.primary, onSurface: p.textPrimary, surface: p.surface));
  }
}

class AgentGlass extends StatelessWidget {
  const AgentGlass({
    super.key,
    this.radius = 22,
    required this.child,
    this.menu = false,
    this.raised = false,
  });
  final double radius;
  final Widget child;

  /// 弹出菜单：通透的毛玻璃，背后的页面透出来。
  final bool menu;

  /// 输入框：描边稍深、影子稍大。
  final bool raised;

  static ui.ImageFilter filter(double blur, double saturation) {
    final s = saturation, r = .2126 * (1 - s), g = .7152 * (1 - s);
    final b = .0722 * (1 - s);
    return ui.ImageFilter.compose(
      outer: ColorFilter.matrix([
        r + s, g, b, 0, 0, //
        r, g + s, b, 0, 0, //
        r, g, b + s, 0, 0, //
        0, 0, 0, 1, 0,
      ]),
      inner: ui.ImageFilter.blur(
        sigmaX: blur / 2,
        sigmaY: blur / 2,
        tileMode: TileMode.clamp,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final r = BorderRadius.circular(radius);
    final shadows = menu
        ? [
            BoxShadow(
              color: Colors.black.withValues(alpha: dark ? .4 : .06),
              blurRadius: 32,
              // 阴影只留在轮廓外，避免被毛玻璃采样后再盖一层暗底。
              blurStyle: BlurStyle.outer,
            ),
          ]
        : [
            BoxShadow(
              color: Colors.black.withValues(alpha: dark ? .3 : .04),
              blurRadius: 2,
              offset: const Offset(0, 1),
            ),
            BoxShadow(
              color: Colors.black.withValues(
                alpha: dark ? .35 : (raised ? .05 : .035),
              ),
              blurRadius: raised ? 20 : 10,
              offset: Offset(0, raised ? 6 : 2),
            ),
          ];

    final wall = AgentStyle.wall(context);
    final t = AppThemeTokens.of(context);
    final panel = DecoratedBox(
        decoration: BoxDecoration(
            borderRadius: r,
            color:
                wall ? t.surface.withValues(alpha: menu ? .85 : .92) : t.card,
            border: Border.all(
                width: wall ? .5 : .6,
                color:
                    wall ? Colors.black.withValues(alpha: .07) : t.cardBorder)),
        child: child);
    return DecoratedBox(
        decoration: BoxDecoration(borderRadius: r, boxShadow: shadows),
        child: wall
            ? ClipRRect(
                borderRadius: r,
                child: OpacitySafeBackdropFilter(
                    filter: filter(menu ? 40 : 18, 1.6), child: panel))
            : panel);
  }
}

double agentHeaderHeight(BuildContext context) =>
    math.max(44.0, MediaQuery.paddingOf(context).top + 8) + 44;

class AgentLayout extends StatelessWidget {
  const AgentLayout(
      {super.key,
      required this.quota,
      required this.onClear,
      this.onTitle,
      required this.content,
      required this.composer,
      this.menu,
      this.dismiss,
      this.headerBackdrop,
      this.right = false});
  final String quota;
  final VoidCallback? onClear, onTitle, dismiss;
  final Widget content, composer;
  final Widget? menu, headerBackdrop;
  final bool right;
  @override
  Widget build(BuildContext context) {
    final t = AppThemeTokens.of(context);
    final inset = MediaQuery.paddingOf(context);
    final still = MediaQuery.disableAnimationsOf(context);
    final top = math.max(44.0, inset.top + 8);
    Widget action(String title, IconData icon, VoidCallback? tap) =>
        AiPressable(
            tooltip: title,
            onTap: tap,
            child: AgentGlass(
                child: SizedBox.square(
                    dimension: 44,
                    child: Icon(icon,
                        color: tap == null ? t.textTertiary : t.textPrimary,
                        size: 22))));
    return PopScope(
        canPop: menu == null,
        onPopInvokedWithResult: (popped, _) {
          if (!popped) dismiss?.call();
        },
        child: AppSolidSurfaceScope(
            child: SafeArea(
                top: false,
                bottom: false,
                child: Column(children: [
                  Expanded(
                      child: Stack(fit: StackFit.expand, children: [
                    content,
                    // 只对页头的背景副本做渐隐，避免 ShaderMask 的离屏层隔断阅读面和壁纸之间的模糊采样。
                    Positioned(
                        top: 0,
                        left: 0,
                        right: 0,
                        height: top + 76,
                        child: IgnorePointer(
                            child: ShaderMask(
                                blendMode: BlendMode.dstIn,
                                shaderCallback: (bounds) => LinearGradient(
                                        begin: Alignment.topCenter,
                                        end: Alignment.bottomCenter,
                                        colors: const [
                                          Colors.black,
                                          Colors.transparent
                                        ],
                                        stops: [
                                          (top + 44) / bounds.height,
                                          1
                                        ]).createShader(bounds),
                                child: ClipRect(
                                    child: OverflowBox(
                                        alignment: Alignment.topCenter,
                                        minHeight:
                                            MediaQuery.sizeOf(context).height,
                                        maxHeight:
                                            MediaQuery.sizeOf(context).height,
                                        child: headerBackdrop ??
                                            ColoredBox(
                                                color: t.background)))))),
                    Positioned(
                        top: top,
                        left: 16,
                        right: 16,
                        child: Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              action('返回', Icons.arrow_back_ios_new_rounded,
                                  () => Navigator.maybePop(context)),
                              Flexible(
                                  child: AiPressable(
                                      tooltip: '记忆和历史对话',
                                      onTap: onTitle,
                                      child: AgentGlass(
                                          child: Container(
                                              constraints: BoxConstraints(
                                                  minHeight: 44,
                                                  minWidth:
                                                      AgentStyle.wall(context)
                                                          ? 128
                                                          : 116),
                                              padding:
                                                  const EdgeInsets.symmetric(
                                                      horizontal: 10),
                                              child: Row(
                                                  mainAxisSize:
                                                      MainAxisSize.min,
                                                  mainAxisAlignment:
                                                      MainAxisAlignment.center,
                                                  children: [
                                                    Flexible(
                                                        child: Column(
                                                            mainAxisSize:
                                                                MainAxisSize
                                                                    .min,
                                                            mainAxisAlignment:
                                                                MainAxisAlignment
                                                                    .center,
                                                            children: [
                                                          Text('校园助手',
                                                              style: TextStyle(
                                                                  fontSize: 15,
                                                                  height: 1.32,
                                                                  fontWeight:
                                                                      FontWeight
                                                                          .w600,
                                                                  color: t
                                                                      .textPrimary)),
                                                          Text(quota,
                                                              style: TextStyle(
                                                                  fontSize:
                                                                      10.5,
                                                                  height: 1.35,
                                                                  color: t
                                                                      .textSecondary))
                                                        ])),
                                                    const SizedBox(width: 6),
                                                    Icon(
                                                        Icons
                                                            .keyboard_arrow_down_rounded,
                                                        size: 16,
                                                        color: t.textSecondary)
                                                  ]))))),
                              action('新对话', Icons.edit_square, onClear)
                            ])),
                    if (menu != null) ...[
                      GestureDetector(
                          behavior: HitTestBehavior.opaque, onTap: dismiss),
                      Positioned.fill(
                          left: 16,
                          right: 16,
                          bottom: right ? 26 : 12,
                          child: Align(
                              alignment: right
                                  ? Alignment.bottomRight
                                  : Alignment.bottomLeft,
                              child: TweenAnimationBuilder<double>(
                                  key: ValueKey(right),
                                  duration: const Duration(milliseconds: 220),
                                  tween: Tween(begin: 0, end: 1),
                                  builder: (_, value, child) => Opacity(
                                      opacity:
                                          Curves.easeOutCubic.transform(value),
                                      child: Transform.scale(
                                          alignment: right
                                              ? Alignment.bottomRight
                                              : Alignment.bottomLeft,
                                          scale: still
                                              ? 1
                                              : .9 +
                                                  .1 *
                                                      Curves.easeOutBack
                                                          .transform(value),
                                          child: child)),
                                  child: SingleChildScrollView(
                                      clipBehavior: Clip.none,
                                      child:
                                          TextFieldTapRegion(child: menu!)))))
                    ]
                  ])),
                  Padding(
                      padding: EdgeInsets.fromLTRB(
                          12,
                          0,
                          12,
                          MediaQuery.viewInsetsOf(context).bottom > 0
                              ? 6
                              : math.max(21, inset.bottom + 4)),
                      child: composer)
                ]))));
  }
}
