import 'dart:convert';

import 'package:crypto/crypto.dart' show sha256;

import 'language.dart';
import '../lesson.dart';
import '../trace_lesson.dart';

const figureError = '这张图解暂时无法显示';
const traceError = TraceLesson.invalidMessage;
const traceSummaryPrefix = '〔互动推演 · ';
const traceArchiveMarkers = [
  traceSummaryPrefix,
  traceError,
  TraceLesson.precisionMessage,
];

String studyNodeContent(FigureNode node) => jsonEncode(node.type == 'plan'
    ? node.props['tasks']
    : [
        if (node.props['mode'] case final mode?) mode,
        for (final q in node.props['items'] as List<LessonQuestion>)
          [q.question, q.answers, q.correct, q.explanation]
      ]);

String studyNodeKey(String position, String type, String content) =>
    '$position:$type:${sha256.convert(utf8.encode(content))}';

// 旧记录存的是压缩前的位置。只在旧档首次打开且前文已变成摘要时检查静态题组。
// 图解被省略、允许交互换题或有同题时，无法唯一还原原来的对应关系。
Map<String, int> legacyStudyOffsets(String text, int start) {
  final matches = <String, int>{};
  for (final block in answerFences(text)) {
    if (block.start < start ||
        !block.figure ||
        !block.closed ||
        !block.body.contains('<quiz') && !block.body.contains('<plan')) {
      continue;
    }
    try {
      final tree = FigureParser().parse(block.body).evaluate();
      if (tree.state.isNotEmpty) return const {};
      for (final node in tree.allNodes) {
        if (node.type != 'quiz' && node.type != 'plan') continue;
        final suffix =
            studyNodeKey('/${node.path}', node.type, studyNodeContent(node));
        matches[suffix] = matches.containsKey(suffix) ? -1 : block.start;
      }
    } on FigureLangException {
      return const {};
    }
  }
  return matches;
}

class AnswerFence {
  const AnswerFence(
      this.start, this.end, this.language, this.body, this.closed);
  final int start, end;
  final String language, body;
  final bool closed;
  bool get figure => language.toLowerCase() == 'figure';
  bool get trace => language.toLowerCase() == 'trace';
}

// 先消费整段代码，再找下一对围栏。较短的标记、异种标记和行内公式都留在原块中。
final _marker = RegExp(r'^ {0,3}(`{3,}|~{3,})([^\r\n]*)\r?$', multiLine: true);

Iterable<AnswerFence> answerFences(String text, [int offset = 0]) sync* {
  final markers = _marker.allMatches(text, offset).iterator;
  while (markers.moveNext()) {
    final open = markers.current;
    final mark = open[1]!;
    final info = open[2]!.trim();
    if (mark.startsWith('`') && info.contains('`')) continue;
    final lang = info.split(RegExp(r'\s')).first;
    RegExpMatch? close;
    while (markers.moveNext()) {
      final line = markers.current;
      if (line[1]!.startsWith(mark) && line[2]!.trim().isEmpty) {
        close = line;
        break;
      }
    }
    final start = text.indexOf('\n', open.end);
    var body = start < 0 ? '' : text.substring(start + 1, close?.start);
    if (close == null) {
      body = body.replaceFirst(
          RegExp('(^|\\n) {0,3}${mark[0]}{1,${mark.length - 1}}\\s*\$'), '');
    }
    yield AnswerFence(open.start, close?.end ?? text.length, lang,
        body.replaceFirst(RegExp(r'\r?\n$'), ''), close != null);
  }
}

/// 推演的完整状态只供本轮操作。复制、检索、历史和上下文都使用同一摘要。
String summarizeTraces(String text) => replaceFigures(text, null);

String replaceFigures(String text, String Function(AnswerFence)? replace,
    {Map<int, int>? retainedOffsets}) {
  final buf = StringBuffer();
  var start = 0;
  for (final fence in answerFences(text)) {
    if (!fence.trace && !(fence.figure && replace != null)) continue;
    buf.write(text.substring(start, fence.start));
    if (fence.trace) {
      final result = fence.closed ? TraceLesson.read(fence.body) : null;
      final lesson = result?.lesson;
      buf.write(lesson == null
          ? result?.error ?? traceError
          : '$traceSummaryPrefix${lesson.title} · ${lesson.cases.length} 组输入，步骤与作答未保留〕');
    } else {
      final content = replace!(fence);
      if (retainedOffsets != null &&
          fence.closed &&
          content == text.substring(fence.start, fence.end)) {
        retainedOffsets[fence.start] = buf.length;
      }
      buf.write(content);
    }
    start = fence.end;
  }
  return start == 0 ? text : (buf..write(text.substring(start))).toString();
}

