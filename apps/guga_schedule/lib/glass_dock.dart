import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import 'glass/glass_bar.dart';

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

/// 咕嘎底栏：左侧液态玻璃胶囊是「今天 / 课表 / 导入 / 设置」四个标签，右侧玻璃圆钮「添加」。
class GugaDock extends StatelessWidget {
  const GugaDock({
    super.key,
    required this.tab,
    required this.onTab,
    required this.onAdd,
  });

  final int tab;
  final ValueChanged<int> onTab;
  final VoidCallback onAdd;

  static const height = 64.0;

  /// 胶囊按内容宽度画：四个入口各 80，左右各留 4。
  static const capsuleWidth = 4 * 80.0 + 8;

  @override
  Widget build(BuildContext context) {
    return MediaQuery.withClampedTextScaling(
      maxScaleFactor: 1.2,
      child: SizedBox(
        height: height,
        // 胶囊靠左、“＋”靠右，多出的宽度留作中间空隙；窄屏时胶囊缩短，空隙至少 8。
        child: Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Flexible(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: capsuleWidth),
                child: GlassBar(
                  selected: tab,
                  onTap: onTab,
                  items: const [
                    GlassItem(
                      Icons.today_rounded,
                      '今天',
                      key: ValueKey('guga-dock-today'),
                    ),
                    GlassItem(
                      Icons.calendar_view_week_rounded,
                      '课表',
                      key: ValueKey('guga-dock-schedule'),
                    ),
                    GlassItem(
                      Icons.download_rounded,
                      '导入',
                      key: ValueKey('guga-dock-import'),
                    ),
                    GlassItem(
                      Icons.settings_outlined,
                      '设置',
                      key: ValueKey('guga-dock-settings'),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(width: 8),
            SizedBox.square(
              dimension: height,
              child: GlassBar(
                alwaysAccent: true,
                iconSize: 30,
                onTap: (_) => onAdd(),
                items: const [
                  GlassItem(
                    Icons.add_rounded,
                    '',
                    key: ValueKey('guga-dock-add'),
                    semanticLabel: '添加课程',
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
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
