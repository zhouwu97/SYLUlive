import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:timetable/timetable_week.dart'
    show CourseColorSlots, getCourseColorIndex;

import '../../theme/app_motion.dart';
import '../../theme/app_palette.dart';
import '../../theme/app_theme_tokens.dart';
import '../../widgets/app_card.dart';
import '../../widgets/glass_capsule.dart';
import '../../widgets/motion/loading_motion.dart';
import 'agent_icon.dart';
import 'agent_motion.dart';

// 中英文正文都使用项目自带的数学字体补足取整符号等字形。
const agentSymbolFonts = [
  'NotoSansCJKsc',
  'packages/flutter_math_fork/KaTeX_Main',
  'packages/flutter_math_fork/KaTeX_AMS',
  'Noto Sans Math',
  'Segoe UI Symbol',
  'Apple Symbols',
];

/// 助手页固定用黑白底色和黑色主按钮，不跟随壁纸与主题包，强调色仍取应用主色。
ThemeData agentTheme(BuildContext context) {
  final theme = Theme.of(context);
  final dark = theme.brightness == Brightness.dark;
  final page = dark ? const Color(0xff111214) : Colors.white;
  final ink = dark ? const Color(0xfff2f2f4) : const Color(0xff1c1c1e);
  final palette =
      theme.extension<AppPalette>() ?? AppPalette.defaults(theme.brightness);
  return theme.copyWith(scaffoldBackgroundColor: page, extensions: [
    ...theme.extensions.values.where((e) => e is! AppPalette),
    palette.copyWith(
      background: page,
      card: dark ? const Color(0xff1b1c1f) : Colors.white,
      surfaceMuted: dark ? const Color(0xff2c2d30) : const Color(0xfff2f2f2),
      textPrimary: ink,
      textSecondary: dark ? const Color(0xff9b9ba2) : const Color(0xff727278),
      divider: ink.withValues(alpha: dark ? .16 : .11),
      fill: ink,
      onFill: page,
    ),
  ]);
}

/// 课程在课表里的颜色，回答和欢迎页用同一种。
Color courseAccent(BuildContext context, String name) {
  final palette = AppThemeTokens.of(context).coursePalette;
  final slot = CourseColorSlots.of(context)[name] ??
      getCourseColorIndex(name, paletteLength: palette.length);
  return palette[slot % palette.length];
}

/// 助手卡片里的胶囊按钮：主操作实心，次要操作灰底。
ButtonStyle agentButton(BuildContext context, {bool muted = false}) {
  final t = AppThemeTokens.of(context);
  return FilledButton.styleFrom(
    backgroundColor:
        muted ? t.textPrimary.withValues(alpha: .08) : t.primaryFill,
    foregroundColor: muted ? t.textPrimary : t.onPrimaryFill,
    visualDensity: VisualDensity.standard,
    minimumSize: const Size(0, 46),
    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
    shape: const StadiumBorder(),
    elevation: 0,
    textStyle: Theme.of(context)
        .textTheme
        .labelLarge
        ?.copyWith(fontSize: 15.5, height: 1.25, fontWeight: FontWeight.w600),
  );
}

/// 同组操作等宽，放大字号后整行换位，避免按钮文字被挤成一字一行。
class AgentActionPair extends StatelessWidget {
  const AgentActionPair(this.left, this.right,
      {super.key, this.labelChars = 4});
  final Widget left, right;
  final int labelChars;

  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: (context, box) {
        final width =
            MediaQuery.textScalerOf(context).scale(15.5) * labelChars + 36;
        if (box.maxWidth < width * 2 + 10) {
          return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: 10,
              children: [left, right]);
        }
        return Row(spacing: 10, children: [
          Expanded(child: left),
          Expanded(child: right),
        ]);
      });
}

/// 对话里的卡片，细描边，不加阴影。
class AgentPanel extends StatelessWidget {
  const AgentPanel(
      {super.key,
      required this.child,
      this.padding = const EdgeInsets.all(16)});
  final Widget child;
  final EdgeInsets padding;

  @override
  Widget build(BuildContext context) {
    final t = AppThemeTokens.of(context);
    return Material(
        color: t.card,
        clipBehavior: Clip.antiAlias,
        shape: RoundedRectangleBorder(
            side: BorderSide(color: t.divider, width: .8),
            borderRadius: BorderRadius.circular(20)),
        child: Padding(padding: padding, child: child));
  }
}

/// 白底页面上的玻璃控件。底色加厚一层，菜单盖住正文时不透字，细描边勾出边缘。
class AgentGlass extends StatelessWidget {
  const AgentGlass(
      {super.key, required this.child, this.height = 44, this.radius = 22});
  final Widget child;
  final double? height;
  final double radius;

