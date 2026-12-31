import 'dart:math' as math;
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import 'gift_images.dart';
import 'gift_models.dart';
import 'gift_motion.dart';
import 'gift_type.dart';
import 'result/gift_result_view.dart';

class GiftTicket extends StatelessWidget {
  const GiftTicket(
      {super.key,
      required this.pose,
      required this.campaign,
      required this.images,
      required this.entry,
      required this.stub,
      required this.reduced,
      required this.onTear,
      required this.onDrag,
      required this.onCancel,
      required this.onEnd});
  final GiftPose pose;
  final GiftCampaign campaign;
  final GiftEntry entry;
  final GiftImages images;
  final bool reduced;
  final double stub;
  final VoidCallback? onTear;
  final GestureDragUpdateCallback onDrag;
  final GestureDragEndCallback onEnd;
  final VoidCallback onCancel;
  @override
  Widget build(BuildContext context) {
    final time = pose.ms;
    final waiting = pose.stage == GiftStage.ticket;
    final timed = pose.stage == GiftStage.stamp;
    final emerge = waiting ? easeInOut(span(time, 0, 780)) : 1.0;
    final settle = waiting ? overshoot(span(time, 780, 560)) : 1.0;
    final nudge = waiting && !pose.locked && !reduced
        ? easeOut(span(time, 1690, 200)) - rebound(span(time, 1890, 520))
        : 0.0;
    final shift = timed ? easeInOut(span(time, 450, 520)) : 0.0;
    final x = 60 * (1 - emerge) + 39 * shift;
    final y = (pose.compact ? 415 : 460) * (1 - emerge) - 70 + 64 * settle;
    final ry =
        waiting ? -70 + 84 * emerge - 14 * rebound(span(time, 780, 700)) : 0.0;
    final tilt = waiting
        ? math.min(stub * .03, 1.4)
        : timed
            ? -1.6 *
                (easeOut(span(time, 450, 70)) - rebound(span(time, 520, 420)))
            : 0.0;
    final fall = waiting ? 0.0 : span(time, 0, 620);
    final clock = entry.result == null ? null : GiftResultTiming(entry.result!);
    final slide = waiting || timed
        ? 0.0
        : span(time, clock!.slideStart, clock.slideDuration);
    if (slide >= 1 && fall >= 1) return const SizedBox.shrink();
    final mx = -316 * easeInOut(slide);
    final stamp = timed ? cube(span(time, 260, 190)) : 0.0;
    final year = DateTime.tryParse(campaign.letter.date)?.year ??
        campaign.startsAt?.year ??
        DateTime.now().year;
    final drawAt = campaign.lottery?.drawTime;
    final note = campaign.mode == 'timed' && drawAt != null
        ? DateFormat('M 月 d 日 HH:mm 开奖').format(drawAt)
        : '每人一张 · 当场开奖';
    Widget paper(bool main) => RepaintBoundary(
        child: CustomPaint(
            size: Size(main ? 240 : 78, 158),
            painter: _TicketPainter(
                main, entry.ticketNo, year, note, images.images)));
    return Positioned(
        top: (pose.compact ? 167 : 262) + y,
        left: 36 + x,
        width: 318,
        height: 158,
        child: Transform(
            alignment: Alignment.center,
            transform: Matrix4.identity()
              ..setEntry(3, 2, -1 / 900)
              ..rotateY(ry * math.pi / 180)
              ..rotateZ(tilt * math.pi / 180)
              ..scaleByDouble(.36 + .64 * settle, .36 + .64 * settle, 1, 1),
            child: Semantics(
                button: onTear != null,
                label:
                    '抽奖券 ${entry.ticketNo}，${onTear == null ? note : "向右撕开副券，轻点也可撕开"}',
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: onTear,
                  onHorizontalDragUpdate: onTear == null ? null : onDrag,
                  onHorizontalDragEnd: onTear == null ? null : onEnd,
                  onHorizontalDragCancel: onTear == null ? null : onCancel,
                  child: Stack(clipBehavior: Clip.none, children: [
                    if (slide < .95)
                      Transform.translate(
                          offset: Offset(mx, -mx * .12),
                          child: Transform.rotate(
                              angle: -math.pi / 20 * easeInOut(slide),
                              child: Opacity(
                                  opacity: 1 - easeOut(span(slide, .48, .47)),
                                  child: paper(true)))),
                    if (fall < 1)
                      Positioned(
                          left: 240 + stub + 130 * fall + 9 * nudge,
                          top: 420 * cube(fall),
                          child: Transform.rotate(
                              alignment: Alignment.bottomLeft,
                              angle: (math.min(26.0, stub * .34) +
                                      34 * fall +
                                      nudge * 3) *
                                  math.pi /
                                  180,
                              child: Opacity(
                                  opacity: 1 - cube(fall),
                                  child: paper(false)))),
                    if (stamp > 0)
                      Positioned(
                          left: 117,
                          top: 54,
                          child: Opacity(
                              opacity: math.min(1, stamp * 1.6),
                              child: Transform.rotate(
                                  angle: -.157,
                                  child: Transform.scale(
                                      scale: 2.1 - stamp * 1.1,
                                      child: Container(
                                          padding: const EdgeInsets.symmetric(
                                              horizontal: 10, vertical: 5),
                                          decoration: BoxDecoration(
                                              border: Border.all(
                                                  color:
                                                      const Color(0xffb62517),
                                                  width: 2.5),
                                              color: const Color(0xaffff5de)),
                                          child: const Text('已参加',
                                              style: TextStyle(
                                                  color: Color(0xffb62517),
                                                  fontWeight: FontWeight.w900,
                                                  fontSize: 19))))))),
                  ]),
                ))));
  }
}

