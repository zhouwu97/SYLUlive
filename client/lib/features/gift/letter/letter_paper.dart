import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import '../gift_models.dart';
import '../gift_type.dart';
import 'signature.dart';

const paperInk = Color(0xff272220);
const cinnabar = Color(0xffb72e20);
const letterFont = TextStyle(
  color: paperInk,
  fontFamily: 'LXGW WenKai',
  fontFamilyFallback: [
    'KaiTi',
    'STKaiti',
    'Kaiti SC',
    'serif',
    'NotoSansCJKsc'
  ],
  letterSpacing: 0,
  leadingDistribution: TextLeadingDistribution.even,
);

class Stationery extends StatelessWidget {
  const Stationery(
      {super.key,
      this.child,
      this.blank = false,
      this.corner = 0,
      this.shadow = false,
      required this.grain});
  final ui.Image? grain;
  final Widget? child;
  final bool blank, shadow;
  final double corner;

  @override
  Widget build(BuildContext context) {
    return Stack(fit: StackFit.expand, clipBehavior: Clip.none, children: [
      if (shadow) CustomPaint(painter: _SheetShadow(corner)),
      ClipPath(
        clipper: corner > 0 ? _Corner(corner) : null,
        child: Stack(fit: StackFit.expand, children: [
          RepaintBoundary(child: CustomPaint(painter: _Stock(grain))),
          if (blank)
            const DecoratedBox(
                decoration: BoxDecoration(
              gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [Color(0x00382e14), Color(0x12382e14)],
                  stops: [.9, 1]),
            ))
          else ...[
            const Positioned(
                top: 183, left: 0, right: 0, height: 14, child: _Crease()),
            const Positioned(
                top: 375,
                left: 0,
                right: 0,
                height: 12,
                child: _Crease(reverse: true)),
            const DecoratedBox(
                decoration: BoxDecoration(
                    border: Border.fromBorderSide(
                        BorderSide(color: Color(0x25725333), width: .6)))),
          ],
          if (child != null) child!,
        ]),
      ),
      if (corner > 0)
        Positioned(
            right: 0,
            bottom: 0,
            width: corner,
            height: corner,
            child: IgnorePointer(child: CustomPaint(painter: _Curl()))),
    ]);
  }
}

class _Stock extends CustomPainter {
  _Stock(this.image);
  final ui.Image? image;
  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    canvas.drawRect(rect, Paint()..color = const Color(0xfffffcf3));
    final grain = image;
    if (grain == null) return;
    final shader = ui.ImageShader(grain, TileMode.repeated, TileMode.repeated,
        Matrix4.diagonal3Values(.4, .4, 1).storage,
        filterQuality: FilterQuality.low);
    canvas.drawRect(rect, Paint()..shader = shader);
    shader.dispose();
  }

  @override
  bool shouldRepaint(_Stock oldDelegate) => image != oldDelegate.image;
}

class _Crease extends StatelessWidget {
  const _Crease({this.reverse = false});
  final bool reverse;
  @override
  Widget build(BuildContext context) => DecoratedBox(
          decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: reverse ? Alignment.bottomCenter : Alignment.topCenter,
          end: reverse ? Alignment.topCenter : Alignment.bottomCenter,
          colors: const [
            Color(0x006b4a27),
            Color(0x106b4a27),
            Color(0x99ffffff),
            Color(0x00ffffff)
          ],
          stops: const [0, .4, .58, 1],
        ),
      ));
}

class _Corner extends CustomClipper<Path> {
  _Corner(this.corner);
  final double corner;
  @override
  Path getClip(Size size) => Path()
    ..lineTo(size.width, 0)
    ..lineTo(size.width, size.height - corner)
    ..lineTo(size.width - corner, size.height)
    ..lineTo(0, size.height)
    ..close();
  @override
  bool shouldReclip(_Corner oldClipper) => corner != oldClipper.corner;
}

