import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/physics.dart' show SpringSimulation;
import 'package:flutter/services.dart';

import 'glass/dynamics.dart';

/// iOS 分组列表配色：页面底色比单元格深一档，单元格白底、细分隔线。
class IosColors {
  const IosColors._(this.dark);
  final bool dark;
  static IosColors of(BuildContext context) =>
      IosColors._(Theme.of(context).brightness == Brightness.dark);

  /// iOS 分组页底色（systemGroupedBackground）；课表页用主题底色，不受影响。
  Color get page => dark ? const Color(0xFF000000) : const Color(0xFFF2F2F7);
  Color get cell => dark ? const Color(0xFF1C1D1F) : Colors.white;
  Color get separator =>
      dark ? const Color(0x80545458) : const Color(0x243C3C43);
  Color get secondary =>
      dark ? const Color(0xFF8E8E93) : const Color(0xFF8A8A8E);
  Color get chevron => dark ? const Color(0xFF5A5A5E) : const Color(0xFFC4C4C7);
  Color get fill => dark ? const Color(0x3D767680) : const Color(0x1F767680);
  Color get pressed => dark ? const Color(0xFF2C2C2E) : const Color(0xFFE5E5EA);
}

/// iOS 式按压反馈：按下立刻铺灰底（或缩小），松手淡出；不用 Material 水波纹。
/// 快速轻点时按下和松手落在同一帧，由松手动画从满值淡出，保证高亮可见。
class IosPressable extends StatefulWidget {
  const IosPressable({
    super.key,
    required this.onTap,
    required this.child,
    this.pressedScale,
  });
  final VoidCallback? onTap;
  final Widget child;

  /// 给小圆钮用：按下缩到这个比例，代替整块变灰。
  final double? pressedScale;

  @override
  State<IosPressable> createState() => _IosPressableState();
}

class _IosPressableState extends State<IosPressable>
    with SingleTickerProviderStateMixin {
  late final AnimationController press;

  @override
  void initState() {
    super.initState();
    // 不设上下限：缩放款松手的弹簧要能略微冲过 0，按钮回弹时稍稍放大再落定。
    press = AnimationController.unbounded(vsync: this);
  }

  // 缩放款松手时带一点回弹，灰底款照旧淡出。
  void release() => widget.pressedScale == null
      ? press.animateTo(
          0,
          duration: const Duration(milliseconds: 260),
          curve: Curves.easeOut,
        )
      : press.animateWith(IosSpring.snappy.simulation(press.value, 0));

  @override
  void dispose() {
    press.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (widget.onTap == null) return widget.child;
    final pressed = IosColors.of(context).pressed, scale = widget.pressedScale;
    return Semantics(
      button: true,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTapDown: (_) => press.value = 1,
        onTapUp: (_) => release(),
        onTapCancel: release,
        onTap: widget.onTap,
        child: AnimatedBuilder(
          animation: press,
          child: widget.child,
          builder: (context, child) => scale == null
              ? ColoredBox(
                  color: pressed.withValues(alpha: press.value),
                  child: child,
                )
              : Transform.scale(
                  scale: 1 - (1 - scale) * press.value,
                  child: child,
                ),
        ),
      ),
    );
  }
}

/// iOS 的三档弹簧，参数对应 SwiftUI 的 .snappy / .smooth / .bouncy。
/// 手势松手用 [simulation] 接住当前位置和速度；隐式动画用 [curve] 配 [settle] 时长。
class IosSpring {
  const IosSpring._(this.duration, this.bounce);
  final Duration duration;
  final double bounce;

  /// 按钮按压、开关：短促，略带回弹。
  static const snappy = IosSpring._(Duration(milliseconds: 250), .15);

  /// 页面、面板、底栏收展：不过冲，宽度和位置动画只用这一档，避免越界。
  static const smooth = IosSpring._(Duration(milliseconds: 400), 0);

  /// 选中态弹出、玻璃形变：明显回弹，只用在缩放上。
  static const bouncy = IosSpring._(Duration(milliseconds: 350), .25);

