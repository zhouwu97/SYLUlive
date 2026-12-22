part of 'agent_tools.dart';

DateTimeRange _dates(Data args) {
  final start = DateTime.parse(args['from']).toLocal(),
      end = DateTime.parse(args['to']).toLocal();
  if (!end.isAfter(start) || end.difference(start) > const Duration(days: 90)) {
    throw const FormatException();
  }
  return DateTimeRange(start: start, end: end);
}

List<Data> _rows(dynamic list, List<String> fields) {
  return [
    for (final row in (list as List? ?? const []).whereType<Map>().take(8))
      {
        for (final key in fields)
          if (row[key] != null)
            key: row[key] is String
                ? (row[key] as String).characters.take(240).join()
                : row[key]
      }
  ];
}

bool hasAgentSchedule(CourseScheduleProvider schedule) =>
    schedule.semesterStart != null &&
    (schedule.courses.isNotEmpty || schedule.lastFetchedAt != null);

String _day(DateTime time) => time.toLocal().toIso8601String().substring(0, 10);
Data _missing(String page) => {'status': '未同步', 'action': '请到$page同步后重试'};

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

extension _Reads on AgentTools {
  Future<List<Map>> _loadCompetitions() async {
    final repository = CompetitionRepository(dio);
    Future<Map> load(int page) async => (await repository.events(
            isFit: false, filters: const {}, page: page, pageSize: 50))
        .data;
    final first = await load(1);
    final rest = await Future.wait(
        [for (var i = 2; (i - 1) * 50 < first['total']; i++) load(i)]);
    return [
      for (final page in [first, ...rest]) ...List<Map>.from(page['items'])
    ];
  }

  Future<Object> _remoteData(String name, Data args) async {
    final q = (args['query'] as String? ?? '').trim();
    switch (name) {
      case 'search_competitions':
        final events = _competitions ??= await _loadCompetitions();
        return matchCompetitions(events, q, DateTime.now());
      case 'search_policies':
        final response =
            await dio.get('/ai/agent/policies', queryParameters: {'query': q});
        return response.data['items'] as List;
      case 'search_posts':
      case 'search_marketplace':
        final market = name == 'search_marketplace';
        final response = await PostRepository(dio).search(
            boardId: market ? 2 : 1,
            type: null,
            sort: 'time',
            limit: 8,
            query: q);
        final posts = _rows(response.data['posts'], [
          'id',
          'title',
          'content',
          'created_at',
          if (market) 'price',
          if (market) 'post_type'
        ]);
        if (!market &&
            args['include_replies'] == true &&
            posts.isNotEmpty &&
            current()) {
          final cache = PostReplyCache.forClient(dio)..useScope('$user|$epoch');
          final page = await cache.load(posts.first['id'], 'hot');
          posts.first['replies'] =
              _rows(page['replies'], ['content', 'created_at']);
        }
        return posts;
      case 'search_canteens':
        final provider = CanteenProvider(dio);
        final data = await provider.searchCanteensAndDishes(q);
        provider.dispose();
        if (data == null) return {'error': '食堂查询失败'};
        return {
          'canteens': _rows(data['canteens'], [
            'name',
            'location_area',
            'location_floor',
            'average_star',
            'operating_status'
          ]),
          'dishes': _rows(data['dishes'], [
            'name',
            'canteen_name',
            'canteen_location_area',
            'canteen_location_floor',
            'canteen_operating_status'
          ])
        };
      case 'search_campus_notices':
        final service = CampusArticleService(dio);
        // 接口按日期倒序，单页最多 50 条，取最近 200 条，约半年。
        final articles = _articles ??= [
          for (final page in await Future.wait([
            for (var i = 1; i <= 4; i++)
              service.getArticles(page: i, pageSize: 50)
          ]))
            ...page.items
        ];
        final matches = matchNotices(articles, q).take(6).toList();
        if (matches.isEmpty) {
          return {
            'count': 0,
            'scope':
                '已查最近 ${articles.length} 条教务通知${articles.isEmpty ? '' : '，最早到 ${articles.last.publishDate}'}，可换关键词再查'
          };
        }
        final detail = await service.getArticleDetail(matches.first.id);
        return [
          for (final a in matches)
            {
              'title': a.title,
              'date': a.publishDate,
              'department': a.authorDepartment,
              if (a.hasAttachment) 'has_attachment': true,
              if (a == matches.first) ...{
                'text': detail.contentText.characters.take(900).join(),
                if (detail.attachments.isNotEmpty)
                  'attachments': [for (final f in detail.attachments) f.name],
              }
            }
        ];
      default:
        final range = _dates(args);
        final data = await CampusCalendarService(dio).fetchCurrent();
        if (data == null) return {'status': '暂无校历'};
        return [
          for (final e in data.events
              .where((e) =>
                  e.startDate.isBefore(range.end) &&
                  !e.endDate.isBefore(DateUtils.dateOnly(range.start)))
              .take(16))
            {
              'title': e.title,
              'start': e.startDate.toIso8601String(),
              'end': e.endDate.toIso8601String()
            }
        ];
    }
  }

