import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderFittedBox;
import 'package:flutter_markdown/flutter_markdown.dart';
import 'package:flutter_math_fork/flutter_math.dart';
import 'package:markdown/markdown.dart' as md;

import '../../theme/app_theme_tokens.dart';
import 'agent_code_block.dart';
import 'agent_surface.dart' show agentSymbolFonts;
import 'figure/blocks.dart';
import 'answer_math.dart';
import 'figure/figure_view.dart';
import 'lesson.dart';
import 'trace_lesson.dart';
import 'trace_view.dart';

// 单美元符号紧贴公式，金额之间的文字不配对，行内公式不跨代码。
const _tex = r'\$\$[\s\S]+?\$\$|\\\[[\s\S]+?\\\]|\\\([^\n`]+?\\\)|'
    r'(?<!\$)\$(?![\s$]|\d[\d,.]*\s*[，、。\u4e00-\u9fff]|\d[\d.]*,\$)'
    r'(?:\\.|[^\\$\n`])+(?<!\s)\$(?!\d)';

// 先跳过代码和转义，再处理公式。多行模式下 (?![\s\S]) 只匹配整段回答末尾。
final _literal = RegExp(
    [
      r'^(?:    |\t)[^\n]*',
      r'(`+)(?!`)[^\n]*?(?<!`)\1(?!`)',
      r'(?<open>`+)[^`\n]*(?![\s\S])',
      r'\\\$|\\\\',
      _tex,
      r'(?<pending>(?:\$\$|\\\[)[\s\S]*|(?:\\\(|\$(?![\d\s$]))[^`$\n]*(?![\s\S]))',
    ].join('|'),
    multiLine: true);
final _strong = RegExp(r'\*\*([^*\n]+)\*\*');
final _marks = RegExp(r'\\.|\*{1,3}|_{1,2}|~~');

/// 只修饰展示副本。代码内的星号和原始模型历史保持不变。
String prepareAgentAnswer(String source, {required bool streaming}) {
  if (!source.contains('```') && !source.contains('~~~')) {
    return _prepareProse(source, streaming);
  }
  var start = 0;
  final out = StringBuffer();
  for (final block in answerFences(source)) {
    out.write(_prepareProse(source.substring(start, block.start), false));
    out.write(source.substring(block.start, block.end));
    start = block.end;
  }
  out.write(_prepareProse(source.substring(start), streaming));
  return out.toString();
}

String _prepareProse(String source, bool streaming) {
  final out = StringBuffer();
  var offset = 0;
  void prose(String text, bool tail) {
    if (tail && streaming) text = _closeTail(text);
    out.write(text.replaceAllMapped(_strong, (match) {
      final body = match[1]!.trim();
      if (body.isEmpty) return match[0]!;
      // 中文标点紧邻汉字时，为 CommonMark 强调分隔符补一个细空格。
      const punctuation = '，。！？：；、“”《》「」【】（）…—';
      final left = match.start > 0 &&
          punctuation.contains(body[0]) &&
          text[match.start - 1].trim().isNotEmpty;
      final right = match.end < text.length &&
          punctuation.contains(body[body.length - 1]) &&
          text[match.end].trim().isNotEmpty;
      return '${left ? '\u200a' : ''}**$body**${right ? '\u200a' : ''}';
    }));
  }

  if (streaming) {
    // 围栏分批到达时，不把前一两个符号短暂画作代码或正文。
    source = source.replaceFirst(RegExp(r'(^|\n)[ \t]*(?:`{1,2}|~{1,2})$'), '');
  }
  for (final match in _literal.allMatches(source)) {
    prose(source.substring(offset, match.start), false);
    final raw = match[0]!;
    final ticks = match.namedGroup('open');
    if (streaming && match.namedGroup('pending') != null) {
      out.write('…');
    } else if (streaming && ticks != null) {
      out.write(raw == ticks ? '' : '$raw$ticks');
    } else {
      out.write(raw);
    }
    offset = match.end;
  }
  prose(source.substring(offset), true);
  return out.toString();
}

