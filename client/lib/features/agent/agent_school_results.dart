part of 'agent_tools.dart';

String _termLabel(String id) {
  final [year, semester] = id.split('_');
  return EduSemester.fullLabel(year, int.parse(semester));
}

Data _gradeRow(EduGrade g) => {
      'name': g.name,
      'score': g.scoreLabel,
      'credits': g.credits,
      if (g.effectiveGpa != null) 'gpa': g.gpa,
      if (g.isPassed == false) 'passed': false,
      if (g.isDegree) 'degree': true,
      // 同名课程靠考试性质区分首考、补考和重修。
      if (g.examType != null && g.examType != '正常考试') 'exam': g.examType,
    };

DateTime _earlier(DateTime a, DateTime b) => a.isBefore(b) ? a : b;

Data _source(DateTime? date, String? reason) {
  final local = date?.toLocal();
  return {
    'source': reason == null ? 'live' : 'cache',
    'synced_at': local == null ? null : _day(local),
    if (reason != null)
      'refresh_error': local == null
          ? '$reason，使用本机缓存（日期未知）'
          : '$reason，使用 ${local.month} 月 ${local.day} 日的缓存',
  };
}

extension _SchoolResults on _SchoolReads {
  Future<Data> _result(
      String name, Data args, List<String?> errors, Duration began) async {
    switch (name) {
      case 'get_grades':
      case 'calculate_academics':
        final grades = _terms.values.expand((entry) => entry.grades).toList();
        if (grades.isEmpty) return _missing('教务 · 成绩查询');
        final oldest = _terms.values.map((e) => e.updatedAt).reduce(_earlier);
        final query = args['course'] as String? ?? '';
        final now = EduSemester.current();
        final matched = grades.where((g) => g.name.contains(query));
        final keys = _terms.keys.where((k) => _terms[k]!.grades.isNotEmpty);
        // 学期名按字面倒序即为由近到远。
        final terms = {for (final k in keys) _termLabel(k): _terms[k]!.grades};
        final labels = terms.keys.toList()..sort((a, b) => b.compareTo(a));
        final official = name == 'calculate_academics'
            ? await (_situation ??=
                _loadSituation(errors.single == null, began))
            : null;
        // 官方绩点和学期成绩分别刷新，合并后不能把旧绩点标作本次拉取。
        final cachedAt = official?.cachedAt;
        final syncedAt = cachedAt == null ? oldest : _earlier(oldest, cachedAt);
        final reason = errors.single ?? (cachedAt == null ? null : '官方绩点拉取失败');
        return {
          ..._source(syncedAt, reason),
          if (cachedAt != null)
            'sources': {
              'grades': _source(oldest, errors.single),
              'academic_situation': _source(cachedAt, '官方绩点未更新'),
            },
          'cached_terms': labels,
          'oldest_synced_at': _day(syncedAt),
          if (name == 'calculate_academics')
            ...AcademicCalculationEngine().calculate(grades,
                official: official?.data,
                target: (args['target_gpa'] as num?)?.toDouble(),
                remainingCredits:
                    (args['remaining_credits'] as num?)?.toDouble())
          else ...{
            'current_term': EduSemester.fullLabel(now.year, now.semester),
            'count': matched.length,
            'grades': {
              for (final label in labels)
                if ([
                  for (final g in terms[label]!)
                    if (g.name.contains(query)) _gradeRow(g)
                ]
                    case final rows when rows.isNotEmpty)
                  label: rows
            }
          }
        };
      case 'get_erke':
        return _erkeResult(args, errors.single);
      case 'check_graduation_requirements':
        final rules = _credits?.data;
        final erke = _erke?.graduation;
        final result = GraduationRequirementEngine().evaluate(rules, erke);
        // 混合来源按最旧数据标注，并保留各项实际来源。缺失项沿用未同步提示。
        final parts = {
          if (rules != null && rules.modules.isNotEmpty)
            'credit_requirements': (_credits!.updatedAt, errors.first),
          if (erke != null) 'erke': (_erkeDate, errors.last),
        };
        if (parts.length < errors.length) {
          result['partial'] = '学分要求或二课未同步，只能核对已有记录';
        }
        if (parts.isEmpty) return result;
        final dates = parts.values.map((p) => p.$1).whereType<DateTime>();
        final failures =
            parts.values.map((p) => p.$2).whereType<String>().toSet();
        return {
          ...result,
          ..._source(
              dates.length == parts.length ? dates.reduce(_earlier) : null,
              failures.isEmpty ? null : failures.join('、')),
          'sources': {
            for (final e in parts.entries)
              e.key: _source(e.value.$1, e.value.$2)
          }
        };
      default:
        final now = DateTime.now();
        final year = args['year'] as String? ??
            _physicalYear ??
            (now.year + (now.month >= 9 ? 1 : 0)).toString();
        final result = await _years.putIfAbsent(year, () => _readYear(year));
        if (result == null) return _missing('体测成绩页');
        final reason =
            errors.single ?? (year == _physicalYear ? null : '学校仅刷新最新学年');
        return {
          ..._source(DateTime.tryParse(result['fetched_at'] ?? ''), reason),
          'year': year,
          'grade': result['total_grade'],
          'total': result['total_score'],
          'scores':
              _rows(result['scores'], ['sub_name', 'result', 'grade', 'score'])
        };
    }
  }

  DateTime? get _erkeDate {
    final date = _erke?.fetchedAt;
    return date?.millisecondsSinceEpoch == 0 ? null : date;
  }

  Future<Data?> _readYear(String year) async {
    final store = PhysicalCacheStore(appUserId: uid, sourceAccountId: student);
    try {
      return await store.readYear(year);
    } finally {
      await store.close();
    }
  }
}
