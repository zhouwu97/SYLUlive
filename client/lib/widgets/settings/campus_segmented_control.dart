import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../theme/app_theme_tokens.dart';
import '../../theme/app_haptics.dart';
import '../../theme/app_motion.dart';
import '../app_card.dart';
import '../app_tab_bar_surface.dart';
import '../motion/spring.dart';

class CampusSegmentItem<T> {
  final T value;
  final String label;

  const CampusSegmentItem({
    required this.value,
    required this.label,
  });
}

/// 匹配设计稿 100% 的平滑胶囊分段选择器 (支持焦点管理、键盘 Enter/Space 激活与完整无障碍)
class CampusSegmentedControl<T> extends StatelessWidget {
  final List<CampusSegmentItem<T>> items;
  final T selectedValue;
  final ValueChanged<T> onSelectionChanged;

  const CampusSegmentedControl({
    super.key,
    required this.items,
    required this.selectedValue,
    required this.onSelectionChanged,
  });

  @override
  Widget build(BuildContext context) {
    return AppCardSurface(
      height: 44,
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        color: AppThemeTokens.of(context).searchFill,
        borderRadius: BorderRadius.circular(14),
      ),
      child: Stack(
        fit: StackFit.expand,
        children: [
          _SlidingThumb(
            count: items.length,
            index: items.indexWhere((item) => item.value == selectedValue),
          ),
          Row(
            children: items.map((item) {
              final isSelected = item.value == selectedValue;
              return Expanded(
                child: Semantics(
                  button: true,
                  selected: isSelected,
                  label: item.label,
                  child: _CampusSegmentButton<T>(
                    item: item,
                    isSelected: isSelected,
                    onTap: () {
                      if (!isSelected) AppHaptics.tick();
                      onSelectionChanged(item.value);
                    },
                  ),
                ),
              );
            }).toList(),
          ),
        ],
      ),
    );
  }
}

/// 选中的白块，切换时滑过去；连着点也从当前位置接着走。
class _SlidingThumb extends StatefulWidget {
  const _SlidingThumb({required this.count, required this.index});

  final int count;

  /// 没有选中项时为 -1，不显示白块。
  final int index;

  @override
  State<_SlidingThumb> createState() => _SlidingThumbState();
}

class _SlidingThumbState extends State<_SlidingThumb>
    with SingleTickerProviderStateMixin {
  late final AnimationController _position;

  @override
  void initState() {
    super.initState();
    _position = AnimationController.unbounded(
        vsync: this, value: widget.index.toDouble());
  }

  @override
  void didUpdateWidget(_SlidingThumb oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.index == oldWidget.index) return;
    final target = widget.index.toDouble();
    if (oldWidget.index < 0 ||
        widget.index < 0 ||
        AppMotion.reducedMotion(context)) {
      _position.value = target;
    } else {
      _position.springTo(target);
    }
  }

  @override
  void dispose() {
    _position.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (widget.index < 0) return const SizedBox.shrink();
    return AnimatedBuilder(
      animation: _position,
      builder: (context, child) => FractionallySizedBox(
        alignment: Alignment.centerLeft,
        widthFactor: 1 / widget.count,
        child: FractionalTranslation(
            translation: Offset(_position.value, 0), child: child),
      ),
      child: DecoratedBox(
            decoration: BoxDecoration(
              color: raisedSegmentColor(AppThemeTokens.of(context)),
              borderRadius: BorderRadius.circular(11),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.05),
                  blurRadius: 6,
                  offset: const Offset(0, 2),
                ),
              ],
            ),
            child: const SizedBox.expand(),
      ),
    );
  }
}

class _CampusSegmentButton<T> extends StatefulWidget {
  final CampusSegmentItem<T> item;
  final bool isSelected;
  final VoidCallback onTap;

  const _CampusSegmentButton({
    required this.item,
    required this.isSelected,
    required this.onTap,
  });

  @override
  State<_CampusSegmentButton<T>> createState() =>
      __CampusSegmentButtonState<T>();
}

class __CampusSegmentButtonState<T> extends State<_CampusSegmentButton<T>> {
  bool _isFocused = false;

  @override
  Widget build(BuildContext context) {
    return FocusableActionDetector(
      onFocusChange: (focused) {
        setState(() => _isFocused = focused);
      },
      actions: {
        ActivateIntent: CallbackAction<ActivateIntent>(
          onInvoke: (_) {
            widget.onTap();
            return null;
          },
        ),
      },
      shortcuts: const {
        SingleActivator(LogicalKeyboardKey.space): ActivateIntent(),
        SingleActivator(LogicalKeyboardKey.enter): ActivateIntent(),
      },
      child: Material(
        color: Colors.transparent,
        borderRadius: BorderRadius.circular(11),
        child: InkWell(
          borderRadius: BorderRadius.circular(11),
          onTap: widget.onTap,
          focusColor:
              AppThemeTokens.of(context).primary.withValues(alpha: 0.15),
          highlightColor:
              AppThemeTokens.of(context).primary.withValues(alpha: 0.08),
          splashColor:
              AppThemeTokens.of(context).primary.withValues(alpha: 0.12),
          child: DecoratedBox(
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(11),
              border: _isFocused
                  ? Border.all(
                      color: AppThemeTokens.of(context).primary,
                      width: 2,
                    )
                  : null,
            ),
            child: Center(
              child: Text(
                widget.item.label,
                style: TextStyle(
                  fontSize: 14,
                  fontWeight:
                      widget.isSelected ? FontWeight.w700 : FontWeight.w500,
                  color: AppThemeTokens.of(context).textPrimary,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
