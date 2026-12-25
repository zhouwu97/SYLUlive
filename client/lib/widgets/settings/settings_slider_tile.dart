import 'package:flutter/material.dart';
import '../../theme/app_theme_tokens.dart';
import '../app_card.dart';

/// 专用的全宽 Slider 设置项组件 (支持 valueText / valueLabel 兼容)
class SettingsSliderTile extends StatefulWidget {
  final String title;
  final String? subtitle;
  final double value;
  final double min;
  final double max;
  final int? divisions;
  final ValueChanged<double> onChanged;
  final SemanticFormatterCallback? semanticFormatterCallback;
  final String? valueText;
  final String? valueLabel;
  final bool enabled;
  final bool applyOnRelease;

  const SettingsSliderTile({
    super.key,
    required this.title,
    this.subtitle,
    required this.value,
    this.min = 0.0,
    this.max = 1.0,
    this.divisions,
    required this.onChanged,
    this.semanticFormatterCallback,
    this.valueText,
    this.valueLabel,
    this.enabled = true,
    this.applyOnRelease = false,
  });

  @override
  State<SettingsSliderTile> createState() => _SettingsSliderTileState();
}

class _SettingsSliderTileState extends State<SettingsSliderTile> {
  double? _dragValue;

  @override
  void didUpdateWidget(SettingsSliderTile oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!widget.enabled) _dragValue = null;
  }

  void _change(double value) {
    // 键盘或无障碍单步调节也可直接生效，不依赖触摸结束事件。
    if (_dragValue == null) {
      widget.onChanged(value);
    } else {
      setState(() => _dragValue = value);
    }
  }

  void _finish(double value) {
    if (_dragValue == null) return;
    setState(() => _dragValue = null);
    if (value != widget.value) widget.onChanged(value);
  }

  @override
  Widget build(BuildContext context) {
    final primaryColor = AppThemeTokens.of(context).primary;

    final value = _dragValue ?? widget.value;
    final label = (_dragValue == null
            ? null
            : widget.semanticFormatterCallback?.call(value)) ??
        widget.valueText ??
        widget.valueLabel ??
        '';
    final tokens = AppThemeTokens.of(context);

    return Opacity(
      opacity: widget.enabled ? 1.0 : 0.5,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 11),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        widget.title,
                        style: TextStyle(
                          fontSize: 16,
                          color: tokens.textPrimary,
                        ),
                      ),
                      if (widget.subtitle != null) ...[
                        const SizedBox(height: 2),
                        Text(
                          widget.subtitle!,
                          style: TextStyle(
                            fontSize: 13,
                            color: appContentSecondaryColor(context,
                                AppThemeTokens.of(context).textSecondary),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                if (label.isNotEmpty) ...[
                  const SizedBox(width: 8),
                  Text(
                    label,
                    style: TextStyle(
                      fontSize: 15,
                      color: appContentSecondaryColor(
                          context, tokens.textSecondary),
                    ),
                  ),
                ],
              ],
            ),
            const SizedBox(height: 4),
            SliderTheme(
              data: SliderTheme.of(context).copyWith(
                trackHeight: 4,
                activeTrackColor: primaryColor,
                activeTickMarkColor: Colors.transparent,
                inactiveTickMarkColor: tokens.textDisabled,
                inactiveTrackColor: tokens.surfaceMuted,
                thumbColor: Colors.white,
                overlayColor: Colors.transparent,
                thumbShape: const RoundSliderThumbShape(
                  enabledThumbRadius: 11,
                  elevation: 3,
                ),
                // 外圈与圆钮同大：轨道两端对齐标题和数值，圆钮在尽头也整个可按。
                overlayShape: const RoundSliderOverlayShape(overlayRadius: 11),
              ),
              child: SizedBox(
                height: 36,
                child: Slider(
                  value: value,
                  min: widget.min,
                  max: widget.max,
                  divisions: widget.divisions,
                  semanticFormatterCallback: widget.semanticFormatterCallback,
                  onChangeStart:
                      widget.applyOnRelease ? (v) => _dragValue = v : null,
                  onChanged: widget.enabled ? _change : null,
                  onChangeEnd: widget.applyOnRelease ? _finish : null,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