String _closeTail(String text) {
  final start = text.lastIndexOf('\n') + 1;
  final visibleEnd = text.trimRight().length;
  final open = <String>[];
  for (final m in _marks.allMatches(text, start)) {
    final mark = m[0]!;
    if (mark.startsWith('\\')) continue;
    if (open.lastOrNull == mark) {
      open.removeLast();
    } else if (m.end >= visibleEnd) {
      text = text.substring(0, m.start);
    } else if ((mark == '**' || text[m.end].trim().isNotEmpty) &&
        !(mark.startsWith('_') &&
            m.start > 0 &&
            RegExp(r'\w').hasMatch(text[m.start - 1]))) {
      open.add(mark);
    }
  }
  return open.isEmpty ? text : text.trimRight() + open.reversed.join();
}

// 保留 GFM 的块顺序。表格分列先于行内公式和代码解析，直接分列会吞掉后面的单元格。
final _answerMarkdown = md.ExtensionSet(
  [
    for (final syntax in md.ExtensionSet.gitHubFlavored.blockSyntaxes)
      syntax is md.TableSyntax ? const _AnswerTableSyntax() : syntax,
  ],
  md.ExtensionSet.gitHubFlavored.inlineSyntaxes,
);

class _AnswerTableSyntax extends md.TableSyntax {
  const _AnswerTableSyntax();

  md.Line _protect(md.Line line) {
    final text = line.content;
    if (!text.contains('|')) return line;
    final out = StringBuffer();
    var from = 0;
    for (final match in _literal.allMatches(text)) {
      if (match.namedGroup('pending') != null ||
          match.namedGroup('open') != null ||
          match[0]!.startsWith('    ') ||
          match[0]!.startsWith('\t')) {
        continue;
      }
      for (var i = match.start; i < match.end; i++) {
        if (text[i] == r'\') {
          i++;
        } else if (text[i] == '|') {
          out.write(text.substring(from, i));
          out.write(r'\');
          from = i;
        }
      }
    }
    if (from == 0) return line;
    out.write(text.substring(from));
    return md.Line(out.toString(), tabRemaining: line.tabRemaining);
  }

  @override
  md.Node? parse(md.BlockParser parser) {
    final rows = [_protect(parser.current), parser.next!];
    parser.advance();
    parser.advance();
    while (!md.BlockSyntax.isAtBlockEnd(parser)) {
      rows.add(_protect(parser.current));
      parser.advance();
    }
    final table = super.parse(md.BlockParser(rows, parser.document));
    // 表头与分隔行不匹配时交回原文，继续尝试其他块语法。
    if (table == null) parser.retreatBy(rows.length);
    return table;
  }
}

class _TexSyntax extends md.InlineSyntax {
  _TexSyntax() : super(_tex);

  @override
  bool onMatch(md.InlineParser parser, Match match) {
    parser.addNode(md.Element.text('tex', match[0]!));
    return true;
  }
}

class _TexBuilder extends MarkdownElementBuilder {
  @override
  Widget visitElementAfterWithContext(BuildContext context, md.Element element,
      TextStyle? preferredStyle, TextStyle? parentStyle) {
    final raw = element.textContent;
    final display = raw.startsWith(r'$$') || raw.startsWith(r'\[');
    final n = raw.startsWith(r'$') && !display ? 1 : 2;
    final expression = raw.substring(n, raw.length - n).trim();
    final safe = prepareFigureTex(expression);
    if (safe == null) return Text(expression);
    final style = TextStyle(
        color: AppThemeTokens.of(context).textPrimary,
        fontSize: display ? 18 : parentStyle?.fontSize ?? 16);
    final formula = Math.tex(safe,
        settings: answerMathSettings,
        mathStyle: display ? MathStyle.display : MathStyle.text,
        textStyle: style,
        // WidgetSpan 已跟随正文缩放。
        textScaleFactor: display ? null : 1,
        onErrorFallback: (_) => Text(expression, style: style));
    if (display) {
      return Padding(
          padding: const EdgeInsets.symmetric(vertical: 8),
          child: Center(child: _DisplayFormula(formula)));
    }
    return Text.rich(TextSpan(children: [
      WidgetSpan(
          alignment: PlaceholderAlignment.middle,
          child: Builder(
              builder: (context) =>
                  context.findAncestorWidgetOfExactType<Table>() != null
                      ? _TableFormula(child: formula)
                      : SingleChildScrollView(
                          scrollDirection: Axis.horizontal, child: formula)))
    ]));
  }
}

// 根号等排版包含延迟构建的部件，首次预估可能漏掉整个根式。
// 按自然尺寸排版后，若与预估不符，让表格用实测尺寸重新分列。
class _TableFormula extends SingleChildRenderObjectWidget {
  const _TableFormula({required super.child});

