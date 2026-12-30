part of 'agent_surface.dart';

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