class _SheetShadow extends CustomPainter {
  _SheetShadow(this.corner);
  final double corner;
  @override
  void paint(Canvas canvas, Size size) {
    final shape = _Corner(corner).getClip(size);
    canvas.drawPath(
        shape.shift(const Offset(0, 14)),
        Paint()
          ..color = const Color(0x281b2440)
          ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 13));
    canvas.drawPath(
        shape.shift(const Offset(0, 1)),
        Paint()
          ..color = const Color(0x36493826)
          ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 1));
  }

  @override
  bool shouldRepaint(_SheetShadow oldDelegate) => corner != oldDelegate.corner;
}

class _Curl extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final path = Path()
      ..moveTo(0, w)
      ..cubicTo(.12 * w, .45 * w, -.1 * w, .09 * w, .28 * w, .07 * w)
      ..quadraticBezierTo(.7 * w, .08 * w, w, 0)
      ..close();
    canvas.drawPath(
        path.shift(const Offset(-2, -2)),
        Paint()
          ..color = const Color(0x5838210d)
          ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 2));
    canvas.drawPath(
        path,
        Paint()
          ..shader = const LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [Color(0xfffffdf8), Color(0xffe8dfce), Color(0xffc2b9a8)],
              stops: [.16, .41, .5]).createShader(Offset.zero & size));
  }

  @override
  bool shouldRepaint(_Curl oldDelegate) => false;
}

class LetterHeading extends StatelessWidget {
  const LetterHeading({super.key, this.reply = false});
  final bool reply;
  @override
  Widget build(BuildContext context) => Positioned(
        top: 25,
        left: 22,
        right: 22,
        height: 46,
        child: Stack(children: [
          Align(
              alignment: reply ? Alignment.topLeft : Alignment.topCenter,
              child: SizedBox(
                height: 32,
                child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(reply ? '回信' : '沈理校园',
                        style: giftPrint(cinnabar, 25, headline: true)
                            .copyWith(height: 1.28, letterSpacing: 11.5))),
              )),
          const Positioned(
              left: 0,
              right: 0,
              top: 41,
              height: 2,
              child: ColoredBox(color: cinnabar)),
          const Positioned(
              left: 0,
              right: 0,
              top: 45,
              height: 1,
              child: ColoredBox(color: cinnabar)),
        ]),
      );
}

class PaperRules extends CustomPainter {
  PaperRules(this.row, [this.scroll]) : super(repaint: scroll);
  final double row;
  final ScrollController? scroll;

  @override
  void paint(Canvas canvas, Size size) {
    final offset = scroll?.hasClients == true ? scroll!.offset % row : 0.0;
    final paint = Paint()
      ..color = const Color(0x56bc3e30)
      ..strokeWidth = 1.15;
    for (double y = row - 1.5 - offset; y < size.height; y += row) {
      canvas.drawLine(Offset(0, y), Offset(size.width, y), paint);
    }
  }

  @override
  bool shouldRepaint(PaperRules oldDelegate) =>
      row != oldDelegate.row || scroll != oldDelegate.scroll;
}

class LetterFront extends StatefulWidget {
  const LetterFront({
    super.key,
    required this.campaign,
    required this.signature,
    required this.scroll,
    required this.corner,
    required this.ink,
    required this.seal,
    required this.onTurn,
    required this.staticOffset,
  });
  final GiftCampaign campaign;
  final ui.Image? signature;
  final ScrollController scroll;
  final double corner, ink, seal;
  final VoidCallback onTurn;
  final double? staticOffset;

  @override
  State<LetterFront> createState() => _LetterFrontState();
}

