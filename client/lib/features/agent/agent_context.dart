import 'dart:convert';
import 'dart:math' as math;

import 'package:agent_core/agent_core.dart';

import 'agent_store.dart';
import 'agent_attachment.dart';
import 'agent_figures.dart';
import 'agent_turn.dart';
import 'figure/blocks.dart';
import 'lesson.dart';

// 窗口估算用于选取历史和判断 PDF 能否一次附上，不替代服务端计量。
int _tokens(String text) {
  var units = 0;
  for (final rune in text.runes) {
    units += rune < 128 ? 1 : 5;
  }
  return (units + 3) ~/ 4;
}

// 通用字面交集只用于检索已有内容，不推断意图，不影响可用工具。
Set<String> _terms(String query) {
  final terms = <String>{};
  for (final match in RegExp(r'[\u3400-\u9fff]+|[a-z0-9_]+(?:[.-][a-z0-9_]+)*')
      .allMatches(query.toLowerCase())) {
    final word = match[0]!;
    if (word.codeUnitAt(0) < 128) {
      if (word.length > 1) terms.add(word);
    } else {
      for (var i = 0; i + 1 < word.length && terms.length < 64; i++) {
        terms.add(word.substring(i, i + 2));
      }
    }
    if (terms.length >= 64) break;
  }
  return terms;
}

int _score(Set<String> terms, String text) {
  final lower = text.toLowerCase();
  return terms.where(lower.contains).length;
}

/// 只让模型看到本轮相关条目。提示词里的序号与撤销、替换所用的快照一致。
List<AgentMemory> selectAgentMemories(String question, List<AgentMemory> all) {
  final terms = _terms(question);
  final scores = [
    for (final (i, item) in all.indexed)
      (index: i, score: _score(terms, item.text))
  ]..sort((a, b) {
      final cmp = b.score.compareTo(a.score);
      return cmp == 0 ? a.index.compareTo(b.index) : cmp;
    });
  return [
    for (final row in scores.take(6))
      if (row.score > 0) all[row.index]
  ];
}

class _Exchange {
  _Exchange(this.turn, Set<String> terms,
      {required this.questionOnly, required this.teachingOnly})
      : relevance = _score(terms, turn.question);
  final AgentTurn turn;
  final bool questionOnly;
  final bool teachingOnly;
  late final String answer;
  late final quote = <Data>[
    {'role': 'user', 'content': turn.question},
    {'role': 'assistant', 'content': '〔原回答省略〕'},
  ];
  late final rows = questionOnly
      ? quote
      : teachingOnly
          ? teaching(answer)
          : [...turn.history(historyAnswer: answer), ...turn.receipts];
  List<Data> teaching(String text) => [
        quote.first,
        {'role': 'assistant', 'content': text}
      ];
  final int relevance;
  late final int cost = _tokens(jsonEncode(rows));
}