  SpringSimulation simulation(double from, double to, [double velocity = 0]) =>
      SpringSimulation(
        SpringDescription.withDurationAndBounce(
          duration: duration,
          bounce: bounce,
        ),
        from,
        to,
        velocity,
      );

  /// 弹簧的感知时长之后还要一小段才停稳，隐式动画按 1.5 倍走完。
  Duration get settle => duration * 1.5;

  /// 每档只建一次：隐式动画按曲线是否相等决定要不要重建动画。
  Curve get curve => _curves[this] ??= _SpringCurve(simulation(0, 1), settle);
  static final _curves = <IosSpring, Curve>{};
}

class _SpringCurve extends Curve {
  const _SpringCurve(this.spring, this.settle);
  final SpringSimulation spring;
  final Duration settle;

  @override
  double transformInternal(double t) =>
      spring.x(t * settle.inMicroseconds / Duration.microsecondsPerSecond);
}

/// 数字变化时只滚动变了的那几位，读数等宽不抖；倒数时新数字从上方落下，对应 SwiftUI 的
/// numericText(countsDown:)。
class IosRollingText extends StatelessWidget {
  const IosRollingText(
    this.text, {
    super.key,
    required this.style,
    this.countsDown = true,
  });
  final String text;
  final TextStyle style;
  final bool countsDown;

  @override
  Widget build(BuildContext context) {
    final still = MediaQuery.disableAnimationsOf(context);
    final digits = style.copyWith(
      fontFeatures: const [ui.FontFeature.tabularFigures()],
    );
    // 每位数字单独滚，数字之间的文字整段放，中文不被拆开排版。
    final chars = [for (final m in RegExp(r'\d|\D+').allMatches(text)) m[0]!];
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (var i = 0; i < chars.length; i++)
          ClipRect(
            child: AnimatedSwitcher(
              duration: still ? Duration.zero : IosSpring.smooth.settle,
              switchInCurve: IosSpring.smooth.curve,
              switchOutCurve: IosSpring.smooth.curve,
              transitionBuilder: (child, animation) {
                final entering = child.key == ValueKey('$i:${chars[i]}');
                final from = (countsDown ? -1.0 : 1.0) * (entering ? 1 : -1);
                return SlideTransition(
                  position: Tween(
                    begin: Offset(0, from),
                    end: Offset.zero,
                  ).animate(animation),
                  child: FadeTransition(opacity: animation, child: child),
                );
              },
              layoutBuilder: (current, previous) => Stack(
                alignment: Alignment.center,
                children: [...previous, ?current],
              ),
              child: Text(
                chars[i],
                key: ValueKey('$i:${chars[i]}'),
                style: digits,
              ),
            ),
          ),
      ],
    );
  }
}

const iosCellRadius = 22.0;

/// 标签页大标题。
class IosLargeTitle extends StatelessWidget {
  const IosLargeTitle(this.text, {super.key});
  final String text;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(20, 10, 20, 4),
    child: Text(
      text,
      style: TextStyle(
        fontSize: 32,
        fontWeight: FontWeight.w800,
        height: 1.2,
        color: Theme.of(context).colorScheme.onSurface,
      ),
    ),
  );
}

/// 分组标题（组上方的小灰字）。
class IosHeader extends StatelessWidget {
  const IosHeader(this.text, {super.key});
  final String text;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(36, 22, 36, 7),
    child: Text(
      text,
      style: TextStyle(fontSize: 13, color: IosColors.of(context).secondary),
    ),
  );
}

/// 圆角分组：行之间画细分隔线，有图标的行分隔线从文字处开始。
class IosGroup extends StatelessWidget {
  const IosGroup({super.key, this.header, this.footer, required this.children});
  final String? header, footer;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final c = IosColors.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (header != null) IosHeader(header!),
        Container(
          margin: const EdgeInsets.symmetric(horizontal: 16),
          clipBehavior: Clip.antiAlias,
          decoration: BoxDecoration(
            color: c.cell,
            borderRadius: BorderRadius.circular(iosCellRadius),
          ),
          child: Column(
            children: [
              for (var i = 0; i < children.length; i++) ...[
                if (i > 0)
                  Padding(
                    padding: EdgeInsets.only(
                      left: children[i] is IosRow
                          ? (children[i] as IosRow).inset
                          : 16,
                    ),
                    child: Divider(
                      height: .5,
                      thickness: .5,
                      color: c.separator,
                    ),
                  ),
                children[i],
              ],
            ],
          ),
        ),
        if (footer != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(36, 7, 36, 0),
            child: Text(
              footer!,
              style: TextStyle(
                fontSize: 12.5,
                color: c.secondary,
                height: 1.45,
              ),
            ),
          ),
      ],
    );
  }
}

