import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/physics.dart';

import '../../../timetable_theme.dart';
import '../../theme/app_haptics.dart';
import '../../theme/oklch.dart';
import 'schedule_color_option.dart';
import '../../theme/app_icons.dart';

/// 一个色块：纯色，或一圈渐变（多色方案）。
class ScheduleSwatch {
  const ScheduleSwatch(this.option, this.name, {this.colors});

  final ScheduleColorOption option;

  /// 只给读屏和长按提示，界面上不写。
  final String name;
  final List<Color>? colors;
}

/// 色块网格，一行 8 个，最后一个是自定义；选中自定义时下面展开色相和明暗两条。
class ScheduleColorPicker extends StatefulWidget {
  const ScheduleColorPicker({
    super.key,
    required this.swatches,
    required this.selected,
    required this.chroma,
    required this.fallback,
    required this.onPreview,
    required this.onPick,
  });

  final List<ScheduleSwatch> swatches;
  final ScheduleColorOption selected;

  /// 自定义颜色的固定彩度，拖出来的颜色都能直接用。
  final double chroma;

  /// 还没选过单色时，自定义从这个颜色开始。
  final Color fallback;

  /// 拖动中只改预览，松手才 [onPick]。
  final ValueChanged<ScheduleColorOption> onPreview;
  final ValueChanged<ScheduleColorOption> onPick;

  @override
  State<ScheduleColorPicker> createState() => _ScheduleColorPickerState();
}

class _ScheduleColorPickerState extends State<ScheduleColorPicker> {
  static const _minLight = .22, _maxLight = .96;

  late bool _custom =
      !widget.swatches.any((swatch) => swatch.option == widget.selected);

  /// 拖动时的色相和明暗；颜色存成 #RRGGBB 后反推会有误差，所以自己记着。
  ({double hue, double light})? _draft;

  ({double hue, double light}) get _current {
    if (_draft case final draft?) return draft;
    final color = toOklch(widget.selected.color ?? widget.fallback);
    return (hue: color.h, light: color.l.clamp(_minLight, _maxLight));
  }

  ScheduleColorOption _option(({double hue, double light}) value) =>
      ScheduleColorOption.of(fromOklch(value.light, widget.chroma, value.hue));

  @override
  void didUpdateWidget(ScheduleColorPicker oldWidget) {
    super.didUpdateWidget(oldWidget);
    // 恢复默认、换主题等外部改动后回到对应色块。
    if (_custom &&
        widget.selected != oldWidget.selected &&
        (_draft == null || widget.selected != _option(_draft!))) {
      _draft = null;
      _custom =
          !widget.swatches.any((swatch) => swatch.option == widget.selected);
    }
  }

  void _pick(ScheduleSwatch swatch) {
    AppHaptics.tick();
    setState(() {
      _custom = false;
      _draft = null;
    });
    widget.onPick(swatch.option);
  }

  void _pickCustom() {
    AppHaptics.tick();
    if (_custom) return;
    final start = _current;
    setState(() {
      _custom = true;
      _draft = start;
    });
    widget.onPick(_option(start));
  }

  void _drag(({double hue, double light}) value) {
    setState(() => _draft = value);
    widget.onPreview(_option(value));
  }

  void _dragEnd() {
    if (_draft case final draft?) widget.onPick(_option(draft));
  }