/// 只处理同一会话的已完成轮次。附件、失败工具和可执行操作不回放。
class AgentContext {
  AgentContext({
    required this.turn,
    this.attachmentInput,
    required Iterable<AgentTurn> previous,
    required this.window,
    required bool personalAllowed,
    bool deviceAllowed = false,
    required Set<int> availableMemories,
    required this.prompt,
    this.output,
    this.readable = const {},
    this.recordSource,
    AgentFigures? figures,
  }) : figures = figures ?? AgentFigures(true) {
    final terms = _terms(turn.question);
    final history = previous.toList();
    // 同名附件再次上传后，旧文件的答复与由此推演的后续回答不再充当依据。
    final latest = <String, AgentTurn>{
      for (final old in history)
        if (old.done && old.error == null)
          if (old.fileName case final name?) name: old,
      if (turn.file case final selected?) selected.name: turn,
    };
    final card = turn.inputStudy(history.lastOrNull);
    var replaced = false;
    for (final old in history) {
      // 本机教学及成绩不进入模型上下文。
      if (old.lesson != null) continue;
      if (!old.done || old.error != null) continue;
      if (old.attached || old.lost) {
        final name = old.fileName;
        replaced = name != null &&
            (latest[name] != old || turn.replacedFiles.contains(name));
      }
      final originalOnly = old == attachmentInput;
      final priorTeaching = card?.intent == StudyIntent.follow &&
          history.length >= 2 &&
          identical(old, history.first) &&
          history[1].study?.id == card!.id &&
          history[1].study?.intent == StudyIntent.other &&
          !history[1].attached &&
          !history[1].lost &&
          old.study == null &&
          old.canShareTeaching(turn.recipient) &&
          !turn.attached &&
          !turn.lost &&
          turn.replyTo == null;
      final questionOnly = originalOnly ||
          replaced ||
          card != null && old.study?.id != card.id && !priorTeaching ||
          turn.attached && old.study?.intent == StudyIntent.follow;
      // 按钮文案可能引用旧图中的值，不能把它当作用户独立写下的要求。
      if (questionOnly && (old.quotesCard || old.replyTo != null)) continue;
      // 旧版本没有记录模型看过的记忆和资料，仍可在历史页阅读。
      if (!old.sourcesKnown ||
          old.deviceData && !deviceAllowed ||
          privateAgentInput.hasMatch(old.question) ||
          (!personalAllowed && old.needsConsent(turn.recipient)) ||
          !originalOnly && !availableMemories.containsAll(old.memorySources)) {
        _filtered = true;
        continue;
      }
      _past.add(_Exchange(old, terms,
          questionOnly: questionOnly, teachingOnly: priorTeaching));
      if (turn.attachmentOnly &&
          turn.file?.fullText == true &&
          identical(old, history.last) &&
          old.plainInput &&
          old.recipient == turn.recipient) {
        _pdfInput = _past.last;
      }
    }
    // 先过滤授权，再确定最近一张完整图。预算和工具回放使用同一份精简文本。
    var kept = turn.figureAt != null &&
        (_past.isEmpty || turn.selectedFigure(_past.last.turn) == null);
    var keptQuiz = false;
    var reply = turn;
    for (final pair in _past.reversed) {
      final selected = reply.selectedFigure(pair.turn);
      reply = pair.turn;
      if (pair.questionOnly) continue;
      if (pair.teachingOnly) {
        pair.answer = plainAgentReply(pair.turn.answer);
        continue;
      }
      final text = selected == null
          ? pair.turn.answer
          : archivedAgentAnswer(pair.turn.answer);
      if (pair.turn.summaryOnlyAnswer) {
        // 纯文本图也能复述查询明细。隐去最近的图或题组后不能退回更早的原件。
        kept |= text.contains(expiredAgentFigure) ||
            answerFences(text).any((f) => f.figure);
        keptQuiz |= text.contains('<quiz');
        pair.answer = '';
        continue;
      }
      // 小测只带最近一组题面。自然追问还能沿用同条回复的图，点题时不带图源。
      bool studyBlock(AnswerFence block) =>
          block.body.contains('<quiz') || block.body.contains('<plan');
      final withQuiz = (turn.study != null || selected != null) &&
          answerFences(text).any((block) => block.figure && studyBlock(block));
      final focused = turn.study?.intent == StudyIntent.hint ||
          turn.study?.intent == StudyIntent.explain;
      final keepDiagram = !withQuiz ||
          (this.figures.enabled &&
              !turn.attached &&
              !turn.quotesCard &&
              !keptQuiz);
      final last = kept || !keepDiagram
          ? null
          : answerFences(text)
              .where((f) =>
                  f.figure &&
                  f.closed &&
                  (selected == null || f.start == selected) &&
                  !(withQuiz && studyBlock(f)))
              .lastOrNull;
      // 存档用占位文字替换受限图，重开后不能把改图指令套到它之前的图。
      final expired = text.lastIndexOf(expiredAgentFigure);
      String? original;
      final answer = replaceFigures(text, (block) {
        if (selected != null && block.start != selected) return '〔图解已省略〕';
        if (withQuiz && studyBlock(block)) {
          if (block.body.contains('<quiz') && (focused || keptQuiz)) {
            return '〔随堂题已省略〕';
          }
          if (block.body.contains('data_')) return '〔历史数据已省略〕';
          final content = copyAgentAnswer(
              text.substring(block.start, block.end),
              numberQuestions: true,
              activeQuestion:
                  selected == null && card?.intent == StudyIntent.follow
                      ? history.last.focusedIndex(pair.turn, block.start)
                      : null,
              singleStudy: selected != null);
          return String.fromCharCodes(content.runes.take(2400));
        }
        if (block.start != last?.start ||
            selected == null && block.start < expired) {
          return '〔图解已省略〕';
        }
        _original = pair;
        final source = this.figures.history(text, block, readable);
        if (identical(pair.turn, history.last) &&
            this.figures.enabled &&
            !turn.attached &&
            !turn.lost &&
            !turn.quotesCard &&
            source == text.substring(block.start, block.end)) {
          _resumeDiagram = true;
          if (withQuiz) {
            original = source;
            return '〔图解原件附在本条末尾〕';
          }
        }
        return source;
      });
      // 长回答末尾常有练习。把可编辑原件放在题面之后，不重复占用上下文。
      pair.answer = original != null
          ? '$answer\n\n〔上轮图解原件，供本轮沿用对象、参数和控件〕\n$original'
          : (this.figures.enabled ? answer : plainAgentReply(answer));
      keptQuiz |= withQuiz;
      kept |= selected != null || last != null || expired >= 0 || withQuiz;
    }
  }
  final AgentTurn turn;
  final AgentTurn? attachmentInput;
  final int window;
  int? _pdfWindow;

