import 'dart:convert';
import 'dart:math' as math;

import 'package:agent_core/agent_core.dart';

import 'agent_store.dart';
import 'agent_turn.dart';

// 沿用咕嘎的窗口估算。只用于选取历史，不替代服务端计量。
int _tokens(String text) {
  var units = 0;
  for (final rune in text.runes) {
    units += rune < 128 ? 1 : 5;
  }
  return (units + 3) ~/ 4;
}

Set<String> _terms(String query) {
  final terms = <String>{};
  for (final match in RegExp(r'[\u3400-\u9fff]+|[a-z0-9_]+(?:[.-][a-z0-9_]+)*')
      .allMatches(query.toLowerCase())) {
    final word = match[0]!;
    if (word.codeUnitAt(0) < 128) {
      if (word.length > 1) terms.add(word);
    } else {
      for (var i = 0; i + 1 < word.length; i++) {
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
  for (final group in const [
    ['绩点', '保研', '学分', '考研', '毕业', '学位'],
    ['作息', '早起', '晚上', '上午', '空档', '空闲', '规划', '复习', '安排'],
    ['饮食', '过敏', '食堂', '吃饭', '吃什么', '口味', '忌口'],
  ]) {
    if (group.any(question.contains)) terms.addAll(group);
  }
  final scores = [
    for (final (i, item) in all.indexed)
      (index: i, score: _score(terms, item.text))
  ]..sort((a, b) {
      final cmp = b.score.compareTo(a.score);
      return cmp == 0 ? a.index.compareTo(b.index) : cmp;
    });
  final recall = RegExp('记住了什么|记得我|我的记忆').hasMatch(question);
  return [
    for (final row in scores.take(6))
      if (row.score > 0 || recall) all[row.index]
  ];
}

class _Exchange {
  _Exchange(this.turn, Set<String> terms)
      : rows = [...turn.history(), ...turn.receipts],
        relevance = _score(terms, turn.question);
  final AgentTurn turn;
  final List<Data> rows;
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
    required Set<int> availableMemories,
    required this.prompt,
    this.output,
    this.readable = const {},
    this.recordSource,
  }) {
    final terms = _terms(turn.question);
    for (final old in previous) {
      if (!old.done || old.error != null) continue;
      // 旧版本没有记录模型看过的记忆和资料，仍可在历史页阅读。
      if (!old.sourcesKnown ||
          (!personalAllowed && old.needsConsent(turn.recipient)) ||
          !availableMemories.containsAll(old.memorySources)) {
        _filtered = true;
        continue;
      }
      _past.add(_Exchange(old, terms));
    }
  }
  final AgentTurn turn;
  final int window;
  final int? output;
  final Set<String> readable;
  final void Function(String, Object?)? recordSource;
  final String prompt;
  final _past = <_Exchange>[];
  bool _filtered = false;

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
    void take(_Exchange pair) {
      if (pair.cost <= left && keep.add(pair)) left -= pair.cost;
    }

    // 最近的问答优先，再保留任务开头和点名的话题，最后从新到旧补足。
    for (final pair in _past.reversed.take(2)) {
      take(pair);
    }
    // 只回放本次仍开放的工具，最近三轮优先。空间不够时整对舍弃。
    final expanded = <_Exchange, List<Data>>{};
    for (final (index, pair) in _past.reversed.take(3).indexed) {
      if (pair.turn.queries.isEmpty) continue;
      take(pair);
      if (!keep.contains(pair)) continue;
      final replay = <Data>[];
      var cost = pair.cost;
      for (final query in pair.turn.queries.reversed) {
        if (!readable.contains(query['name'])) continue;
        final rows = [
          ...pair.turn.history(replay: [query, ...replay], index: index),
          ...pair.turn.receipts
        ];
        final next = _tokens(jsonEncode(rows));
        if (next - cost > left) continue;
        left -= next - cost;
        cost = next;
        replay.insert(0, query);
        expanded[pair] = rows;
        if (query['data'] case {'untrusted_data': final result}) {
          recordSource?.call(query['name'], result);
        }
      }
    }
    if (_past.isNotEmpty) take(_past.first);
    final matches = _past.reversed.where((p) => p.relevance > 0).toList()
      ..sort((a, b) => b.relevance.compareTo(a.relevance));
    for (final pair in matches) {
      take(pair);
    }
    // 长对话的原文放不下时，优先摘录早期目标和约束。只取本人原句，
    // 避免把附件、工具或模型的文字当成用户要求，也不额外调用模型。
    final excerpts = <_Exchange, String>{};
    if (_past.fold<int>(
            0, (n, pair) => keep.contains(pair) ? n : n + pair.cost) >
        left) {
      var allowance = math.min(left ~/ 4, 1024);
      for (final pair in _past.reversed) {
        if (allowance < 32) break;
        if (keep.contains(pair) || pair.turn.attached || pair.turn.lost) {
          continue;
        }
        final sentences = pair.turn.question.split(RegExp(r'[。！？\n]'));
        final excerpt = sentences
            .where((s) =>
                s.length <= 120 &&
                RegExp('目标|打算|准备|只要|请勿|不要|以后|改为|取消|希望|必须').hasMatch(s))
            .take(3)
            .join('。');
        final cost = _tokens(jsonEncode(excerpt)) + 32;
        if (excerpt.isNotEmpty && cost <= allowance && cost < pair.cost) {
          excerpts[pair] = excerpt;
          allowance -= cost;
          left -= cost;
        }
      }
    }
    for (final pair in _past.reversed) {
      if (excerpts.containsKey(pair)) continue;
      take(pair);
    }
    for (final pair in keep.followedBy(excerpts.keys)) {
      turn.personal |= pair.turn.needsConsent(turn.recipient);
      turn.memorySources.addAll(pair.turn.memorySources);
    }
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
        else if (excerpts[pair] case final text?) ...[
          {'role': 'user', 'content': '〔历史原话节选〕$text'},
          {'role': 'assistant', 'content': '〔原回答省略〕'},
        ],
      ...current,
    ];
  }
}
