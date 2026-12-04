import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'glass/glass_bar.dart';
import 'ios.dart';

/// 苹果风液态玻璃：半透明磨砂 + 顶亮底暗的描边高光 + 只落在外侧的柔和投影。
/// 尺寸照沈理液态玻璃导航（高 64、圆角 32）。
class GlassSurface extends StatelessWidget {
  const GlassSurface({super.key, required this.radius, required this.child});
  final double radius;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final r = BorderRadius.circular(radius);
    return CustomPaint(
      painter: _GlassPainter(radius, dark, foreground: false),
      foregroundPainter: _GlassPainter(radius, dark, foreground: true),
      child: ClipRRect(
        borderRadius: r,
        child: BackdropFilter(
          filter: ui.ImageFilter.blur(sigmaX: 18, sigmaY: 18),
          child: ColoredBox(
            color: dark ? const Color(0xD92A2E31) : const Color(0xE0FFFFFF),
            child: child,
          ),
        ),
      ),
    );
  }
}

class _GlassPainter extends CustomPainter {
  const _GlassPainter(this.radius, this.dark, {required this.foreground});
  final double radius;
  final bool dark, foreground;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    final rrect = RRect.fromRectAndRadius(rect, Radius.circular(radius));
    if (foreground) {
      // 描边：顶部一道亮边，往下渐隐，像玻璃边缘反光。
      canvas.drawRRect(
        rrect.deflate(.5),
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1
          ..shader = LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: dark
                ? const [Color(0x33FFFFFF), Color(0x0FFFFFFF)]
                : const [Color(0xF2FFFFFF), Color(0x14000000)],
          ).createShader(rect),
      );
      return;
    }
    // 投影只画在玻璃外侧，避免透过半透明玻璃把底色压灰。
    canvas.save();
    canvas.clipPath(
      Path.combine(
        PathOperation.difference,
        Path()..addRect(rect.inflate(60)),
        Path()..addRRect(rrect),
      ),
    );
    for (final (alpha, blur, dy) in [
      (dark ? .5 : .16, 15.0, 10.0),
      (dark ? .4 : .08, 1.5, 1.0),
    ]) {
      canvas.drawRRect(
        rrect.shift(Offset(0, dy)),
        Paint()
          ..color = Colors.black.withValues(alpha: alpha)
          ..maskFilter = MaskFilter.blur(BlurStyle.normal, blur),
      );
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(_GlassPainter old) =>
      old.radius != radius || old.dark != dark;
}

/// 右下圆钮在当前标签下做的事。
class DockAction {
  const DockAction({
    required this.icon,
    required this.label,
    required this.onTap,
    this.onHold,
    this.charge = false,
  });
  final IconData icon;

  /// 读屏说明；图标随标签变化，靠它说清这一下做什么。
  final String label;
  final VoidCallback onTap;

  /// 长按：默认按住 0.45 秒触发；[charge] 为真时要按满 1.3 秒、外圈走完一圈才触发。
  final VoidCallback? onHold;
  final bool charge;
}

/// 咕嘎底栏：左侧液态玻璃胶囊是「今天 / 课表 / 导入 / 设置」四个标签，
/// 右侧玻璃圆钮随标签换成那一页最常用的操作。
class GugaDock extends StatelessWidget {
  const GugaDock({
    super.key,
    required this.tab,
    required this.onTab,
    required this.action,
    this.search,
    this.onSearchEnd,
    this.collapsed = false,
    this.onExpand,
    this.accessory,
  });

  final int tab;
  final ValueChanged<int> onTab;
  final DockAction action;

  /// 给出时进入底部搜索：胶囊收成左边小圆（点它退出），圆钮拉长成搜索框。
  final TextEditingController? search;
  final VoidCallback? onSearchEnd;

  /// 往下滚时收起：胶囊收成只剩当前标签的小圆（点它展开），中间空出来放 [accessory]，
  /// 对应 iOS 26 标签栏的 minimize 和 bottomAccessory。
  final bool collapsed;
  final VoidCallback? onExpand;
  final Widget? accessory;

  static const height = 64.0;

  /// 胶囊按内容宽度画：四个入口各 80，左右各留 4。
  static const capsuleWidth = 4 * 80.0 + 8;

  static const _tabItems = [
    (Icons.today_rounded, '今天', 'guga-dock-today'),
    (Icons.calendar_view_week_rounded, '课表', 'guga-dock-schedule'),
    (Icons.download_rounded, '导入', 'guga-dock-import'),
    (Icons.settings_outlined, '设置', 'guga-dock-settings'),
  ];

