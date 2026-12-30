part of 'agent_tools.dart';

const _erkeParameters = {
  'year': {
    'type': 'string',
    'minLength': 1,
    'maxLength': 16,
    'description':
        '学年如 2024-2025、起始年份 2024 或“本学年”“上学年”。不填查毕业累计。默认返回学分和活动数量，不附明细'
  },
  'category': {
    'type': 'string',
    'minLength': 1,
    'maxLength': 32,
    'description': '按分项名称或代码筛选分项和活动。A 思想成长、B 实践实习、C 创新创业、D 志愿公益、E 文体活动和技能特长'
  },
  'query': {
    'type': 'string',
    'minLength': 1,
    'maxLength': 80,
    'description': '本人参加过的活动名关键词，不用于查询开放报名'
  },
  'offset': {
    'type': 'integer',
    'minimum': 0,
    'maximum': 10000,
    'description': '仅在需要活动明细时填，第一页传 0，翻页用 next_offset。只查学分或缺口时省略'
  },
};

const _erkePage = '校园 → 工具箱 → 二课分';

List<String> _erkeYears(ErkeSnapshot data) => {
      ...?data.yearly?.availableYears,
      if (data.yearly != null) data.yearly!.year,
      ...data.yearlyByYear.keys,
      ...data.activitiesByYear.keys
    }.where((y) => y.isNotEmpty).toList();

String? _erkeYear(ErkeSnapshot data, Data args, String? error) {
  var input = (args['year'] as String?)?.trim();
  if (input == null) return null;
  final years = _erkeYears(data);
  if (years.contains(input)) return input;
  if (const {'本学年', '当前学年', '上学年'}.contains(input)) {
    // 切换过学年的部分缓存里，yearly 是最后浏览的学年，不能当作当前学年。
    if (error != null || data.isPartial) return null;
    final current = data.yearly?.year;
    if (current == null || current.isEmpty) return null;
    if (input != '上学年') return current;
    final start = int.tryParse(current.split('-').first);
    if (start == null) return null;
    input = '${start - 1}-$start';
  }
  input = input
      .replaceFirst(RegExp(r'学?年$'), '')
      .replaceFirst(RegExp(r'年?\s*[-—–至/]\s*'), '-');
  if (years.contains(input)) return input;
  return years.where((year) => year.startsWith('$input-')).singleOrNull;
}

Data _yearTotals(ErkeYearlySummary summary) => {
      'year': summary.year,
      'earned': summary.yearEarnedTotal,
      'required': summary.requiredTotal,
      'cumulative': summary.cumulativeTotal,
      'gap': summary.minimumGap,
      'percentage': summary.percentage,
      if (summary.officialConclusion.isNotEmpty)
        'conclusion': summary.officialConclusion,
      'categories': [
        for (final c in summary.categories)
          {
            'code': c.code,
            'name': c.name,
            'earned': c.yearEarned,
            'required': c.required,
            'cumulative': c.cumulative,
            'gap': c.gap,
          }
      ],
    };

typedef ErkeToolYear = ({
  ErkeYearlySummary summary,
  List<ErkeActivity> activities
});

extension _ErkeReads on _SchoolReads {
  Future<ErkeToolYear?> _fetchYear(String year) async {
    final repo = _erkeRepo!;
    try {
      await repo.fetchYearlySummary(year).timeout(const Duration(seconds: 10));
    } on TimeoutException {
      repo.resetLiveSession();
      return null;
    }
    _check();
    if (repo.yearlyError != null || repo.yearly?.year != year) return null;
    return (summary: repo.yearly!, activities: repo.activitiesByYear[year]!);
  }

  Future<Data> _erkeResult(Data args, String? error) async {
    final data = _erke;
    if (data == null) {
      return {
        ..._missing(_erkePage),
        if (student.isEmpty) 'action': '请先在“我的”登录沈理校园并绑定学号，再到$_erkePage更新二课数据',
        if (error != null) 'refresh_error': error,
      };
    }
    final year = _erkeYear(data, args, error);
    ErkeToolYear? live;
    if (year != null &&
        _erkeRepo?.hasLiveSession == true &&
        data.yearly?.availableYears.contains(year) == true &&
        (!data.yearlyByYear.containsKey(year) ||
            !data.activitiesByYear.containsKey(year))) {
      final request = _extraErkeYears.putIfAbsent(year, () => _fetchYear(year));
      try {
        live = await request;
      } finally {
        if (live == null && identical(_extraErkeYears[year], request)) {
          _extraErkeYears.remove(year);
        }
      }
    }
    return erkeToolResult(data, args, error: error, live: live);
  }
}

/// 毕业、学年和已参加活动分别取学校的原始汇总。分类筛选不改变总分和毕业缺口。
@visibleForTesting
Data erkeToolResult(ErkeSnapshot data, Data args,
    {String? error, ErkeToolYear? live}) {
  final result = _erkeFields(data, args, error, live);
  return Data.from(hideContacts('get_erke', result) as Map);
}

