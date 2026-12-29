import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_markdown/flutter_markdown.dart';
import 'package:flutter_math_fork/flutter_math.dart';
import 'package:markdown/markdown.dart' as md;

import '../../theme/app_theme_tokens.dart';
import 'agent_code_block.dart';
import 'agent_surface.dart' show agentSymbolFonts;
import 'figure/blocks.dart';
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
    final formula = SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Math.tex(safe,
            settings: const TexParserSettings(maxExpand: 128),
            mathStyle: display ? MathStyle.display : MathStyle.text,
            textStyle: style,
            // WidgetSpan 已跟随正文缩放。
            textScaleFactor: display ? null : 1,
            onErrorFallback: (_) => Text(expression, style: style)));
    if (display) {
      return Padding(
          padding: const EdgeInsets.symmetric(vertical: 8),
          child: Center(child: formula));
    }
    return Text.rich(TextSpan(children: [
      WidgetSpan(alignment: PlaceholderAlignment.middle, child: formula)
    ]));
  }
}

class AgentAnswer extends StatefulWidget {
  const AgentAnswer(this.text,
      {super.key,
      required this.streaming,
      this.images = const [],
      this.onAsk,
      this.onStudy});
  final String text;
  final bool streaming;
  final List<Uint8List> images;
  final ValueChanged<String>? onAsk;
  final void Function(String, StudyIntent)? onStudy;

  @override
  State<AgentAnswer> createState() => _AgentAnswerState();
}

class _AgentAnswerState extends State<AgentAnswer> {
  // 已经换行的闭合围栏才固定下来。流式追加只扫描剩余尾段。
  final _fixed = <Widget>[];
  int _start = 0;

  @override
  void didUpdateWidget(AgentAnswer oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!widget.text.startsWith(oldWidget.text)) {
      _fixed.clear();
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
        onAsk: widget.streaming ? null : widget.onAsk,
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

class _Markdown extends MarkdownBody {
  const _Markdown(
      {required super.data,
      super.styleSheet,
      super.inlineSyntaxes,
      super.builders,
      super.sizedImageBuilder});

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
                            defaultColumnWidth: MaxColumnWidth(
                                const FixedColumnWidth(72),
                                MinColumnWidth(
                                    FixedColumnWidth(box.maxWidth * .8),
                                    const IntrinsicColumnWidth())),
                            children: child.children,
                          )),
                    ))
          else
            child,
      ]);
}
