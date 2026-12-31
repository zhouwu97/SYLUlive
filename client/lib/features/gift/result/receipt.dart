part of 'gift_result_view.dart';

typedef _Stock = ({Color paper, Color ink, String head, String status});
const _receiptStock = <String, _Stock>{
  'bili': (
    paper: Color(0xffffe7ef),
    ink: Color(0xff833556),
    head: '领奖凭证',
    status: 'QQ 群'
  ),
  'card': (
    paper: Color(0xffe2eef2),
    ink: Color(0xff214762),
    head: '签到记录',
    status: '已放进签到'
  ),
  'exp': (
    paper: Color(0xfffff0cb),
    ink: Color(0xff7a3024),
    head: '经验记录',
    status: '已加到账号'
  ),
  'secret': (
    paper: Color(0xfff1dfbd),
    ink: Color(0xff58361f),
    head: '隐藏奖',
    status: '已收录到礼盒'
  ),
  'miss': (
    paper: Color(0xfff5f5f2),
    ink: Color(0xff444a50),
    head: '开奖结果',
    status: '未中奖'
  ),
};

class _Receipt extends StatelessWidget {
  const _Receipt(
      {required this.entry,
      required this.miss,
      required this.grain,
      required this.mud});
  final GiftEntry entry;
  final bool miss;
  final ui.Image? grain, mud;

  @override
  Widget build(BuildContext context) {
    final result = entry.result!;
    final palette = _receiptStock[miss ? 'miss' : result.kind]!;
    final name = miss
        ? '谢谢参与'
        : switch (result.kind) {
            'card' => '${result.name} ${result.amount} 张',
            'exp' => '${result.name} ${result.amount}',
            _ => result.name,
          };
    final wide = name.characters.length > 9;
    final date = entry.drawnAt?.toUtc().add(const Duration(hours: 8));
    String two(int n) => n.toString().padLeft(2, '0');
    final printed =
        date == null ? '' : '${date.year}.${two(date.month)}.${two(date.day)}';
    final ink = palette.ink;
    const mono = TextStyle(
        fontFamily: 'monospace',
        fontSize: 13,
        fontWeight: FontWeight.w600,
        letterSpacing: .5);
    return RepaintBoundary(
      child: DefaultTextStyle(
        style: TextStyle(
            fontFamily: 'NotoSansCJKsc',
            color: ink,
            fontSize: 12,
            fontWeight: FontWeight.w600,
            height: 1.2),
        child: CustomPaint(
          painter: _SlipStock(palette, grain, mud),
          child: Stack(children: [
            Positioned(
                left: 22,
                right: 22,
                top: 23,
                height: 24,
                child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Flexible(
                          child: FittedBox(
                              fit: BoxFit.scaleDown,
                              child: Text('沈理校园',
                                  style: giftPrint(ink, 12)
                                      .copyWith(letterSpacing: 1.2)))),
                      Flexible(
                          child: FittedBox(
                              fit: BoxFit.scaleDown,
                              child: Text('№ ${entry.ticketNo}',
                                  style: mono.copyWith(
                                      color: const Color(0xff9d372c))))),
                    ])),
            Positioned(
                left: 22,
                top: wide ? 56 : 63,
                height: 20,
                child: Center(
                    child: Text(palette.head,
                        style:
                            giftPrint(ink, 13).copyWith(letterSpacing: 2.34)))),
            Positioned(
                left: 22,
                right: 22,
                top: wide ? 78 : 86,
                height: wide ? 55 : 38,
                child: FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: Alignment.centerLeft,
                    child: SizedBox(
                        width: 274,
                        child: Text(name,
                            textScaler: TextScaler.noScaling,
                            style: giftPrint(
                                    const Color(0xff291d18), wide ? 21 : 27,
                                    headline: true)
                                .copyWith(
                                    letterSpacing: wide ? 0 : .65,
                                    height: wide ? 1.15 : 1.34))))),
            Positioned(
                left: 22,
                right: 22,
                top: 139,
                height: 54,
                child: !miss && result.kind == 'bili'
                    ? _Group(label: palette.status, ink: ink)
                    : Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                            Flexible(
                                child: FittedBox(
                                    fit: BoxFit.scaleDown,
                                    child: Text(palette.status,
                                        style: giftPrint(ink, 15)))),
                            Flexible(
                                child: FittedBox(
                                    fit: BoxFit.scaleDown,
                                    child: Text(printed, style: mono))),
                          ])),
          ]),
        ),
      ),
    );
  }
}

class _Group extends StatefulWidget {
  const _Group({required this.label, required this.ink});
  final String label;
  final Color ink;
  @override
  State<_Group> createState() => _GroupState();
}

