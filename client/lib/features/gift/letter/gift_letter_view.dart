import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../gift_models.dart';
import '../gift_motion.dart';
import 'letter_motion.dart';
import 'letter_paper.dart';
import 'reply_page.dart';

class GiftLetterView extends StatefulWidget {
  const GiftLetterView({
    super.key,
    required this.campaign,
    required this.entry,
    required this.envelope,
    required this.signature,
    this.grain,
    required this.compact,
    required this.reduced,
    required this.ms,
    required this.keyboard,
    required this.foldMs,
    required this.sent,
    required this.onReply,
    required this.onContinue,
    required this.busy,
    required this.sound,
    this.revisit = false,
  });
  final GiftCampaign campaign;
  final GiftEntry? entry;
  final ui.Image? envelope, signature, grain;
  final bool compact, reduced, busy, sent, revisit;
  final double ms, keyboard;
  final double? foldMs;
  final Future<bool> Function(int? score, List<String> topics, String text)
      onReply;
  final VoidCallback onContinue;
  final void Function(String cue) sound;

  @override
  State<GiftLetterView> createState() => _GiftLetterViewState();
}

class _GiftLetterViewState extends State<GiftLetterView>
    with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  late final _flip = AnimationController(
      vsync: this, duration: const Duration(milliseconds: 620));
  late final _draft = ReplyDraft(widget.entry);
  final _body = ScrollController();
  bool _sending = false;
  double _lastScroll = 0;

  bool get _canRead =>
      widget.reduced || widget.ms >= (widget.revisit ? 2170 : 5940);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      if (_flip.value > 0 && _flip.value < 1) _flip.forward();
    } else if (_flip.isAnimating) {
      _flip.stop();
    }
  }

  @override
  void didUpdateWidget(GiftLetterView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.reduced && _flip.isAnimating) _flip.value = 1;
    if (oldWidget.foldMs == null && widget.foldMs != null) {
      final scroll = _flip.isCompleted ? _draft.scroll : _body;
      if (scroll.hasClients) _lastScroll = scroll.offset;
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _flip.dispose();
    _body.dispose();
    _draft.dispose();
    super.dispose();
  }

  void _turn() {
    if (!_canRead || widget.busy || _flip.isAnimating) return;
    if (!widget.campaign.replyEnabled) {
      widget.onContinue();
      return;
    }
    if (widget.reduced) {
      _flip.value = 1;
    } else {
      HapticFeedback.lightImpact();
      widget.sound('paper');
      _flip.forward();
    }
  }

  void _score(int value) {
    setState(() => _draft.select(value));
    if (!widget.reduced) HapticFeedback.selectionClick();
  }

  void _topic(String topic) {
    setState(() => _draft.toggle(topic));
    if (!widget.reduced) HapticFeedback.selectionClick();
  }

  Future<void> _continue({required bool skip}) async {
    if (_sending || widget.busy || widget.foldMs != null) return;
    setState(() => _sending = true);
    _draft.focus.unfocus();
    final keyboard = widget.keyboard > 0 && !widget.reduced
        ? Future<void>.delayed(const Duration(milliseconds: 230))
        : Future<void>.value();
    final ok = skip ||
        widget.sent ||
        await widget.onReply(
            _draft.score, _draft.topics.keys.toList(), _draft.text.text.trim());
    await keyboard;
    if (!mounted) return;
    if (ok) widget.onContinue();
    if (mounted) setState(() => _sending = false);
  }

  Widget _page(LetterMotion motion, double flip) {
    final reply = flip >= .5;
    final frozen = motion.folding ? _lastScroll : null;
    final more = widget.campaign.replyEnabled || widget.campaign.mode != 'off';
    final corner = reply || !more || frozen != null
        ? 0.0
        : 46.0 + (widget.campaign.replyEnabled ? 17 * motion.corner : 0);
    final face = Stationery(
      grain: widget.grain,
      corner: corner,
      shadow: frozen == null,
      child: reply
          ? ReplyPage(
              draft: _draft,
              sent: widget.sent,
              busy: widget.busy || _sending,
              reduced: widget.reduced,
              onScore: _score,
              onTopic: _topic,
              staticOffset: frozen)
          : LetterFront(
              campaign: widget.campaign,
              signature: widget.signature,
              scroll: _body,
              corner: corner,
              ink: motion.ink,
              seal: motion.seal,
              onTurn: _turn,
              staticOffset: frozen,
            ),
    );
    if (frozen != null) {
      return FoldedSheet(pose: motion, grain: widget.grain, content: face);
    }
    return Transform(
      alignment: Alignment.center,
      transform: Matrix4.identity()
        ..setEntry(3, 2, -1 / 1500)
        ..scaleByDouble(1 + .045 * math.sin(flip * math.pi),
            1 + .045 * math.sin(flip * math.pi), 1, 1)
        ..rotateY(math.pi * ((reply ? 1 : 0) - flip)),
      child: Stack(fit: StackFit.expand, clipBehavior: Clip.none, children: [
        face,
        if (corner > 0)
          Positioned(
              right: 0,
              bottom: 0,
              width: corner,
              height: corner,
              child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  excludeFromSemantics: true,
                  onTap: _turn)),
      ]),
    );
  }

  @override
  Widget build(BuildContext context) {
    final motion = LetterMotion(
      ms: widget.ms,
      foldMs: widget.foldMs,
      compact: widget.compact,
      sent: widget.sent,
      revisit: widget.revisit,
      reduced: widget.reduced,
    );
    final image = widget.envelope;
    final envelope = motion.envelopeVisible && image != null;
    return AnimatedBuilder(
      animation: _flip,
      builder: (context, _) {
        final flip = easeInOut(_flip.value);
        final lift = flip < .5 || widget.keyboard <= 0
            ? 0.0
            : math.max(0.0, widget.keyboard + (widget.compact ? 8 : -54));
        final top = (widget.compact ? 56.0 : 132.0) - lift;
        final disabled =
            !_canRead || _flip.isAnimating || widget.foldMs != null;
        return IgnorePointer(
            ignoring: disabled,
            child: Stack(
              fit: StackFit.expand,
              clipBehavior: Clip.none,
              children: [
                if (envelope)
                  CustomPaint(
                      painter: GiftEnvelope(
                          image, motion, widget.compact, widget.sent, false)),
                if (motion.paperVisible)
                  Positioned(
                      left: 32 + motion.x,
                      top: top + motion.y,
                      width: 326,
                      height: 570,
                      child: Transform.scale(
                          scale: motion.zoom,
                          child: ExcludeSemantics(
                              excluding: disabled,
                              child: _page(motion, flip)))),
                if (envelope && motion.flap > .001)
                  CustomPaint(
                      painter: GiftEnvelope(
                          image, motion, widget.compact, widget.sent, true)),
                if (flip > .72 && widget.foldMs == null)
                  Positioned(
                      left: 32,
                      top: top + (widget.compact ? 581 : 589),
                      width: 326,
                      height: 48,
                      child: Opacity(
                          opacity: smooth(span(flip, .72, .28)),
                          child: ReplyButtons(
                            sent: widget.sent,
                            off: widget.campaign.mode == 'off',
                            draft: _draft,
                            busy: widget.busy || _sending,
                            onSubmit: () => _continue(skip: false),
                            onSkip: () => _continue(skip: true),
                          ))),
              ],
            ));
      },
    );
  }
}
