part of 'figure_view.dart';

Widget _photo(BuildContext context, FigureNode n) {
  final index = (n.props['index'] as num).toInt();
  final bytes = FigureHost.of(context)?.images.elementAtOrNull(index - 1);
  final alt = n.str('alt');
  Widget message(String text) => Center(
      child: Padding(
          padding: const EdgeInsets.all(8),
          child: Text(text,
              textAlign: TextAlign.center,
              maxLines: 3,
              overflow: TextOverflow.ellipsis)));
  return Column(mainAxisSize: MainAxisSize.min, spacing: 6, children: [
    ClipRRect(
      borderRadius: BorderRadius.circular(14),
      child: AspectRatio(
        aspectRatio: n.number('ratio', 1.6).clamp(.5, 3),
        child: ColoredBox(
          color: AppThemeTokens.of(context).surfaceMuted,
          child: bytes == null
              ? message('本轮没有第 $index 张照片')
              : Image.memory(bytes,
                  fit: BoxFit.contain,
                  semanticLabel: '照片 $index',
                  errorBuilder: (_, __, ___) => message('照片无法显示'),
                  frameBuilder: (_, image, frame, __) =>
                      frame == null ? message('正在加载照片') : image),
        ),
      ),
    ),
    if (alt.isNotEmpty) Text(alt, style: _fieldLabel(context))
  ]);
}

Widget _carousel(FigureNode n, List<Widget> children) => LayoutBuilder(
      builder: (context, box) {
        if (children.isEmpty) return const SizedBox.shrink();
        final gap = n.number('gap', 10).clamp(0.0, 40.0);
        final room = box.maxWidth.isFinite ? box.maxWidth : 320.0;
        // 默认露出下一张的边，提示可以横向滑动。
        final width = n
                .dim('itemWidth', room)
                ?.clamp(math.min(80.0, room), room)
                .toDouble() ??
            (children.length == 1 ? room : room * .74);
        return SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          // 先按固定宽度排出最高一项，再把卡片撑到同高，图片保留自己的比例。
          child: Table(
            defaultColumnWidth: FixedColumnWidth(width + gap),
            columnWidths: {children.length - 1: FixedColumnWidth(width)},
            children: [
              TableRow(
                children: [
                  for (final (i, child) in children.indexed)
                    TableCell(
                      key: child.key,
                      verticalAlignment: n.children[i].type == 'card'
                          ? TableCellVerticalAlignment.intrinsicHeight
                          : TableCellVerticalAlignment.top,
                      child: Padding(
                        padding: EdgeInsets.only(
                          right: i == children.length - 1 ? 0 : gap,
                        ),
                        child: child,
                      ),
                    ),
                ],
              ),
            ],
          ),
        );
      },
    );

TextStyle _fieldLabel(BuildContext context) => TextStyle(
      fontSize: 13,
      height: 1.4,
      color: _secondary(context),
    );

class _FigureInput extends StatefulWidget {
  const _FigureInput(this.node, this.change);
  final FigureNode node;
  final ValueChanged<Object?> change;
  @override
  State<_FigureInput> createState() => _FigureInputState();
}

class _FigureInputState extends State<_FigureInput> {
  late String _committed = _shown(widget.node);
  late final _text = TextEditingController(text: _committed)
    ..addListener(_edit);
  bool get _numeric => widget.node.str('type') == 'number';

  // 首次点击预填数字即可替换。之后点按应能移动光标，组字时也不改选区。
  bool _initialNumber = true;

  void _selectInitialNumber() {
    if (!_initialNumber || !_text.value.composing.isCollapsed) return;
    _initialNumber = false;
    _text.selection =
        TextSelection(baseOffset: 0, extentOffset: _text.text.length);
  }

  // 组字时不要让表达式改写拼音。提交时可能只清除了 composing，
  // 文本没有变化，TextField.onChanged 收不到这一次通知。
  void _edit() {
    if (!_text.value.composing.isCollapsed || _committed == _text.text) return;
    _initialNumber = false;
    _committed = _text.text;
    widget.change(_parse(_committed));
  }

  static String _shown(FigureNode n) {
    final v = n.props['value'];
    return v is num
        ? _short(v)
        : v is String
            ? v
            : '';
  }

  Object? _parse(String raw) {
    if (!_numeric) return raw;
    final v = num.tryParse(raw.trim());
    return v != null && v.isFinite ? v : null;
  }