/// iOS 设置风格的彩色小图标方块。
class IosTile extends StatelessWidget {
  const IosTile(this.icon, this.color, {super.key, this.size = 30});
  final IconData icon;
  final Color color;
  final double size;
  @override
  Widget build(BuildContext context) => Container(
    width: size,
    height: size,
    // 上亮下深的渐变 + 顶部一道细高光，接近 iOS 设置图标的质感。
    decoration: BoxDecoration(
      borderRadius: BorderRadius.circular(size * .27),
      gradient: LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [Color.lerp(color, Colors.white, .22)!, color],
      ),
      border: const Border(
        top: BorderSide(color: Color(0x59FFFFFF), width: .5),
      ),
    ),
    child: Icon(icon, size: size * .64, color: Colors.white),
  );
}

class IosChevron extends StatelessWidget {
  const IosChevron({super.key});
  @override
  Widget build(BuildContext context) => Icon(
    Icons.chevron_right_rounded,
    size: 22,
    color: IosColors.of(context).chevron,
  );
}

/// 分组里的一行：图标、标题/副标题、右侧取值或控件、箭头。
class IosRow extends StatelessWidget {
  const IosRow({
    super.key,
    this.icon,
    this.tint,
    this.leading,
    required this.title,
    this.subtitle,
    this.subtitleWidget,
    this.value,
    this.trailing,
    this.onTap,
    this.chevron,
    this.titleColor,
    this.enabled = true,
  });
  final IconData? icon;
  final Color? tint;

  /// 代替 [icon] 的 38 宽自定义图标，如校徽、课表图标。
  final Widget? leading;
  final String title;
  final String? subtitle, value;

  /// 需要彩色片段时代替 [subtitle]。
  final Widget? subtitleWidget;
  final Widget? trailing;
  final VoidCallback? onTap;
  final bool? chevron;
  final Color? titleColor;
  final bool enabled;

  /// 分组里上方分隔线的左缩进，从文字处开始。
  double get inset => icon != null
      ? 58
      : leading != null
      ? 66
      : 16;

  @override
  Widget build(BuildContext context) {
    final c = IosColors.of(context);
    final arrow = chevron ?? (onTap != null && trailing == null);
    return IosPressable(
      onTap: enabled ? onTap : null,
      child: ConstrainedBox(
        constraints: BoxConstraints(
          minHeight: subtitle == null && subtitleWidget == null ? 50 : 62,
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Row(
            children: [
              if (icon != null) ...[
                IosTile(icon!, tint ?? Theme.of(context).colorScheme.primary),
                const SizedBox(width: 12),
              ] else if (leading != null) ...[
                SizedBox(width: 38, child: leading),
                const SizedBox(width: 12),
              ],
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 10),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 16.5,
                          height: 1.25,
                          color: enabled
                              ? titleColor ??
                                    Theme.of(context).colorScheme.onSurface
                              : c.secondary,
                        ),
                      ),
                      if (subtitleWidget != null || subtitle != null)
                        Padding(
                          padding: const EdgeInsets.only(top: 2),
                          child: DefaultTextStyle.merge(
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(fontSize: 13, color: c.secondary),
                            child: subtitleWidget ?? Text(subtitle!),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
              if (value != null)
                Padding(
                  padding: const EdgeInsets.only(left: 8),
                  child: Text(
                    value!,
                    style: TextStyle(fontSize: 16, color: c.secondary),
                  ),
                ),
              ?trailing,
              if (arrow) ...[const SizedBox(width: 6), const IosChevron()],
            ],
          ),
        ),
      ),
    );
  }
}