  Future<Object> _localData(String name, Data args) async {
    switch (name) {
      case 'get_schedule':
      case 'find_free_slots':
      case 'get_exams':
        final range = _dates(args);
        final examsOnly = name == 'get_exams';
        final free = name == 'find_free_slots';
        if (!examsOnly && schedule.courses.isEmpty) {
          await schedule.loadCachedCoursesIfAvailable();
        }
        if (!current()) throw const AiEndpointException('会话已结束');
        if (!examsOnly && !hasAgentSchedule(schedule)) {
          return _missing('课表页');
        }
        final exams =
            examsOnly || free ? await ExamScheduleRepository().load() : null;
        if (examsOnly && exams!.isEmpty) return _missing('考试安排页');
        final timeline = const UnifiedTimelineService().build(
            range: range,
            courses: examsOnly ? const [] : schedule.courses,
            semesterStart: schedule.semesterStart,
            exams: exams ?? const [],
            personalEvents: free && current()
                ? await calendar.listEvents(from: range.start, to: range.end)
                : const []);
        if (free) {
          turn.busy = timeline;
          return {
            'slots': freeSlots(range, timeline, args['minutes']),
            'scope': '按现有课表、考试及个人日历查询，08:00 至 22:00，只含当前时刻之后',
            if (exams!.isEmpty) 'exams': _missing('考试安排页')
          };
        }
        final sections = {
          if (!examsOnly)
            for (final c in schedule.courses)
              c.id.toString(): c.startSection == c.endSection
                  ? '第${c.startSection}节'
                  : '第${c.startSection}–${c.endSection}节'
        };
        return [
          for (final item in timeline.take(30))
            {
              'title': item.title,
              if (!examsOnly)
                'section': sections[item.sourceId.split(':').first],
              'from': item.startAt.toIso8601String(),
              'to': item.endAt.toIso8601String(),
              'location': item.location
            }
        ];
      case 'get_personal_calendar':
        final range = _dates(args);
        final items =
            await calendar.listEvents(from: range.start, to: range.end);
        for (final event in items.take(20)) {
          events[event.id] = event;
        }
        return [
          for (final e in items.take(20))
            {
              'id': e.id,
              'title': e.title,
              'start': e.startAt.toIso8601String(),
              'end': e.endAt.toIso8601String(),
              'location': e.location
            }
        ];
      default:
        throw const FormatException();
    }
  }
}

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
        return {
          ..._source(oldest, errors.single),
          'cached_terms': labels,
          'oldest_synced_at': _day(oldest),
          if (name == 'calculate_academics')
            ...AcademicCalculationEngine().calculate(grades,
                official: official,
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
        final data = _erke;
        if (data == null) return _missing('第二课堂');
        return {
          ..._source(_erkeDate, errors.single),
          'scope': '已同步活动记录，不含开放报名列表',
          if (data.isPartial) 'partial': '上次同步有部分页面失败',
          'earned': data.graduation?.earnedTotal,
          'gap': data.graduation?.graduationGap,
          if (data.graduation case final summary?)
            'categories': erkeCategories(summary),
          'count': data.activities.length,
          'activities': [
            for (final a in data.activities.take(16))
              {
                'item': a.item,
                'date': a.date,
                'category': a.category,
                'score': a.score
              }
          ]
        };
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