  @override
  Widget build(BuildContext context) {
    final t = AppThemeTokens.of(context);
    return DecoratedBox(
        position: DecorationPosition.foreground,
        decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(radius),
            border: Border.all(
                width: .6, color: t.textPrimary.withValues(alpha: .07))),
        child: GlassCapsule(
            height: height,
            radius: radius,
            child:
                ColoredBox(color: t.card.withValues(alpha: .6), child: child)));
  }
}

typedef AgentMenuItem = ({
  AgentIcons icon,
  String label,
  VoidCallback? onTap,
  bool danger
});

/// 附件菜单和对话菜单共用的一列操作。
class AgentMenuList extends StatelessWidget {
  const AgentMenuList(this.items, {super.key, required this.width});
  final List<AgentMenuItem> items;
  final double width;

  @override
  Widget build(BuildContext context) {
    final t = AppThemeTokens.of(context);
    return SizedBox(
        width: width * MediaQuery.textScalerOf(context).scale(16) / 16,
        child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 7),
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              for (final item in items) ...[
                if (item.danger)
                  Divider(height: 9, thickness: .5, color: t.divider),
                AiPressable(
                    onTap: item.onTap,
                    child: Opacity(
                        opacity: item.onTap == null ? .4 : 1,
                        child: Container(
                            constraints: const BoxConstraints(minHeight: 46),
                            padding: const EdgeInsets.symmetric(horizontal: 18),
                            child: Row(children: [
                              AgentIcon(item.icon,
                                  color: item.danger ? t.error : t.textPrimary),
                              const SizedBox(width: 13),
                              Expanded(
                                  child: Text(item.label,
                                      style: TextStyle(
                                          fontSize: 16,
                                          height: 1.35,
                                          color: item.danger
                                              ? t.error
                                              : t.textPrimary)))
                            ]))))
              ]
            ])));
  }
}

/// 需要用户决定的卡片标题，下面跟一句用途。
class AgentAskTitle extends StatelessWidget {
  const AgentAskTitle(this.title, this.note, {super.key});
  final String title, note;

  @override
  Widget build(BuildContext context) {
    final t = AppThemeTokens.of(context);
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text(title,
          style: TextStyle(
              fontSize: 18,
              height: 1.4,
              fontWeight: FontWeight.w600,
              color: t.textPrimary)),
      const SizedBox(height: 6),
      Text(note,
          style: TextStyle(
              fontSize: 14.5,
              height: 1.45,
              color: appContentSecondaryColor(context, t.textSecondary)))
    ]);
  }
}

/// 一条说明：图标、要点和可选的补充。
class AgentFact extends StatelessWidget {
  const AgentFact(this.icon, this.text, {super.key, this.note});
  final IconData icon;
  final String text;
  final String? note;

  @override
  Widget build(BuildContext context) {
    final t = AppThemeTokens.of(context);
    final secondary = appContentSecondaryColor(context, t.textSecondary);
    return Padding(
        padding: const EdgeInsets.symmetric(vertical: 7),
        child: Row(children: [
          Icon(icon, size: 20, color: secondary),
          const SizedBox(width: 12),
          Expanded(
              child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                Text(text,
                    style: TextStyle(
                        fontSize: 14.5, height: 1.4, color: t.textPrimary)),
                if (note != null) ...[
                  const SizedBox(height: 3),
                  Text(note!,
                      style: TextStyle(
                          fontSize: 13, height: 1.45, color: secondary))
                ],
              ]))
        ]));
  }
}

/// 回答下方的一行提醒：图标、一句话和右侧的操作。
class AgentNoteLine extends StatelessWidget {
  const AgentNoteLine(
      {super.key,
      required this.icon,
      required this.iconColor,
      required this.text,
      required this.textColor,
      this.trailing});
  final IconData icon;
  final Color iconColor, textColor;
  final String text;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) => ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 40),
      child: Row(children: [
        Icon(icon, size: 18, color: iconColor),
        const SizedBox(width: 6),
        Expanded(
            child: Text(text,
                style:
                    TextStyle(fontSize: 13.5, height: 1.45, color: textColor))),
        if (trailing != null) ...[const SizedBox(width: 8), trailing!]
      ]));
}

/// 进入子页面后继续沿用对话的底色、图标和系统栏，避免继承外层的壁纸。
class AgentPageTheme extends StatelessWidget {
  const AgentPageTheme({super.key, required this.builder});
  final WidgetBuilder builder;

  @override
  Widget build(BuildContext context) {
    final theme = agentTheme(context);
    return Theme(
      data: theme,
      child: AppSolidSurfaceScope(
        child: AnnotatedRegion<SystemUiOverlayStyle>(
          value: theme.appBarTheme.systemOverlayStyle ??
              (theme.brightness == Brightness.dark
                  ? SystemUiOverlayStyle.light
                  : SystemUiOverlayStyle.dark),
          child: Builder(builder: builder),
        ),
      ),
    );
  }
}

