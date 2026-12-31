import 'dart:math' as math;

enum GiftStage {
  loading,
  arriving,
  pulling,
  lid,
  reading,
  sending,
  ticket,
  result,
  stamp
}

double span(double ms, num start, num duration) =>
    ((ms - start) / duration).clamp(0.0, 1.0);
double cube(double x) => x * x * x;
double easeOut(double t) => 1 - cube(1 - t);
double easeInOut(double t) => t < .5 ? 4 * cube(t) : 1 - 4 * cube(1 - t);
double smooth(double t) => t * t * (3 - 2 * t);
double rebound(double t) =>
    1 - math.exp(-6.2 * t) * math.cos(8.2 * t) * (1 - t);
double overshoot(double t) => 1 + 2.2 * cube(t - 1) + 1.2 * (t - 1) * (t - 1);

class GiftPose {
  GiftPose(
      {required this.compact,
      required this.stage,
      required this.ms,
      required this.sent,
      required this.revisit,
      required this.locked,
      required this.ribbon,
      required this.replay,
      required this.pullDuration}) {
    final ground = compact ? 120.0 : 184.0;
    final start = sent ? 2760.0 : 1880.0;
    final landing = ms - start;
    switch (stage) {
      case GiftStage.loading:
        box = 0;
        veil = 0;
      case GiftStage.arriving:
        final fall = cube(span(ms, 120, 430));
        veil = easeOut(span(ms, 0, 420));
        box = easeOut(span(ms, 120, 180));
        by = -70 * (1 - fall);
        scale = .94 + .06 * fall;
        shade = .2 + .8 * cube(span(ms, 120, 420));
        squeeze = easeOut(span(ms, 550, 80)) - rebound(span(ms, 630, 480));
        caption = easeOut(span(ms, 630, 320));
      case GiftStage.pulling:
        caption = 1 - easeOut(span(ms, 0, 200));
        squeeze = easeOut(span(ms, pullDuration, 130));
      case GiftStage.lid:
        squeeze = 1 - rebound(span(ms, 0, 520));
        beam = .5 * easeOut(span(ms, 0, 420));
        lid = span(ms, 0, 620);
        cover = 1 - easeOut(span(ms, 330, 330));
      case GiftStage.reading:
        cover = 0;
        if (revisit) {
          box = 0;
          by = 420;
          veil = easeOut(span(ms, 0, 320));
          reading = smooth(span(ms, 420, 420));
        } else {
          by = 500 * easeInOut(span(ms, 640, 540));
          beam = .5 * (1 - easeOut(span(ms, 640, 360)));
          if (ms >= 1180) box = 0;
          reading = smooth(span(ms, 4150, 460));
        }
      case GiftStage.sending:
        cover = 0;
        reading = 1 - smooth(span(ms, 0, 280));
        final move = easeInOut(span(landing, 0, 600));
        final offscreen = revisit ? 420.0 : 500.0;
        by = offscreen + (ground - offscreen) * move;
        bx = 60 * move;
        scale = 1 - .32 * move;
        box = landing < 0 ? 0 : 1;
        night = span(landing, 0, 900);
        squeeze =
            easeOut(span(landing, 900, 90)) - rebound(span(landing, 990, 460));
      case GiftStage.ticket:
      case GiftStage.stamp:
      case GiftStage.result:
        final ticket = stage == GiftStage.ticket;
        cover = 0;
        night = 1;
        scale = .68;
        bx = 60;
        final away = ticket
            ? (locked ? easeInOut(span(ms, 1340, 600)) : 0.0)
            : easeInOut(span(ms, stage == GiftStage.stamp ? 450 : 0,
                stage == GiftStage.stamp ? 700 : 760));
        by = ground + (470 - ground) * away;
        if (replay || away == 1) box = 0;
        if (ticket) {
          squeeze = 1 - rebound(span(ms + 240, 0, 460));
          beam = .6 * easeOut(span(ms, 0, 700)) * (1 - away);
          caption = easeOut(span(ms, 1340, 300));
        } else if (!replay) {
          caption = 1 - easeOut(span(ms, 0, 200));
          beam = .6 * caption;
        }
    }
  }
  final GiftStage stage;
  final double ms, ribbon, pullDuration;
  final bool compact, sent, revisit, locked, replay;
  double bx = 0,
      by = 0,
      scale = 1,
      squeeze = 0,
      box = 1,
      veil = 1,
      shade = 1,
      beam = 0,
      night = 0,
      reading = 0,
      caption = 0,
      cover = 1,
      lid = 0;
  bool get front =>
      stage == GiftStage.reading && !revisit && ms < 640 ||
      stage == GiftStage.sending && ms >= (sent ? 3260 : 2380) ||
      stage == GiftStage.ticket && ms < 780;
}