/// 带标题和数值的 iOS 滑块行；拖动时只改本地显示，松手才保存。
class IosSliderRow extends StatefulWidget {
  const IosSliderRow({
    super.key,
    required this.title,
    required this.value,
    required this.min,
    required this.max,
    required this.label,
    required this.onChangeEnd,
    this.divisions,
    this.onChanged,
  });
  final String title;
  final double value, min, max;
  final int? divisions;
  final String Function(double) label;

  /// 保存新值；完成前滑块停在松手位置，避免先弹回旧值再动画到新值。
  final Future<void> Function(double) onChangeEnd;

  /// 拖动中的值，用于实时预览；不保存。
  final ValueChanged<double>? onChanged;

  @override
  State<IosSliderRow> createState() => _IosSliderRowState();
}

class _IosSliderRowState extends State<IosSliderRow> {
  double? dragging;
  @override
  Widget build(BuildContext context) {
    final v = (dragging ?? widget.value).clamp(widget.min, widget.max);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 6),
      child: Column(
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  widget.title,
                  style: const TextStyle(fontSize: 16.5),
                ),
              ),
              Text(
                widget.label(v),
                style: TextStyle(
                  fontSize: 15,
                  color: IosColors.of(context).secondary,
                ),
              ),
            ],
          ),
          SizedBox(
            width: double.infinity,
            child: CupertinoSlider(
              value: v,
              min: widget.min,
              max: widget.max,
              divisions: widget.divisions,
              activeColor: Theme.of(context).colorScheme.primary,
              onChanged: (x) {
                setState(() => dragging = x);
                widget.onChanged?.call(x);
              },
              onChangeEnd: (x) async {
                setState(() => dragging = x);
                try {
                  await widget.onChangeEnd(x);
                } finally {
                  if (mounted) setState(() => dragging = null);
                }
              },
            ),
          ),
        ],
      ),
    );
  }
}

/// iOS 操作表：选项列表 + 单独的“取消”。返回选中的文字，取消为 null。
Future<String?> showIosActions(
  BuildContext context, {
  String? title,
  String? message,
  required List<String> actions,
  Set<String> destructive = const {},
  String? selected,

  /// 放在选项文字前面的小图标，如颜色选项的色点。
  Map<String, Widget> leading = const {},
}) => showCupertinoModalPopup<String>(
  context: context,
  builder: (ctx) => CupertinoActionSheet(
    title: title == null ? null : Text(title),
    message: message == null ? null : Text(message),
    actions: [
      for (final a in actions)
        CupertinoActionSheetAction(
          isDestructiveAction: destructive.contains(a),
          isDefaultAction: a == selected,
          onPressed: () => Navigator.pop(ctx, a),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (leading[a] case final icon?) ...[
                icon,
                const SizedBox(width: 10),
              ],
              Flexible(child: Text(a == selected ? '$a  ✓' : a)),
            ],
          ),
        ),
    ],
    cancelButton: CupertinoActionSheetAction(
      onPressed: () => Navigator.pop(ctx),
      child: const Text('取消'),
    ),
  ),
);

/// iOS 导航栏上的文字按钮（取消 / 完成 / 添加）。
class IosTextButton extends StatelessWidget {
  const IosTextButton(
    this.text, {
    super.key,
    this.onPressed,
    this.bold = false,
  });
  final String text;
  final VoidCallback? onPressed;
  final bool bold;
  @override
  Widget build(BuildContext context) => TextButton(
    onPressed: onPressed,
    style: TextButton.styleFrom(
      foregroundColor: Theme.of(context).colorScheme.primary,
      disabledForegroundColor: IosColors.of(context).chevron,
      padding: const EdgeInsets.symmetric(horizontal: 16),
      minimumSize: const Size(44, 44),
      textStyle: TextStyle(
        fontSize: 17,
        fontWeight: bold ? FontWeight.w700 : FontWeight.w400,
      ),
    ),
    child: Text(text),
  );
}

/// 底部滚轮弹层的外框：左“取消”、中间标题、右“完成”，下面放滚轮。
class IosPickerSheet extends StatelessWidget {
  const IosPickerSheet({
    super.key,
    this.title,
    this.labels = const [],
    required this.onDone,
    required this.child,
  });
  final String? title;

