part of 'agent_photo_picker.dart';

/// 点一下选中，按住看大图。
class _PhotoTile extends StatelessWidget {
  const _PhotoTile(
      {super.key,
      required this.thumb,
      required this.order,
      required this.dim,
      required this.tap,
      this.single = false,
      required this.preview});
  final Future<Uint8List?> thumb;
  final int order;
  final bool dim, single;
  final VoidCallback tap, preview;

  @override
  Widget build(BuildContext context) {
    final t = AppThemeTokens.of(context);
    final selected = order >= 0;
    final duration = MediaQuery.disableAnimationsOf(context)
        ? Duration.zero
        : const Duration(milliseconds: 200);
    return Semantics(
        button: true,
        selected: selected,
        label: selected ? '照片，第 ${order + 1} 张' : '照片',
        onLongPressHint: single ? null : '看大图',
        child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: tap,
            onLongPress: single
                ? null
                : () {
                    HapticFeedback.mediumImpact();
                    preview();
                  },
            child: Stack(fit: StackFit.expand, children: [
              ColoredBox(
                  color: selected
                      ? t.primary.withValues(alpha: .16)
                      : Colors.transparent),
              AnimatedPadding(
                  duration: duration,
                  curve: Curves.easeOutCubic,
                  padding: EdgeInsets.all(selected ? 7 : 0),
                  child: AnimatedOpacity(
                      duration: duration,
                      opacity: dim ? .4 : 1,
                      child: ClipRRect(
                          borderRadius: BorderRadius.circular(selected ? 8 : 0),
                          child: FutureBuilder<Uint8List?>(
                              future: thumb,
                              builder: (_, snap) => snap.data == null
                                  ? ColoredBox(color: t.surfaceMuted)
                                  : Image.memory(snap.data!,
                                      fit: BoxFit.cover,
                                      gaplessPlayback: true))))),
              if (!single)
                Positioned(
                    top: 6, right: 6, child: _Order(order, duration: duration))
            ])));
  }
}

class _Order extends StatelessWidget {
  const _Order(this.order, {this.duration = Duration.zero, this.size = 24});
  final int order;
  final Duration duration;
  final double size;
  @override
  Widget build(BuildContext context) {
    final t = AppThemeTokens.of(context);
    final on = order >= 0;
    return AnimatedContainer(
        duration: duration,
        width: size,
        height: size,
        alignment: Alignment.center,
        decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: on ? t.primaryFill : Colors.black.withValues(alpha: .22),
            border: Border.all(color: Colors.white, width: 1.6)),
        child: on
            ? Text('${order + 1}',
                style: TextStyle(
                    fontSize: size * .52,
                    height: 1,
                    fontWeight: FontWeight.w700,
                    color: t.onPrimaryFill))
            : null);
  }
}

class _PhotoPreview extends StatefulWidget {
  const _PhotoPreview(
      {required this.items,
      required this.start,
      required this.library,
      required this.thumb,
      required this.order,
      required this.full,
      required this.count,
      required this.toggle});
  final List<PhotoItem> items;
  final int start;
  final PhotoLibrary library;
  final Future<Uint8List?> Function(PhotoItem) thumb;
  final int Function(PhotoItem) order;
  final bool Function() full;
  final int Function() count;
  final ValueChanged<PhotoItem> toggle;

  @override
  State<_PhotoPreview> createState() => _PhotoPreviewState();
}

class _PhotoPreviewState extends State<_PhotoPreview> {
  late int index = widget.start;
  late final pages = PageController(initialPage: widget.start);
  final large = <String, Future<Uint8List?>>{};

  @override
  void dispose() {
    pages.dispose();
    super.dispose();
  }

  Future<Uint8List?> load(PhotoItem item) => large.putIfAbsent(item.id, () {
        final size = photoSendSize(item.width, item.height);
        return widget.library
            .image(item, size.width, size.height, 85)
            .catchError((Object _) => null);
      });

  @override
  Widget build(BuildContext context) {
    final item = widget.items[index];
    final order = widget.order(item);
    final count = widget.count();
    final t = AppThemeTokens.of(context);
    return AnnotatedRegion<SystemUiOverlayStyle>(
        value: SystemUiOverlayStyle.light,
        child: Scaffold(
            backgroundColor: Colors.black,
            body: SafeArea(
                child: Column(children: [
              Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  child: Row(children: [
                    IconButton(
                        tooltip: '返回',
                        color: Colors.white,
                        onPressed: () => Navigator.pop(context),
                        icon: const BackButtonIcon()),
                    Expanded(
                        child: Text('${index + 1} / ${widget.items.length}',
                            textAlign: TextAlign.center,
                            style: const TextStyle(
                                fontSize: 15, color: Colors.white))),
                    IconButton(
                        tooltip: order < 0 ? '选中' : '取消选中',
                        onPressed: order < 0 && widget.full()
                            ? null
                            : () => setState(() => widget.toggle(item)),
                        icon: Opacity(
                            opacity: order < 0 && widget.full() ? .35 : 1,
                            child: _Order(order, size: 28)))
                  ])),
              Expanded(
                  child: PageView.builder(
                      controller: pages,
                      itemCount: widget.items.length,
                      onPageChanged: (i) => setState(() => index = i),
                      itemBuilder: (_, i) => InteractiveViewer(
                          maxScale: 4,
                          child: Center(
                              child: FutureBuilder<Uint8List?>(
                                  future: load(widget.items[i]),
                                  builder: (_, big) => big.data != null
                                      ? Image.memory(big.data!,
                                          gaplessPlayback: true)
                                      : big.connectionState ==
                                              ConnectionState.done
                                          ? const Text('照片读取失败',
                                              style: TextStyle(
                                                  color: Colors.white70))
                                          : const CircularProgressIndicator(
                                              color: Colors.white,
                                              strokeWidth: 2.4)))))),
              Padding(
                  padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
                  child: Row(children: [
                    Expanded(
                        child: Text(order < 0 && widget.full() ? '已选满' : '',
                            style: const TextStyle(
                                fontSize: 13, color: Colors.white70))),
                    FilledButton(
                        style: FilledButton.styleFrom(
                            minimumSize: const Size(96, 42),
                            shape: const StadiumBorder(),
                            backgroundColor: t.primaryFill,
                            foregroundColor: t.onPrimaryFill,
                            disabledBackgroundColor: Colors.white24,
                            disabledForegroundColor: Colors.white60),
                        onPressed: count == 0
                            ? null
                            : () => Navigator.pop(context, true),
                        child: Text(count == 0 ? '添加' : '添加 $count 张'))
                  ]))
            ]))));
  }
}