  @override
  Widget build(BuildContext context) {
    final search = this.search;
    final folded = search == null && collapsed;
    final still = MediaQuery.disableAnimationsOf(context);
    final motion = still ? Duration.zero : IosSpring.smooth.settle,
        fade = still ? Duration.zero : const Duration(milliseconds: 200);
    final curve = IosSpring.smooth.curve;
    // 宽度动画期间新旧两层叠着交叉淡入，都撑满当前宽度：小圆从胶囊缩成，搜索框从圆钮拉长。
    Widget layered(Widget? current, List<Widget> previous) => Stack(
      fit: StackFit.expand,
      alignment: Alignment.centerRight,
      children: [...previous, ?current],
    );
    final accessory = this.accessory;
    return MediaQuery.withClampedTextScaling(
      maxScaleFactor: 1.2,
      child: SizedBox(
        height: height,
        // 胶囊靠左、圆钮靠右，多出的宽度留作中间空隙；窄屏时胶囊缩短，空隙至少 8。
        child: LayoutBuilder(
          builder: (context, box) => Stack(
            children: [
              // 收起时小条在胶囊让出的位置淡入放大；先画它，胶囊收缩时从它上面滑过。
              if (accessory != null)
                Positioned(
                  left: height + 8,
                  right: height + 8,
                  top: 0,
                  bottom: 0,
                  // 展开后淡出并移除，屏幕上和读屏里只有底栏上方那一条。
                  child: AnimatedSwitcher(
                    duration: motion,
                    reverseDuration: fade,
                    switchInCurve: const Interval(.3, 1),
                    transitionBuilder: (child, animation) => FadeTransition(
                      opacity: animation,
                      child: ScaleTransition(
                        scale: Tween(begin: .9, end: 1.0).animate(animation),
                        child: child,
                      ),
                    ),
                    child: folded ? accessory : const SizedBox.shrink(),
                  ),
                ),
              Positioned(
                left: 0,
                top: 0,
                bottom: 0,
                child: AnimatedContainer(
                  duration: motion,
                  curve: curve,
                  width: search != null || folded
                      ? height
                      : math.min(capsuleWidth, box.maxWidth - height - 8),
                  child: AnimatedSwitcher(
                    duration: fade,
                    layoutBuilder: layered,
                    child: search != null
                        ? GlassBar(
                            key: const ValueKey('mini'),
                            onTap: (_) => onSearchEnd?.call(),
                            items: const [
                              GlassItem(
                                Icons.download_rounded,
                                '',
                                key: ValueKey('guga-dock-search-exit'),
                                semanticLabel: '退出搜索',
                              ),
                            ],
                          )
                        : folded
                        ? GlassBar(
                            key: const ValueKey('folded'),
                            alwaysAccent: true,
                            onTap: (_) => onExpand?.call(),
                            items: [
                              GlassItem(
                                _tabItems[tab].$1,
                                '',
                                key: const ValueKey('guga-dock-expand'),
                                semanticLabel: '${_tabItems[tab].$2}，展开标签栏',
                              ),
                            ],
                          )
                        : _tabs(),
                  ),
                ),
              ),
              Positioned(
                right: 0,
                top: 0,
                bottom: 0,
                child: AnimatedContainer(
                  duration: motion,
                  curve: curve,
                  width: search != null ? box.maxWidth - height - 8 : height,
                  child: AnimatedSwitcher(
                    duration: fade,
                    layoutBuilder: layered,
                    child: search != null
                        ? _SearchField(search)
                        : _ActionButton(action, tab: tab),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _tabs() => GlassBar(
    key: const ValueKey('tabs'),
    selected: tab,
    onTap: onTab,
    items: [
      for (final (icon, label, key) in _tabItems)
        GlassItem(icon, label, key: ValueKey(key)),
    ],
  );
}

/// 底部搜索框：拉长后的圆钮，弹出即聚焦，有字时右侧给清除。
class _SearchField extends StatelessWidget {
  const _SearchField(this.controller);
  final TextEditingController controller;
  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final muted = scheme.onSurface.withValues(alpha: .45);
    return GlassSurface(
      radius: GugaDock.height / 2,
      child: Row(
        children: [
          const SizedBox(width: 18),
          Icon(Icons.search_rounded, size: 22, color: muted),
          const SizedBox(width: 8),
          Expanded(
            child: TextField(
              key: const ValueKey('guga-dock-search'),
              controller: controller,
              autofocus: true,
              textInputAction: TextInputAction.search,
              style: TextStyle(fontSize: 17, color: scheme.onSurface),
              decoration: InputDecoration.collapsed(
                hintText: '搜索学校或教务系统',
                hintStyle: TextStyle(fontSize: 17, color: muted),
              ),
            ),
          ),
          ListenableBuilder(
            listenable: controller,
            builder: (_, _) => controller.text.isEmpty
                ? const SizedBox(width: 18)
                : IconButton(
                    tooltip: '清除',
                    onPressed: controller.clear,
                    icon: Icon(Icons.cancel_rounded, size: 20, color: muted),
                  ),
          ),
        ],
      ),
    );
  }
}

/// 圆钮换操作时先被挤扁、在最扁处换图标，再回弹；长按时按 [DockAction] 弹菜单或蓄满一圈。
class _ActionButton extends StatefulWidget {
  const _ActionButton(this.action, {required this.tab});
  final DockAction action;
  final int tab;
  @override
  State<_ActionButton> createState() => _ActionButtonState();
}

class _ActionButtonState extends State<_ActionButton>
    with TickerProviderStateMixin {
  late final squish = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 460),
  );
  late final charge = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1300),
  )..addStatusListener(charged);
  late IconData from = widget.action.icon;
  Timer? hold;

  /// 长按已经触发，松手时玻璃按钮报的那次点按不再算数。
  bool held = false;

  @override
  void didUpdateWidget(_ActionButton old) {
    super.didUpdateWidget(old);
    if (old.tab == widget.tab) return;
    from = old.action.icon;
    cancel();
    if (!MediaQuery.disableAnimationsOf(context)) squish.forward(from: 0);
  }

  @override
  void dispose() {
    hold?.cancel();
    squish.dispose();
    charge.dispose();
    super.dispose();
  }

  void down(PointerDownEvent _) {
    held = false;
    final action = widget.action;
    if (action.onHold == null) return;
    if (action.charge) {
      charge.forward(from: 0);
    } else {
      hold = Timer(const Duration(milliseconds: 450), () {
        held = true;
        HapticFeedback.mediumImpact();
        action.onHold!();
      });
    }
  }

  void charged(AnimationStatus status) {
    if (status != AnimationStatus.completed) return;
    held = true;
    HapticFeedback.heavyImpact();
    charge.value = 0;
    widget.action.onHold?.call();
  }

  void cancel([PointerEvent? _]) {
    hold?.cancel();
    if (charge.isAnimating) {
      charge.animateBack(0, duration: const Duration(milliseconds: 200));
    }
  }

  void tap(int _) {
    if (held) {
      held = false;
      return;
    }
    widget.action.onTap();
  }

  /// 前 35% 压扁到 84%×108%，之后带一点过冲弹回。
  (double, double) scale(double t) {
    if (!squish.isAnimating) return (1, 1);
    if (t < .35) {
      final e = Curves.easeOut.transform(t / .35);
      return (1 - .16 * e, 1 + .08 * e);
    }
    final e = Curves.easeOutBack.transform((t - .35) / .65);
    return (.84 + .16 * e, 1.08 - .08 * e);
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final action = widget.action;
    return Listener(
      onPointerDown: down,
      onPointerUp: cancel,
      onPointerCancel: cancel,
      child: AnimatedBuilder(
        animation: Listenable.merge([squish, charge]),
        builder: (context, _) {
          final (sx, sy) = scale(squish.value);
          final icon = squish.isAnimating && squish.value < .35
              ? from
              : action.icon;
          return Transform(
            alignment: Alignment.center,
            transform: Matrix4.diagonal3Values(sx, sy, 1),
            child: SizedBox.square(
              dimension: GugaDock.height,
              child: Stack(
                clipBehavior: Clip.none,
                children: [
                  Positioned.fill(
                    child: GlassBar(
                      alwaysAccent: true,
                      iconSize: 28,
                      onTap: tap,
                      items: [
                        GlassItem(
                          icon,
                          '',
                          key: const ValueKey('guga-dock-action'),
                          semanticLabel: action.label,
                        ),
                      ],
                    ),
                  ),
                  if (charge.value > 0)
                    Positioned.fill(
                      child: IgnorePointer(
                        child: CustomPaint(
                          painter: _ChargeRing(charge.value, scheme.primary),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}

/// 蓄力外圈：从正上方顺时针走。
class _ChargeRing extends CustomPainter {
  const _ChargeRing(this.progress, this.color);
  final double progress;
  final Color color;
  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawArc(
      (Offset.zero & size).inflate(4),
      -math.pi / 2,
      2 * math.pi * progress,
      false,
      Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeWidth = 3
        ..strokeCap = StrokeCap.round,
    );
  }

  @override
  bool shouldRepaint(_ChargeRing old) =>
      old.progress != progress || old.color != color;
}

/// 轻提示：胶囊形，浮在底栏上方，不盖住底栏。
void showDockToast(BuildContext context, String text) {
  // 弹层里的 context 可能处在 SafeArea 内，直接取窗口的系统边距。
  final inset = MediaQueryData.fromView(View.of(context)).padding.bottom;
  ScaffoldMessenger.of(context)
    ..removeCurrentSnackBar()
    ..showSnackBar(
      SnackBar(
        content: Text(text, textAlign: TextAlign.center),
        behavior: SnackBarBehavior.floating,
        shape: const StadiumBorder(),
        margin: EdgeInsets.fromLTRB(
          32,
          0,
          32,
          inset + 12 + GugaDock.height + 10,
        ),
        duration: const Duration(seconds: 2),
      ),
    );
}

class GlassMenuEntry<T> {
  const GlassMenuEntry(
    this.value,
    this.label,
    this.icon, {
    this.current = false,
  });
  final T value;
  final String label;
  final IconData icon;
  final bool current;
}

/// 从底栏上方弹出的圆角玻璃菜单；`null` 表示分隔线。
Future<T?> showGlassMenu<T>(
  BuildContext context, {
  required List<GlassMenuEntry<T>?> entries,
  double right = 16,

  /// 给出时从顶部向下展开（右上角学期标签），否则从底栏上方弹出。
  double? top,
}) {
  final bottom =
      MediaQuery.paddingOf(context).bottom + 12 + GugaDock.height + 12;
  return showGeneralDialog<T>(
    context: context,
    barrierDismissible: true,
    barrierLabel: '关闭菜单',
    barrierColor: Colors.black.withValues(alpha: .06),
    transitionDuration: const Duration(milliseconds: 200),
    transitionBuilder: (ctx, a, _, child) {
      final t = CurvedAnimation(parent: a, curve: Curves.easeOutCubic);
      return FadeTransition(
        opacity: t,
        child: ScaleTransition(
          scale: Tween(begin: .92, end: 1.0).animate(t),
          alignment: top == null ? Alignment.bottomRight : Alignment.topRight,
          child: child,
        ),
      );
    },
    pageBuilder: (ctx, a1, a2) {
      final scheme = Theme.of(ctx).colorScheme;
      final dark = Theme.of(ctx).brightness == Brightness.dark;
      final maxH = MediaQuery.sizeOf(ctx).height * .6;
      return Align(
        alignment: top == null ? Alignment.bottomRight : Alignment.topRight,
        child: Padding(
          padding: top == null
              ? EdgeInsets.only(right: right, bottom: bottom)
              : EdgeInsets.only(right: right, top: top),
          child: ConstrainedBox(
            constraints: BoxConstraints(maxHeight: maxH),
            child: SizedBox(
              width: 220,
              child: GlassSurface(
                radius: 24,
                child: Material(
                  type: MaterialType.transparency,
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.all(6),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        for (final e in entries)
                          if (e == null)
                            Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 10,
                                vertical: 3,
                              ),
                              child: Divider(
                                height: 1,
                                thickness: .5,
                                color: scheme.onSurface.withValues(alpha: .1),
                              ),
                            )
                          else
                            InkWell(
                              borderRadius: BorderRadius.circular(16),
                              onTap: () => Navigator.pop(ctx, e.value),
                              child: Ink(
                                decoration: BoxDecoration(
                                  borderRadius: BorderRadius.circular(16),
                                  color: e.current
                                      ? scheme.primary.withValues(
                                          alpha: dark ? .16 : .12,
                                        )
                                      : null,
                                ),
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 14,
                                  vertical: 11,
                                ),
                                child: Row(
                                  children: [
                                    Icon(
                                      e.icon,
                                      size: 20,
                                      color: e.current
                                          ? scheme.primary
                                          : scheme.onSurfaceVariant,
                                    ),
                                    const SizedBox(width: 12),
                                    Flexible(
                                      child: Text(
                                        e.label,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                          fontSize: 15,
                                          fontWeight: e.current
                                              ? FontWeight.w700
                                              : FontWeight.w500,
                                          color: e.current
                                              ? scheme.primary
                                              : scheme.onSurface,
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
    },
  );
}
