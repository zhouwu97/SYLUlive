part of 'agent_attachment.dart';

typedef AgentPdfBudget = ({int seconds, int calls, bool custom});

/// 取消返回 null。等页面和预览都关闭后再释放原文档。
Future<AgentPdfChoice?> selectAgentPdfPages(BuildContext context,
    PdfDocument document, String name, List<String> pages, int limit,
    {AgentPdfBudget? budget, int? reservedOutput}) async {
  final route = MaterialPageRoute<AgentPdfChoice>(
      builder: (context) => Theme(
          data: agentTheme(context),
          child: _PdfPicker(
              document, name, pages, limit, budget, reservedOutput)));
  final result = await Navigator.of(context).push(route);
  await route.completed;
  return result;
}

class _PdfPicker extends StatefulWidget {
  const _PdfPicker(this.document, this.name, this.text, this.limit, this.budget,
      this.reservedOutput);
  final AgentPdfBudget? budget;
  final int? reservedOutput;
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

  // 图文较大或上下文较小时还会拆批，另保留一次正式作答。
  int? get minimumRequests {
    final output = widget.reservedOutput;
    final limit = output == null
        ? AgentFile.pdfBatchPages
        : AgentFile.imageBatchLimit(output);
    return limit < 1
        ? null
        : AgentFile.pdfBatches(all.length, perBatch: limit) + 1;
  }

  bool get enough {
    final requests = minimumRequests;
    final calls = widget.budget?.calls;
    return requests != null && (calls == null || calls >= requests);
  }

  String get selectionHint {
    if (!enough) {
      final alternative = widget.limit == 0 ? '手选页图请先返回移除照片。' : '可手选页图。';
      return '当前预算不足以发送整份图文。${readable ? "仍可选文字范围，长文可能分批。" : ""}$alternative';
    }
    if (!readable) {
      return widget.limit == 0
          ? '无可读文字，手选图片已满。可选整份图文，或返回移除照片。'
          : '未读到文字，请勾选需要的页图或选择整份图文。';
    }
    return '${widget.limit == 0 ? "手选图片已满。" : "图表、公式和扫描件建议选整份图文。"}'
        '仅本轮使用，长文可能分批，不发 PDF 原件。';
  }

  Future<void> confirmAll() async {
    FocusScope.of(context).unfocus();
    final budget = widget.budget;
    final requests = minimumRequests;
    final reading =
        readable ? '用逐页笔记和可用正文作答。' : '没有可提取的文字层。回答时使用逐页笔记，核对原图请重新手选页图。';
    final estimate = requests == null
        ? '每批至少 ${AgentFile.outputPerPageImage} 个输出 token，请调大输出上限或手选页图。'
        : '至少 $requests 次请求，费用及额度仍按原规则计算。';
    final advice = enough
        ? '超时后需重新选择。长卷可拆分或手选页图。'
        : requests == null || budget == null
            ? ''
            : '次数不足，请手选页图${budget.calls < 2 ? "" : "或拆分文件"}。';
    final minutes = AgentFile.pdfMinutes(all.length);
    var extend = false;
    final mode = await showAppDialog<AgentPdfMode>(
        context: context,
        builder: (ctx) => AppAlertDialog(
                scrollable: true,
                title: Text('附上全部 ${all.length} 页图文？'),
                content: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                        '仅本轮使用。分批发送${readable ? "文字层和" : ""}全部 ${all.length} 张页图，含未勾选页，不发送 PDF 原件。'
                        '$reading需要支持多图的模型，$estimate'),
                    if (budget != null) ...[
                      const SizedBox(height: 12),
                      Text(
                          '${budget.custom ? "当前" : "内置接口"}限时 ${budget.seconds} 秒，本轮最多 ${budget.calls} 次请求。'
                          '$advice'),
                      if (enough &&
                          budget.custom &&
                          minutes * 60 > budget.seconds)
                        StatefulBuilder(
                            builder: (context, update) => CheckboxListTile(
                                  contentPadding: EdgeInsets.zero,
                                  controlAffinity:
                                      ListTileControlAffinity.leading,
                                  title: Text('仅本次延长至 $minutes 分钟'),
                                  value: extend,
                                  onChanged: (v) =>
                                      update(() => extend = v == true),
                                )),
                    ],
                  ],
                ),
                actions: [
                  TextButton(
                      onPressed: () => Navigator.pop(ctx),
                      child: const Text('返回选页')),
                  FilledButton(
                      onPressed: !enough
                          ? null
                          : () => Navigator.pop(
                              ctx,
                              extend
                                  ? AgentPdfMode.allImagesExtended
                                  : AgentPdfMode.allImages),
                      child: const Text('确认整份图文')),
                ]));
    if (mounted && mode != null) {
      Navigator.pop<AgentPdfChoice>(
          context, (pages: const <int>[], mode: mode));
    }
  }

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
    final wholeFirst = picked.isEmpty && enough;
    final wholeLabel =
        Text('整份图文（全部 ${all.length} 页）', textAlign: TextAlign.center);
    void chooseText() => Navigator.pop(context, (
          pages: picked,
          mode: readable ? AgentPdfMode.fullText : AgentPdfMode.onDemand
        ));
    final pickedLabel = Text(
        readable
            ? picked.isEmpty
                ? '附上全文（仅文字）'
                : '全文＋所选页图'
            : '加入 ${picked.length} 张页图',
        textAlign: TextAlign.center);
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
                    Text(selectionHint,
                        style: TextStyle(
                            fontSize: 14,
                            height: 1.45,
                            color: t.textSecondary)),
                  ] else if (!keyboard && box.maxHeight > 350)
                    Text(readable ? '本轮文字层可补页图，长文分批' : '本轮仅含页图',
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
                            '手选页图 ${selected.length}/${widget.limit}${picked.isEmpty ? "" : " · 第 ${picked.join("、")} 页"}',
                            style: TextStyle(
                                fontSize: 14, color: t.textSecondary))),
                  if (!compact || !keyboard) ...[
                    if (!wholeFirst)
                      TextButton(onPressed: confirmAll, child: wholeLabel),
                    if (readable || picked.isNotEmpty)
                      AgentActionPair(
                          TextButton(
                              onPressed: () => Navigator.pop(
                                  context,
                                  readable
                                      ? (
                                          pages: picked,
                                          mode: AgentPdfMode.onDemand
                                        )
                                      : null),
                              child: Text(readable ? '按需读取' : '取消')),
                          wholeFirst
                              ? TextButton(
                                  onPressed: chooseText, child: pickedLabel)
                              : FilledButton(
                                  style: agentButton(context).copyWith(
                                      padding: narrow
                                          ? const WidgetStatePropertyAll(
                                              EdgeInsets.symmetric(
                                                  horizontal: 4, vertical: 10))
                                          : null),
                                  onPressed: chooseText,
                                  child: pickedLabel),
                          labelChars: readable && picked.isEmpty ? 9 : 6),
                    if (wholeFirst)
                      SizedBox(
                          width: double.infinity,
                          child: FilledButton(
                              style: agentButton(context),
                              onPressed: confirmAll,
                              child: wholeLabel))
                  ]
                ]));
      })),
    );
  }
}
