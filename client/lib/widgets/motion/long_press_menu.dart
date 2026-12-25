import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/physics.dart';

import '../../theme/app_haptics.dart';
import '../../theme/app_motion.dart';
import '../../theme/app_theme_tokens.dart';
import '../app_dialog.dart';
import '../app_surface_transition.dart';
import '../glass_panel.dart';
import 'spring.dart';

class LongPressMenuItem {
  const LongPressMenuItem({
    required this.label,
    required this.icon,
    required this.onTap,
    this.danger = false,
  });

  final String label;
  final IconData icon;
  final VoidCallback onTap;
  final bool danger;
}

/// 按住时内容缩小一点，到时间震一下，菜单从旁边展开。
class LongPressMenu extends StatefulWidget {
  const LongPressMenu({
    super.key,
    required this.items,
    required this.child,
    this.onTap,
    this.alignEnd = false,
  });

  /// 到时间才取菜单项；返回空列表时什么都不弹。
  final Future<List<LongPressMenuItem>> Function() items;
  final VoidCallback? onTap;

  /// 菜单贴右边展开，用于自己发的消息。
  final bool alignEnd;
  final Widget child;

  /// 子树里自己处理长按的部分（例如可以选字的正文）用它包住，按在上面时外层不缩小。
  static Widget exclude({required Widget child}) => Builder(
        builder: (context) => Listener(
          onPointerDown: (_) => context
              .findAncestorStateOfType<_LongPressMenuState>()
              ?._excluded = true,
          child: child,
        ),
      );

  @override
  State<LongPressMenu> createState() => _LongPressMenuState();
}

class _LongPressMenuState extends State<LongPressMenu>
    with SingleTickerProviderStateMixin {
  late final _scale = AnimationController.unbounded(vsync: this, value: 1);
  bool _excluded = false;

  @override
  void dispose() {
    _scale.dispose();
    super.dispose();
  }

  void _hold(LongPressDownDetails _) {
    final excluded = _excluded;
    _excluded = false;
    if (excluded || AppMotion.reducedMotion(context)) return;
    // 前 120ms 不动，普通点按看不到缩放。
    _scale.animateTo(.96,
        duration: const Duration(milliseconds: 500),
        curve: const Interval(.24, 1, curve: Curves.easeOut));
  }

  void _release() {
    // 快速点按时缩放还没走出 1，停掉就行，否则松手后会继续缩下去。
    if (_scale.value == 1) {
      _scale.stop();
    } else {
      _scale.springTo(1, milliseconds: 300, bounce: .2);
    }
  }

  Future<void> _open() async {
    AppHaptics.press();
    final items = await widget.items();
    if (!mounted) return;
    _release();
    if (items.isEmpty) return;
    final box = context.findRenderObject()! as RenderBox;
    await Navigator.of(context).push(_LongPressMenuRoute(
      anchor: box.localToGlobal(Offset.zero) & box.size,
      items: items,
      alignEnd: widget.alignEnd,
      barrierLabel: MaterialLocalizations.of(context).modalBarrierDismissLabel,
    ));
  }

  @override
  Widget build(BuildContext context) => GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onTap,
        onLongPressDown: _hold,
        onLongPressCancel: _release,
        onLongPress: _open,
        child: ScaleTransition(scale: _scale, child: widget.child),
      );
}

class _LongPressMenuRoute extends PopupRoute<void> {
  _LongPressMenuRoute({
    required this.anchor,
    required this.items,
    required this.alignEnd,
    required this.barrierLabel,
  });

  final Rect anchor;
  final List<LongPressMenuItem> items;
  final bool alignEnd;

  @override
  final String barrierLabel;

  @override
  Color get barrierColor => const Color(0x1F000000);

  @override
  bool get barrierDismissible => true;

  @override
  Duration get transitionDuration => const Duration(milliseconds: 320);

  @override
  Duration get reverseTransitionDuration => AppMotion.fast;

  static const _width = 176.0;
  static const _rowHeight = 48.0;

