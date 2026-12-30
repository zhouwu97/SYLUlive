import 'dart:convert';

import 'package:agent_core/agent_core.dart';

/// 原始列只在选择器打开时存在。确认后连通用文档工具也只读选区。
class AgentCsv {
  AgentCsv._(this.headers, this.rows);
  final List<String> headers;
  final List<List<String>> rows;

  factory AgentCsv.parse(String text) {
    final records = <List<String>>[];
    var row = <String>[];
    var field = StringBuffer();
    var quoted = false, closed = false;
    const bad = FormatException('CSV 格式不正确，请核对引号、分隔符和每行列数');
    for (var i = 0; i <= text.length; i++) {
      final ch = i == text.length ? '\n' : text[i];
      if (quoted) {
        if (ch != '"') {
          field.write(ch);
        } else if (i + 1 < text.length && text[i + 1] == '"') {
          field.write('"');
          i++;
        } else {
          quoted = false;
          closed = true;
        }
      } else if (ch == ',' || ch == '\n' || ch == '\r') {
        row.add(field.toString().trim());
        if (row.length > 100) {
          throw const FormatException('CSV 超过 100 列，请拆分后再选择');
        }
        field = StringBuffer();
        closed = false;
        if (ch == ',') continue;
        if (ch == '\r' && i + 1 < text.length && text[i + 1] == '\n') i++;
        if (row.length > 1 || row.first.isNotEmpty) {
          if (records.isNotEmpty && row.length != records.first.length) {
            throw bad;
          }
          records.add(row);
          if (records.length > 50000 || records.length * row.length > 250000) {
            throw const FormatException('CSV 超过 5 万行或 25 万格，请拆分后再选择');
          }
        }
        row = [];
      } else if (ch == '"' && field.isEmpty && !closed) {
        quoted = true;
      } else if (closed || ch == '"') {
        throw bad;
      } else {
        field.write(ch);
      }
    }
    if (quoted) throw bad;
    if (records.length < 2) throw const FormatException('CSV 需要表头和至少一行数据');
    final headers = <String>[];
    for (final (i, title) in records.removeAt(0).indexed) {
      final base = title.isEmpty
          ? '第${i + 1}列'
          : String.fromCharCodes(title.runes.take(40));
      var name = base;
      for (var j = 2;
          headers.contains(name) ||
              const {'constructor', 'prototype', '__proto__'}.contains(name);
          j++) {
        name = '$base($j)';
      }
      headers.add(name);
    }
    return AgentCsv._(headers, records);
  }

  AgentCsv select(Set<int> columns) {
    List<String> pick(List<String> row) => [
          for (final (i, v) in row.indexed)
            if (columns.contains(i)) v
        ];
    return AgentCsv._(pick(headers), rows.map(pick).toList());
  }

  String get directory =>
      'CSV 共 ${rows.length} 行，已选列（从 1 编号）${jsonEncode(headers)}。列号仅在这个选区内有效。';
  List<ReadTool> tools(Map<String, String> descriptions, bool visual) {
    final col = {'type': 'integer', 'minimum': 1, 'maximum': headers.length};
    return [
      if (descriptions['file_stats'] case final stats?)
        ReadTool(
            toolSchema('file_stats', stats, {'value': col, 'group': col},
                optional: {'group'}),
            '统计表格',
            _stats),
      if (visual && descriptions['file_table'] != null)
        ReadTool(
            toolSchema(
                'file_table',
                '${descriptions["file_table"]} 返回 rows 前三行示例，figure_ref.rows 绑定完整选区，空值为 null，首列按原文作为标签，数值列放后面。',
                {
                  'columns': {
                    'type': 'array',
                    'minItems': 1,
                    'maxItems': 12,
                    'items': col
                  },
                  'offset': {'type': 'integer', 'minimum': 0, 'maximum': 50000},
                  'limit': {'type': 'integer', 'minimum': 1, 'maximum': 200},
                },
                optional: {
                  'offset',
                  'limit'
                }),
            '读取表格',
            _table),
    ];
  }

  static num? _number(String value) {
    if (!RegExp(r'^[+-]?(?:(?:0|[1-9]\d*)(?:\.\d+)?|\.\d+)(?:[eE][+-]?\d+)?$')
        .hasMatch(value)) {
      return null;
    }
    final n = num.tryParse(value);
    return n != null && n.isFinite && n.abs() <= 1e12 ? n : null;
  }

  String _table(Data args) {
    final offset = args['offset'] as int? ?? 0;
    if (offset >= rows.length) return toolError('起始位置超过表格行数');
    final indices = [for (final int c in args['columns']) c - 1];
    if (indices.toSet().length != indices.length) return toolError('请去掉重复的列号');
    final page = rows.skip(offset).take(args['limit'] ?? 100).toList();
    final numeric = {
      for (final c in indices.skip(1))
        if (page.every((r) => r[c].isEmpty || _number(r[c]) != null)) c,
    };
    return jsonEncode({
      'columns': [for (final c in indices) headers[c]],
      'count': page.length,
      'offset': offset,
      if (offset + page.length < rows.length)
        'next_offset': offset + page.length,
      'rows': [
        for (final row in page)
          {
            for (final c in indices)
              headers[c]: row[c].isEmpty
                  ? null
                  : numeric.contains(c)
                      ? _number(row[c])
                      : row[c]
          },
      ],
    });
  }

  String _stats(Data args) {
    final value = (args['value'] as int) - 1;
    final group = (args['group'] as int?) ?? 0;
    final groups = <String, ({num sum, int count, int skipped})>{};
    bool? percent;
    for (final row in rows) {
      final key = group == 0 ? '全部' : row[group - 1];
      final raw = row[value];
      final pct = raw.endsWith('%');
      final n =
          _number(pct ? raw.substring(0, raw.length - 1).trimRight() : raw);
      if (n != null) {
        if (percent != null && percent != pct) {
          return toolError('百分数与普通数混用，请统一单位');
        }
        percent = pct;
      }
      final old = groups[key] ?? (sum: 0, count: 0, skipped: 0);
      groups[key] = (
        sum: old.sum + (n ?? 0),
        count: old.count + (n == null ? 0 : 1),
        skipped: old.skipped + (n == null ? 1 : 0)
      );
      if (groups.length > 100 || key.length > 120) {
        return toolError('分组过多或组名过长，请换一列');
      }
    }
    if (percent == null) return toolError('没有可统计的有效数字，空白、编号或非数字不计入');
    return jsonEncode({
      'column': headers[value],
      if (percent) 'unit': '%',
      'rows': [
        for (final e in groups.entries)
          {
            'group': e.key,
            'count': e.value.count,
            'skipped': e.value.skipped,
            'sum': e.value.count == 0 ? null : e.value.sum,
            'mean': e.value.count == 0 ? null : e.value.sum / e.value.count
          }
      ]
    });
  }
}
