import 'dart:convert';
import 'dart:math' as math;

import 'package:agent_core/agent_core.dart';

import 'agent_store.dart';
import 'agent_attachment.dart';
import 'agent_figures.dart';
import 'agent_turn.dart';
import 'figure/blocks.dart';
import 'lesson.dart';

// 窗口估算只用于选取历史，不替代服务端计量。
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
  _Exchange(this.turn, Set<String> terms)
      : relevance = _score(terms, turn.question);
  final AgentTurn turn;
  late final String answer;
  late final rows = [...turn.history(historyAnswer: answer), ...turn.receipts];
  final int relevance;
  late final int cost = _tokens(jsonEncode(rows));
}

/// 只处理同一会话的已完成轮次。附件、失败工具和可执行操作不回放。
class AgentContext {
  AgentContext({
    required this.turn,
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
    for (final old in previous) {
      // 本机教学及成绩不进入模型上下文。
      if (old.lesson != null) continue;
      if (!old.done || old.error != null) continue;
      // 旧版本没有记录模型看过的记忆和资料，仍可在历史页阅读。
      if (!old.sourcesKnown ||
          old.deviceData && !deviceAllowed ||
          privateAgentInput.hasMatch(old.question) ||
          (!personalAllowed && old.needsConsent(turn.recipient)) ||
          !availableMemories.containsAll(old.memorySources)) {
        _filtered = true;
        continue;
      }
      _past.add(_Exchange(old, terms));
    }
    // 先过滤授权，再确定最近一张完整图。预算和工具回放使用同一份精简文本。
    var kept = false;
    var keptQuiz = false;
    for (final pair in _past.reversed) {
      final text = pair.turn.answer;
      if (pair.turn.summaryOnlyAnswer) {
        // 纯文本图也能复述查询明细。隐去最近的图或题组后不能退回更早的原件。
        kept |= text.contains(expiredAgentFigure) ||
            answerFences(text).any((f) => f.figure);
        keptQuiz |= text.contains('<quiz');
        pair.answer = '';
        continue;
      }
      // 点题时已有明确题干。自然追问只保留最近一组题面，不回放答案下标或解析。
      if (turn.study != null && text.contains('<quiz')) {
        final focused = turn.study?.intent == StudyIntent.hint ||
            turn.study?.intent == StudyIntent.explain;
        pair.answer = replaceFigures(text, (block) {
          if (block.body.contains('<quiz') && (focused || keptQuiz)) {
            return '〔随堂题已省略〕';
          }
          if (block.body.contains('<quiz') || block.body.contains('<plan')) {
            if (block.body.contains('data_')) return '〔历史数据已省略〕';
            final content =
                copyAgentAnswer(text.substring(block.start, block.end));
            return String.fromCharCodes(content.runes.take(2400));
          }
          return '〔图解已省略〕';
        });
        keptQuiz = true;
        continue;
      }
      final last = kept
          ? null
          : answerFences(text).where((f) => f.figure && f.closed).lastOrNull;
      // 存档用占位文字替换受限图，重开后不能把改图指令套到它之前的图。
      final expired = text.lastIndexOf(expiredAgentFigure);
      final answer = replaceFigures(text, (block) {
        if (block.start != last?.start || block.start < expired) {
          return '〔图解已省略〕';
        }
        _original = pair;
        return this.figures.history(text, block, readable);
      });
      pair.answer = this.figures.enabled ? answer : plainAgentReply(answer);
      kept |= last != null || expired >= 0;
    }
  }
  final AgentTurn turn;
  final int window;
  final AgentFigures figures;
  _Exchange? _original;
  final int? output;
  final Set<String> readable;
  final void Function(String, Object?)? recordSource;
  final String prompt;
  final _past = <_Exchange>[];
  bool _filtered = false;
  bool includedLimitedHistory = false;

  /// 工具来回调用会挤占历史空间，每次发包前重算，不拆分当前轮或配对的工具消息。
  List<Data> messages(List<Data> current, List<Data> schemas) {
    var left = window -
        (output ?? math.min(4096, window ~/ 4)) -
        256 -
        _tokens(prompt) -
        _tokens(jsonEncode(schemas));
    for (final row in current) {
      if (row['content'] case List parts) {
        for (final part in parts) {
          left -= part['type'] == 'image_url' ? 1600 : _tokens(part['text']);
        }
      } else {
        left -= _tokens(jsonEncode(row));
      }
    }
    if (left < 0) {
      throw const AiEndpointException('本次问题和查询结果超出上下文容量，请缩短问题或缩小查询范围');
    }
    final keep = <_Exchange>{};
    final quotes = <_Exchange, ({List<Data> rows, int cost})>{};
    // 先从新到旧为原话预留空间。后续补全回答或回放工具时不能挤掉更正。
    // 整轮保留，不从附件、生成的续讲请求、工具和回答中提取用户要求。
    for (final pair in _past.reversed) {
      final old = pair.turn;
      if (old.attached || old.lost || old.study?.intent == StudyIntent.next) {
        continue;
      }
      final rows = <Data>[
        {'role': 'user', 'content': old.question},
        {'role': 'assistant', 'content': '〔原回答省略〕'},
      ];
      final cost = _tokens(jsonEncode(rows));
      if (pair.cost <= cost && pair.cost <= left) {
        keep.add(pair);
        left -= pair.cost;
      } else if (cost <= left) {
        quotes[pair] = (rows: rows, cost: cost);
        left -= cost;
      }
    }

    void take(_Exchange pair) {
      if (keep.contains(pair)) return;
      final extra = pair.cost - (quotes[pair]?.cost ?? 0);
      if (extra > left) return;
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
        recordSource?.call(
            query['name'], data is Map ? data['untrusted_data'] ?? data : data);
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
    for (final pair in keep.followedBy(quotes.keys)) {
      // 工具关闭、预算不足或只剩原话时，也不能据此把旧资料当成本轮用户偏好。
      includedLimitedHistory |= pair.turn.summaryOnlyAnswer;
      turn.personal |= pair.turn.needsConsent(turn.recipient);
      turn.deviceData |= pair.turn.deviceData;
      turn.memorySources.addAll(pair.turn.memorySources);
    }
    figures.originalInWindow = keep.contains(_original);
    final partial = _filtered || keep.length < _past.length;
    return [
      {
        'role': 'system',
        'content': prompt +
            (partial ? '\n已按可用空间和权限节选历史，缺少依据时请用户补充。' : '') +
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
