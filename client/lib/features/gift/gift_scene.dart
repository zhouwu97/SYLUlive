import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:shenliyuan/theme/app_icons.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import '../../theme/app_motion.dart';
import '../../widgets/opacity_safe_backdrop_filter.dart';

import 'gift_backdrop.dart';
import 'gift_controller.dart';
import 'gift_images.dart';
import 'gift_models.dart';
import 'gift_motion.dart';
import 'gift_sound.dart';
import 'gift_ticket.dart';
import 'letter/gift_letter_view.dart';
import 'result/gift_result_view.dart';

part 'gift_stage.dart';

class GiftScene extends StatefulWidget {
  const GiftScene(
      {super.key, required this.controller, required this.onConnect});
  final GiftController controller;
  final Future<void> Function() onConnect;
  @override
  State<GiftScene> createState() => _GiftSceneState();
}

class _GiftSceneState extends State<GiftScene>
    with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  GiftController get c => widget.controller;
  late final GiftCampaign campaign = c.campaign;
  late final assets = GiftImages(c);
  final audio = GiftSound();
  late final Ticker clock;
  late final bool revisit =
      c.entry?.repliedAt != null || c.joined || c.entry?.result != null;
  GiftStage stage = GiftStage.loading;
  double ms = 0,
      end = 0,
      boost = 1,
      last = 0,
      stub = 0,
      ribbon = 0,
      pullDuration = 0;
  Offset drag = Offset.zero;
  bool reduced = false,
      closing = false,
      paused = false,
      started = false,
      waiting = false,
      replay = false;
  double closeMs = 0;
  double? returning;
  double returnStart = 0;
  String? error, choice;
  Future<void> Function()? retry;
  Future<bool>? _nextArt;
  bool get active => mounted && !closing;
  bool get sent => c.entry?.repliedAt != null;
  bool get timed => campaign.mode == 'timed';
  bool get unavailable => timed && (campaign.lottery?.status ?? -1) != 0;
  bool get locked => !c.verified || unavailable;
  bool get running => ms < end;
  bool get interactive => !closing && !waiting && !c.busy && returning == null;
  GiftResultTiming get timing => GiftResultTiming(c.entry!.result!);

  @override
  void initState() {
    super.initState();
    clock = createTicker(_tick);
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    reduced = AppMotion.reducedMotion(context);
    if (!started) {
      started = true;
      _prepare();
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (!mounted) return;
    // 分屏失焦和下拉通知栏时画面仍可见，只在离开屏幕后停表。
    setState(() => paused = state != AppLifecycleState.resumed &&
        state != AppLifecycleState.inactive);
    if (paused) {
      clock.stop();
      audio.stop();
    } else if (running || returning != null || closing) {
      _start();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    clock.dispose();
    audio.dispose();
    assets.dispose();
    super.dispose();
  }

  void _start() {
    if (!paused && !clock.isActive) {
      last = 0;
      clock.start();
    }
  }

  void sound(String cue) {
    if (active && !paused && !reduced) audio.play(cue);
  }

  void _phase(GiftStage next, double duration, {bool skip = false}) {
    if (!active) return;
    setState(() {
      stage = next;
      ms = skip || reduced ? duration : 0;
      end = duration;
      waiting = false;
      if (next == GiftStage.arriving ||
          next == GiftStage.ticket ||
          next == GiftStage.result) {
        boost = 1;
      }
    });
    if (running) {
      _start();
    } else {
      _complete();
    }
  }

  void _tick(Duration elapsed) {
    final now = elapsed.inMicroseconds / 1000;
    final dt = now - last;
    last = now;
    if (closing) {
      if (closeMs < 400 && closeMs + dt >= 400) {
        // 前景消失后还有 130 ms 背景淡出，让渲染线程在退场前释放贴图。
        assets.releaseForeground();
      }
      closeMs += dt;
      if (closeMs >= 530 || reduced) {
        _pop();
        return;
      }
    } else if (returning != null) {
      final gift = stage == GiftStage.arriving;
      returning = returning! + dt;
      final t = reduced ? 1.0 : span(returning!, 0, gift ? 380 : 460);
      if (gift) {
        ribbon = returnStart * (1 - easeOut(t));
      } else {
        stub = returnStart * (1 - rebound(t));
      }
      if (t >= 1) returning = null;
    } else if (running) {
      final before = ms;
      ms = reduced ? end : math.min(end, ms + dt * boost);
      bool crossed(double at) => before < at && ms >= at;
      if (!reduced) {
        if (stage == GiftStage.arriving && crossed(550)) {
          HapticFeedback.lightImpact();
        }
        if (stage == GiftStage.pulling && crossed(pullDuration)) {
          HapticFeedback.lightImpact();
          // 丝带已完全离开，余下的 130 ms 按压与解码盒盖并行。
          _nextArt = _decode(assets.lid);
        }
        if (stage == GiftStage.reading) {
          if (!revisit && (crossed(1600) || crossed(2320) || crossed(4020))) {
            sound('paper');
          }
          if (crossed(revisit ? 1890 : 5850)) HapticFeedback.mediumImpact();
        }
        if (stage == GiftStage.sending) {
          if (crossed(1880) || crossed(end - 330)) HapticFeedback.lightImpact();
          if (crossed(120) || crossed(980)) sound('paper');
        }
        if (stage == GiftStage.stamp && crossed(450)) {
          HapticFeedback.mediumImpact();
        }
        if (stage == GiftStage.ticket && crossed(780)) {
          assets.release(['gift-mask']);
        }
        if (stage == GiftStage.result && crossed(760)) {
          assets.release(['back', 'snow', 'shadow']);
        }
        if (stage == GiftStage.result && timing.rolling && crossed(4140)) {
          audio.stop();
          assets.release(['log']);
        }
      }
      if (!running) _complete();
    }
    if (!mounted) return;
    setState(() {});
    if (!running && !closing && returning == null) clock.stop();
  }

  void _complete() {
    switch (stage) {
      case GiftStage.pulling:
        _lift();
      case GiftStage.lid:
        _letter();
      case GiftStage.sending:
        assets.release(['day', 'dusk', 'env', 'sign']);
        _phase(GiftStage.ticket, 2410);
      case GiftStage.result:
        assets.release(
            ['log', 'slope', 'back', 'gift-mask', 'snow', 'shadow', 'lit']);
        audio.stop();
      default:
        boost = 1;
    }
  }

  Future<void> _prepare() async {
    try {
      await assets.prepare(revisit, reduced);
      if (!active) return;
      if (revisit) {
        await _letter();
      } else {
        _phase(GiftStage.arriving, 1110);
      }
    } catch (_) {
      if (active) {
        setState(() {
          error = '礼盒加载失败，请重试';
          retry = _prepare;
        });
      }
    }
  }

  void _close() {
    if (closing) return;
    FocusManager.instance.primaryFocus?.unfocus();
    closing = true;
    audio.stop();
    if (reduced || stage == GiftStage.loading) {
      _pop();
    } else {
      _start();
    }
  }

  void _pop() {
    clock.stop();
    if (ModalRoute.of(context)?.isCurrent == true) Navigator.of(context).pop();
  }

  void _choose(String value) =>
      setState(() => choice = value.isEmpty ? null : value);
  void _clearError() => setState(() => error = null);
  void _backToRest() {
    returnStart = stage == GiftStage.arriving ? ribbon : stub;
    returning = 0;
    _start();
  }

  void _drag(double value) {
    final box = stage == GiftStage.arriving;
    final units = box ? 10.0 : 1 / 9;
    if (!reduced &&
        ((box ? ribbon : stub) * units).floor() != (value * units).floor()) {
      HapticFeedback.selectionClick();
    }
    setState(() {
      if (box) {
        ribbon = value;
      } else {
        stub = value;
      }
    });
  }

  void _failure(Future<void> Function() again) {
    setState(() {
      error = c.error ?? '操作失败，请重试';
      retry = again;
      waiting = false;
    });
  }

  void _busy() {
    setState(() {
      error = null;
      retry = null;
      waiting = true;
    });
  }

  Future<void> _open() async {
    if (!interactive) return;
    _busy();
    final ok = await c.open();
    if (!active) return;
    if (!ok) {
      _backToRest();
      _failure(_open);
      return;
    }
    sound('paper');
    pullDuration = 980 * (1 - ribbon) + 80;
    _phase(GiftStage.pulling, pullDuration + 130);
  }

  Future<bool> _decode(Future<void> Function() load) async {
    try {
      await load();
      return true;
    } catch (_) {
      return false;
    }
  }

  Future<bool> _ready(
      Future<void> Function() load, Future<void> Function() again) async {
    final art = _nextArt;
    _nextArt = null;
    final ok = await (art ?? _decode(load));
    if (!active) return false;
    if (!ok) {
      setState(() {
        waiting = false;
        error = '礼盒加载失败，请重试';
        retry = again;
      });
    } else if (error != null) {
      _clearError();
    }
    return ok;
  }

  Future<void> _lift() async {
    if (!reduced && !await _ready(assets.lid, _lift)) return;
    if (!active) return;
    if (!reduced) HapticFeedback.mediumImpact();
    _nextArt = _decode(assets.letter);
    _phase(GiftStage.lid, 660);
  }

  Future<void> _letter() async {
    assets.release(['closed', 'r', 'l', 'bare']);
    if (await _ready(assets.letter, _letter)) {
      _phase(GiftStage.reading, revisit ? 2170 : 6620);
    }
  }

  Future<bool> _reply(int? score, List<String> topics, String text) async {
    if (!interactive) return false;
    _busy();
    final ok = await c.reply(score: score, topics: topics, text: text);
    if (!active) return false;
    if (!ok) {
      setState(() {
        error = c.error;
        waiting = false;
      });
    } else {
      setState(() => waiting = false);
    }
    return ok;
  }

  Future<void> _continue() async {
    if (!interactive || stage != GiftStage.reading) return;
    if (campaign.mode == 'off') {
      _close();
      return;
    }
    _busy();
    FocusManager.instance.primaryFocus?.unfocus();
    if (!await _ready(assets.night, _continue)) return;
    if (c.joined || (!campaign.test && c.entry?.result != null)) {
      await _result(true);
      return;
    }
    _phase(GiftStage.sending, sent ? 3990 : 3110);
  }

  Future<void> _connect() async {
    if (!interactive) return;
    _busy();
    await widget.onConnect();
    if (!active) return;
    final ok = await c.refresh();
    if (!active) return;
    if (!ok) {
      _failure(_connect);
      return;
    }
    if (!c.available || campaign.id != c.campaign.id || c.entry == null) {
      _close();
      return;
    }
    if (c.joined || (!campaign.test && c.entry?.result != null)) {
      await _result(true);
      return;
    }
    setState(() {
      waiting = false;
      if (!c.verified) error = '尚未连接教务，连接后再试';
    });
  }

  Future<void> _tear() async {
    if (!interactive || locked || stage != GiftStage.ticket) return;
    _busy();
    final ok = await (timed ? c.join() : c.draw(prize: choice));
    if (!active) return;
    if (!ok) {
      _backToRest();
      _failure(_tear);
      if (locked) retry = null;
      return;
    }
    await _result(false);
  }

  Future<void> _result(bool seen) async {
    replay = seen;
    final showStamp = timed && c.entry?.result == null;
    if (!showStamp &&
        !await _ready(() => assets.prize(c.entry!.result!, reduced || seen),
            () => _result(seen))) {
      return;
    }
    if (!active) return;
    if (!seen && !reduced) {
      HapticFeedback.mediumImpact();
      sound('paper');
    }
    _phase(showStamp ? GiftStage.stamp : GiftStage.result,
        showStamp ? 1270 : timing.end,
        skip: seen);
  }

  @override
  Widget build(BuildContext context) => _page(context);
}
