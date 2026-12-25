import 'package:flutter/material.dart';
import '../global_background_wrapper.dart';
import '../liquid_glass/liquid_glass_scene.dart';
import '../liquid_glass/liquid_glass_switch.dart';
import '../../theme/app_haptics.dart';

/// 设置里统一的胶囊开关；保留原生开关的输入、焦点和无障碍语义。
///
/// 有玻璃场景时由 [LiquidGlassSwitch] 绘制，其余页面用同尺寸的实色胶囊。
class SettingsSwitch extends StatelessWidget {
  final bool value;
  final ValueChanged<bool>? onChanged;

  const SettingsSwitch({
    super.key,
    required this.value,
    this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    final onChanged = AppHaptics.ticked(this.onChanged);
    final source = LiquidGlassScene.maybeOf(context);
    // 玻璃开关禁用时会退回系统圆钮，换成实色胶囊，形状才不会变。
    if (source != null &&
        onChanged != null &&
        !SharedPageBackground.of(context)) {
      return RepaintBoundary(
        child: LiquidGlassSwitch(
            value: value, onChanged: onChanged, source: source, label: ''),
      );
    }
    if (MediaQuery.highContrastOf(context)) {
      return Switch(value: value, onChanged: onChanged);
    }
    return _CapsuleSwitch(value: value, onChanged: onChanged);
  }
}

/// 整行可点的开关，用在没有分组卡片的表单和弹窗里；分组里用 SettingsTile。
class SettingsSwitchRow extends StatelessWidget {
  const SettingsSwitchRow({
    super.key,
    required this.value,
    required this.onChanged,
    required this.title,
    this.subtitle,
    this.secondary,
    this.contentPadding,
    this.dense,
  });

  final bool value;
  final ValueChanged<bool>? onChanged;
  final Widget title;
  final Widget? subtitle;
  final Widget? secondary;
  final EdgeInsetsGeometry? contentPadding;
  final bool? dense;

  @override
  Widget build(BuildContext context) {
    final toggle = AppHaptics.ticked(onChanged);
    return MergeSemantics(
      child: ListTile(
        contentPadding: contentPadding,
        dense: dense,
        enabled: toggle != null,
        leading: secondary,
        title: title,
        subtitle: subtitle,
        trailing: SettingsSwitch(value: value, onChanged: onChanged),
        onTap: toggle == null ? null : () => toggle(!value),
      ),
    );
  }
}

/// 与玻璃开关静止时同一外形：轨道 56×30，滑块 30×24，按住时滑块略微拉长。
class _CapsuleSwitch extends StatefulWidget {
  const _CapsuleSwitch({required this.value, required this.onChanged});

  final bool value;
  final ValueChanged<bool>? onChanged;

  @override
  State<_CapsuleSwitch> createState() => _CapsuleSwitchState();
}

class _CapsuleSwitchState extends State<_CapsuleSwitch> {
  static const _on = Color(0xff34c759);
  bool _pressed = false;
  bool _focused = false;

  void _press(bool pressed) => setState(() => _pressed = pressed);

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final enabled = widget.onChanged != null;
    final duration = MediaQuery.disableAnimationsOf(context)
        ? Duration.zero
        : const Duration(milliseconds: 220);
    final showFocus = _focused &&
        FocusManager.instance.highlightMode == FocusHighlightMode.traditional;

    return SizedBox(
      width: 72,
      height: 48,
      child: Stack(
        alignment: Alignment.center,
        children: [
          if (showFocus)
            Container(
              width: 64,
              height: 38,
              decoration: BoxDecoration(
                border: Border.all(color: _on, width: 2),
                borderRadius: BorderRadius.circular(19),
              ),
            ),
          Opacity(
            opacity: enabled ? 1 : .5,
            child: AnimatedContainer(
              duration: duration,
              curve: Curves.easeOut,
              width: 56,
              height: 30,
              padding: const EdgeInsets.all(3),
              decoration: BoxDecoration(
                color: widget.value
                    ? _on
                    : isDark
                        ? const Color(0xff3f434c)
                        : const Color(0xffe3e3e8),
                borderRadius: BorderRadius.circular(15),
              ),
              child: AnimatedAlign(
                duration: duration,
                curve: Curves.easeOutCubic,
                alignment:
                    widget.value ? Alignment.centerRight : Alignment.centerLeft,
                child: AnimatedContainer(
                  duration: duration,
                  curve: Curves.easeOutCubic,
                  width: _pressed && enabled ? 34 : 30,
                  height: 24,
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(12),
                    boxShadow: const [
                      BoxShadow(
                        color: Color(0x24000000),
                        blurRadius: 3,
                        offset: Offset(0, 1),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
          Positioned.fill(
            child: Listener(
              onPointerDown: (_) => _press(true),
              onPointerUp: (_) => _press(false),
              onPointerCancel: (_) => _press(false),
              child: Opacity(
                opacity: 0,
                alwaysIncludeSemantics: true,
                child: Switch(
                  value: widget.value,
                  onChanged: widget.onChanged,
                  onFocusChange: (focused) =>
                      setState(() => _focused = focused),
                  materialTapTargetSize: MaterialTapTargetSize.padded,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