  @override
  void didUpdateWidget(_FigureInput old) {
    super.didUpdateWidget(old);
    // 正在键入的内容（如 “3.”）与状态等值时不回写，避免打断输入。
    if (_text.value.composing.isCollapsed &&
        !_sameValue(_parse(_text.text), widget.node.props['value']) &&
        !_sameValue(old.node.props['value'], widget.node.props['value'])) {
      _committed = _shown(widget.node);
      _text.text = _committed;
    }
  }

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final n = widget.node, tokens = AppThemeTokens.of(context);
    final label = n.str('label');
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      spacing: 5,
      children: [
        if (label.isNotEmpty) Text(label, style: _fieldLabel(context)),
        TextField(
          controller: _text,
          // 数值输入时给后续参数和联动读数留出键盘上方的空间。
          scrollPadding: _numeric
              ? EdgeInsets.fromLTRB(
                  20,
                  22 + MediaQuery.textScalerOf(context).scale(20),
                  20,
                  96 + 6 * MediaQuery.textScalerOf(context).scale(15),
                )
              : const EdgeInsets.all(20),
          onTap: _numeric && n.events.containsKey('onChange')
              ? _selectInitialNumber
              : null,
          maxLength: 200,
          maxLengthEnforcement:
              MaxLengthEnforcement.truncateAfterCompositionEnds,
          readOnly: !n.events.containsKey('onChange'),
          enableSuggestions: false,
          autocorrect: false,
          keyboardType: _numeric
              ? const TextInputType.numberWithOptions(
                  decimal: true,
                  signed: true,
                )
              : TextInputType.text,
          onTapOutside: (_) => FocusManager.instance.primaryFocus?.unfocus(),
          style: const TextStyle(fontSize: 15.5),
          decoration: InputDecoration(
            isDense: true,
            counterText: '',
            hintText: n.str('placeholder', _numeric ? '输入数字' : '输入内容'),
            hintStyle: TextStyle(color: _secondary(context)),
            suffix: n.str('unit').isEmpty
                ? null
                : ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 88),
                    child: Text(
                      n.str('unit'),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: _fieldLabel(context),
                    ),
                  ),
            filled: true,
            fillColor: tokens.surfaceMuted,
            contentPadding: const EdgeInsets.symmetric(
              horizontal: 13,
              vertical: 11,
            ),
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(12),
              borderSide: BorderSide.none,
            ),
          ),
        ),
      ],
    );
  }
}

class _FigureDate extends StatelessWidget {
  const _FigureDate(this.node, this.change);
  final FigureNode node;
  final ValueChanged<Object?>? change;

  @override
  Widget build(BuildContext context) {
    final min = figureDate(node.props['min']) ?? DateTime.utc(2000);
    final max = figureDate(node.props['max']) ?? DateTime.utc(2100, 12, 31);
    final value = figureDate(node.props['value']);
    final initial = value ?? DateTime.now();
    return OutlinedButton.icon(
      icon: const Icon(Icons.calendar_today_outlined, size: 18),
      onPressed: change == null
          ? null
          : () async {
              final selected = await showDatePicker(
                context: context,
                firstDate: min,
                lastDate: max,
                initialDate: initial.isBefore(min)
                    ? min
                    : initial.isAfter(max)
                        ? max
                        : initial,
              );
              if (context.mounted && selected != null) {
                change!(selected.toIso8601String().substring(0, 10));
              }
            },
      label: Text([
        if (node.str('label').isNotEmpty) node.str('label'),
        value == null ? '选择日期' : node.str('value')
      ].join('  ')),
    );
  }
}

class _FigureTimer extends StatefulWidget {
  const _FigureTimer(this.label, this.seconds);
  final String label;
  final int seconds;
  @override
  State<_FigureTimer> createState() => _FigureTimerState();
}

class _FigureTimerState extends State<_FigureTimer> {
  Timer? timer;
  late int left = widget.seconds;

  void _stop() {
    timer?.cancel();
    timer = null;
  }

  void _toggle() {
    if (timer != null) return _stop();
    if (left == 0) left = widget.seconds;
    final start = left;
    // 使用实际经过的周期数，切到后台错过的 tick 仍会扣除。
    timer = Timer.periodic(const Duration(seconds: 1), (t) {
      setState(() {
        left = math.max(0, start - t.tick);
        if (left == 0) _stop();
      });
    });
  }

  void _reset() {
    _stop();
    left = widget.seconds;
  }

  @override
  void didUpdateWidget(_FigureTimer oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.seconds != widget.seconds) _reset();
  }

  @override
  void dispose() {
    _stop();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    String two(int n) => n.toString().padLeft(2, '0');
    final text = [
      if (left >= 3600) two(left ~/ 3600),
      two(left ~/ 60 % 60),
      two(left % 60)
    ].join(':');
    final running = timer != null;
    final action = running
        ? '暂停'
        : left == 0
            ? '重新开始'
            : left == widget.seconds
                ? '开始'
                : '继续';
    return Column(mainAxisSize: MainAxisSize.min, spacing: 6, children: [
      if (widget.label.isNotEmpty)
        Text(widget.label, style: _fieldLabel(context)),
      FittedBox(
          fit: BoxFit.scaleDown,
          child: Text(text,
              semanticsLabel: left == 0 ? '倒计时结束' : '剩余 $text',
              style: const TextStyle(
                  fontSize: 30,
                  fontWeight: FontWeight.w600,
                  fontFeatures: [FontFeature.tabularFigures()]))),
      Wrap(alignment: WrapAlignment.center, spacing: 8, children: [
        FilledButton.icon(
            onPressed: () => setState(_toggle),
            icon:
                Icon(running ? Icons.pause_rounded : Icons.play_arrow_rounded),
            label: Text(action)),
        IconButton(
            tooltip: '重置计时器',
            onPressed: () => setState(_reset),
            icon: const Icon(Icons.replay_rounded)),
      ]),
    ]);
  }
}
