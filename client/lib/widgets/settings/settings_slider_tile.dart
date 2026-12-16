import 'package:flutter/material.dart';
import '../../theme/app_theme_tokens.dart';
import '../app_card.dart';

/// 专用的全宽 Slider 设置项组件 (支持 valueText / valueLabel 兼容)
class SettingsSliderTile extends StatefulWidget {
  final IconData? icon;
  final Color? iconColor;
  final Color? iconBgColor;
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
    this.icon,
    this.iconColor,
    this.iconBgColor,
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
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final primaryColor = AppThemeTokens.of(context).primary;

    final value = _dragValue ?? widget.value;
    final label = (_dragValue == null
            ? null
            : widget.semanticFormatterCallback?.call(value)) ??
        widget.valueText ??
        widget.valueLabel ??
        '';
    final effectiveIconColor = widget.iconColor ?? primaryColor;
    final effectiveIconBgColor = widget.iconBgColor ??
        (isDark
            ? AppThemeTokens.of(context).primary.withValues(alpha: 0.15)
            : AppThemeTokens.of(context).primaryContainer);

    return Opacity(
      opacity: widget.enabled ? 1.0 : 0.5,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 11),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                if (widget.icon != null) ...[
                  Container(
                    width: 38,
                    height: 38,
                    decoration: BoxDecoration(
                      color: effectiveIconBgColor,
                      borderRadius: BorderRadius.circular(11),
                    ),
                    child: Icon(
                      widget.icon,
                      size: 22,
                      color: effectiveIconColor,
                    ),
                  ),
                  const SizedBox(width: 14),
                ],
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        widget.title,
                        style: TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w600,
                          color: AppThemeTokens.of(context).textPrimary,
                        ),
                      ),
                      if (widget.subtitle != null) ...[
                        const SizedBox(height: 2),
                        Text(
                          widget.subtitle!,
                          style: TextStyle(
                            fontSize: 12.5,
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
                      fontSize: 14,
                      fontWeight: FontWeight.bold,
                      color: primaryColor,
                    ),
                  ),
                ],
              ],
            ),
            const SizedBox(height: 6),
            SliderTheme(
              data: SliderTheme.of(context).copyWith(
                trackHeight: 4,
                activeTrackColor: primaryColor,
                inactiveTrackColor: isDark
                    ? Colors.white.withValues(alpha: 0.15)
                    : const Color(0xFFE5E0D8), // theme: fixed — 未选中轨道的中性对照色
                thumbColor: primaryColor,
                overlayColor: primaryColor.withValues(alpha: 0.12),
                thumbShape: const RoundSliderThumbShape(
                  enabledThumbRadius: 9,
                  elevation: 2,
                ),
              ),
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
          ],
        ),
      ),
    );
  }
}