  @override
  _RenderTableFormula createRenderObject(BuildContext context) =>
      _RenderTableFormula();
}

class _RenderTableFormula extends RenderFittedBox {
  _RenderTableFormula() : super(fit: BoxFit.scaleDown);

  Size? measured;
  Size get natural => measured ?? child!.getDryLayout(const BoxConstraints());

  @override
  double computeMinIntrinsicWidth(double height) => natural.width;

  @override
  double computeMaxIntrinsicWidth(double height) => natural.width;

  @override
  Size computeDryLayout(BoxConstraints constraints) =>
      constraints.constrainSizeAndAttemptToPreserveAspectRatio(natural);

  @override
  void performLayout() {
    final estimate = natural;
    super.performLayout();
    measured = child!.size;
    if (measured != estimate) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (attached) markNeedsLayout();
      });
    }
  }
}

class _DisplayFormula extends StatefulWidget {
  const _DisplayFormula(this.formula);
  final Widget formula;

  @override
  State<_DisplayFormula> createState() => _DisplayFormulaState();
}

class _DisplayFormulaState extends State<_DisplayFormula> {
  bool overflow = false;

  @override
  Widget build(BuildContext context) {
    // 单元格需要能预先测量整式，超宽时由外层表格统一横滑。
    if (context.findAncestorWidgetOfExactType<Table>() != null) {
      return _TableFormula(child: widget.formula);
    }
    return LayoutBuilder(
        builder: (context, box) =>
            Column(mainAxisSize: MainAxisSize.min, children: [
              NotificationListener<ScrollMetricsNotification>(
                  onNotification: (event) {
                    final scrollable = event.metrics.maxScrollExtent > 0;
                    if (overflow != scrollable) {
                      setState(() => overflow = scrollable);
                    }
                    return false;
                  },
                  child: SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: _FitFormula(box.maxWidth, child: widget.formula))),
              if (overflow)
                Padding(
                    padding: const EdgeInsets.only(top: 6),
                    child: Text('左右滑动查看完整公式',
                        style: TextStyle(
                            fontSize: 12,
                            color: AppThemeTokens.of(context).textSecondary)))
            ]));
  }
}

/// 按排版后的实际尺寸判断。最多缩小 15%，更长时保留原字号横滑。
class _FitFormula extends SingleChildRenderObjectWidget {
  const _FitFormula(this.width, {required super.child});
  final double width;

  @override
  _RenderFormula createRenderObject(BuildContext context) =>
      _RenderFormula(width);

  @override
  void updateRenderObject(BuildContext context, _RenderFormula renderObject) {
    if (renderObject.width != width) {
      renderObject.width = width;
      renderObject.markNeedsLayout();
    }
  }
}

class _RenderFormula extends RenderFittedBox {
  _RenderFormula(this.width) : super(fit: BoxFit.scaleDown);
  double width;
  Size fitWidth(Size natural) =>
      natural.width > width && natural.width * .85 <= width
          ? Size(width, natural.height * width / natural.width)
          : natural;

  @override
  Size computeDryLayout(BoxConstraints constraints) =>
      fitWidth(super.computeDryLayout(constraints));

