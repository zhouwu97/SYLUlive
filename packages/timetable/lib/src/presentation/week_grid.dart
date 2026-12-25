import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';

import '../../timetable_core.dart' show WeekFormatter;
import '../../timetable_theme.dart';
import '../theme/app_haptics.dart';

/// 一根手推的阻尼弹簧：[response] 是响应时间（秒），[damping] 小于 1 时会过冲。
/// 几十格各有两根弹簧，共用一个 Ticker 逐帧推进，比几十个 AnimationController 省。
class _Spring {
  _Spring(this.x) : target = x;
  double x, target, v = 0, response = .3, damping = .7;

  void to(double t, {double? response, double? damping, double kick = 0}) {
    target = t;
    if (response != null) this.response = response;
    if (damping != null) this.damping = damping;
    v += kick;
  }

  /// 推进 [dt] 秒，返回是否还在动。
  bool step(double dt) {
    final k = math.pow(2 * math.pi / response, 2).toDouble(),
        c = 4 * math.pi * damping / response;
    final n = math.max(1, (dt * 240).ceil()), h = dt / n;
    for (var i = 0; i < n; i++) {
      v += (-k * (x - target) - c * v) * h;
      x += v * h;
    }
    if (v.abs() < .002 && (x - target).abs() < .0005) {
      x = target;
      v = 0;
      return false;
    }
    return true;
  }
}

class _Cell {
  _Cell(bool on) : fill = _Spring(on ? 1 : 0);

  /// 按压缩放与选中填充。
  final _Spring scale = _Spring(1), fill;

  /// 切换每周、单周、双周时的波浪：这一格轮到翻转的时刻（秒）和翻成什么。
  double? due;
  bool next = false;
}

/// 「上课周」选择格：点一格切换，按住横向滑动一路连选或连删；
/// 按下格子缩小，选中时填充从中间鼓出、整格弹过头再落回，取消时填充收回、轻轻一沉；
/// 同一行相邻的选中周连成一条；一次变好几周时按行列先后依次翻转。
class WeekGrid extends StatefulWidget {
  const WeekGrid({
    super.key,
    required this.maxWeek,
    required this.weeks,
    required this.onChanged,
    this.enabledWeeks,
    this.showSummary = true,
  });

  final int maxWeek;
  final Set<int> weeks;

  /// 一格被点或被滑过，[on] 为它的新状态。
  final void Function(int week, bool on) onChanged;

  /// 只有这些周能选，其余变淡；为空时都能选。
  final Set<int>? enabledWeeks;

  /// 下方汇总所选周次。
  final bool showSummary;

  static const columns = 8, gap = 6.0, aspect = 1.15;

  @override
  State<WeekGrid> createState() => _WeekGridState();
}

