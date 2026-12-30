part of 'agent_attachment.dart';

/// 取消返回 null，只用文字返回空列表。等页面和预览都关闭后再释放原文档。
Future<List<int>?> selectAgentPdfPages(BuildContext context,
    PdfDocument document, String name, List<String> pages, int limit) async {
  final route = MaterialPageRoute<List<int>>(
      builder: (context) => Theme(
          data: agentTheme(context),
          child: _PdfPicker(document, name, pages, limit)));
  final result = await Navigator.of(context).push(route);
  await route.completed;
  return result;
}

class _PdfPicker extends StatefulWidget {
  const _PdfPicker(this.document, this.name, this.text, this.limit);
  final PdfDocument document;
  final String name;
  final List<String> text;
  final int limit;

  @override
  State<_PdfPicker> createState() => _PdfPickerState();
}

class _PdfPickerState extends State<_PdfPicker> {
  final scroll = ScrollController();
  final number = TextEditingController();
  final selected = <int>{};
  late final all = List.generate(widget.text.length, (i) => i + 1);
  late final sparse =
      all.where((i) => widget.text[i - 1].trim().length < 40).toList();
  late final readable = widget.text.any((s) => s.trim().isNotEmpty);
  bool filtered = false;
  int? target;
  String? error;

  @override
  void dispose() {
    number.dispose();
    scroll.dispose();
    super.dispose();
  }

  bool enabled(int page) =>
      selected.contains(page) || selected.length < widget.limit;
  void filter(bool value) {
    FocusScope.of(context).unfocus();
    scroll.jumpTo(0);
    setState(() {
      filtered = value;
      target = null;
      error = null;
    });
  }

  void toggle(int page) {
    FocusScope.of(context).unfocus();
    setState(() {
      if (!selected.remove(page)) selected.add(page);
      target = null;
    });
  }