class _TicketPainter extends CustomPainter {
  _TicketPainter(this.main, this.number, this.year, this.note, this.images);
  final bool main;
  final String number, note;
  final int year;
  final Map<String, ui.Image> images;
  @override
  void paint(Canvas c, Size s) {
    final rect = Offset.zero & s;
    final edge = Path()..fillType = PathFillType.evenOdd;
    final rng = math.Random(1048);
    for (int i = 0; i <= 96; i++) {
      final x = s.width * i / 96, y = rng.nextDouble() * .55;
      if (i == 0) {
        edge.moveTo(x, y);
      } else {
        edge.lineTo(x, y);
      }
    }
    for (int i = 96; i >= 0; i--) {
      edge.lineTo(s.width * i / 96, s.height - rng.nextDouble() * .88);
    }
    edge.close();
    final holes = Path();
    for (int i = 0; i < 15; i++) {
      holes.addOval(Rect.fromCircle(
          center: Offset(main ? 240 : 0, s.height * (i + .5) / 15),
          radius: 2.65));
    }
    final path = Path.combine(PathOperation.difference, edge, holes);
    c.drawShadow(path, const Color(0x88020817), 7, false);
    c.save();
    c.clipPath(path);
    c.drawPaint(Paint()..color = Color(main ? 0xfff9f3e3 : 0xffb7d5e5));
    final grain = images['grain'];
    if (grain != null) {
      paintImage(
          canvas: c,
          rect: rect,
          image: grain,
          repeat: ImageRepeat.repeat,
          scale: 2.5,
          fit: BoxFit.none);
    }
    const blue = Color(0xff1c4060);
    final ink = Paint()
      ..style = PaintingStyle.stroke
      ..color = const Color(0x99234769);
    c.drawRect(
        Rect.fromLTRB(main ? 6 : 9, 6, s.width - (main ? 9 : 6), 152), ink);
    void text(String word, double x, double y, double font,
        {double? max,
        Color color = blue,
        bool headline = false,
        bool mono = false,
        bool center = false}) {
      final t = TextPainter(
          textDirection: ui.TextDirection.ltr,
          text: TextSpan(
              text: word,
              style: mono
                  ? TextStyle(
                      fontFamily: 'monospace',
                      fontWeight: FontWeight.w700,
                      height: 1,
                      fontSize: font,
                      color: color)
                  : giftPrint(color, font, headline: headline)
                      .copyWith(height: 1)))
        ..layout();
      final ratio = math.min(1.0, (max ?? t.width) / t.width);
      c.save();
      c.translate(x - (center ? t.width * ratio / 2 : 0), y - t.height / 2);
      c.scale(ratio, 1);
      t.paint(c, Offset.zero);
      c.restore();
      t.dispose();
    }

    if (main) {
      text('沈 理 校 园', 18, 21, 12);
      text('№ $number', 187, 21, 13,
          color: const Color(0xff9d372c), mono: true, max: 74, center: true);
      ink.color = blue;
      for (final y in [34.0, 125.0]) {
        c.drawLine(Offset(18, y), Offset(222, y), ink);
      }
      text('$year', 18, 61, 43, headline: true, max: 115);
      text('节日抽奖券', 18, 102, 19, headline: true, max: 101);
      text(note, 18, 137, 12, max: 205);
      final tower = images['tower'];
      if (tower != null) {
        paintImage(
            canvas: c,
            rect: const Rect.fromLTWH(116, 29, 111, 96),
            image: tower,
            fit: BoxFit.contain);
      }
    } else {
      text('副 券', 39, 23, 13, headline: true, center: true);
      text('撕', 39, 62, 19, headline: true, center: true);
      text('开', 39, 98, 19, headline: true, center: true);
      text(number, 39, 137, 12, center: true, max: 53, mono: true);
    }
    c.restore();
  }

