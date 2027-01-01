import 'package:flutter/material.dart';

import '../../models/poll.dart';
import '../../theme/app_motion.dart';
import '../../theme/app_palette.dart';
import '../../theme/app_theme_tokens.dart';
import '../motion/spring_pop.dart';
import 'package:shenliyuan/theme/app_icons.dart';

/// 投票选项：结果可见时底色按占比铺开，自己选的加粗并用主题色。
class PollOptionTile extends StatefulWidget {
  final PollOption option;
  final bool selected;
  final bool multiple;
  final bool enabled;
  final bool showResult;
  final VoidCallback? onTap;

  /// 第几个选项，投完票后比例条依次长出来。
  final int index;

  const PollOptionTile({
    super.key,
    required this.option,
    required this.selected,
    required this.multiple,
    required this.enabled,
    required this.showResult,
    this.onTap,
    this.index = 0,
  });

  @override
  State<PollOptionTile> createState() => _PollOptionTileState();
}

class _PollOptionTileState extends State<PollOptionTile>
    with SingleTickerProviderStateMixin {
  static const _grow = 420;

  late final AnimationController _controller;
  late Animation<double> _fill = AlwaysStoppedAnimation(_ratio);

  double get _ratio => (widget.option.ratio ?? 0).clamp(0.0, 1.0).toDouble();

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(vsync: this, value: 1);
  }

  @override
  void didUpdateWidget(PollOptionTile oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!widget.showResult) return;
    final revealed = !oldWidget.showResult;
    final from = revealed ? 0.0 : _fill.value;
    if (!revealed && _fillEnd == _ratio) return;
    _fillEnd = _ratio;
    if (AppMotion.reducedMotion(context)) {
      _fill = AlwaysStoppedAnimation(_ratio);
      return;
    }
    final delay = revealed ? widget.index.clamp(0, 6) * 50 : 0;
    _fill = Tween(begin: from, end: _ratio).animate(CurvedAnimation(
      parent: _controller,
      curve: Interval(delay / (_grow + delay), 1, curve: AppMotion.standard),
    ));
    _controller
      ..duration = Duration(milliseconds: _grow + delay)
      ..forward(from: 0);
  }

  late double _fillEnd = _ratio;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final PollOptionTile(:option, :selected, :multiple, :enabled, :showResult) =
        widget;
    final tokens = AppThemeTokens.of(context);
    final color = selected ? tokens.onPrimaryContainer : tokens.textPrimary;
    final text = TextStyle(
      fontSize: 15,
      height: 1.3,
      fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
      color: color,
    );
    return Semantics(
      button: enabled,
      selected: selected,
      child: SpringPop(
        active: selected && enabled,
        from: .97,
        child: Material(
          color: tokens.surfaceMuted,
          borderRadius: BorderRadius.circular(AppShape.of(context).md),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: enabled ? widget.onTap : null,
            child: Stack(
              children: [
                if (showResult || selected)
                  Positioned.fill(
                    child: showResult
                        ? AnimatedBuilder(
                            animation: _fill,
                            builder: (_, child) => FractionallySizedBox(
                              alignment: Alignment.centerLeft,
                              widthFactor: _fill.value,
                              child: child,
                            ),
                            child: ColoredBox(color: tokens.primaryContainer),
                          )
                        : ColoredBox(color: tokens.primaryContainer),
                  ),
                Container(
                  constraints: const BoxConstraints(minHeight: 44),
                  padding:
                      const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                  child: Row(
                    children: [
                      if (enabled || selected) ...[
                        Icon(
                          selected
                              ? AppIcons.okFill
                              : multiple
                                  ? AppIcons.checkBox
                                  : AppIcons.radioOff,
                          size: 18,
                          color:
                              selected ? tokens.primary : tokens.textTertiary,
                        ),
                        const SizedBox(width: 8),
                      ],
                      Expanded(
                        child: Text(
                          option.text,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: text,
                        ),
                      ),
                      if (showResult) ...[
                        const SizedBox(width: 8),
                        AnimatedBuilder(
                          animation: _fill,
                          builder: (_, __) => Text(
                            '${(_fill.value * 100).round()}%',
                            style: text,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
