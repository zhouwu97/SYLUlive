part of 'gift_scene.dart';

extension _GiftStageView on _GiftSceneState {
  Widget _page(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final media = MediaQuery.of(context);
    final compact = media.size.aspectRatio > .506;
    final height = compact ? 693.333333 : 844.0;
    final factor = math.min(
        1.35, math.min(media.size.width / 390, media.size.height / height));
    final keyboard =
        (media.viewInsets.bottom - (media.size.height - height * factor) / 2)
                .clamp(0.0, media.size.height) /
            factor;
    final lid = span(ms, 0, pullDuration == 0 ? 1 : pullDuration);
    final rib = stage == GiftStage.arriving
        ? ribbon
        : stage == GiftStage.pulling
            ? ribbon + (1 - ribbon) * (.55 * lid + .45 * smooth(lid))
            : 1.0;
    final pose = GiftPose(
        compact: compact,
        stage: stage,
        ms: ms,
        sent: sent,
        revisit: revisit,
        locked: locked,
        ribbon: rib,
        replay: replay,
        pullDuration: pullDuration);
    final result = stage == GiftStage.result;
    final quiet = result ? timing.quiet(ms) : 0.0;
    final light = result ? timing.flash(ms) : 0.0;
    final white = dark || pose.night > .5;
    final veil = pose.veil * (1 - easeOut(span(closeMs, 150, 380)));
    final ticket = stage == GiftStage.ticket;
    final showTicket = c.entry != null &&
        (ticket ||
            stage == GiftStage.stamp ||
            result && ms < timing.slideStart + timing.slideDuration);
    final ready = ticket && ms >= 1340 && interactive && !locked;
    final boxTap = stage == GiftStage.arriving && ms >= 950 && interactive;
    final letter = stage == GiftStage.reading || stage == GiftStage.sending;
    final statusBottom =
        (media.viewPadding.top - (media.size.height - factor * height) / 2) /
            factor;
    final closeTop = math.max(compact ? 7.0 : 20.0, statusBottom);

    final action =
        Stack(fit: StackFit.expand, clipBehavior: Clip.none, children: [
      if (pose.box > 0 && stage != GiftStage.loading)
        IgnorePointer(
            child: RepaintBoundary(
                child: CustomPaint(painter: GiftBoxPainter(assets, pose)))),
      if (pose.caption > 0) _caption(pose, white),
      if (letter)
        ClipRect(
            clipper: _LetterClip(keyboard > 0 ? statusBottom : -1000),
            child: GiftLetterView(
                key: const ValueKey('gift-letter'),
                campaign: campaign,
                entry: c.entry,
                envelope: assets.images['env'],
                signature: assets.images['sign'],
                grain: assets.images['grain'],
                compact: compact,
                reduced: reduced,
                ms: stage == GiftStage.reading ? ms : 6620,
                keyboard: keyboard,
                onReply: _reply,
                onContinue: _continue,
                busy: waiting || c.busy,
                sound: sound,
                foldMs: stage == GiftStage.sending ? ms : null,
                sent: sent,
                revisit: revisit)),
      if (result)
        GiftResultView(
            key: const ValueKey('gift-outcome'),
            entry: c.entry!,
            ms: ms,
            images: assets.images,
            own: assets.own,
            compact: compact,
            springFestival: assets.springFestival,
            reduced: reduced,
            onClose: _close,
            sound: sound),
      if (showTicket)
        GiftTicket(
            pose: pose,
            campaign: campaign,
            images: assets,
            reduced: reduced,
            entry: c.entry!,
            stub: stub,
            onTear: ready ? _tear : null,
            onCancel: () {
              drag = Offset.zero;
              if (stub > 0) _backToRest();
            },
            onDrag: (e) {
              drag += e.delta;
              final d = math.max(0.0, drag.dx);
              _drag(d < 26 ? d * .3 : 7.8 + (d - 26) * .72);
            },
            onEnd: (_) {
              drag = Offset.zero;
              if (stub > 42) {
                _tear();
              } else {
                _backToRest();
              }
            }),
      if (pose.front)
        IgnorePointer(
            child: CustomPaint(
                painter: GiftBoxPainter(assets, pose, front: true))),
      if (ticket && locked || stage == GiftStage.stamp)
        TicketFooter(
            pose: pose,
            campaign: campaign,
            onConnect: interactive ? _connect : null,
            onClose: _close),
      if (campaign.test && !timed && ticket && ms >= 1340)
        Positioned(
            top: closeTop,
            left: 10,
            child:
                _TrialChoice(enabled: ready, choice: choice, change: _choose)),
      if (boxTap) _pullHandle(compact),
    ]);
    final stageView =
        Stack(fit: StackFit.expand, clipBehavior: Clip.none, children: [
      if (closeMs < 400)
        IgnorePointer(
            ignoring: closing,
            child: Opacity(
                opacity: 1 - easeOut(span(closeMs, 260, 140)),
                child: Transform.scale(
                    scale: 1 - .93 * cube(span(closeMs, 0, 400)),
                    alignment: const Alignment(-.795, .716),
                    child: action))),
      if (waiting || stage == GiftStage.loading && error == null)
        const Positioned(
            top: 62,
            left: 178,
            width: 34,
            height: 34,
            child: Padding(
                padding: EdgeInsets.all(6),
                child: CircularProgressIndicator(
                    strokeWidth: 2, semanticsLabel: '正在准备礼盒'))),
      if (error != null) _error(compact, keyboard),
      if (!closing)
        Positioned(
            top: closeTop,
            right: keyboard > 0 ? 0 : (compact ? 10 : 16),
            child: IconButton(
                tooltip: '关闭礼盒',
                onPressed: _close,
                icon: Icon(AppIcons.close,
                    size: 24,
                    color: white
                        ? const Color(0xc9ffffff)
                        : const Color(0xff4a4f58)))),
    ]);
    final canvas = Listener(
      onPointerDown: (_) {
        if (running &&
            !reduced &&
            stage != GiftStage.arriving &&
            !(ticket && ms >= 1340)) {
          boost = 2.6;
        }
      },
      // 长屏上下多出的边也要显示雪坡和盒子，只裁左右。
      child: ClipRect(clipper: const _StageClip(), child: stageView),
    );
    final shade = Color.lerp(
        dark ? const Color(0x96092546) : const Color(0x8aeaf2fc),
        const Color(0xff101e37),
        pose.night)!;
    // 滤镜外不能再套透明层，淡入直接作用于模糊强度和底色。
    final backdrop = OpacitySafeBackdropFilter(
        enabled: pose.night < 1,
        filter: ui.ImageFilter.blur(sigmaX: 19 * veil, sigmaY: 19 * veil),
        child: ColoredBox(color: shade.withValues(alpha: shade.a * veil)));
    final content = Stack(fit: StackFit.expand, children: [
      if (veil > 0) ...[
        backdrop,
        // 长屏只延展冬景，票面与信纸仍沿设计坐标居中。
        Center(
            child: SizedBox(
                width: 390 * factor,
                height: media.size.aspectRatio <= .62
                    ? media.size.height
                    : height * factor,
                child: ClipRect(
                    child: FittedBox(
                        fit: BoxFit.cover,
                        child: SizedBox(
                          width: 390,
                          height: height,
                          child: Opacity(
                              opacity: veil,
                              child: GiftBackdrop(
                                  pose: pose,
                                  images: assets,
                                  dark: dark,
                                  quiet: quiet,
                                  flash: light,
                                  reduced: reduced)),
                        ))))),
      ],
      Center(
          child: SizedBox(
              width: 390 * factor,
              height: height * factor,
              child: FittedBox(
                  child: SizedBox(width: 390, height: height, child: canvas)))),
    ]);
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (popped, _) {
        if (!popped) _close();
      },
      child: Material(
          color: Colors.transparent,
          child: MediaQuery(
              data: media.copyWith(
                  textScaler: media.textScaler.clamp(maxScaleFactor: 1.22)),
              child: AnnotatedRegion<SystemUiOverlayStyle>(
                  value: (white
                          ? SystemUiOverlayStyle.light
                          : SystemUiOverlayStyle.dark)
                      .copyWith(statusBarColor: Colors.transparent),
                  child: TickerMode(enabled: !paused, child: content)))),
    );
  }

  Widget _caption(GiftPose pose, bool white) {
    final start =
        pose.stage == GiftStage.arriving || pose.stage == GiftStage.pulling;
    final title = start
        ? campaign.title
        : locked && !unavailable
            ? '还差一步'
            : '抽奖券';
    final hint = start
        ? '拉开丝带'
        : unavailable
            ? ''
            : locked
                ? '连接教务后才能抽奖'
                : timed
                    ? '撕下副券参加抽奖'
                    : '向右撕开副券';
    return Positioned(
        top: (pose.compact ? 64 : 128) + 8 * (1 - pose.caption),
        left: 24,
        right: 24,
        child: Opacity(
            opacity: pose.caption,
            child: Column(children: [
              FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(title,
                      style: TextStyle(
                          fontSize: 23,
                          fontWeight: FontWeight.w700,
                          color:
                              white ? Colors.white : const Color(0xff17191d)))),
              Text(hint,
                  style: TextStyle(
                      fontSize: 15,
                      color: white
                          ? const Color(0xa8ffffff)
                          : const Color(0xff4b5665)))
            ])));
  }

  Widget _pullHandle(bool compact) => Positioned(
      left: 40,
      top: compact ? 174 : 250,
      width: 310,
      height: 390,
      child: Semantics(
          label: '打开礼盒，拉开丝带或轻点',
          button: true,
          child: GestureDetector(
              key: const Key('gift-open'),
              behavior: HitTestBehavior.opaque,
              onTap: _open,
              onPanUpdate: (e) {
                drag += e.delta;
                _drag((math.max(drag.dy, drag.dx.abs() * .7) / 210)
                    .clamp(0.0, .92));
              },
              onPanCancel: () {
                drag = Offset.zero;
                if (ribbon > 0) _backToRest();
              },
              onPanEnd: (_) {
                drag = Offset.zero;
                if (ribbon > .32) {
                  _open();
                } else {
                  _backToRest();
                }
              })));

  Widget _error(bool compact, double keyboard) => Positioned(
      left: 26,
      right: 26,
      top: stage == GiftStage.reading ? (compact ? 5 : 54) : null,
      bottom: stage == GiftStage.reading ? null : math.max(30.0, keyboard + 8),
      child: Material(
          color: const Color(0xff253045),
          borderRadius: BorderRadius.circular(14),
          child: Padding(
              padding: const EdgeInsets.only(left: 14, right: 4),
              child: Row(children: [
                Expanded(
                    child: Semantics(
                        liveRegion: true,
                        child: Text(error!,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                                color: Colors.white, fontSize: 14)))),
                if (retry != null)
                  TextButton(
                      onPressed: interactive ? retry : null,
                      child: const Text('重试',
                          style: TextStyle(color: Colors.white))),
                IconButton(
                    tooltip: '关闭提示',
                    onPressed: _clearError,
                    icon:
                        const Icon(AppIcons.close, color: Colors.white, size: 18)),
              ]))));
}