  @override
  bool shouldRepaint(_TicketPainter oldDelegate) =>
      oldDelegate.number != number ||
      oldDelegate.note != note ||
      oldDelegate.year != year ||
      oldDelegate.main != main;
}

class TicketFooter extends StatelessWidget {
  const TicketFooter(
      {super.key,
      required this.pose,
      required this.campaign,
      required this.onConnect,
      required this.onClose});
  final GiftPose pose;
  final GiftCampaign campaign;
  final VoidCallback? onConnect;
  final VoidCallback onClose;
  @override
  Widget build(BuildContext context) {
    final locked = pose.locked && pose.stage == GiftStage.ticket;
    final t = campaign.lottery?.drawTime;
    final status = campaign.lottery?.status;
    final unavailable = status != null && status != 0;
    final note = unavailable
        ? (status == 3 ? '本期已取消' : '本期已结束')
        : locked
            ? ''
            : t == null
                ? '中奖会发通知给你。'
                : '${DateFormat("M 月 d 日 HH:mm").format(t)} 开奖，中奖会发通知给你。';
    final opacity = easeOut(span(
        pose.ms,
        locked || unavailable && pose.stage == GiftStage.ticket ? 1340 : 970,
        locked ? 400 : 300));
    return Positioned(
        top: (pose.compact ? 365 : 472) + 10 * (1 - opacity),
        left: 28,
        right: 28,
        child: IgnorePointer(
            ignoring: opacity < .9,
            child: Opacity(
                opacity: opacity,
                child: Column(children: [
                  SizedBox(
                      height: 52,
                      child: Text(note,
                          textAlign: TextAlign.center,
                          style: const TextStyle(
                              fontSize: 14.5, color: Color(0xfff2f5ff)))),
                  SizedBox(
                      width: 180,
                      height: 48,
                      child: FilledButton(
                          style: FilledButton.styleFrom(
                              backgroundColor: Colors.white,
                              foregroundColor: const Color(0xff17191d)),
                          onPressed:
                              locked && !unavailable ? onConnect : onClose,
                          child: Text(locked && !unavailable ? '去连接教务' : '收好',
                              style: const TextStyle(
                                  fontWeight: FontWeight.w600, fontSize: 15)))),
                ]))));
  }
}