  @override
  Widget build(BuildContext context) {
    final current = _current;
    final color = fromOklch(current.light, widget.chroma, current.hue);
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final cell = constraints.maxWidth / 8;
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Wrap(
                children: [
                  for (final swatch in widget.swatches)
                    _SwatchButton(
                      key: ValueKey('schedule-swatch-${swatch.option.name}'),
                      width: cell,
                      name: swatch.name,
                      color: swatch.option.color,
                      colors: swatch.colors,
                      selected: !_custom && swatch.option == widget.selected,
                      onTap: () => _pick(swatch),
                    ),
                  _SwatchButton(
                    key: const ValueKey('schedule-swatch-custom'),
                    width: cell,
                    name: '自定义，自己调色相和明暗',
                    color: _custom ? color : null,
                    icon: _custom ? AppIcons.filter : AppIcons.plus,
                    selected: _custom,
                    onTap: _pickCustom,
                  ),
                ],
              ),
              ScheduleReveal(
                open: _custom,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(4, 8, 4, 4),
                  child: Column(
                    children: [
                      _ColorStrip(
                        key: const ValueKey('schedule-custom-hue'),
                        label: '色相',
                        colors: [
                          for (var i = 0; i <= 12; i++)
                            fromOklch(.72, .13, i * 30.0),
                        ],
                        value: current.hue / 360,
                        thumb: color,
                        onChanged: (t) =>
                            _drag((hue: t * 360, light: current.light)),
                        onEnd: _dragEnd,
                      ),
                      const SizedBox(height: 12),
                      _ColorStrip(
                        key: const ValueKey('schedule-custom-light'),
                        label: '明暗',
                        colors: [
                          fromOklch(_minLight, widget.chroma, current.hue),
                          fromOklch(.6, widget.chroma, current.hue),
                          fromOklch(_maxLight, .04, current.hue),
                        ],
                        value: (current.light - _minLight) /
                            (_maxLight - _minLight),
                        thumb: color,
                        onChanged: (t) => _drag((
                          hue: current.hue,
                          light: _minLight + t * (_maxLight - _minLight),
                        )),
                        onEnd: _dragEnd,
                      ),
                    ],
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

/// 原地展开、收起一块内容。
class ScheduleReveal extends StatelessWidget {
  const ScheduleReveal({super.key, required this.open, required this.child});

  final bool open;
  final Widget child;

  static Duration duration(BuildContext context) =>
      MediaQuery.disableAnimationsOf(context)
          ? Duration.zero
          : const Duration(milliseconds: 280);

  @override
  Widget build(BuildContext context) => TweenAnimationBuilder<double>(
        tween: Tween(end: open ? 1 : 0),
        duration: duration(context),
        curve: Curves.easeOutCubic,
        child: child,
        builder: (context, value, child) => value == 0
            ? const SizedBox(width: double.infinity)
            : ClipRect(
                child: Align(
                  alignment: Alignment.topCenter,
                  heightFactor: value,
                  child: Opacity(opacity: value, child: child),
                ),
              ),
      );
}

/// 按下缩小、松手回弹；选中时外圈从小处弹出来。长按显示说明。
class _SwatchButton extends StatefulWidget {
  const _SwatchButton({
    super.key,
    required this.width,
    required this.name,
    required this.selected,
    required this.onTap,
    this.color,
    this.colors,
    this.icon,
  });

  final double width;
  final String name;
  final bool selected;
  final VoidCallback onTap;
  final Color? color;
  final List<Color>? colors;
  final IconData? icon;

  @override
  State<_SwatchButton> createState() => _SwatchButtonState();
}

class _SwatchButtonState extends State<_SwatchButton>
    with TickerProviderStateMixin {
  static const double _size = 32;

  late final _scale = AnimationController.unbounded(vsync: this, value: 1);
  late final _ring = AnimationController.unbounded(
      vsync: this, value: widget.selected ? 1 : 0);

  void _spring(AnimationController controller, double target,
      {int milliseconds = 300, double bounce = .5, double? velocity}) {
    if (MediaQuery.disableAnimationsOf(context)) {
      controller.value = target;
      return;
    }
    controller.animateWith(SpringSimulation(
      SpringDescription.withDurationAndBounce(
          duration: Duration(milliseconds: milliseconds), bounce: bounce),
      controller.value,
      target,
      velocity ?? controller.velocity,
    ));
  }

  @override
  void didUpdateWidget(_SwatchButton oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.selected == widget.selected) return;
    if (widget.selected) {
      _ring.value = .55;
      _spring(_ring, 1, milliseconds: 340, bounce: .45);
      _spring(_scale, 1, velocity: -2.4);
    } else {
      _spring(_ring, 0, milliseconds: 220, bounce: 0);
    }
  }

  @override
  void dispose() {
    _scale.dispose();
    _ring.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final tokens = TimetableColors.of(context);
    final color = widget.color;
    final colors = widget.colors;
    final face = DecoratedBox(
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: color ?? tokens.surfaceMuted,
        gradient: colors == null
            ? null
            : SweepGradient(colors: [...colors, colors.first]),
        border: Border.all(color: tokens.outline, width: .5),
      ),
      child: widget.icon == null
          ? null
          : Center(
              child: Icon(
                widget.icon,
                size: 17,
                color: color == null
                    ? tokens.textSecondary
                    : TimetableColors.readableOn(Colors.white, color,
                        minContrast: 3),
              ),
            ),
    );
    return Semantics(
      button: true,
      selected: widget.selected,
      label: widget.name,
      excludeSemantics: true,
      onTap: widget.onTap,
      child: Tooltip(
        message: widget.name,
        triggerMode: TooltipTriggerMode.longPress,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTapDown: (_) => _spring(_scale, .84, milliseconds: 160, bounce: 0),
          onTapUp: (_) => _spring(_scale, 1),
          onTapCancel: () => _spring(_scale, 1),
          onTap: widget.onTap,
          child: SizedBox(
            width: widget.width,
            height: 48,
            child: Center(
              child: AnimatedBuilder(
                animation: Listenable.merge([_scale, _ring]),
                child: SizedBox.square(dimension: _size, child: face),
                builder: (context, child) => Transform.scale(
                  scale: _scale.value,
                  child: Stack(
                    alignment: Alignment.center,
                    children: [
                      Opacity(
                        opacity: _ring.value.clamp(0.0, 1.0),
                        child: Transform.scale(
                          scale: .7 + .3 * _ring.value,
                          child: Container(
                            width: _size + 9,
                            height: _size + 9,
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              border:
                                  Border.all(color: tokens.primary, width: 2),
                            ),
                          ),
                        ),
                      ),
                      child!,
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _ColorStrip extends StatelessWidget {
  const _ColorStrip({
    super.key,
    required this.label,
    required this.colors,
    required this.value,
    required this.thumb,
    required this.onChanged,
    required this.onEnd,
  });

  static const double _thumb = 30;

  final String label;
  final List<Color> colors;
  final double value;
  final Color thumb;
  final ValueChanged<double> onChanged;
  final VoidCallback onEnd;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
        builder: (context, constraints) {
          final travel = constraints.maxWidth - _thumb;
          void at(Offset position) =>
              onChanged(((position.dx - _thumb / 2) / travel).clamp(0.0, 1.0));
          void step(double delta) {
            onChanged((value + delta).clamp(0.0, 1.0));
            onEnd();
          }

          return Semantics(
            slider: true,
            label: label,
            value: '${(value * 100).round()}%',
            increasedValue: '${(math.min(1, value + .05) * 100).round()}%',
            decreasedValue: '${(math.max(0, value - .05) * 100).round()}%',
            onIncrease: () => step(.05),
            onDecrease: () => step(-.05),
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTapUp: (details) {
                at(details.localPosition);
                onEnd();
              },
              onHorizontalDragStart: (details) => at(details.localPosition),
              onHorizontalDragUpdate: (details) => at(details.localPosition),
              onHorizontalDragEnd: (_) => onEnd(),
              child: SizedBox(
                height: 36,
                child: Stack(
                  alignment: Alignment.centerLeft,
                  children: [
                    Container(
                      height: 24,
                      decoration: BoxDecoration(
                        gradient: LinearGradient(colors: colors),
                        borderRadius: BorderRadius.circular(12),
                      ),
                    ),
                    Positioned(
                      left: value.clamp(0.0, 1.0) * travel,
                      child: Container(
                        width: _thumb,
                        height: _thumb,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: thumb,
                          border: Border.all(color: Colors.white, width: 3),
                          boxShadow: const [
                            BoxShadow(
                              color: Color(0x40000000),
                              blurRadius: 6,
                              offset: Offset(0, 2),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          );
        },
      );
}
