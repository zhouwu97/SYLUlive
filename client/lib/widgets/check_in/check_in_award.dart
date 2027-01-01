import 'dart:math' as math;
import 'dart:ui' show lerpDouble;

import 'package:flutter/material.dart';

import '../../models/user.dart';
import '../../theme/app_icons.dart';
import '../../theme/app_motion.dart';
import '../../theme/app_theme_tokens.dart';

// theme: fixed — 经验和补签卡的金色，只在签到成功的动效里出现。
Color _gold(bool isDark) =>
    isDark ? const Color(0xFFFFC24A) : const Color(0xFFF2A516);
Color _goldText(bool isDark) =>
    isDark ? const Color(0xFFFFC96B) : const Color(0xFFA86300);
const _onGold = Color(0xFF3D2600);

/// 一次签到领到的东西，以及动效各段的时刻（毫秒，从签到成功算起）。
class CheckInAward {
  const CheckInAward({
    required this.exp,
    required this.totalExp,
    this.cards = 0,
  });

  final int exp;

  /// 签到后的累计经验；服务器没给时为 0，不画等级条的变化。
  final int totalExp;
  final int cards;

  static const _flight = 600.0;
  static const _cardFlight = 1270.0;

  int get _fromExp => totalExp - exp;
  bool get levelsUp =>
      totalExp > 0 && User.levelAt(totalExp) > User.levelAt(_fromExp);

  /// 加几点飞几颗，最多 8 颗。
  int get _dots => exp.clamp(1, 8);
  double _start(int i) => 170.0 + i * 62;
  double _land(int i) => _start(i) + _flight;
  double get _lastLand => _land(_dots - 1);
  double get _levelUpAt => _lastLand + 430;
  double get _cardAt => _lastLand + 120;
  double get _hold => _lastLand + (levelsUp || cards > 0 ? 1250 : 700);

  Duration get duration =>
      Duration(milliseconds: (_hold + (cards > 0 ? 560 : 410)).round());

  double ms(Animation<double> clock) =>
      clock.value * duration.inMilliseconds;

  /// 补签卡飞进去以后，卡数才加上。
  bool cardsArrived(double t) => t >= _cardAt + _cardFlight;

  int _landed(double t) =>
      [for (var i = 0; i < _dots; i++) i].where((i) => t >= _land(i)).length;

  /// 已经进到等级条里的比例。
  double _filled(double t) {
    var sum = 0.0;
    for (var i = 0; i < _dots; i++) {
      sum += Curves.easeOutCubic.transform(_at(t, _land(i), 260));
    }
    return sum / _dots;
  }

  /// 最近一颗落进去的余韵，1 到 0。
  double _bump(double t) {
    final n = _landed(t);
    return n == 0 ? 0 : math.exp(-(t - _land(n - 1)) / 90);
  }

  /// 等级条在这一刻的长度。升级时先冲满，再从头涨。
  double barValue(double t) {
    if (!levelsUp) {
      return lerpDouble(
          User.progressAt(_fromExp), User.progressAt(totalExp), _filled(t))!;
    }
    if (t < _levelUpAt) {
      return math.max(
          lerpDouble(User.progressAt(_fromExp), 1, _filled(t))!, 0);
    }
    return User.progressAt(totalExp) *
        Curves.easeOutCubic.transform(_at(t, _levelUpAt + 30, 420));
  }

  int shownExp(double t) => _fromExp + (exp * _filled(t)).round();
  int shownLevel(double t) =>
      User.levelAt(t < _levelUpAt ? _fromExp : totalExp);
}

double _at(double t, double from, double length) =>
    ((t - from) / length).clamp(0.0, 1.0);

/// 有一点回弹地到 1。
double _spring(double x) =>
    x >= 1 ? 1 : 1 - math.exp(-5 * x) * math.cos(9 * x) * (1 - x);

/// 签到卡右侧的文字：签到成功 → +N 经验 → 平时的说明。
class CheckInAwardText extends StatelessWidget {
  const CheckInAwardText({
    super.key,
    required this.award,
    required this.clock,
    required this.child,
  });