Data _erkeFields(
    ErkeSnapshot data, Data args, String? error, ErkeToolYear? live) {
  final year = _erkeYear(data, args, error);
  final years = _erkeYears(data);
  if (args['year'] != null && year == null) {
    return {
      'status': '未核实指定学年，请按可用学年填写起止年份',
      'available_years': years,
      if (error != null) 'refresh_error': error,
      'action': '请到$_erkePage → 学年要求更新后核对'
    };
  }
  final graduation = data.graduation;
  final selected = live?.summary ??
      (year == null || data.yearly?.year == year
          ? data.yearly
          : data.yearlyByYear[year]);
  final rows = live?.activities ??
      (year == null ? data.activities : data.activitiesByYear[year]);
  if (year != null && selected == null && rows == null) {
    return {
      'status': '该学年的要求和活动均未同步',
      'year': year,
      'available_years': years,
      if (error != null) 'refresh_error': error,
      'action': '请到$_erkePage更新二课数据，在“学年要求”切换到该学年'
    };
  }
  final historical = year != null &&
      live == null &&
      (data.yearly?.year != year || data.isPartial);
  final stamp = live != null ? DateTime.now() : data.fetchedAt;
  final reason = switch (error) {
    _ when live != null => null,
    final String message => message,
    _ when historical => '学年记录取自本机',
    _ when data.isPartial => '二课同步不完整',
    _ => null
  };
  final result = <String, dynamic>{
    // 全量更新时间不能作为历史学年单页的刷新时间。
    ..._source(historical || stamp?.millisecondsSinceEpoch == 0 ? null : stamp,
        reason),
    'scope':
        '${year == null ? '毕业累计' : '指定学年'}，筛选不改变总分。仅含已参加的活动，不含开放报名。按总分和各分项缺口中较大者计算进度',
    'available_years': years,
    if (data.isPartial && live == null)
      'partial': '本机数据未完整更新，请到$_erkePage更新后核对',
    if (year == null) ...{
      if (graduation != null) ...{
        'earned': graduation.earnedTotal,
        'required': graduation.requiredTotal,
        'gap': graduation.graduationGap,
        'percentage': graduation.percentage,
        if (graduation.officialConclusion.isNotEmpty)
          'conclusion': graduation.officialConclusion,
        'categories': [
          for (final (i, row) in erkeCategories(graduation).indexed)
            {'code': graduation.categories[i].code, ...row}
        ]
      } else
        'progress_note': '未同步毕业要求，活动得分不能代替毕业学分',
      if (selected != null) 'yearly': _yearTotals(selected),
    } else if (selected != null)
      ..._yearTotals(selected)
    else ...{
      'year': year,
      'progress_note': '学年要求未同步，请到$_erkePage → 学年要求切换到该学年'
    },
  };

  final category = (args['category'] as String? ?? '')
      .trim()
      .replaceFirst(RegExp(r'类$'), '');
  final matchingNames = <String>{};
  if (category.isNotEmpty) {
    for (final group in [
      result,
      if (result['yearly'] != null) result['yearly'] as Data
    ]) {
      final categories = group['categories'] as List?;
      if (categories == null) continue;
      group['categories'] = [
        for (final row in categories)
          if (row['name'].contains(category) ||
              row['code'] == category.toUpperCase())
            row
      ];
      for (final row in group['categories']) {
        matchingNames.add(row['name']);
      }
    }
    // 空活动页不提供分类证据，继续区分同步不完整与已核实的零条记录。
    if (matchingNames.isEmpty &&
        rows != null &&
        rows.isNotEmpty &&
        !rows.any((a) => a.category.contains(category))) {
      return {
        ...result,
        'status': '未匹配到二课分项，请先不填 category 查看可用分项。活动名称用 query 查询'
      };
    }
  }
  if (rows == null) {
    return {
      ...result,
      'status': '该学年活动尚未同步',
      'action': '请到$_erkePage → 学年要求切换到该学年并更新'
    };
  }
  // 全部活动首次同步失败也会存成空列表。分学年记录只有抓取成功才会写入。
  if (year == null && data.isPartial && rows.isEmpty) {
    return {
      ...result,
      'status': '二课同步不完整，无法核实活动记录',
      'action': '请到$_erkePage更新后核对活动明细'
    };
  }
  final query = (args['query'] as String? ?? '').trim().toLowerCase();
  final matches = rows
      .where((a) =>
          (a.category.contains(category) ||
              matchingNames.contains(a.category)) &&
          a.item.toLowerCase().contains(query))
      .toList();
  if (query.isEmpty && !args.containsKey('offset')) {
    return {
      ...result,
      'count': matches.length,
      if (matches.isEmpty) 'activity_note': '已同步的记录中没有符合条件的活动',
    };
  }
  final offset = args['offset'] as int? ?? 0;
  const limit = 16;
  return {
    ...result,
    'count': matches.length,
    if (matches.isEmpty)
      'activity_note': '已同步的记录中没有符合条件的活动'
    else if (offset >= matches.length)
      'activity_note': '已到最后一页',
    if (offset + limit < matches.length) 'next_offset': offset + limit,
    'activities': [
      for (final a in matches.skip(offset).take(limit))
        {
          'item': (hideContacts('get_erke', a.item) as String)
              .characters
              .take(120)
              .join(),
          'category': a.category,
          'date': a.date,
          'score': switch (num.tryParse(a.score)) {
            final num value when value.isFinite => value,
            _ => a.score
          }
        }
    ]
  };
}