  @override
  void performLayout() {
    super.performLayout();
    size = fitWidth(size);
  }
}

class AgentAnswer extends StatefulWidget {
  const AgentAnswer(this.text,
      {super.key,
      required this.streaming,
      this.otherSuggestions = 0,
      this.images = const [],
      this.onAsk,
      this.onFigure,
      this.onStudy});
  final String text;
  final bool streaming;
  final int otherSuggestions;
  final List<Uint8List> images;
  final ValueChanged<String>? onAsk;
  final void Function(String, int)? onFigure;
  final void Function(String, StudyIntent, int)? onStudy;

  @override
  State<AgentAnswer> createState() => _AgentAnswerState();
}

class _AgentAnswerState extends State<AgentAnswer> {
  // 已经换行的闭合围栏才固定下来。流式追加只扫描剩余尾段。
  final _fixed = <Widget>[];
  int _start = 0;
  // 跨围栏共享三个建议位。按图解内的节点路径去重，拖动和重建不重复计数。
  final _suggestions = <(int, String)>[];
  bool _allowSuggestion(int offset, String path) {
    final key = (offset, path);
    final index = _suggestions.indexOf(key);
    final available = 3 - widget.otherSuggestions;
    if (index >= 0) return index < available;
    if (_suggestions.length >= available) return false;
    _suggestions.add(key);
    return true;
  }

  @override
  void didUpdateWidget(AgentAnswer oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!widget.text.startsWith(oldWidget.text)) {
      _fixed.clear();
      _suggestions.clear();
      _start = 0;
    }
  }

  @override
  Widget build(BuildContext context) {
    final text = widget.text;
    var start = _start;
    final tail = <Widget>[];
    void prose(int end, {bool streaming = false}) {
      final raw = text.substring(start, end);
      if (raw.trim().isNotEmpty) tail.add(_Prose(raw, streaming));
    }

    for (final block in answerFences(text, start)) {
      prose(block.start);
      final key = ValueKey(block.start);
      if (block.trace) {
        if (!block.closed) {
          tail.add(Text(widget.streaming ? '正在生成推演步骤…' : traceError));
        } else {
          tail.add(_TraceBlock(key: key, source: block.body));
        }
      } else if (block.figure) {
        tail.add(block.closed || widget.streaming
            ? FigureView(block.body, key: key, preview: !block.closed)
            : const Text(figureError));
      } else if (block.closed ||
          !widget.streaming ||
          text.indexOf('\n', block.start) >= 0) {
        tail.add(
            AgentCodeBlock(block.body, language: block.language, key: key));
      }
      start = block.end;
      if (block.closed && start < text.length) {
        _fixed.addAll(tail);
        tail.clear();
        _start = start;
      }
    }
    prose(text.length, streaming: widget.streaming);
    return FigureHost(
        images: widget.images,
        allowSuggestion: _allowSuggestion,
        otherSuggestions: widget.otherSuggestions,
        onAsk: widget.streaming ? null : widget.onAsk,
        onFigure: widget.streaming ? null : widget.onFigure,
        onStudy: widget.streaming ? null : widget.onStudy,
        child: SelectionArea(
            child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                mainAxisSize: MainAxisSize.min,
                spacing: 14,
                children: [..._fixed, ...tail])));
  }
}

class _TraceBlock extends StatefulWidget {
  const _TraceBlock({super.key, required this.source});
  final String source;

  @override
  State<_TraceBlock> createState() => _TraceBlockState();
}

class _TraceBlockState extends State<_TraceBlock> {
  late TraceRead result = TraceLesson.read(widget.source);

  @override
  void didUpdateWidget(_TraceBlock oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.source != widget.source) {
      result = TraceLesson.read(widget.source);
    }
  }

  @override
  Widget build(BuildContext context) {
    final (:lesson, :error) = result;
    return lesson == null
        ? Text(error ?? traceError)
        : TraceView(lesson: lesson);
  }
}