  // 服务端拒绝整份首包后，分批、末答及后续工具都遵循本轮更低的上限。
  void limitPdfWindow(int? reported) {
    _pdfWindow = math.min(window, reported ?? 32768);
  }

  final AgentFigures figures;
  _Exchange? _original;
  bool _resumeDiagram = false;
  static const _editGuide = '\n上轮有一张可继续调整的图解。若本轮只补充一种画法、函数、图形或展示形式，默认是在修改上轮的图。'
      '沿用图中实际对象、变量、单位、初值和可调范围，用新画法展示它们的关系，保留已有控件。'
      '不要脱离原情境单独介绍画法。用户明确另起问题时按新问题回答。';
  final int? output;
  final Set<String> readable;
  final void Function(String, Object?)? recordSource;
  final String prompt;
  final _past = <_Exchange>[];
  _Exchange? _pdfInput;
  // 分批只需要通过本轮来源检查的上句原话，不复制历史回答、工具结果或记忆。
  String? get pdfQuestion => _pdfInput?.turn.question;
  static int defaultOutput(int window) => math.min(4096, window ~/ 4);
  int get reservedOutput => output ?? defaultOutput(window);
  // 分批页对象先编码进用户消息，再计入整个请求，额外预留一处分隔。
  static const imageTokens = 1600;
  int pdfPageTokens(Data page) => _tokens(jsonEncode(jsonEncode(page))) + 1;
  bool _filtered = false;
  bool includedLimitedHistory = false;

  int remainingTokens(List<Data> current, List<Data> schemas,
      {bool reading = false}) {
    var left = (_pdfWindow ?? window) -
        reservedOutput -
        256 -
        (reading ? 0 : _tokens(prompt)) -
        _tokens(jsonEncode(schemas));
    for (final row in current) {
      if (row['content'] case List parts) {
        for (final part in parts) {
          left -=
              part['type'] == 'image_url' ? imageTokens : _tokens(part['text']);
        }
      } else {
        left -= _tokens(jsonEncode(row));
      }
    }
    return left;
  }

  bool fitsPdf(Data message, List<Data> schemas) =>
      remainingTokens([message], schemas) >=
      (_pdfInput == null ? 0 : _tokens(jsonEncode(_pdfInput!.quote)));