  final CheckInAward? award;
  final Animation<double> clock;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final award = this.award;
    if (award == null) return child;
    final tokens = AppThemeTokens.of(context);
    final still = AppMotion.reducedMotion(context);
    final up = User.levelAt(award.totalExp);
    return Semantics(
      liveRegion: true,
      label: '签到成功，经验 +${award.exp}'
          '${award.levelsUp ? '，升到 Lv.$up' : ''}'
          '${award.cards > 0 ? '，补签卡 +${award.cards}' : ''}',
      child: AnimatedBuilder(
        animation: clock,
        child: child,
        builder: (context, child) {
          final t = award.ms(clock);
          final first = award._land(0) - 60;
          final leave = _at(t, award._hold, 160);
          final settle = Curves.easeOutCubic
              .transform(_at(t, award._hold + 150, 260));
          final levelUp = award.levelsUp && t >= award._levelUpAt + 60;
          final opening = 1 - _at(t, first - 140, 150);
          final pop = still
              ? 1.0
              : lerpDouble(.7, 1, _spring(_at(t, first, 380)))! +
                  award._bump(t) * .09 +
                  (levelUp
                      ? .14 *
                          (_spring(_at(t, award._levelUpAt + 60, 420)) - 1)
                      : 0);
          final shown =
              math.max(1, (award.exp * award._landed(t) / award._dots).round());
          final gold = _goldText(tokens.isDark);
          return Stack(
            clipBehavior: Clip.none,
            alignment: AlignmentDirectional.centerEnd,
            children: [
              Opacity(
                opacity: settle,
                child: Transform.translate(
                    offset: Offset(0, still ? 0 : 8 * (1 - settle)),
                    child: child),
              ),
              if (settle < 1)
                ExcludeSemantics(
                  child: t < first
                      ? Opacity(
                          opacity: opening,
                          child: Text('签到成功',
                              style: TextStyle(
                                  color: tokens.textPrimary,
                                  fontSize: 16,
                                  fontWeight: FontWeight.w600)),
                        )
                      : Opacity(
                          opacity: _at(t, first, 120) * (1 - leave),
                          child: Transform.scale(
                            scale: pop,
                            alignment: Alignment.centerRight,
                            child: Text.rich(
                              levelUp
                                  ? TextSpan(text: '升到 Lv.$up')
                                  : TextSpan(text: '+$shown', children: const [
                                      TextSpan(
                                          text: ' 经验',
                                          style: TextStyle(fontSize: 15)),
                                    ]),
                              softWrap: false,
                              style: TextStyle(
                                color: gold,
                                fontSize: levelUp ? 24 : 32,
                                height: 1.2,
                                fontWeight: FontWeight.w700,
                                fontFeatures: const [
                                  FontFeature.tabularFigures()
                                ],
                              ),
                            ),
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

/// 等级、进度条和累计经验。[barKey] 用来定位光点要飞到哪里。
class CheckInLevelBar extends StatelessWidget {
  const CheckInLevelBar({
    super.key,
    required this.exp,
    required this.award,
    required this.clock,
    required this.barKey,
  });

  final int exp;
  final CheckInAward? award;
  final Animation<double> clock;
  final Key barKey;

  @override
  Widget build(BuildContext context) {
    final tokens = AppThemeTokens.of(context);
    final still = AppMotion.reducedMotion(context);
    return AnimatedBuilder(
      animation: clock,
      builder: (context, _) {
        final award = this.award;
        // 动效放完后跟着账号里的经验走，补签加的经验也会反映出来。
        final playing =
            award != null && award.totalExp > 0 && clock.value < 1;
        final t = playing ? award.ms(clock) : 0.0;
        final shown = playing ? award.shownExp(t) : exp;
        final level = playing ? award.shownLevel(t) : User.levelAt(exp);
        final next = User.nextLevelExp(level);
        final popped = playing && award.levelsUp && t >= award._levelUpAt;
        return Row(
          children: [
            Transform.scale(
              scale: popped && !still
                  ? 1 +
                      .32 * (1 - _spring(_at(t, award._levelUpAt, 520)))
                  : 1,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 2),
                decoration: ShapeDecoration(
                    color: tokens.primaryContainer,
                    shape: const StadiumBorder()),
                child: Text('Lv.$level',
                    style: TextStyle(
                        color: tokens.onPrimaryContainer,
                        fontSize: 12.5,
                        fontWeight: FontWeight.w700)),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: SizedBox(
                key: barKey,
                height: 8,
                child: CustomPaint(
                  painter: _BarPainter(
                    playing ? award.barValue(t) : User.progressAt(exp),
                    tokens.surfaceMuted,
                    tokens.primaryFill,
                  ),
                ),
              ),
            ),
            const SizedBox(width: 10),
            ConstrainedBox(
              constraints: const BoxConstraints(minWidth: 72),
              child: Text(
                next == null ? '$shown' : '$shown/$next',
                textAlign: TextAlign.end,
                style: TextStyle(
                    color: tokens.textSecondary,
                    fontSize: 12.5,
                    fontFeatures: const [FontFeature.tabularFigures()]),
              ),
            ),
          ],
        );
      },
    );
  }
}

class _BarPainter extends CustomPainter {
  const _BarPainter(this.value, this.track, this.fill);

  final double value;
  final Color track;
  final Color fill;

  @override
  void paint(Canvas canvas, Size size) {
    final radius = Radius.circular(size.height / 2);
    canvas.drawRRect(
        RRect.fromRectAndRadius(Offset.zero & size, radius),
        Paint()..color = track);
    canvas.drawRRect(
        RRect.fromLTRBR(0, 0, math.max(size.height, size.width * value),
            size.height, radius),
        Paint()..color = fill);
  }

  @override
  bool shouldRepaint(_BarPainter old) =>
      old.value != value || old.track != track || old.fill != fill;
}

/// 光点和补签卡经过的位置，都以动效层的左上角为原点。
class CheckInAwardStage {
  const CheckInAwardStage({
    required this.day,
    required this.bar,
    required this.cards,
  });

  final Offset day;
  final Rect? bar;
  final Offset cards;
}

/// 盖在签到页内容上的一层：今天荡开一圈，金色光点飞进等级条，补签卡飞进卡数。
class CheckInAwardOverlay extends StatelessWidget {
  const CheckInAwardOverlay({
    super.key,
    required this.award,
    required this.stage,
    required this.clock,
  });

  final CheckInAward award;
  final CheckInAwardStage stage;
  final Animation<double> clock;

  @override
  Widget build(BuildContext context) {
    final tokens = AppThemeTokens.of(context);
    final gold = _gold(tokens.isDark);
    return IgnorePointer(
      child: ExcludeSemantics(
        child: RepaintBoundary(
          child: CustomPaint(
            painter: _AwardPainter(
                award, stage, clock, tokens.primaryFill, gold),
            child: award.cards == 0
                ? null
                : AnimatedBuilder(
                    animation: clock,
                    builder: (context, card) => _placeCard(card!),
                    child: Container(
                      width: 92,
                      height: 48,
                      decoration: BoxDecoration(
                        color: gold,
                        borderRadius: BorderRadius.circular(14),
                        boxShadow: const [
                          BoxShadow(
                              color: Color(0x33000000),
                              blurRadius: 18,
                              offset: Offset(0, 6)),
                        ],
                      ),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          const Icon(AppIcons.ticket, size: 28, color: _onGold),
                          const SizedBox(width: 5),
                          Text('+${award.cards}',
                              textScaler: TextScaler.noScaling,
                              style: const TextStyle(
                                  color: _onGold,
                                  fontSize: 18,
                                  fontWeight: FontWeight.w700)),
                        ],
                      ),
                    ),
                  ),
          ),
        ),
      ),
    );
  }

  /// 从今天翻出来，停一下，再缩小飞到补签卡的数字上。
  Widget _placeCard(Widget card) {
    final t = award.ms(clock);
    final from = award._cardAt;
    final rise = _at(t, from, 520);
    final gone = _at(t, from + 1220, 90);
    if (rise == 0 || gone == 1) return const SizedBox.shrink();
    final lift = Curves.easeOutCubic.transform(rise);
    final fly = Curves.easeInOutCubic.transform(_at(t, from + 820, 480));
    final center = Offset.lerp(
            stage.day - Offset(0, lift * 58), stage.cards, fly)! -
        Offset(0, math.sin(fly * math.pi) * 26);
    return Align(
      alignment: Alignment.topLeft,
      child: Transform(
        alignment: Alignment.center,
        transform: Matrix4.identity()
          ..setEntry(3, 2, .002)
          ..setTranslationRaw(center.dx - 46, center.dy - 24, 0)
          ..rotateY(math.pi / 2 * (1 - _spring(rise)))
          ..scaleByDouble(lerpDouble(lerpDouble(.3, 1, lift), .3, fly)!,
              lerpDouble(lerpDouble(.3, 1, lift), .3, fly)!, 1, 1),
        child: Opacity(
            opacity: (rise * 6).clamp(0.0, 1.0) * (1 - gone), child: card),
      ),
    );
  }
}

class _AwardPainter extends CustomPainter {
  _AwardPainter(this.award, this.stage, this.clock, this.ring, this.gold)
      : super(repaint: clock);

  final CheckInAward award;
  final CheckInAwardStage stage;
  final Animation<double> clock;
  final Color ring;
  final Color gold;

  @override
  void paint(Canvas canvas, Size size) {
    final t = award.ms(clock);
    final ripple = _at(t, 60, 620);
    if (ripple > 0 && ripple < 1) {
      canvas.drawCircle(
        stage.day,
        lerpDouble(20, 46, Curves.easeOutCubic.transform(ripple))!,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = lerpDouble(5, .5, ripple)!
          ..color = ring.withValues(alpha: .45 * (1 - ripple)),
      );
    }
    final bar = stage.bar;
    if (bar == null) return;
    final target = _tip(bar, User.progressAt(award._fromExp));
    for (var i = 0; i < award._dots; i++) {
      _paintDot(canvas, i, (t - award._start(i)) / CheckInAward._flight,
          target);
    }
    final bump = award._bump(t);
    if (bump > .02) {
      final tip = _tip(bar, award.barValue(t));
      canvas.drawCircle(tip, 6 + 9 * (1 - bump),
          Paint()..color = gold.withValues(alpha: bump * .38));
      canvas.drawCircle(tip, 4, Paint()..color = gold.withValues(alpha: bump));
    }
  }

  Offset _tip(Rect bar, double value) =>
      Offset(bar.left + math.max(4, bar.width * value - 3), bar.center.dy);

  void _paintDot(Canvas canvas, int i, double p, Offset target) {
    if (p <= 0 || p >= 1.18) return;
    final radius = lerpDouble(5.8, 4, p.clamp(0, 1))!;
    const steps = 16;
    Offset? previous;
    for (var j = steps; j >= 0; j--) {
      final u = math.min(1.0, p - j * .011);
      if (u <= 0) continue;
      final point = _along(i, u, target);
      if (previous != null) {
        final near = 1 - j / (steps + 1);
        canvas.drawLine(
          previous,
          point,
          Paint()
            ..strokeWidth = radius * 2 * near
            ..color = gold.withValues(alpha: near * near * .6),
        );
      }
      previous = point;
    }
    if (p < 1) {
      canvas.drawCircle(_along(i, p, target), radius,
          Paint()..color = gold.withValues(alpha: math.min(1, p * 9)));
    }
  }

  /// 先向上散开，再收拢到等级条。
  Offset _along(int i, double progress, Offset target) {
    final u = Curves.easeInOutCubic.transform(progress);
    final v = 1 - u;
    final n = award._dots;
    final angle = -math.pi / 2 + (n > 1 ? (i / (n - 1) - .5) * 2.1 : 0);
    final out = stage.day + Offset(math.cos(angle) * 92, math.sin(angle) * 70);
    final into = target + Offset(i.isOdd ? 46 : -18, 95);
    return stage.day * (v * v * v) +
        out * (3 * v * v * u) +
        into * (3 * v * u * u) +
        target * (u * u * u);
  }

  @override
  bool shouldRepaint(_AwardPainter old) =>
      old.award != award ||
      old.stage != stage ||
      old.ring != ring ||
      old.gold != gold;
}