  void jump(int columns, double extent) {
    final page = int.tryParse(number.text.trim());
    if (page == null || page < 1 || page > all.length) {
      setState(() => error = '请输入 1 到 ${all.length} 的页码');
      return;
    }
    FocusScope.of(context).unfocus();
    setState(() {
      filtered = false;
      target = page;
      error = null;
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !scroll.hasClients) return;
      final offset = (page - 1) ~/ columns * (extent + 12);
      scroll
          .jumpTo(offset.clamp(0, scroll.position.maxScrollExtent).toDouble());
    });
  }

  Widget pageView(int page, {bool thumbnail = false}) => PdfPageView(
      key: ValueKey(page),
      document: widget.document,
      pageNumber: page,
      maximumDpi: thumbnail ? 96 : 300,
      decorationBuilder: (_, __, ___, image) => Center(
          child: image == null
              ? Icon(Icons.hourglass_empty_rounded,
                  semanticLabel: '正在加载第 $page 页')
              : ColoredBox(color: Colors.white, child: image)));

  Future<void> preview(int page) async {
    FocusScope.of(context).unfocus();
    final change = await showAppDialog<bool>(
        context: context,
        builder: (ctx) => Dialog.fullscreen(
                child: Scaffold(
              appBar: AppBar(
                leading: const CloseButton(),
                title: Text('第 $page 页'),
              ),
              body: SafeArea(
                  child: Column(children: [
                Expanded(
                    child: InteractiveViewer(
                        minScale: 1,
                        maxScale: 5,
                        child: SizedBox.expand(child: pageView(page)))),
                Padding(
                    padding: const EdgeInsets.all(16),
                    child: FilledButton(
                        style: agentButton(ctx),
                        onPressed: enabled(page)
                            ? () => Navigator.pop(ctx, true)
                            : null,
                        child: Text(selected.contains(page)
                            ? '取消选择此页'
                            : enabled(page)
                                ? '选中此页'
                                : '已选满'))),
              ])),
            )));
    if (mounted && change == true) toggle(page);
  }

  Widget tile(int page, AppThemeTokens t) {
    final checked = selected.contains(page);
    final chosen = checked || target == page;
    return Material(
        color: t.surfaceMuted,
        shape: RoundedRectangleBorder(
            side: BorderSide(
                color: chosen ? t.primaryFill : t.divider,
                width: chosen ? 2 : 1),
            borderRadius: BorderRadius.circular(14)),
        clipBehavior: Clip.antiAlias,
        child: Column(children: [
          Expanded(
              child: Stack(fit: StackFit.expand, children: [
            Padding(
                padding: const EdgeInsets.fromLTRB(8, 8, 8, 0),
                child: pageView(page, thumbnail: true)),
            Positioned(
                top: 7,
                right: 7,
                child: DecoratedBox(
                    decoration:
                        BoxDecoration(color: t.card, shape: BoxShape.circle),
                    child: Icon(
                        checked
                            ? Icons.check_circle_rounded
                            : Icons.circle_outlined,
                        color: enabled(page) ? t.primaryFill : t.textDisabled,
                        size: 25))),
            Semantics(
                checked: checked,
                enabled: enabled(page),
                label: '选择第 $page 页',
                child: GestureDetector(
                    key: ValueKey('pdf-page-$page'),
                    behavior: HitTestBehavior.opaque,
                    onTap: enabled(page) ? () => toggle(page) : null)),
          ])),
          Row(children: [
            const SizedBox(width: 10),
            Expanded(
                child: Text('第 $page 页',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                        color: t.textPrimary,
                        fontWeight:
                            chosen ? FontWeight.w700 : FontWeight.w500))),
            IconButton(
                tooltip: '预览第 $page 页',
                icon: const Icon(Icons.zoom_in_rounded),
                onPressed: () => preview(page))
          ])
        ]));
  }

  @override
  Widget build(BuildContext context) {
    final t = AppThemeTokens.of(context);
    final shown = filtered ? sparse : all;
    final picked = selected.toList()..sort();
    final keyboard = MediaQuery.viewInsetsOf(context).bottom > 0;
    return Scaffold(
      appBar: AppBar(
          leading: const CloseButton(),
          title: const Text('选择 PDF 页图',
              maxLines: 1, overflow: TextOverflow.ellipsis)),
      body: SafeArea(child: LayoutBuilder(builder: (context, box) {
        final scaler = MediaQuery.textScalerOf(context);
        final compact = box.maxHeight < 260 + scaler.scale(145);
        final narrow = box.maxWidth < 140 + scaler.scale(180);
        final columns = (box.maxWidth / scaler.scale(154)).floor().clamp(1, 5);
        final extent =
            ((box.maxWidth - 32) / columns * 1.15).clamp(180.0, 278.0);
        return Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
            child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (!compact) ...[
                    Text('${widget.name} · ${all.length} 页',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                            fontWeight: FontWeight.w600, color: t.textPrimary)),
                    const SizedBox(height: 6),
                    Text(
                        widget.limit == 0
                            ? '已选满 3 张照片，本次只能使用 PDF 文字。'
                            : readable
                                ? '可读正文照常提供。文字较少的页可勾选补图，未选页图不会发送。'
                                : '未读到文字，请勾选需要的页图。未选页面不会发送。',
                        style: TextStyle(
                            fontSize: 14,
                            height: 1.45,
                            color: t.textSecondary)),
                  ] else if (!keyboard && box.maxHeight > 350)
                    Text(
                        widget.limit == 0
                            ? '图片已满，仅用文字'
                            : readable
                                ? '含正文和所选页图'
                                : '仅含所选页图',
                        style: TextStyle(fontSize: 14, color: t.textSecondary)),
                  const SizedBox(height: 10),
                  Row(children: [
                    Expanded(
                        child: TextField(
                            controller: number,
                            keyboardType: TextInputType.number,
                            textInputAction: TextInputAction.go,
                            decoration: InputDecoration(
                                isDense: true,
                                hintText: '页码 1–${all.length}',
                                border: const OutlineInputBorder()),
                            onSubmitted: (_) => jump(columns, extent))),
                    TextButton(
                        onPressed: () => jump(columns, extent),
                        child: const Text('跳转')),
                    if (sparse.isNotEmpty && sparse.length < all.length)
                      if (narrow)
                        IconButton(
                            tooltip: '少字页 ${sparse.length}',
                            icon: const Icon(Icons.filter_alt_outlined),
                            selectedIcon: const Icon(Icons.filter_alt_rounded),
                            isSelected: filtered,
                            onPressed: () => filter(!filtered))
                      else
                        FilterChip(
                            label: Text('少字页 ${sparse.length}'),
                            selected: filtered,
                            onSelected: filter),
                  ]),
                  if (error != null)
                    Text(error!, style: TextStyle(color: t.error)),
                  const SizedBox(height: 8),
                  Expanded(
                      child: GridView.builder(
                          controller: scroll,
                          keyboardDismissBehavior:
                              ScrollViewKeyboardDismissBehavior.onDrag,
                          gridDelegate:
                              SliverGridDelegateWithFixedCrossAxisCount(
                                  crossAxisCount: columns,
                                  mainAxisExtent: extent,
                                  mainAxisSpacing: 12,
                                  crossAxisSpacing: 12),
                          itemCount: shown.length,
                          itemBuilder: (_, i) => tile(shown[i], t))),
                  if (!compact)
                    Padding(
                        padding: const EdgeInsets.symmetric(vertical: 8),
                        child: Text(
                            '已选 ${selected.length}/${widget.limit}${picked.isEmpty ? "" : " · 第 ${picked.join("、")} 页"}',
                            style: TextStyle(
                                fontSize: 14, color: t.textSecondary))),
                  if (!compact || !keyboard)
                    AgentActionPair(
                        TextButton(
                            onPressed: () => Navigator.pop(
                                context, readable ? <int>[] : null),
                            child: Text(readable ? '只用文字' : '取消')),
                        FilledButton(
                            style: agentButton(context),
                            onPressed: picked.isEmpty
                                ? null
                                : () => Navigator.pop(context, picked),
                            child: Text('加入 ${picked.length} 张页图',
                                textAlign: TextAlign.center)),
                        labelChars: 6)
                ]));
      })),
    );
  }
}
