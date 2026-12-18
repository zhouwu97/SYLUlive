import 'package:flutter/material.dart';
import 'package:flutter_markdown/flutter_markdown.dart';

import '../../theme/app_theme_tokens.dart';

final _code = RegExp(
    r'^\s*(```|~~~)[^\n]*\n[\s\S]*?(?:^\s*\1\s*$|$(?![\s\S]))|`[^`\n]*`',
    multiLine: true);
final _strong = RegExp(r'\*\*([^*\n]+)\*\*');
final _marks = RegExp(r'\\.|`+|\*{1,3}|_{1,2}|~~');

/// 只修饰展示副本。代码内的星号和原始模型历史保持不变。
String prepareAgentAnswer(String source, {required bool streaming}) {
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

  for (final match in _code.allMatches(source)) {
    prose(source.substring(offset, match.start), false);
    out.write(match[0]);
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
    } else if (mark.startsWith('`')) {
      return m.end == text.length ? text.substring(0, m.start) : '$text$mark';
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

class AgentAnswer extends StatelessWidget {
  const AgentAnswer(this.text, {super.key, required this.streaming});
  final String text;
  final bool streaming;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final t = AppThemeTokens.of(context);
    final body = theme.textTheme.bodyLarge!
        .copyWith(color: t.textPrimary, fontSize: 15, height: 25 / 15);
    return _Markdown(
      data: prepareAgentAnswer(text, streaming: streaming),
      selectable: !streaming,
      // 模型给出的图片地址不触发网络或本地文件读取。
      sizedImageBuilder: (image) => Text(image.alt ?? '图片'),
      styleSheet: MarkdownStyleSheet.fromTheme(theme).copyWith(
        p: body,
        h1: theme.textTheme.titleLarge?.copyWith(color: t.textPrimary),
        h2: theme.textTheme.titleMedium
            ?.copyWith(color: t.textPrimary, fontWeight: FontWeight.bold),
        h3: body.copyWith(fontWeight: FontWeight.w600),
        strong: const TextStyle(
            fontSize: 16.5, height: 27 / 16.5, fontWeight: FontWeight.bold),
        code: theme.textTheme.bodyMedium?.copyWith(
            fontFamily: 'monospace',
            color: t.textPrimary,
            backgroundColor: t.surfaceMuted),
        codeblockDecoration: BoxDecoration(
            color: t.surfaceMuted, borderRadius: BorderRadius.circular(8)),
        blockquote: body.copyWith(color: t.textSecondary),
        blockquoteDecoration: BoxDecoration(
            color: t.surfaceMuted,
            border: Border(left: BorderSide(width: 3, color: t.primary))),
        tableHead: theme.textTheme.bodyMedium
            ?.copyWith(fontWeight: FontWeight.bold, color: t.textPrimary),
        tableBody: theme.textTheme.bodyMedium?.copyWith(color: t.textPrimary),
        tableHeadAlign: TextAlign.left,
        tableBorder: TableBorder(
            horizontalInside: BorderSide(color: t.divider),
            bottom: BorderSide(color: t.divider)),
        tableCellsPadding:
            const EdgeInsets.symmetric(horizontal: 8, vertical: 7),
      ),
    );
  }
}

class _Markdown extends MarkdownBody {
  const _Markdown(
      {required super.data,
      super.styleSheet,
      super.selectable,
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
