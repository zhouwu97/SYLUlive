import 'dart:convert';

import 'package:agent_core/agent_core.dart';
import 'package:html/parser.dart' as html;

import 'figure/blocks.dart';
import 'figure/language.dart';

const figureDataGuide = '''
需要新读数时先查对应资料，仅改图且有可用模板时复用上次变量，不重复查询。figure_ref 是当前查询结果的变量名，禁止自行声明或猜测 data_ 开头的变量。以下仅示范语法，不据此选择工具或照抄变量名。若二课实际返回 figure_ref 为 data_1_get_erke，表格可用 <table columns={["类别","已修","缺口"]} rows={data_1_get_erke.categories.map(c=>[c.name,c.earned,c.gap])}/>。查询为空、失败或无此变量时只给文字说明。不得假设旧状态仍是实时结果。
追问改图可沿用历史最后一张图中的原变量，输出完整 figure。只改一处时可用 figure-patch 围栏，内容为 {"find":"原文中唯一片段","replace":"替换后的片段"}。不修改真实数据。
仅当用户要求网页展示时可用 web 围栏输出静态 HTML 文档，支持标题、段落、列表和简单表格。客户端只提取可读内容，无脚本、表单、链接跳转或联网。
''';

const _visual = {
  'trace',
  'figure',
  'figure-patch',
  'figure_patch',
  'guga',
  'guga-patch',
  'guga-card',
  'web',
  'html',
  'svg',
  'chart',
  'figure-data',
};
final _rawPage = RegExp(
    r'<!doctype\s+html\b[^>]*>|<(html|svg|script|iframe)\b[^>]*>[\s\S]*?(?:</\1\s*>|$)',
    caseSensitive: false);
final _binding =
    RegExp(r'^\{@const (data_\d+_(\w+))=([^\r\n]+)\}\r?\n', multiLine: true);
final _declaration = RegExp(r'\{@(?:const|state)\s+data_');
final _partialMarker = RegExp(r'(^|\n) {0,3}(?:`{1,}|~{1,})[a-zA-Z_-]*$');
const noVisualAnswer = '可视化已关闭。请让助手用文字或 Markdown 表格重新说明。';

/// 处理异常协议时不触碰普通代码块，未完成的图解和附带的推理也不进入下一包。
String plainAgentReply(String text, {bool streaming = false}) {
  final out = StringBuffer();
  var offset = 0;
  void prose(int end) {
    var part = text.substring(offset, end).replaceAll(_rawPage, '');
    if (streaming && end == text.length) {
      part = part
          .replaceFirst(_partialMarker, '')
          .replaceFirst(RegExp(r'<[^>]*$'), '');
    }
    out.write(part.replaceAll(
        RegExp(r'^\s*\{@(?:const|state)\s+data_.*$', multiLine: true), ''));
  }

  for (final f in answerFences(text)) {
    prose(f.start);
    if (!_visual.contains(f.language.toLowerCase()) &&
        !(streaming && !f.closed && !text.substring(f.start).contains('\n'))) {
      out.write(text.substring(f.start, f.end));
    }
    offset = f.end;
  }
  prose(text.length);
  return out.toString().trim();
}

String _literal(Object? data) => jsonEncode(data)
    .replaceAll('`', r'\u0060')
    .replaceAll('<', r'\u003c')
    .replaceAll('>', r'\u003e')
    .replaceAll('\u2028', r'\u2028')
    .replaceAll('\u2029', r'\u2029');

/// 静态网页映射到原生图解，无浏览器上下文，也不会请求页面引用的资源。
String _page(String input) {
  if (input.length > 32000) return '';
  final page = html.parse(input);
  for (final node in page.querySelectorAll(
      'script,style,iframe,object,embed,form,template,svg,canvas,[hidden]')) {
    node.remove();
  }
  final body = page.body;
  if (body == null) return '';
  final out = StringBuffer();
  for (final node
      in body.querySelectorAll('h1,h2,h3,h4,p,li,blockquote,table').take(80)) {
    if (node.localName == 'table') {
      final rows = [
        for (final row in node.querySelectorAll('tr').take(51))
          [
            for (final cell in row.querySelectorAll('th,td').take(8))
              cell.text.trim()
          ]
      ];
      if (rows.length > 1 &&
          rows.first.isNotEmpty &&
          rows.every((r) => r.length == rows.first.length)) {
        out.write(
            '<table columns={${_literal(rows.first)}} rows={${_literal(rows.skip(1).toList())}}/>');
      }
    } else {
      final kind = node.localName!.startsWith('h') ? 'title' : 'text';
      final text = node.text.trim();
      if (text.isNotEmpty) {
        out.write(
            '<$kind>{${_literal(node.localName == 'li' ? '• $text' : text)}}</$kind>');
      }
    }
    if (out.length > 48000) return '';
  }
  return out.isEmpty ? '' : '<card title="静态网页">$out</card>';
}