class _WeekGridState extends State<WeekGrid>
    with SingleTickerProviderStateMixin {
  late final Ticker _ticker;
  final _frame = ValueNotifier(0);
  late List<_Cell> _cells = _build();
  final _count = _Spring(1);
  Duration _last = Duration.zero;
  double _clock = 0;

  /// 滑动连选期间本地记着的选中集，父级重建之前也能判断下一格要不要翻。
  late Set<int> _live = {...widget.weeks};

  /// 正按着的格子；连选这一路是加还是减。
  int? _pressed;
  bool _mode = true;

  /// 上一次手指的位置：快速划过时两帧之间可能跨过几格，沿途补上。
  Offset? _lastPoint;

  /// 格子的步长，布局时算出，手势按它换算落在哪一格。
  Size _cell = Size.zero;

  List<_Cell> _build() => [
        for (var w = 1; w <= widget.maxWeek; w++)
          _Cell(widget.weeks.contains(w)),
      ];

  bool _enabled(int week) => widget.enabledWeeks?.contains(week) ?? true;

  bool get _still => MediaQuery.disableAnimationsOf(context);

  @override
  void initState() {
    super.initState();
    _ticker = createTicker(_tick);
  }

  @override
  void didUpdateWidget(WeekGrid old) {
    super.didUpdateWidget(old);
    if (old.maxWeek != widget.maxWeek) {
      _cells = _build();
      _live = {...widget.weeks};
      return;
    }
    final changed = [
      for (var w = 1; w <= widget.maxWeek; w++)
        if (_live.contains(w) != widget.weeks.contains(w)) w,
    ];
    _live = {...widget.weeks};
    if (changed.isEmpty) return;
    _count.v += 2.6;
    if (changed.length == 1) {
      _apply(changed.single, widget.weeks.contains(changed.single), kick: true);
    } else {
      // 一次变了好几格（切每周 / 单周 / 双周）：从左上到右下依次翻。
      AppHaptics.light();
      for (final w in changed) {
        final i = w - 1, cell = _cells[i];
        cell
          ..next = widget.weeks.contains(w)
          ..due = _clock +
              .018 * (i % WeekGrid.columns) +
              .05 * (i ~/ WeekGrid.columns);
      }
    }
    _run();
  }

  @override
  void dispose() {
    _ticker.dispose();
    _frame.dispose();
    super.dispose();
  }

  void _run() {
    if (!_ticker.isActive) {
      _last = Duration.zero;
      _ticker.start();
    }
  }

  void _tick(Duration now) {
    final dt = _last == Duration.zero
        ? 1 / 60
        : math.min(.05, (now - _last).inMicroseconds / 1e6);
    _last = now;
    _clock += dt;
    var moving = false;
    for (final cell in _cells) {
      if (cell.due case final due? when _clock >= due) {
        cell.due = null;
        _flip(cell, cell.next, kick: true);
      }
      if (cell.due != null) moving = true;
      if (_still) {
        cell.scale
          ..x = cell.scale.target
          ..v = 0;
        cell.fill
          ..x = cell.fill.target
          ..v = 0;
        continue;
      }
      moving = cell.scale.step(dt) | moving;
      moving = cell.fill.step(dt) | moving;
    }
    moving = (!_still && _count.step(dt)) | moving;
    _frame.value++;
    if (!moving && _pressed == null) _ticker.stop();
  }

  /// 选中：填充鼓出、格子弹过头；取消：填充收回、格子轻沉。[kick] 给不经手指的翻转补一下按压。
  void _flip(_Cell cell, bool on, {bool kick = false}) {
    cell.fill.to(on ? 1 : 0, response: on ? .32 : .24, damping: on ? .62 : .9);
    cell.scale.to(
      cell.scale.target,
      response: .34,
      damping: on ? .42 : .7,
      kick: kick ? (on ? -3.2 : -1.6) : 0,
    );
  }

  void _apply(int week, bool on, {bool kick = false}) {
    final cell = _cells[week - 1];
    if (cell.fill.target == (on ? 1 : 0) && cell.due == null) return;
    cell.due = null;
    _flip(cell, on, kick: kick);
    _run();
  }

  void _press(int? week, bool down) {
    if (week == null) return;
    final cell = _cells[week - 1];
    cell.scale.to(
      down ? .86 : 1,
      response: down ? .16 : .34,
      damping: down ? 1 : (_live.contains(week) ? .42 : .7),
    );
    _run();
  }

  /// 落在哪一格；格子之间的缝只认一半，滑过缝隙时不会在两格间来回跳。
  int? _weekAt(Offset p) {
    if (_cell.isEmpty) return null;
    final stepX = _cell.width + WeekGrid.gap,
        stepY = _cell.height + WeekGrid.gap;
    final col = (p.dx / stepX).floor(), row = (p.dy / stepY).floor();
    if (col < 0 || col >= WeekGrid.columns || row < 0) return null;
    if (p.dx - col * stepX > _cell.width + WeekGrid.gap / 2 ||
        p.dy - row * stepY > _cell.height + WeekGrid.gap / 2) {
      return null;
    }
    final week = row * WeekGrid.columns + col + 1;
    return week <= widget.maxWeek && _enabled(week) ? week : null;
  }

  void _set(int week, bool on) {
    if (_live.contains(week) == on) return;
    on ? _live.add(week) : _live.remove(week);
    _count.v += 2.6;
    _apply(week, on);
    AppHaptics.tick();
    widget.onChanged(week, on);
  }

  void _toggle(int week) => _set(week, !_live.contains(week));

  void _release() {
    final pressed = _pressed;
    _pressed = null;
    _press(pressed, false);
  }

  /// 横向起手才算连选，竖着起手交给外面的列表滚动。
  void _paintStart(DragStartDetails d) {
    _release();
    _lastPoint = d.localPosition;
    final week = _weekAt(d.localPosition);
    if (week == null) return;
    _mode = !_live.contains(week);
    _pressed = week;
    _press(week, true);
    _set(week, _mode);
  }

  void _paintUpdate(DragUpdateDetails d) {
    final from = _lastPoint ?? d.localPosition, to = d.localPosition;
    _lastPoint = to;
    final steps = math.max(
      1,
      ((to - from).distance / (_cell.width / 3)).ceil(),
    );
    for (var i = 1; i <= steps; i++) {
      _paintAt(Offset.lerp(from, to, i / steps)!);
    }
  }

  void _paintAt(Offset p) {
    final week = _weekAt(p);
    if (week == null || week == _pressed) return;
    if (_pressed == null) _mode = !_live.contains(week);
    _press(_pressed, false);
    _pressed = week;
    _press(week, true);
    _set(week, _mode);
  }

  @override
  Widget build(BuildContext context) {
    final tokens = TimetableColors.of(context);
    final fill = Color.alphaBlend(
      tokens.primary.withValues(alpha: .16),
      tokens.card,
    );
    final rows = (widget.maxWeek / WeekGrid.columns).ceil();
    final weeks = widget.weeks;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        LayoutBuilder(
          builder: (context, box) {
            final w = (box.maxWidth - WeekGrid.gap * (WeekGrid.columns - 1)) /
                WeekGrid.columns;
            // 平板上格子只变宽，不跟着变高。
            _cell = Size(w, math.min(44, w / WeekGrid.aspect));
            return GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTapDown: (d) {
                _release();
                _pressed = _weekAt(d.localPosition);
                _press(_pressed, true);
              },
              onTapUp: (d) {
                final week = _pressed;
                _release();
                if (week != null) _toggle(week);
              },
              onTapCancel: _release,
              onHorizontalDragStart: _paintStart,
              onHorizontalDragUpdate: _paintUpdate,
              onHorizontalDragEnd: (_) => _release(),
              onHorizontalDragCancel: _release,
              child: SizedBox(
                height: rows * _cell.height + (rows - 1) * WeekGrid.gap,
                child: ValueListenableBuilder(
                  valueListenable: _frame,
                  builder: (context, _, __) => Stack(
                    clipBehavior: Clip.none,
                    children: [
                      for (var week = 1; week <= widget.maxWeek; week++)
                        _cellAt(week, tokens, fill),
                    ],
                  ),
                ),
              ),
            );
          },
        ),
        if (widget.showSummary) ...[
          const SizedBox(height: 12),
          Row(
            crossAxisAlignment: CrossAxisAlignment.baseline,
            textBaseline: TextBaseline.alphabetic,
            children: [
              Expanded(
                child: Text(
                  weeks.isEmpty
                      ? '还没选上课周'
                      : WeekFormatter.format(weeks, prefixWithDi: true),
                  style: TextStyle(fontSize: 13.5, color: tokens.textSecondary),
                ),
              ),
              ValueListenableBuilder(
                valueListenable: _frame,
                builder: (context, _, child) => Transform.scale(
                  scale: _count.x,
                  alignment: Alignment.centerRight,
                  child: child,
                ),
                child: Text(
                  '共 ${weeks.length} 周',
                  style: TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w700,
                    color: tokens.primary,
                  ),
                ),
              ),
            ],
          ),
        ],
      ],
    );
  }

  Widget _cellAt(int week, TimetableColors tokens, Color fill) {
    final enabled = _enabled(week);
    final i = week - 1, col = i % WeekGrid.columns, row = i ~/ WeekGrid.columns;
    final cell = _cells[i];
    final f = cell.fill.x.clamp(0.0, 1.2).toDouble();
    double joined(int other) => other < 1 || other > widget.maxWeek
        ? 0
        : math.min(f, _cells[other - 1].fill.x).clamp(0.0, 1.0).toDouble();
    // 同一行左右都选中时填充伸进缝里连成一条，相接那侧的圆角收平。
    final left = col > 0 ? joined(week - 1) : 0.0,
        right = col < WeekGrid.columns - 1 ? joined(week + 1) : 0.0;
    const radius = 9.0, half = WeekGrid.gap / 2 + .5;
    final on = f > .5;
    return Positioned(
      key: ValueKey('week-grid-$week'),
      left: col * (_cell.width + WeekGrid.gap),
      top: row * (_cell.height + WeekGrid.gap),
      width: _cell.width,
      height: _cell.height,
      child: Semantics(
        button: true,
        enabled: enabled,
        selected: widget.weeks.contains(week),
        label: '第 $week 周',
        excludeSemantics: true,
        onTap: enabled ? () => _toggle(week) : null,
        child: Transform.scale(
          scale: cell.scale.x,
          child: Stack(
            fit: StackFit.expand,
            clipBehavior: Clip.none,
            children: [
              Opacity(
                opacity: (1 - f).clamp(0.0, 1.0),
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: enabled
                        ? tokens.surfaceMuted
                        : tokens.surfaceMuted.withValues(alpha: .4),
                    borderRadius: BorderRadius.circular(radius),
                  ),
                ),
              ),
              Positioned(
                left: -half * left,
                right: -half * right,
                top: 0,
                bottom: 0,
                child: Opacity(
                  opacity: (f * 1.6).clamp(0.0, 1.0),
                  child: Transform.scale(
                    scale: (.35 + .65 * f).clamp(0.0, 1.1),
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        color: fill,
                        borderRadius: BorderRadius.horizontal(
                          left: Radius.circular(radius * (1 - left)),
                          right: Radius.circular(radius * (1 - right)),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
              Center(
                child: Text(
                  '$week',
                  textScaler: MediaQuery.textScalerOf(context)
                      .clamp(maxScaleFactor: 1.3),
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: on ? FontWeight.w700 : FontWeight.w600,
                    color: on
                        ? tokens.primary
                        : enabled
                            ? tokens.textPrimary
                            : tokens.textDisabled,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