class AgentToolbar extends StatelessWidget implements PreferredSizeWidget {
  const AgentToolbar({
    super.key,
    required this.title,
    this.subtitle,
    this.leading,
    this.trailing,
    this.height = 60,
  });

  final String title;
  final String? subtitle;
  final Widget? leading, trailing;
  final double height;

  static double twoLineHeight(BuildContext context) =>
      MediaQuery.textScalerOf(context).scale(33).clamp(46.0, 68.0) + 16;

  @override
  Size get preferredSize => Size.fromHeight(height);

  @override
  Widget build(BuildContext context) {
    final t = AppThemeTokens.of(context);
    Widget capsule(Widget child) =>
        Center(widthFactor: 1, child: AgentGlass(child: child));
    return SafeArea(
      bottom: false,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12),
        child: NavigationToolbar(
          middleSpacing: 6,
          leading: capsule(leading ??
              GlassCapsuleButton(
                tooltip: MaterialLocalizations.of(context).backButtonTooltip,
                icon: AgentIcon(AgentIcons.back, color: t.textPrimary),
                onPressed: () => Navigator.maybePop(context),
              )),
          middle: AgentGlass(
            height: null,
            child: Container(
              constraints: const BoxConstraints(minHeight: 44),
              padding: EdgeInsets.symmetric(
                  horizontal: subtitle == null ? 16 : 10, vertical: 3),
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Column(mainAxisSize: MainAxisSize.min, children: [
                  Semantics(
                    header: true,
                    child: Text(title,
                        maxLines: 1,
                        style: TextStyle(
                            fontSize: 15,
                            height: 1.25,
                            fontWeight: FontWeight.w600,
                            color: t.textPrimary)),
                  ),
                  if (subtitle case final sub?)
                    Text(sub,
                        maxLines: 1,
                        style: TextStyle(
                            fontSize: 11,
                            height: 1.25,
                            color: t.textSecondary)),
                ]),
              ),
            ),
          ),
          trailing: trailing == null ? null : capsule(trailing!),
        ),
      ),
    );
  }
}

typedef AgentSidebarBuilder = Widget Function(
    void Function([VoidCallback? after]) close);

/// 对话页外框：悬浮顶栏和输入框、弹出菜单，以及把整页推开的侧栏。
class AgentLayout extends StatefulWidget {
  const AgentLayout({
    super.key,
    required this.quota,
    this.temporary = false,
    required this.onClear,
    this.onMore,
    this.sidebar,
    required this.content,
    required this.composer,
    this.menu,
    this.dismiss,
    this.menuAt = Alignment.bottomLeft,
  });

  final String quota;
  final bool temporary;
  final VoidCallback? onClear, onMore, dismiss;

  /// 为空时侧栏按钮不可用。
  final AgentSidebarBuilder? sidebar;
  final Widget content, composer;
  final Widget? menu;
  final Alignment menuAt;

  @override
  State<AgentLayout> createState() => _AgentLayoutState();
}