  /// 每列滚轮上方的小标题（如“开始”“结束”），为空则不显示。
  final List<String> labels;
  final VoidCallback onDone;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final ios = IosColors.of(context);
    // 弹层没有 Material 祖先，靠这里提供默认文字样式。
    return Material(
      color: ios.cell,
      borderRadius: const BorderRadius.vertical(top: Radius.circular(14)),
      clipBehavior: Clip.antiAlias,
      child: SizedBox(
        height: labels.isEmpty ? 300 : 324,
        child: SafeArea(
          top: false,
          child: Column(
            children: [
              SizedBox(
                height: 48,
                child: Row(
                  children: [
                    IosTextButton(
                      '取消',
                      onPressed: () => Navigator.pop(context),
                    ),
                    Expanded(
                      child: Text(
                        title ?? '',
                        textAlign: TextAlign.center,
                        style: const TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    IosTextButton('完成', bold: true, onPressed: onDone),
                  ],
                ),
              ),
              Divider(height: .5, thickness: .5, color: ios.separator),
              if (labels.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 10),
                  child: Row(
                    children: [
                      for (final l in labels)
                        Expanded(
                          child: Text(
                            l,
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              fontSize: 13,
                              color: ios.secondary,
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              Expanded(child: child),
            ],
          ),
        ),
      ),
    );
  }
}

/// iOS 日期滚轮，点“完成”返回所选日期，取消返回 null。
Future<DateTime?> showIosDatePicker(
  BuildContext context, {
  required DateTime initial,
  String? title,
}) {
  var picked = DateTime(initial.year, initial.month, initial.day);
  return showCupertinoModalPopup<DateTime>(
    context: context,
    builder: (ctx) => IosPickerSheet(
      title: title,
      onDone: () => Navigator.pop(ctx, picked),
      child: CupertinoTheme(
        data: CupertinoThemeData(
          brightness: Theme.of(ctx).brightness,
          textTheme: CupertinoTextThemeData(
            dateTimePickerTextStyle: TextStyle(
              fontSize: 21,
              color: Theme.of(ctx).colorScheme.onSurface,
            ),
          ),
        ),
        child: CupertinoDatePicker(
          mode: CupertinoDatePickerMode.date,
          dateOrder: DatePickerDateOrder.ymd,
          initialDateTime: picked,
          minimumYear: 2000,
          maximumYear: 2100,
          onDateTimeChanged: (d) => picked = DateTime(d.year, d.month, d.day),
        ),
      ),
    ),
  );
}

/// iOS 输入弹窗：标题 + 单行输入框 + 取消 / 保存；空内容不能保存。
Future<String?> showIosInput(
  BuildContext context, {
  required String title,
  String value = '',
  String placeholder = '名称',
}) {
  final controller = TextEditingController(text: value);
  return showCupertinoDialog<String>(
    context: context,
    builder: (ctx) => CupertinoAlertDialog(
      title: Text(title),
      content: Padding(
        padding: const EdgeInsets.only(top: 12),
        child: CupertinoTextField(
          controller: controller,
          autofocus: true,
          maxLength: 60,
          placeholder: placeholder,
          style: TextStyle(color: Theme.of(ctx).colorScheme.onSurface),
          onSubmitted: (v) {
            if (v.trim().isNotEmpty) Navigator.pop(ctx, v.trim());
          },
        ),
      ),
      actions: [
        CupertinoDialogAction(
          onPressed: () => Navigator.pop(ctx),
          child: const Text('取消'),
        ),
        ListenableBuilder(
          listenable: controller,
          builder: (_, _) => CupertinoDialogAction(
            isDefaultAction: true,
            onPressed: controller.text.trim().isEmpty
                ? null
                : () => Navigator.pop(ctx, controller.text.trim()),
            child: const Text('保存'),
          ),
        ),
      ],
    ),
  );
}

/// iOS 26 液态玻璃开关：按住时白色滑块胀成透明玻璃泡，泡沿把下面的轨道折射弯曲；
/// 动效与底栏透镜共用 [LiquidGlassDynamics]：点按时先鼓起、滑到另一端、到位后再缩回，
/// 拖动时跟手并随速度拉伸、形变。
class IosSwitch extends StatefulWidget {
  const IosSwitch({
    super.key,
    required this.value,
    required this.onChanged,
    this.activeColor = const Color(0xFF34C759),
  });
  final bool value;
  final ValueChanged<bool>? onChanged;
  final Color activeColor;

  @override
  State<IosSwitch> createState() => _IosSwitchState();
}

Future<ui.FragmentProgram>? _switchProgram;

class _IosSwitchState extends State<IosSwitch> with TickerProviderStateMixin {
  static const width = 64.0, height = 28.0, thumb = 38.0, inset = 2.0;
  static const travel = width - inset * 2 - thumb;

  /// 位置以「档」计：0 关、1 开，一档宽 [travel]。
  late final fluid = LiquidGlassDynamics(
    vsync: this,
    maxIndex: 1,
    index: widget.value ? 1 : 0,
    directFollowRate: 24,
    shapeElasticity: 2,
  )..addListener(landed);
  bool held = false, dragging = false;
  double dragFrom = 0, dragX = 0;

  /// 拖动中滑块顶到的那一端（0 左、1 右）；顶到新的一端时震一下。
  double? edge;
  ui.FragmentShader? shader;

  bool get enabled => widget.onChanged != null;
  double get current => widget.value ? 1 : 0;

  @override
  void initState() {
    super.initState();
    fluid.configure(travel);
    (_switchProgram ??= ui.FragmentProgram.fromAsset(
      'shaders/guga_switch.frag',
    )).then((program) {
      if (mounted) setState(() => shader = program.fragmentShader());
    }, onError: (Object _) {});
  }

  /// 落定后与外部值不一致（如通知权限被拒、保存没成功）时回到真实值。
  void landed() {
    if (held || fluid.isMoving) return;
    if ((fluid.position - current).abs() > .5) fluid.releaseTo(current);
  }

  void commit(bool to, {bool haptic = true}) {
    if (to == widget.value) return;
    if (haptic) HapticFeedback.lightImpact();
    widget.onChanged!(to);
  }

  @override
  void didUpdateWidget(IosSwitch old) {
    super.didUpdateWidget(old);
    if (old.value != widget.value && !held && !fluid.isTapping) {
      fluid.releaseTo(current);
    }
  }

  @override
  void dispose() {
    shader?.dispose();
    fluid.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    fluid.reduced = MediaQuery.disableAnimationsOf(context);
    return Semantics(
      toggled: widget.value,
      enabled: enabled,
      child: Opacity(
        opacity: enabled ? 1 : .5,
        // 手指一碰就鼓起：点击识别器要等手势竞争出结果（最多 100ms）才回调。
        // 松手时先按当前值收起，点按或拖动的回调随后在同一事件里改写去向。
        child: Listener(
          onPointerDown: enabled
              ? (_) {
                  held = true;
                  fluid.grab();
                }
              : null,
          onPointerUp: enabled
              ? (_) {
                  held = false;
                  fluid.releaseTo(current);
                }
              : null,
          onPointerCancel: enabled
              ? (_) {
                  held = dragging = false;
                  fluid.releaseTo(current);
                }
              : null,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTapUp: enabled
                ? (_) {
                    fluid.tapTo(1 - current);
                    commit(!widget.value);
                  }
                : null,
            onHorizontalDragStart: enabled
                ? (_) {
                    dragging = true;
                    dragFrom = fluid.position;
                    dragX = 0;
                    edge = dragFrom <= 0 ? 0 : (dragFrom >= 1 ? 1 : null);
                  }
                : null,
            onHorizontalDragUpdate: enabled
                ? (d) {
                    dragX += d.delta.dx;
                    final raw = dragFrom + dragX / travel;
                    fluid.dragTo(raw);
                    final at = raw <= 0 ? 0.0 : (raw >= 1 ? 1.0 : null);
                    if (at != null && at != edge) HapticFeedback.lightImpact();
                    edge = at;
                  }
                : null,
            onHorizontalDragEnd: enabled
                ? (d) {
                    dragging = false;
                    final v = d.velocity.pixelsPerSecond.dx;
                    final to = v.abs() > 300 ? v > 0 : fluid.position > .5;
                    fluid.releaseTo(to ? 1 : 0);
                    // 拖到这一端时已经震过，松手不再重复。
                    commit(to, haptic: edge != (to ? 1 : 0));
                  }
                : null,
            child: RepaintBoundary(
              child: CustomPaint(
                size: const Size(width, height),
                painter: _SwitchPainter(
                  fluid: fluid,
                  shader: shader,
                  active: widget.activeColor,
                  off: dark ? const Color(0xFF39393D) : const Color(0xFFE9E9EB),
                  cell: IosColors.of(context).cell,
                  dpr: MediaQuery.devicePixelRatioOf(context),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _SwitchPainter extends CustomPainter {
  _SwitchPainter({
    required this.fluid,
    required this.shader,
    required this.active,
    required this.off,
    required this.cell,
    required this.dpr,
  }) : super(repaint: fluid);
  final LiquidGlassDynamics fluid;
  final ui.FragmentShader? shader;
  final Color active, off, cell;
  final double dpr;

  @override
  void paint(Canvas canvas, Size size) {
    const s = _IosSwitchState.width, h = _IosSwitchState.height;
    final press = fluid.pressure, x = fluid.position;
    final glass = press.clamp(0.0, 1.0);
    final color = Color.lerp(off, active, x.clamp(0.0, 1.0))!;
    final center = Offset(
      _IosSwitchState.inset +
          _IosSwitchState.thumb / 2 +
          x * _IosSwitchState.travel,
      h / 2,
    );
    final lens = Rect.fromCenter(
      center: center,
      width: _IosSwitchState.thumb * (1 + .36 * press),
      height: (h - _IosSwitchState.inset * 2) * (1 + .5 * press),
    );

    // 白色滑块的两层阴影：一层贴身、一层散开；变成玻璃后淡成一圈柔影。
    // 拉伸和果冻形变只在着色器里做，阴影跟着基础形状走即可。
    final pill = RRect.fromRectAndRadius(
      lens,
      Radius.circular(lens.height / 2),
    );
    canvas.drawRRect(
      pill.shift(const Offset(0, 3)),
      Paint()
        ..color = Colors.black.withValues(alpha: .12 - .04 * glass)
        ..maskFilter = MaskFilter.blur(BlurStyle.normal, 4 + 2 * glass),
    );
    canvas.drawRRect(
      pill.shift(const Offset(0, 1)),
      Paint()
        ..color = Colors.black.withValues(alpha: .06 * (1 - glass))
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, .8),
    );

    final shader = this.shader;
    if (shader == null) {
      // 着色器加载完成前的一两帧：只画轨道和白色滑块。
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Offset.zero & const Size(s, h),
          const Radius.circular(h / 2),
        ),
        Paint()..color = color,
      );
      canvas.drawRRect(pill, Paint()..color = Colors.white);
      return;
    }
    // 与底栏相同的拉伸矩阵：沿运动方向拉长、垂直方向收窄。
    final along = 1 + fluid.stretch, across = 1 / along;
    final c = math.cos(fluid.angle), sn = math.sin(fluid.angle);
    final a = along * c * c + across * sn * sn;
    final b = (along - across) * c * sn;
    final d = along * sn * sn + across * c * c;
    final values = <double>[
      s,
      h,
      center.dx,
      center.dy,
      lens.width / 2,
      lens.height / 2,
      color.r,
      color.g,
      color.b,
      cell.r,
      cell.g,
      cell.b,
      press,
      6,
      .5,
      fluid.energy,
      dpr,
      fluid.bend.dx,
      fluid.bend.dy,
      d,
      -b,
      -b,
      a,
    ];
    for (var i = 0; i < values.length; i++) {
      shader.setFloat(i, values[i]);
    }
    canvas.drawRect(
      (Offset.zero & const Size(s, h)).inflate(24),
      Paint()..shader = shader,
    );
  }

  @override
  bool shouldRepaint(_SwitchPainter old) =>
      old.shader != shader ||
      old.active != active ||
      old.off != off ||
      old.cell != cell ||
      old.dpr != dpr;
}