class _LetterFrontState extends State<LetterFront> {
  late String _body;
  late TextStyle _style;
  late double _row;
  late bool _long;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _measure();
  }

  @override
  void didUpdateWidget(LetterFront oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.campaign.letter.body != widget.campaign.letter.body) {
      _measure();
    }
  }

  String _compose(String text) {
    final paragraphs = text
        .split('\n')
        .map((e) => e.trim())
        .where((e) => e.isNotEmpty)
        .toList();
    final header = paragraphs.isEmpty
        ? null
        : RegExp(r'^[^，。、！？：:]{1,20}[：:]').firstMatch(paragraphs.first);
    final lines = [header?.group(0) ?? '沈理的同学：'];
    if (header != null) {
      final rest = paragraphs.removeAt(0).substring(header.end).trim();
      if (rest.isNotEmpty) paragraphs.insert(0, rest);
    }
    final closing = paragraphs.lastIndexWhere((e) => e.startsWith('祝'));
    final hasClosing = closing >= 0 && closing >= paragraphs.length - 2;
    for (int i = 0; i < paragraphs.length; i++) {
      final p = paragraphs[i];
      if (hasClosing && i == closing) {
        lines.add('　　祝：');
        final wish = p.replaceFirst(RegExp(r'^祝你?[：:]?\s*'), '');
        if (wish.isNotEmpty) lines.add(wish);
      } else {
        lines.add(hasClosing && i > closing ? p : '　　$p');
      }
    }
    return lines.join('\n');
  }

  void _measure() {
    _body = _compose(widget.campaign.letter.body);
    final scaler = MediaQuery.textScalerOf(context);
    // 留出签名、印章和日期的完整高度。小字号仍放不下时，改用舒适行距滚读。
    for (final (size, row) in const [
      (18.0, 40.0),
      (17.5, 36.0),
      (17.5, 33.0),
      (17.0, 30.0),
      (16.5, 28.0),
      (17.0, 32.0)
    ]) {
      _row = row;
      _style =
          letterFont.copyWith(fontSize: size, height: row / scaler.scale(size));
      final painter = TextPainter(
          text: TextSpan(text: _body, style: _style),
          strutStyle: _strut,
          textDirection: TextDirection.ltr,
          textScaler: scaler)
        ..layout(maxWidth: 282);
      _long = painter.height + 70 > 432;
      painter.dispose();
      if (!_long) break;
    }
  }

  StrutStyle get _strut =>
      StrutStyle.fromTextStyle(_style, forceStrutHeight: true);

  @override
  Widget build(BuildContext context) {
    final campaign = widget.campaign;
    final turn = campaign.replyEnabled
        ? '翻过来，后面还有'
        : campaign.mode == 'off'
            ? '收好'
            : '去抽奖';
    final content = Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          CustomPaint(
              painter: PaperRules(_row),
              child: Text(_body, style: _style, strutStyle: _strut)),
          HandSignature(
              letter: campaign.letter,
              signature: widget.signature,
              ink: widget.ink,
              seal: widget.seal),
        ]);
    final frozen = widget.staticOffset;
    return Stack(children: [
      const LetterHeading(),
      Positioned(
          left: 22,
          right: 22,
          top: 78,
          height: _long ? 416 : 432,
          child: frozen != null
              ? Stack(children: [
                  Positioned(top: -frozen, left: 0, right: 0, child: content)
                ])
              : SingleChildScrollView(
                  controller: widget.scroll, child: content)),
      Positioned(
          left: 22,
          right: 0,
          bottom: 0,
          height: 60,
          child: Row(children: [
            Expanded(
                child: _long && frozen == null
                    ? ListenableBuilder(
                        listenable: widget.scroll,
                        builder: (context, _) {
                          // 首帧还没排版，此时读不到滚动范围，先显示提示。
                          if (widget.scroll.hasClients &&
                              widget.scroll.position.hasContentDimensions &&
                              widget.scroll.position.extentAfter < 3) {
                            return const SizedBox.shrink();
                          }
                          return const Align(
                              alignment: Alignment.centerLeft,
                              child: FittedBox(
                                  fit: BoxFit.scaleDown,
                                  child: Text('向上滑动读信',
                                      style: TextStyle(
                                          color: Color(0xff785c50),
                                          fontSize: 12))));
                        })
                    : const SizedBox.shrink()),
            TextButton(
                style: TextButton.styleFrom(
                    padding: EdgeInsets.only(
                        left: 4, right: widget.corner > 0 ? 51 : 22),
                    foregroundColor: const Color(0xff813831),
                    minimumSize: const Size(44, 60),
                    textStyle: const TextStyle(fontSize: 14)),
                onPressed: widget.onTurn,
                child: Text(turn)),
          ])),
    ]);
  }
}