class _GroupState extends State<_Group> {
  String label = '复制';
  Future<void> _copy() async {
    try {
      await Clipboard.setData(const ClipboardData(text: kGroupChatNumber));
      if (mounted) setState(() => label = '已复制');
    } on PlatformException {
      if (mounted) setState(() => label = '请长按复制');
    } on MissingPluginException {
      if (mounted) setState(() => label = '请长按复制');
    }
  }

  @override
  Widget build(BuildContext context) {
    return Row(children: [
      SizedBox(
          width: 45,
          child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(widget.label, style: giftPrint(widget.ink, 13)))),
      const SizedBox(width: 8),
      Expanded(
          child: SelectableText(kGroupChatNumber,
              textScaler: TextScaler.noScaling,
              maxLines: 1,
              style: TextStyle(
                  fontFamily: 'monospace',
                  fontWeight: FontWeight.bold,
                  fontSize: 17,
                  height: 1.18,
                  color: widget.ink))),
      const SizedBox(width: 8),
      Semantics(
          liveRegion: true,
          button: true,
          child: InkWell(
            onTap: _copy,
            child: SizedBox(
                width: label.length > 3 ? 70 : 48,
                height: 44,
                child: Center(
                    child: FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Text(label,
                            style: giftPrint(widget.ink, 14).copyWith(
                                decoration: TextDecoration.underline,
                                decorationColor: widget.ink))))),
          )),
    ]);
  }
}

class _SlipStock extends CustomPainter {
  const _SlipStock(this.palette, this.grain, this.mud);
  final _Stock palette;
  final ui.Image? grain, mud;

  static final Path _edge = () {
    final random = math.Random(2829).nextDouble;
    return Path()
      ..addPolygon([
        for (int i = 0; i < 100; i++) Offset(3.18 * i, random() * .58),
        for (int i = 0; i < 70; i++) Offset(318 - random() * .62, 204 * i / 70),
        for (int i = 100; i >= 0; i--) Offset(3.18 * i, 204 - random() * .95),
        for (int i = 70; i >= 0; i--) Offset(random() * .7, 204 * i / 70),
      ], true);
  }();
  @override
  void paint(Canvas c, Size size) {
    final bounds = Offset.zero & size;
    c.drawRect(
        bounds.shift(const Offset(1, 11)),
        Paint()
          ..color = const Color(0x44000000)
          ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 14));
    c.save();
    c.clipPath(_edge);
    final paint = Paint()..color = palette.paper;
    c.drawRect(bounds, paint);
    if (grain != null) {
      for (final x in [-162.0, 18.0, 198.0]) {
        for (final y in [-100.0, 80.0]) {
          c.drawImageRect(
              grain!,
              const Rect.fromLTWH(0, 0, 450, 450),
              Rect.fromLTWH(x, y, 180, 180),
              Paint()..filterQuality = FilterQuality.low);
        }
      }
    }
    paint
      ..style = PaintingStyle.stroke
      ..color = palette.ink.withValues(alpha: .56)
      ..strokeWidth = 1;
    c.drawRect(bounds.deflate(7.5), paint);
    paint.color = palette.ink.withValues(alpha: .72);
    for (final y in [50.5, 52.5]) {
      c.drawLine(Offset(22, y), Offset(296, y), paint);
    }
    paint.color = palette.ink.withValues(alpha: .62);
    for (double x = 22; x < 296; x += 5) {
      c.drawLine(Offset(x, 139.5), Offset(x + 3, 139.5), paint);
    }
    if (mud != null) {
      c.drawImageRect(mud!, const Rect.fromLTWH(0, 0, 610, 340), bounds,
          Paint()..filterQuality = FilterQuality.low);
    }
    c.restore();
  }

  @override
  bool shouldRepaint(_SlipStock old) =>
      old.palette != palette || old.grain != grain || old.mud != mud;
}

class _Collect extends StatelessWidget {
  const _Collect(
      {required this.result, required this.compact, required this.onClose});
  final GiftResult result;
  final bool compact;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    return Column(mainAxisSize: MainAxisSize.min, children: [
      ConstrainedBox(
          constraints:
              BoxConstraints(minHeight: 45, maxHeight: compact ? 66 : 76),
          child: SingleChildScrollView(
              child: Text(result.description,
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                      color: Color(0xfff2f5ff),
                      fontWeight: FontWeight.normal,
                      fontSize: 14.5,
                      height: 1.55)))),
      SizedBox(height: compact ? 10 : 16),
      SizedBox(
          width: 180,
          height: 48,
          child: Material(
              color: Colors.white,
              borderRadius: BorderRadius.circular(24),
              clipBehavior: Clip.antiAlias,
              child: Semantics(
                  button: true,
                  child: InkWell(
                      onTap: onClose,
                      child: const Center(
                          child: Text('收好',
                              style: TextStyle(
                                  fontSize: 15,
                                  fontWeight: FontWeight.w700,
                                  color: Color(0xff17191d)))))))),
    ]);
  }
}