class _TrialChoice extends StatelessWidget {
  const _TrialChoice(
      {required this.enabled, required this.choice, required this.change});
  final bool enabled;
  final String? choice;
  final ValueChanged<String> change;
  @override
  Widget build(BuildContext context) {
    const names = {
      '': '随机',
      'bili': '大会员',
      'card': '补签卡',
      'exp': '经验',
      'secret': '隐藏奖'
    };
    return PopupMenuButton<String>(
        tooltip: '测试奖种',
        enabled: enabled,
        onSelected: change,
        itemBuilder: (_) => [
              for (final e in names.entries)
                PopupMenuItem(value: e.key, child: Text(e.value))
            ],
        child: Padding(
            padding: const EdgeInsets.all(12),
            child: Text('测试 · ${names[choice ?? ""]} ▾',
                style: const TextStyle(color: Colors.white, fontSize: 12))));
  }
}

/// 键盘顶起信纸时不压住状态栏。
class _LetterClip extends CustomClipper<Rect> {
  const _LetterClip(this.top);
  final double top;

  @override
  Rect getClip(Size size) => Rect.fromLTRB(-1000, top, 2000, 3000);

  @override
  bool shouldReclip(_LetterClip oldClipper) => oldClipper.top != top;
}

class _StageClip extends CustomClipper<Rect> {
  const _StageClip();

  @override
  Rect getClip(Size size) =>
      Rect.fromLTRB(0, -200, size.width, size.height + 200);

  @override
  bool shouldReclip(_StageClip oldClipper) => false;
}