  @override
  Widget buildPage(BuildContext context, Animation<double> animation,
      Animation<double> secondaryAnimation) {
    final media = MediaQuery.of(context);
    final tokens = AppThemeTokens.of(context);
    final height = _rowHeight * items.length;
    final top = media.padding.top + 8;
    final bottom = media.size.height -
        (media.viewInsets.bottom + media.padding.bottom) -
        8;
    final below = anchor.bottom + 8 + height <= bottom;
    final y = (below ? anchor.bottom + 8 : anchor.top - 8 - height)
        .clamp(top, (bottom - height).clamp(top, double.infinity));
    final x = (alignEnd ? anchor.right - _width : anchor.left)
        .clamp(12.0, media.size.width - _width - 12);
    final glass = GlassPanel.enabledFor(context);
    return Stack(
      children: [
        Positioned(
          left: x,
          top: y,
          width: _width,
          child: AnimatedBuilder(
            animation: animation,
            builder: (context, child) {
              final opening = animation.status != AnimationStatus.reverse;
              final v = animation.value;
              final scale = AppMotion.reducedMotion(context)
                  ? 1.0
                  : opening
                      ? .6 + .4 * _spring(v)
                      : .92 + .08 * v;
              final fade = opening ? (v * 2.5).clamp(0.0, 1.0) : v;
              final menu = Transform.scale(
                scale: scale,
                alignment: Alignment(alignEnd ? 1 : -1, below ? -1 : 1),
                child: child,
              );
              // 玻璃底在离屏的淡入层里采不到背景，要用弹层自己的淡入。
              return glass
                  ? AppSurfaceTransition(progress: fade, child: menu)
                  : Opacity(opacity: fade, child: menu);
            },
            child: _surface(
              glass: glass,
              color: tokens.card,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  for (final (index, item) in items.indexed)
                    InkWell(
                      onTap: () {
                        Navigator.pop(context);
                        item.onTap();
                      },
                      child: Container(
                        height: _rowHeight,
                        padding: const EdgeInsets.symmetric(horizontal: 16),
                        decoration: index == 0
                            ? null
                            : BoxDecoration(
                                border: Border(
                                    top: BorderSide(
                                        color: tokens.divider, width: .5)),
                              ),
                        child: Row(
                          children: [
                            Expanded(
                              child: Text(
                                item.label,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 15,
                                  color: item.danger
                                      ? tokens.error
                                      : tokens.textPrimary,
                                ),
                              ),
                            ),
                            Icon(
                              item.icon,
                              size: 20,
                              color: item.danger
                                  ? tokens.error
                                  : tokens.textSecondary,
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
      ],
    );
  }

  static Widget _surface({
    required bool glass,
    required Color color,
    required Widget child,
  }) {
    const shape = RoundedRectangleBorder(
        borderRadius: BorderRadius.all(Radius.circular(16)));
    if (glass) {
      return GlassPanel(
        shape: shape,
        color: color,
        child: Material(type: MaterialType.transparency, child: child),
      );
    }
    return Material(
      color: color,
      elevation: 10,
      shadowColor: Colors.black.withValues(alpha: .35),
      shape: shape,
      clipBehavior: Clip.antiAlias,
      child: child,
    );
  }

  static final _simulation = SpringSimulation(
    SpringDescription.withDurationAndBounce(
        duration: const Duration(milliseconds: 280), bounce: .15),
    0,
    1,
    0,
  );

  static double _spring(double t) => t >= 1 ? 1 : _simulation.x(t * .32);
}

/// 长按菜单占用了长按手势，想只复制一部分文字时用这个弹窗选。
Future<void> showSelectTextDialog(BuildContext context, String text) =>
    showAppDialog<void>(
      context: context,
      builder: (dialogContext) => AppAlertDialog(
        title: const Text('选择文字'),
        content: SingleChildScrollView(
          child: SelectableText(
            text,
            style: const TextStyle(fontSize: 16, height: 1.6),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('关闭'),
          ),
        ],
      ),
    );