String copyAgentAnswer(String text,
        {bool singleStudy = false,
        bool numberQuestions = false,
        int? activeQuestion}) =>
    replaceFigures(text, (block) {
      if (!block.closed) return figureError;
      try {
        final tree = FigureParser().parse(block.body).evaluate();
        // 混排或交互换题时，围栏位置无法唯一定位当前题组。只沿用用户确认的提问。
        if (singleStudy &&
            (tree.state.isNotEmpty ||
                tree.nodes.length != 1 ||
                !const {'quiz', 'plan'}.contains(tree.nodes.single.type))) {
          return '〔学习内容已省略〕';
        }
        final lines = <String>[];
        void add(Object? value) {
          if (value is String || value is num) {
            lines.add('$value');
          }
        }

        // 仅已验证的行列会以列表呈现。标题等文字属性收到整条工具记录时不可展开。
        void cells(Object? values) {
          if (values is List) {
            lines.add(values
                .map((v) => v is List ? v.join(' ') : v ?? '—')
                .join(' · '));
          }
        }

        for (final node in tree.allNodes) {
          final p = node.props;
          if (node.type == 'lab') {
            add(const {
              'power': '功放效率',
              'am': '调幅',
              'fm': '调频与调相',
              'lc': 'LC 谐振'
            }[p['kind']]);
          }
          if (node.type == 'plan') {
            for (final task in p['tasks'] as List) {
              add('□ $task');
            }
          }
          if (node.type == 'quiz') {
            final items = p['items'] as List<LessonQuestion>;
            for (final (i, q) in items.indexed) {
              if (!numberQuestions) {
                add(q.question);
                cells(q.answers);
                continue;
              }
              add('第 ${i + 1} 题${activeQuestion == i ? "（当前题）" : ""}：${jsonEncode(q.question)}');
              for (final (j, option) in q.answers.indexed) {
                add('${String.fromCharCode(65 + j)}. ${jsonEncode(option)}');
              }
            }
          }
          if (p['chart'] case final FigureChartData chart) {
            if (chart.title.isNotEmpty) add(chart.title);
            cells([chart.axisLabel, for (final s in chart.series) s.label]);
            for (final (i, label) in chart.labels.indexed) {
              cells([
                label,
                for (final s in chart.series)
                  s.values[i] == null ? '—' : '${s.values[i]}${chart.unit}'
              ]);
            }
            continue;
          }
          if (node.type == 'image') add(p['alt']);
          if (node.type == 'timer') {
            add('${p["minutes"] ?? 0} 分 ${p["seconds"] ?? 0} 秒');
          }
          if (node.type == 'plane') {
            for (final point in (p['points'] as Map).entries) {
              add('${point.key} (${(point.value as List).join(", ")})');
            }
          }
          for (final field in [
            'title',
            'subtitle',
            'caption',
            'tag',
            'label',
            'text',
            'tex',
            'source',
            'center',
            'centerLabel'
          ]) {
            add(p[field]);
          }
          if (node.text.isNotEmpty) add(node.text);
          if (node.type != 'segmented' &&
              (p['value'] is String || p['value'] is num)) {
            final unit = p['unit'];
            add('${p["value"]}${unit is String ? unit : ""}');
          }
          for (final key in [
            'columns',
            'values',
            'nodes',
            'actors',
            'labels'
          ]) {
            cells(p[key]);
          }
          if (p['rows'] case final List rows) rows.forEach(cells);
          if (p['options'] case final List options) {
            cells([
              for (final option in options)
                option is Map ? option['label'] : option
            ]);
          }
          if (p['curves'] case final List curves) {
            for (final curve in curves) {
              add(curve['label']);
            }
            if (p['marks'] case final List marks) {
              for (final mark in marks) {
                if (mark.length > 2) add(mark[2]);
              }
            }
          }
          if (p['messages'] case final List messages) {
            for (final m in messages) {
              add('${(p["actors"] as List)[(m[0] as num).toInt()]} → ${(p["actors"] as List)[(m[1] as num).toInt()]}  ${m[2]}');
              if (m.length == 5) add(m[4]);
            }
          }
          if (p['series'] case final List series) {
            for (final item in series) {
              add(item['label']);
              if (p.containsKey('labels')) {
                cells(item['values']);
              } else {
                add(item['value']);
              }
            }
          }
        }
        return lines.isEmpty ? '〔图解〕' : lines.join('\n');
      } on FigureLangException {
        return figureError;
      }
    });