class _AgentLayoutState extends State<AgentLayout>
    with SingleTickerProviderStateMixin {
  static const _curve = Cubic(.32, .72, 0, 1);
  late final drawer = AnimationController(vsync: this);
  bool open = false;
  double get width => math.min(320, MediaQuery.sizeOf(context).width * .8);

  @override
  void dispose() {
    drawer.dispose();
    super.dispose();
  }

  Future<void> _move(double target) => drawer.animateTo(target,
      duration: AppMotion.duration(
          context, Duration(milliseconds: target == 1 ? 380 : 300),
          reduced: Duration.zero),
      curve: _curve);

  void show() {
    FocusManager.instance.primaryFocus?.unfocus();
    widget.dismiss?.call();
    setState(() => open = true);
    _move(1);
  }

  Future<void> close([VoidCallback? after]) async {
    await _move(0);
    if (!mounted) return;
    setState(() => open = false);
    after?.call();
  }

  void _drag(DragUpdateDetails d) => drawer.value += d.primaryDelta! / width;
  void _release(DragEndDetails d) {
    final v = d.primaryVelocity ?? 0;
    v < -300 || v <= 300 && drawer.value < .5 ? close() : _move(1);
  }

  AgentToolbar _bar(BuildContext context, double height) {
    final t = AppThemeTokens.of(context);
    Widget button(String tip, AgentIcons icon, VoidCallback? tap) =>
        GlassCapsuleButton(
            tooltip: tip,
            onPressed: tap,
            icon: AgentIcon(icon,
                color: tap == null ? t.textDisabled : t.textPrimary));
    return AgentToolbar(
      title: widget.temporary ? '临时对话' : '校园助手',
      subtitle: widget.quota,
      height: height,
      leading: Row(mainAxisSize: MainAxisSize.min, children: [
        button(MaterialLocalizations.of(context).backButtonTooltip,
            AgentIcons.back, () => Navigator.maybePop(context)),
        button('对话列表', AgentIcons.menu, widget.sidebar == null ? null : show),
      ]),
      trailing: Row(mainAxisSize: MainAxisSize.min, children: [
        button('新对话', AgentIcons.edit, widget.onClear),
        button('更多', AgentIcons.more, widget.onMore),
      ]),
    );
  }

  Widget _page(BuildContext context) {
    final page = AppThemeTokens.of(context).background;
    final media = MediaQuery.of(context);
    final bar = AgentToolbar.twoLineHeight(context);
    final space =
        media.size.height - media.viewInsets.bottom - media.padding.top - bar;
    return Scaffold(
      backgroundColor: page,
      appBar: _bar(context, bar),
      body: SafeArea(
        top: false,
        bottom: false,
        child: Builder(
            builder: (context) => Stack(fit: StackFit.expand, children: [
                  Center(
                      child: ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 760),
                          child: SizedBox.expand(child: widget.content))),
                  if (widget.menu case final menu?) ...[
                    GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onTap: widget.dismiss),
                    Positioned.fill(
                      left: 12,
                      right: 12,
                      top: MediaQuery.paddingOf(context).top,
                      bottom: 0,
                      child: Align(
                        alignment: widget.menuAt,
                        child: ContentReveal(
                          key: ValueKey(widget.menuAt),
                          enabled: !AppMotion.reducedMotion(context),
                          child: SingleChildScrollView(
                              clipBehavior: Clip.none,
                              child: TextFieldTapRegion(
                                  child:
                                      AgentGlass(height: null, child: menu))),
                        ),
                      ),
                    ),
                  ],
                ])),
      ),
      // 消息和授权卡共用可见区域，输入框、标题栏不覆盖滚动目标。
      bottomNavigationBar: Padding(
        padding: EdgeInsets.only(bottom: media.viewInsets.bottom),
        child: ConstrainedBox(
          // 键盘和大字号同时压缩空间时，先保留底部操作，附件仍可滚动查看。
          constraints:
              BoxConstraints(maxHeight: space.clamp(0.0, double.infinity)),
          child: SingleChildScrollView(
            reverse: true,
            primary: false,
            child: DecoratedBox(
              decoration: BoxDecoration(
                  gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      stops: const [0, .2],
                      colors: [page.withValues(alpha: 0), page])),
              child: Center(
                  child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 760),
                      child: widget.composer)),
            ),
          ),
        ),
      ),
    );
  }

  Widget _frame(BuildContext context) {
    final theme = Theme.of(context);
    final sidebar = widget.sidebar;
    return PopScope(
      canPop: widget.menu == null && !open,
      onPopInvokedWithResult: (popped, _) {
        if (popped) return;
        open ? close() : widget.dismiss?.call();
      },
      child: ColoredBox(
        color: theme.scaffoldBackgroundColor,
        child: Stack(fit: StackFit.expand, children: [
          if (open && sidebar != null)
            Align(
              alignment: Alignment.centerLeft,
              child: AnimatedBuilder(
                  animation: drawer,
                  child: SizedBox(
                      width: width,
                      child: GestureDetector(
                          onHorizontalDragUpdate: _drag,
                          onHorizontalDragEnd: _release,
                          child: sidebar(close))),
                  builder: (_, child) => FractionalTranslation(
                      translation: Offset((drawer.value - 1) * .3, 0),
                      child: Opacity(opacity: drawer.value, child: child))),
            ),
          AnimatedBuilder(
            key: const ValueKey('page'),
            animation: drawer,
            child: ExcludeFocus(
                excluding: open,
                child: ExcludeSemantics(
                    excluding: open, child: Builder(builder: _page))),
            builder: (context, child) => Transform.translate(
              offset: Offset(width * drawer.value, 0),
              child: ClipRRect(
                clipBehavior: open ? Clip.antiAlias : Clip.none,
                borderRadius: BorderRadius.horizontal(
                    left: Radius.circular(40 * drawer.value)),
                child: Stack(fit: StackFit.expand, children: [
                  child!,
                  if (open)
                    Semantics(
                      button: true,
                      label: '关闭对话列表',
                      child: GestureDetector(
                          onTap: close,
                          onHorizontalDragUpdate: _drag,
                          onHorizontalDragEnd: _release,
                          child: ColoredBox(
                              color: Colors.black
                                  .withValues(alpha: .12 * drawer.value))),
                    ),
                ]),
              ),
            ),
          ),
        ]),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => AgentPageTheme(builder: _frame);
}