// 设备数据随时间变化。图表和查询历史使用相同的设备来源集合。
const agentDeviceHistorySources = {
  'get_laundry_status',
  'get_water_status',
  'get_dryer_status',
};
const expiredAgentFigure = '〔本轮数据图未保留，需要时请重新查询〕';

// 宿主的绑定声明包含整次工具返回值，远多于图上可见的字段。
// 二课和设备与查询历史遵循相同边界。混合、截断或错位的受限声明整图省略。
({String source, List<RegExpMatch> bindings})? _historyTemplate(String body) {
  final bindings = _binding.allMatches(body).toList();
  var offset = 0;
  for (final m in bindings) {
    if (m.start != offset ||
        m[2] == 'get_erke' ||
        agentDeviceHistorySources.contains(m[2])) {
      return null;
    }
    offset = m.end;
  }
  final source = body.substring(offset);
  if (_declaration.hasMatch(source)) return null;
  return (source: source, bindings: bindings);
}

String archivedAgentAnswer(String text, {Map<int, int>? retainedOffsets}) =>
    replaceFigures(
        text,
        (block) => _historyTemplate(block.body) == null
            ? expiredAgentFigure
            : text.substring(block.start, block.end),
        retainedOffsets: retainedOffsets);

class AgentFigures {
  AgentFigures(this.enabled);
  final bool enabled;
  final _values = <String, String>{};
  final _prior = <String, String>{};
  String? _original;
  bool originalInWindow = false;
  var _index = 0;

  /// 先在本地剥离声明，再交给窗口选择。没有进入本次请求的旧图不能成为改图来源。
  String history(String text, AnswerFence block, Set<String> readable) {
    final template = _historyTemplate(block.body);
    if (template == null) return expiredAgentFigure;
    final matches = template.bindings;
    if (matches.any((m) => !readable.contains(m[2]))) return '〔历史数据已省略〕';
    final source = template.source;
    if (RegExp(r'<\s*image\b', caseSensitive: false).hasMatch(source)) {
      return '〔原图引用了当轮照片，需重新选择照片并生成新图〕';
    }
    final raw = text.substring(block.start, block.end);
    if (!enabled) {
      if (matches.isNotEmpty) return '〔历史数据已省略〕';
      return String.fromCharCodes(copyAgentAnswer(raw).runes.take(1400));
    }
    _original = source;
    for (final m in matches) {
      _prior[m[1]!] = m[3]!;
    }
    return matches.isEmpty ? raw : '```figure\n$source\n```';
  }

  /// 只登记宿主实际读到的数据。文件仅传三行预览，完整选区留在本地。
  String observe(String tool, String result) {
    if (!enabled || tool == 'read_file' || tool == 'search_file') return result;
    final data = jsonDecode(result);
    if (data is Map &&
        (data.containsKey('error') || data.containsKey('status'))) {
      return result;
    }
    final row = data is Data ? data : <String, dynamic>{'rows': data};
    final literal = _literal(row);
    String? ref;
    if (literal.length <= 24000) {
      do {
        ref = 'data_${++_index}_$tool';
      } while (_prior.containsKey(ref));
      try {
        FigureParser().parse('{@const $ref=$literal}');
        _values[ref] = literal;
      } on FigureLangException {
        ref = null;
      }
    }
    if (tool == 'file_table') {
      if (ref == null) return toolError('所选数据太大，请缩小列数或 limit');
      row['rows'] = (row['rows'] as List).take(3).toList();
    }
    return ref == null ? result : jsonEncode({...row, 'figure_ref': ref});
  }

