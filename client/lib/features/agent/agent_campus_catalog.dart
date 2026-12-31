part of 'agent_tools.dart';

/// 忽略标点，按相邻两字的重合程度匹配，至少命中一半，命中多的在前，同分保持原顺序。
/// “四六级报名”因此能找到标题写作“四、六级考试”的通知。
List<T> _matchText<T>(
    Iterable<T> items, String query, String Function(T) textOf) {
  String plain(String text) => text
      .toLowerCase()
      .replaceAll(RegExp(r'[^\p{L}\p{N}]', unicode: true), '');
  final parts = <String>{};
  for (final word in query.split(RegExp(r'\s+'))) {
    final text = plain(word);
    if (text.length == 1) parts.add(text);
    for (var i = 0; i + 1 < text.length; i++) {
      parts.add(text.substring(i, i + 2));
    }
  }
  if (parts.isEmpty) return items.toList();
  final hits = <int, List<T>>{};
  for (final item in items) {
    final text = plain(textOf(item));
    final hit = parts.where(text.contains).length;
    if (hit * 2 >= parts.length) (hits[hit] ??= []).add(item);
  }
  return [
    for (final hit in hits.keys.toList()..sort((a, b) => b - a)) ...hits[hit]!
  ];
}

@visibleForTesting
List<CampusArticleSummary> matchNotices(
        List<CampusArticleSummary> articles, String query) =>
    // 学校通知把补考写作二考。
    _matchText(articles, query.replaceAll('补考', '二考'),
        (a) => '${a.title}${a.authorDepartment}');

final _fullDate = RegExp(r'(20\d\d)[-年](\d{1,2})[-月](\d{1,2})');

/// 目录多为往届日期，已截止的按上届月日推算下次临近程度，报名中的排最前。
@visibleForTesting
Data matchCompetitions(List<Map> events, String query, DateTime now) {
  DateTime? time(Map e, String key) =>
      DateTime.tryParse('${e[key]}')?.toLocal();
  final today = DateUtils.dateOnly(now);
  final timing = <Map, (int, String)>{};
  for (final e in events) {
    final years = '${e['eligible_entry_years']}';
    if (years.contains('研究生') &&
        !years.contains(RegExp(r'[\[ ]本科生')) &&
        !query.contains('研究生')) {
      continue;
    }
    final start = time(e, 'registration_start');
    final end = time(e, 'registration_end');
    // 没有结构化日期时，用报名说明里的第一个完整日期估计月份。
    final written = _fullDate.firstMatch('${e['registration_time_text']}');
    final date = end ??
        time(e, 'sort_date') ??
        (written == null
            ? null
            : DateTime(int.parse(written[1]!), int.parse(written[2]!),
                int.parse(written[3]!)));
    if (start != null && start.isAfter(now)) {
      timing[e] = (start.difference(today).inDays, '尚未开始报名');
    } else if (end != null && !end.isBefore(now)) {
      timing[e] = (-1, '报名中');
    } else if (date == null) {
      timing[e] = (999, '日期未定，以报名说明为准');
    } else if (!date.isBefore(today)) {
      timing[e] = (date.difference(today).inDays, '报名截止日期未公布');
    } else {
      var next = DateTime(now.year, date.month, date.day);
      if (next.isBefore(today)) {
        next = DateTime(now.year + 1, date.month, date.day);
      }
      timing[e] = (
        next.difference(today).inDays,
        '${date.year} 年 ${date.month} 月已过，下次日期未公布，预计时间相近'
      );
    }
  }
  final sorted = timing.keys.toList();
  // 需要稳定排序，同一天的国赛保持在省赛前。
  mergeSort(sorted, compare: (a, b) => timing[a]!.$1.compareTo(timing[b]!.$1));
  List<String> list(Map e, String key) => List<String>.from(e[key] ?? const []);
  final matches = {
    ..._matchText(sorted, query, (e) => '${e['title']}'),
    // “软件工程”“计算机科学与技术”等专业名对应目录里的“软件工程”“计算机类”。
    ...sorted.where((e) => list(e, 'eligible_majors').any((m) {
          final major = m.replaceAll(RegExp(r'(相关专业|相关|类)$'), '');
          return major.length > 1 && query.contains(major);
        })),
    ..._matchText(
        sorted,
        query,
        (e) => [
              e['title'],
              ...list(e, 'tags'),
              ...list(e, 'eligible_majors'),
              e['primary_category']?['name']
            ].join(' '))
  };
  // 同一赛事的国赛和省赛条目常共用一份报名说明，只留一条。
  final unique = <String, Map>{};
  for (final e in matches) {
    final name = '${e['title']}'.split(RegExp('[（(]')).first;
    unique.putIfAbsent('$name${e['registration_time_text']}', () => e);
  }
  final ordered = [
    ...unique.values.where((e) => timing[e]!.$1 < 0),
    ...unique.values.where((e) => timing[e]!.$1 >= 0)
  ];
  String cut(dynamic text, int size) => '$text'.characters.take(size).join();
  return {
    'count': ordered.length,
    'open_count': ordered.where((e) => timing[e]!.$1 < 0).length,
    'items': [
      for (final (i, e) in ordered.take(10).indexed)
        {
          'title': e['title'],
          'status': timing[e]!.$2,
          'registration': cut(e['registration_time_text'] ?? '', 120),
          'event_time': cut(e['event_time_text'] ?? '', 80),
          'level': e['competition_level'] == 'national' ? '国家级' : '省级',
          // 学校认定只有 A–E 类，其余取值是站内评级。
          if ('${e['school_recognition_grade']}'.endsWith('类'))
            'school_grade': e['school_recognition_grade'],
          'majors': list(e, 'eligible_majors'),
          if (i < 3) 'guide': cut(e['description'] ?? '', 400),
        }
    ]
  };
}

// 不同查询共用一次完整目录，分页中断或失败时不保留半份结果。
class _CampusCatalog<T> {
  final age = Stopwatch();
  List<T>? _items;
  void clear() => _items = null;

  Future<List<T>> read(Future<List<T>> Function() load) async {
    if (_items == null || age.elapsed >= ReadTool.defaultReuseFor) {
      _items = await load();
      age
        ..reset()
        ..start();
    }
    return _items!;
  }
}