  /// 工具来回调用会挤占历史空间，每次发包前重算，不拆分当前轮或配对的工具消息。
  List<Data> messages(List<Data> current, List<Data> schemas,
      {bool estimateOnly = false}) {
    var left = remainingTokens(current, schemas);
    if (left < 0) {
      if (turn.file?.fullText == true) {
        throw AiEndpointException('全文和查询结果超出本轮容量，${turn.file!.pdfRetryAdvice}');
      }
      throw const AiEndpointException('本次问题和查询结果超出上下文容量，请缩短问题或缩小查询范围');
    }
    final keep = <_Exchange>{};
    final quotes = <_Exchange, ({List<Data> rows, int cost})>{};
    // 先从新到旧为原话预留空间。后续补全回答或回放工具时不能挤掉更正。
    // 整轮保留，不从附件、生成的续讲请求、工具和回答中提取用户要求。
    for (final pair in _past.reversed) {
      final old = pair.turn;
      if (old.attached || old.lost || old.replyTo != null || old.quotesCard) {
        continue;
      }
      final rows = pair.quote;
      final cost = _tokens(jsonEncode(rows));
      if (pair.cost <= cost && pair.cost <= left) {
        keep.add(pair);
        left -= pair.cost;
      } else if (cost <= left) {
        quotes[pair] = (rows: rows, cost: cost);
        left -= cost;
      }
    }

    // 附件不能回放。紧接讲解的手输追问在超窗时保留开头与末尾的题面，
    // 不拆分图解原件、工具消息或其他历史回答。
    void excerpt(_Exchange pair) {
      if (pair.questionOnly ||
          quotes.containsKey(pair) ||
          !turn.fromInput ||
          turn.attached ||
          turn.lost ||
          turn.quotesCard ||
          turn.replyTo != null ||
          !pair.teachingOnly && !identical(pair, _past.last) ||
          !pair.turn.canShareTeaching(turn.recipient)) {
        return;
      }
      final size = math.min(1200, left ~/ 4);
      if (size == 0) return;
      final text = plainAgentReply(pair.answer);
      if (text.isEmpty) return;
      final runes = text.runes.toList();
      final rows = pair.teaching(runes.length <= 2 * size
          ? text
          : '${String.fromCharCodes(runes.take(size))}\n〔中间省略〕\n'
              '${String.fromCharCodes(runes.skip(runes.length - size))}');
      final cost = _tokens(jsonEncode(rows));
      if (cost <= left) {
        quotes[pair] = (rows: rows, cost: cost);
        left -= cost;
      }
    }

    void take(_Exchange pair) {
      if (keep.contains(pair)) return;
      final extra = pair.cost - (quotes[pair]?.cost ?? 0);
      if (extra > left) return excerpt(pair);
      left -= extra;
      quotes.remove(pair);
      keep.add(pair);
    }

    // 最近的问答优先，再保留任务开头和点名的话题，最后从新到旧补足。
    for (final pair in _past.reversed.take(2)) {
      take(pair);
    }
    // 只回放本次仍开放的工具，最近三轮优先。空间不够时整对舍弃。
    final expanded = <_Exchange, List<Data>>{};
    for (final (index, pair) in _past.reversed.take(3).indexed) {
      if (pair.questionOnly || pair.teachingOnly) continue;
      final queries = pair.turn.replayQueries;
      if (queries.isEmpty) continue;
      take(pair);
      if (!keep.contains(pair)) continue;
      final replay = <Data>[];
      var cost = pair.cost;
      for (final query in queries.reversed) {
        if (!readable.contains(query['name'])) continue;
        final rows = [
          ...pair.turn.history(
              historyAnswer: pair.answer,
              replay: [query, ...replay],
              index: index),
          ...pair.turn.receipts
        ];
        final next = _tokens(jsonEncode(rows));
        if (next - cost > left) continue;
        left -= next - cost;
        cost = next;
        replay.insert(0, query);
        expanded[pair] = rows;
        final data = query['data'];
        if (!estimateOnly) {
          recordSource?.call(query['name'],
              data is Map ? data['untrusted_data'] ?? data : data);
        }
      }
    }
    if (_past.isNotEmpty) take(_past.first);
    final matches = _past.reversed.where((p) => p.relevance > 0).toList()
      ..sort((a, b) => b.relevance.compareTo(a.relevance));
    for (final pair in matches) {
      take(pair);
    }
    for (final pair in _past.reversed) {
      take(pair);
    }
    if (!estimateOnly) {
      for (final pair in keep.followedBy(quotes.keys)) {
        // 工具关闭、预算不足或只剩原话时，也不能据此把旧资料当成本轮用户偏好。
        includedLimitedHistory |= pair.turn.summaryOnlyAnswer;
        turn.personal |= pair.turn.needsConsent(turn.recipient);
        turn.deviceData |= pair.turn.deviceData;
        if (pair.turn != attachmentInput) {
          turn.memorySources.addAll(pair.turn.memorySources);
        }
      }
    }
    final originalInWindow = keep.contains(_original);
    if (!estimateOnly) figures.originalInWindow = originalInWindow;
    final editing =
        _resumeDiagram && originalInWindow && left >= _tokens(_editGuide);
    final partial = _filtered || keep.length < _past.length;
    return [
      {
        'role': 'system',
        'content': prompt +
            (editing ? _editGuide : '') +
            (partial ? '\n已按可用空间和权限节选历史，缺少依据时先核对已授权的可用材料，仍不足再请用户补充。' : '') +
            (schemas.isEmpty ? '\n本次仅整理已有结果。未查到或未执行的部分如实说明，不再调用工具。' : '')
      },
      for (final pair in _past)
        if (keep.contains(pair))
          ...(expanded[pair] ?? pair.rows)
        else if (quotes[pair] case final quote?)
          ...quote.rows,
      ...current,
    ];
  }
}
