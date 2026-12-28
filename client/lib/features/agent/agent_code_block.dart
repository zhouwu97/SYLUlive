import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_markdown/flutter_markdown.dart';
import 'package:highlight/highlight.dart' as hl;
import 'package:markdown/markdown.dart' as md;

import '../../theme/app_theme_tokens.dart';
import '../../utils/app_feedback.dart';
import 'agent_icon.dart';

/// 只接管 Markdown 的 pre，行内代码沿用正文样式。
class AgentCodeBuilder extends MarkdownElementBuilder {
  // flutter_markdown 需要非空子节点才能结束当前行内上下文。
  @override
  Widget visitText(md.Text text, TextStyle? preferredStyle) =>
      const SizedBox.shrink();

  @override
  Widget visitElementAfterWithContext(BuildContext context, md.Element element,
      TextStyle? preferredStyle, TextStyle? parentStyle) {
    final code = element.children!.single as md.Element;
    final language = code.attributes['class']?.replaceFirst('language-', '');
    // Markdown 会在代码末尾补一个换行，保留用户代码本身的空行和缩进。
    final source = code.textContent.replaceFirst(RegExp(r'\n$'), '');
    return AgentCodeBlock(source, language: language ?? '');
  }
}

String _languageName(String language) => switch (language.toLowerCase()) {
      '' => '代码',
      'py' || 'python' || 'python3' => 'Python',
      'c++' || 'cpp' || 'cxx' => 'C++',
      'c' => 'C',
      'csharp' || 'cs' || 'c#' => 'C#',
      'js' || 'javascript' => 'JavaScript',
      'ts' || 'typescript' => 'TypeScript',
      'dart' => 'Dart',
      'java' => 'Java',
      'go' || 'golang' => 'Go',
      'rs' || 'rust' => 'Rust',
      'bash' => 'Bash',
      'sh' || 'shell' => 'Shell',
      'kotlin' || 'kt' => 'Kotlin',
      'swift' => 'Swift',
      'json' => 'JSON',
      'css' => 'CSS',
      'html' => 'HTML',
      'yaml' || 'yml' => 'YAML',
      'sql' => 'SQL',
      'xml' => 'XML',
      'php' => 'PHP',
      'rb' || 'ruby' => 'Ruby',
      'r' => 'R',
      'md' || 'markdown' => 'Markdown',
      'powershell' => 'PowerShell',
      'lua' => 'Lua',
      'scala' => 'Scala',
      'matlab' => 'MATLAB',
      _ => language
    };

class AgentCodeBlock extends StatefulWidget {
  const AgentCodeBlock(this.source, {super.key, required this.language});
  final String source, language;

  @override
  State<AgentCodeBlock> createState() => _AgentCodeBlockState();
}

class _AgentCodeBlockState extends State<AgentCodeBlock> {
  late List<hl.Node> nodes = _parse();
  List<hl.Node> _parse() {
    final language = switch (widget.language.toLowerCase()) {
      '' => 'plaintext',
      'c++' || 'cxx' => 'cpp',
      'c#' => 'csharp',
      'python3' => 'python',
      final id => id
    };
    return hl.highlight.parse(widget.source, language: language).nodes!;
  }

  @override
  void didUpdateWidget(AgentCodeBlock oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.source != widget.source ||
        oldWidget.language != widget.language) {
      nodes = _parse();
    }
  }

  @override
  Widget build(BuildContext context) {
    final source = widget.source;
    final t = AppThemeTokens.of(context);
    final dark = Theme.of(context).brightness == Brightness.dark;
    final muted = dark ? const Color(0xffb0b3bd) : const Color(0xff5e6470);
    final colors = <String, Color>{
      'keyword': dark ? const Color(0xffd8b5ff) : const Color(0xff7138a5),
      'string': dark ? const Color(0xff8cd7ac) : const Color(0xff076644),
      'number': dark ? const Color(0xffffbc85) : const Color(0xff9a4308),
      'title': dark ? const Color(0xff92caff) : const Color(0xff1458a4),
      'comment': muted,
    };
    TextSpan highlight(hl.Node node) {
      final color = colors[switch (node.className) {
        'built_in' || 'type' || 'attr' || 'name' => 'title',
        'literal' || 'variable' => 'number',
        'meta' || 'selector-tag' => 'keyword',
        _ => node.className,
      }];
      return TextSpan(
          text: node.value,
          style: color == null ? null : TextStyle(color: color),
          children: node.children?.map(highlight).toList());
    }

    final style = TextStyle(
        fontFamily: 'monospace',
        fontSize: 13.5,
        height: 1.65,
        color: t.textPrimary);
    final strut = StrutStyle.fromTextStyle(style, forceStrutHeight: true);
    final lines = source.split('\n').length;
    return DecoratedBox(
        decoration: BoxDecoration(
            color: t.surfaceMuted, borderRadius: BorderRadius.circular(14)),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Padding(
              padding: const EdgeInsets.only(left: 14, right: 2),
              child: Row(children: [
                Expanded(
                    child: Text(_languageName(widget.language),
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                            color: t.textPrimary))),
                IconButton(
                    tooltip: '复制代码',
                    icon: AgentIcon(AgentIcons.copy,
                        size: 17, color: t.textPrimary),
                    onPressed: () async {
                      await Clipboard.setData(ClipboardData(text: source));
                      if (context.mounted) {
                        AppFeedback.success('已复制代码', context: context);
                      }
                    })
              ])),
          Divider(height: 1, thickness: .6, color: t.divider),
          Padding(
              padding: const EdgeInsets.fromLTRB(12, 11, 0, 13),
              child:
                  Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                SelectionContainer.disabled(
                    child: Text([for (var i = 1; i <= lines; i++) i].join('\n'),
                        textAlign: TextAlign.end,
                        style: style.copyWith(color: muted),
                        strutStyle: strut)),
                const SizedBox(width: 14),
                Expanded(
                    child: SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        padding: const EdgeInsets.only(right: 14),
                        child: Text.rich(
                            TextSpan(children: nodes.map(highlight).toList()),
                            style: style,
                            strutStyle: strut,
                            softWrap: false)))
              ]))
        ]));
  }
}