  String? _patch(String body) {
    final source = _original;
    if (!originalInWindow || source == null) return null;
    try {
      if (jsonDecode(body)
          case {'find': String find, 'replace': String replace}) {
        if (find.isNotEmpty &&
            source.contains(find) &&
            source.indexOf(find) == source.lastIndexOf(find)) {
          return source.replaceFirst(find, replace);
        }
      }
    } on FormatException {
      return null;
    }
    return null;
  }

  // 仅处理协议中的练习，普通代码和其他图解沿用原路径。
  bool _brokenQuiz(AnswerFence block, {bool replacement = false}) {
    if (!block.closed) return true;
    try {
      final tree = FigureParser().parse(block.body).evaluate();
      return !tree.hasVisibleNodes ||
          replacement &&
              (tree.state.isNotEmpty ||
                  tree.nodes.length != 1 ||
                  tree.nodes.single.type != 'quiz');
    } on FigureLangException {
      return true;
    }
  }

  Future<String> repairQuizzes(
      String text, Future<String?> Function(List<String>) retry) async {
    if (!enabled || !text.contains('<quiz')) return text;
    final broken = [
      for (final block in answerFences(text))
        if ((block.figure || block.language.toLowerCase() == 'guga') &&
            block.body.contains('<quiz') &&
            _brokenQuiz(block))
          block,
    ];
    if (broken.isEmpty) return text;
    // 一条回复共用一次重出机会，修复结果不覆盖原文或其他已生成的图。
    final reply = await retry([for (final block in broken) block.body]);
    final fixed = answerFences(reply ?? '').toList();
    final output = StringBuffer();
    var start = 0;
    for (final (i, old) in broken.indexed) {
      output.write(text.substring(start, old.start));
      if (fixed.length == broken.length &&
          fixed[i].figure &&
          !_brokenQuiz(fixed[i], replacement: true)) {
        output.write(reply!.substring(fixed[i].start, fixed[i].end));
      } else {
        output.write('这组练习暂时无法显示。');
      }
      start = old.end;
    }
    return (output..write(text.substring(start))).toString();
  }

  String present(String text, {bool streaming = false}) {
    if (!enabled) {
      final visible = plainAgentReply(text, streaming: streaming);
      return !streaming && visible.isEmpty && text.isNotEmpty
          ? noVisualAnswer
          : visible;
    }
    if (!text.contains('```') && !text.contains('~~~')) return text;
    final out = StringBuffer();
    var offset = 0, remaining = 48000;
    for (final f in answerFences(text)) {
      final kind = f.language.toLowerCase();
      if (!_visual.contains(kind)) continue;
      out.write(text.substring(offset, f.start));
      offset = f.end;
      if (f.trace) {
        out.write(f.closed
            ? text.substring(f.start, f.end)
            : streaming
                ? '```trace\n'
                : traceError);
        continue;
      }
      final partial =
          !f.closed && streaming && (kind == 'figure' || kind == 'guga');
      if (streaming &&
          f.closed &&
          (f.figure || kind == 'guga') &&
          f.body.contains('<quiz') &&
          _brokenQuiz(f)) {
        out.write('正在整理练习…');
        continue;
      }
      if (!f.closed && !partial) {
        out.write(streaming ? '```figure\n' : figureError);
        continue;
      }
      final source = switch (kind) {
        'figure' || 'guga' => f.body,
        'figure-patch' || 'figure_patch' || 'guga-patch' => _patch(f.body),
        'web' || 'html' => _page(f.body),
        _ => null,
      };
      if (source == null ||
          source.isEmpty ||
          source.contains(RegExp(r'^ {0,3}`{3,}', multiLine: true))) {
        out.write(partial ? '```figure\n' : figureError);
        continue;
      }
      var head = '';
      if (source.contains('data_')) {
        final declarations = <String>{};
        final names =
            FigureParser().unresolvedNames(source, declarations: declarations);
        if (declarations.any((k) => k.startsWith('data_')) ||
            _declaration.hasMatch(source)) {
          out.write(figureError);
          continue;
        }
        for (final name in names.where((n) => n.startsWith('data_'))) {
          final value =
              _values[name] ?? (originalInWindow ? _prior[name] : null);
          if (value == null || value.length > remaining) {
            head = '';
            break;
          }
          head += '{@const $name=$value}\n';
          remaining -= value.length;
        }
      }
      out.write('```figure\n$head$source');
      if (!partial) out.write('\n```');
    }
    return (out..write(text.substring(offset))).toString();
  }
}
