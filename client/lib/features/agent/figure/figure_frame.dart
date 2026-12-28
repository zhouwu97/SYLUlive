part of 'figure_view.dart';

/// 原位移动同一棵树，切全屏时保留选中行、输入、滚动位置和运行中的计时。
class _FigureFrame extends StatefulWidget {
  const _FigureFrame({super.key, required this.result, required this.child});
  final FigureResult result;
  final Widget child;
  @override
  State<_FigureFrame> createState() => _FigureFrameState();
}

class _FigureFrameState extends State<_FigureFrame> {
  final _overlay = OverlayPortalController();
  final _picture = GlobalKey();
  bool _sharing = false;
  bool _rotated = false;
  double _inlineHeight = 0;

  void _open() {
    _inlineHeight = context.size!.height;
    _overlay.show();
    setState(() {});
  }

  void close() {
    if (!_overlay.isShowing) return;
    FocusManager.instance.primaryFocus?.unfocus();
    _overlay.hide();
    _rotated = false;
    setState(() {});
  }

  Future<void> _share() async {
    if (_sharing) return;
    setState(() => _sharing = true);
    try {
      final photos = FigureHost.of(context)?.images;
      if (photos != null && photos.isNotEmpty) {
        final indices = {
          for (final node in widget.result.allNodes)
            if (node.type == 'image') (node.props['index'] as num).toInt() - 1
        };
        await Future.wait([
          for (final index in indices)
            if (photos.elementAtOrNull(index) case final photo?)
              precacheImage(MemoryImage(photo), context, onError: (_, __) {}),
        ]);
        if (!mounted) return;
      }
      // 只捕获图解本身。分享前展示最终 PNG，当前页、选中项和输入内容均以预览为准。
      await WidgetsBinding.instance.endOfFrame;
      if (!mounted) return;
      final boundary =
          _picture.currentContext!.findRenderObject() as RenderRepaintBoundary;
      final size = boundary.size;
      final ratio = math.min(
          3.0,
          math.min(4096 / size.longestSide,
              math.sqrt(8000000 / (size.width * size.height))));
      if (size.isEmpty || ratio < .5) {
        AppFeedback.warning('图解过长，请先拆成多张图再分享', context: context);
        return;
      }
      final image = await boundary.toImage(pixelRatio: ratio);
      final ByteData? data;
      try {
        data = await image.toByteData(format: ImageByteFormat.png);
      } finally {
        image.dispose();
      }
      if (!mounted || data == null) return;
      final bytes =
          data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
      final preview = MemoryImage(bytes);
      final confirmed = await showAppDialog<bool>(
        context: context,
        builder: (context) => Theme(
            data: agentTheme(context),
            child: AppAlertDialog(
              title: const Text('分享图解'),
              scrollable: true,
              content: SizedBox(
                  width: 340,
                  child: Column(
                      mainAxisSize: MainAxisSize.min,
                      spacing: 12,
                      children: [
                        const Text('只会分享下方图片，请检查个人资料、照片和输入内容。'),
                        Image(image: preview, fit: BoxFit.contain),
                      ])),
              actions: [
                TextButton(
                    onPressed: () => Navigator.pop(context),
                    child: const Text('取消')),
                FilledButton(
                    onPressed: () => Navigator.pop(context, true),
                    child: const Text('继续分享')),
              ],
            )),
      );
      await preview.evict();
      if (!mounted || confirmed != true) return;
      // 自行管理源文件。插件从内存分享时会另存一份无法按会话回收的临时文件。
      final root = await getTemporaryDirectory();
      if (!mounted) return;
      final dir = await root.createTemp('agent-figure-');
      try {
        final file = await File('${dir.path}/figure.png').writeAsBytes(bytes);
        if (!mounted) return;
        await Share.shareXFiles(
          [XFile(file.path, mimeType: 'image/png')],
          sharePositionOrigin: sharePosition(context),
        );
      } finally {
        await dir.delete(recursive: true);
      }
    } catch (_) {
      if (mounted) AppFeedback.error('无法分享图解，请稍后重试', context: context);
    } finally {
      if (mounted) setState(() => _sharing = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final full = _overlay.isShowing;
    final tokens = AppThemeTokens.of(context);
    final picture = RepaintBoundary(
      key: _picture,
      child: ColoredBox(
        color: tokens.background,
        child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 6),
            child: TickerMode(
                enabled: !_sharing,
                // 滑块读数已在图中。系统浮标在图解移入全屏时会先于锚点绘制。
                child: SliderTheme(
                    data: SliderTheme.of(context)
                        .copyWith(showValueIndicator: ShowValueIndicator.never),
                    child: IgnorePointer(
                        ignoring: _sharing, child: widget.child)))),
      ),
    );
    const shareIcon = Icon(Icons.ios_share_rounded, size: 20);
    final onShare = _sharing ? null : _share;
    return PopScope(
      canPop: !full,
      onPopInvokedWithResult: (popped, _) {
        if (!popped) close();
      },
      child: OverlayPortal(
        controller: _overlay,
        overlayChildBuilder: (context) => Positioned.fill(
          child: BlockSemantics(
            // 全屏浮层铺满窗口，原页面 SafeArea 已经消费过系统栏边距。
            child: MediaQuery.fromView(
                view: View.of(context),
                child: Theme(
                    data: agentTheme(context),
                    child: Scaffold(
                      appBar: AgentToolbar(
                        title: '图解',
                        leading: GlassCapsuleButton(
                            tooltip: '退出全屏',
                            icon: const Icon(Icons.close_rounded, size: 22),
                            onPressed: close),
                        trailing:
                            Row(mainAxisSize: MainAxisSize.min, children: [
                          GlassCapsuleButton(
                            tooltip: _rotated ? '竖着看' : '横着看',
                            onPressed: () =>
                                setState(() => _rotated = !_rotated),
                            icon: const Icon(Icons.screen_rotation_outlined,
                                size: 20),
                          ),
                          GlassCapsuleButton(
                              tooltip: '分享图解',
                              icon: shareIcon,
                              onPressed: onShare),
                        ]),
                      ),
                      body: SafeArea(
                          child: RotatedBox(
                              quarterTurns: _rotated ? 1 : 0,
                              child: SingleChildScrollView(
                                primary: false,
                                padding:
                                    const EdgeInsets.fromLTRB(16, 10, 16, 24),
                                child: picture,
                              ))),
                    ))),
          ),
        ),
        child: full
            ? SizedBox(height: _inlineHeight)
            : Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                picture,
                IconTheme.merge(
                  data: IconThemeData(color: _secondary(context)),
                  child:
                      Row(mainAxisAlignment: MainAxisAlignment.end, children: [
                    IconButton(
                        tooltip: '全屏查看图解',
                        onPressed: _open,
                        icon: const Icon(Icons.fullscreen_rounded)),
                    IconButton(
                        tooltip: '分享图解', icon: shareIcon, onPressed: onShare),
                  ]),
                ),
              ]),
      ),
    );
  }
}