class _Prose extends StatelessWidget {
  const _Prose(this.text, this.streaming);
  final String text;
  final bool streaming;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final t = AppThemeTokens.of(context);
    final body = theme.textTheme.bodyLarge!.copyWith(
        color: t.textPrimary,
        fontSize: 16,
        height: 26 / 16,
        fontFamilyFallback: agentSymbolFonts);
    return _Markdown(
      data: prepareAgentAnswer(text, streaming: streaming),
      extensionSet: _answerMarkdown,
      inlineSyntaxes: [_TexSyntax()],
      builders: {'pre': AgentCodeBuilder(), 'tex': _TexBuilder()},
      // 模型给出的图片地址不触发网络或本地文件读取。
      sizedImageBuilder: (image) => Text(image.alt ?? '图片'),
      styleSheet: MarkdownStyleSheet.fromTheme(theme).copyWith(
        p: body,
        h1: theme.textTheme.titleLarge?.copyWith(color: t.textPrimary),
        h2: theme.textTheme.titleMedium
            ?.copyWith(color: t.textPrimary, fontWeight: FontWeight.bold),
        h3: body.copyWith(fontWeight: FontWeight.w600),
        strong: const TextStyle(fontWeight: FontWeight.w700),
        code: theme.textTheme.bodyMedium?.copyWith(
            fontFamily: 'packages/flutter_math_fork/KaTeX_Typewriter',
            fontFamilyFallback: agentSymbolFonts,
            color: t.textPrimary,
            backgroundColor: t.surfaceMuted),
        codeblockDecoration: BoxDecoration(
            color: t.surfaceMuted, borderRadius: BorderRadius.circular(14)),
        blockquote: body.copyWith(color: t.textSecondary),
        blockquoteDecoration: BoxDecoration(
            color: t.surfaceMuted,
            border: Border(left: BorderSide(width: 3, color: t.primary))),
        tableHead: theme.textTheme.bodyMedium
            ?.copyWith(fontWeight: FontWeight.bold, color: t.textPrimary),
        tableBody: theme.textTheme.bodyMedium?.copyWith(color: t.textPrimary),
        tableHeadAlign: TextAlign.left,
        tableBorder: TableBorder(
            top: BorderSide(color: t.divider),
            horizontalInside: BorderSide(color: t.divider),
            bottom: BorderSide(color: t.divider)),
        tableCellsPadding: const EdgeInsets.fromLTRB(0, 9, 12, 9),
      ),
    );
  }
}

// 正文按视口换行，公式等不可分开的内容保留最小完整宽度，统一横滑整表。
class _AnswerColumn extends IntrinsicColumnWidth {
  const _AnswerColumn(this.limit);
  final double limit;

  @override
  double maxIntrinsicWidth(Iterable<RenderBox> cells, double containerWidth) {
    var width = 72.0;
    for (final cell in cells) {
      // 数学排版会在运算符两侧加入间距，这些间距不包含在固有宽度中。
      final full = cell.getDryLayout(const BoxConstraints()).width;
      var target = full;
      if (full > limit) {
        final extra =
            math.max(0.0, full - cell.getMaxIntrinsicWidth(double.infinity));
        target =
            math.max(limit, cell.getMinIntrinsicWidth(double.infinity) + extra);
      }
      width = math.max(width, target);
    }
    return width.ceilToDouble();
  }
}

class _Markdown extends MarkdownBody {
  const _Markdown(
      {required super.data,
      super.styleSheet,
      super.extensionSet,
      super.inlineSyntaxes,
      super.builders,
      super.sizedImageBuilder})
      : super(softLineBreak: true);

  @override
  Widget build(BuildContext context, List<Widget>? children) =>
      super.build(context, [
        for (final child in children!)
          if (child is Table)
            LayoutBuilder(
                builder: (_, box) => SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: ConstrainedBox(
                          constraints: BoxConstraints(minWidth: box.maxWidth),
                          child: Table(
                            border: child.border,
                            defaultColumnWidth:
                                _AnswerColumn(box.maxWidth * .8),
                            children: child.children,
                          )),
                    ))
          else
            child,
      ]);
}
