part of 'agent_tools.dart';

// 同学发布的内容会夹带联系方式。先遮蔽再交给模型，提案和回放沿用同一份内容。
final _contact = RegExp(
    r'[a-z0-9._%+-]+@[a-z0-9.-]+\.[a-z]{2,}|'
    r'(?:微信(?:号|群)?|wechat|vx|wx|qq(?:号|群)?|群号|联系方式)(?:是)?[\s:：=]*[a-z0-9_-]{5,}|'
    r'wxid_[a-z0-9_-]+|(?:\+?86[ -]?)?1[3-9]\d[ -]?\d{4}[ -]?\d{4}|'
    r'(?:0\d{2,3}[ -]?)?\d{7,}',
    caseSensitive: false);

/// 学校和主办方公布的咨询电话、报名群是正文的一部分，原样保留。
const _published = {
  'search_campus_notices',
  'search_policies',
  'search_competitions',
  'get_campus_calendar'
};

@visibleForTesting
Object? hideContacts(String tool, Object? data) => switch (data) {
      _ when _published.contains(tool) => data,
      String text => text.replaceAll(_contact, '〔联系方式已隐藏〕'),
      List rows => rows.map((row) => hideContacts(tool, row)).toList(),
      Map row =>
        row.map((key, value) => MapEntry(key, hideContacts(tool, value))),
      _ => data,
    };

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
          if (row[key] is String || row[key] is num || row[key] is bool)
            key: row[key] is String
                ? (row[key] as String).characters.take(240).join()
                : row[key]
      }
  ];
}

bool hasAgentSchedule(CourseScheduleProvider schedule) =>
    schedule.semesterStart != null &&
    (schedule.courses.isNotEmpty || schedule.lastFetchedAt != null);

const _noPeriodTimes = '研究生课表没有准确的上下课时间，无法自动核对空档';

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

extension _Reads on AgentTools {
  Future<List<CampusArticleSummary>> _loadNotices(
      CampusArticleService service) async {
    final articles = <CampusArticleSummary>[];
    final ids = <int>{};
    for (var page = 1; page <= 4; page++) {
      final result = await service.getArticles(page: page, pageSize: 50);
      if (!_active()) throw const AiEndpointException('会话已结束');
      if (result.items.isEmpty && result.hasMore) {
        throw const CampusArticleServiceException('通知分页不完整');
      }
      // 同步改动发布日期会移动分页边界，直接去重仍会漏掉移到前页的通知。
      for (final article in result.items) {
        if (article.id <= 0 ||
            article.title.trim().isEmpty ||
            !ids.add(article.id)) {
          throw const CampusArticleServiceException('通知目录已变化');
        }
        articles.add(article);
      }
      if (!result.hasMore) break;
    }
    return articles;
  }

  Future<List<Map>> _loadCompetitions() async {
    const pageSize = 50, batchSize = 3;
    final repository = CompetitionRepository(_campusApi);
    Future<Map> load(int page) async => (await repository.events(
            isFit: false, filters: const {}, page: page, pageSize: pageSize))
        .data;

    var batch = [await load(1)];
    final total = batch.single['total'];
    if (total is! int || total < 0) throw const FormatException();
    final events = <Map>[];
    final ids = <int>{};
    var next = 1;
    // 按完整目录统计匹配数量，缺页或目录变动时不能沿用已取到的部分。
    while (true) {
      if (!_active()) throw const AiEndpointException('会话已结束');
      for (final data in batch) {
        final items = data['items'];
        final remaining = total - events.length;
        if (data['total'] != total ||
            (data['page'] ?? next) != next ||
            (data['page_size'] ?? pageSize) != pageSize ||
            items is! List ||
            items.length != (remaining < pageSize ? remaining : pageSize)) {
          throw const FormatException();
        }
        // 页间改序时总数和页长仍能一致，只有赛事主键能区分重复项和同名项目。
        for (final event in items.cast<Map>()) {
          final id = event['id'];
          if (id is int && !ids.add(id)) throw const FormatException();
          events.add(event);
        }
        next++;
      }
      if (events.length == total) return events;
      batch = await Future.wait([
        for (var i = 0;
            i < batchSize && i * pageSize < total - events.length;
            i++)
          load(next + i)
      ]);
    }
  }

  Future<Object> _remoteData(String name, Data args) async {
    final q = (args['query'] as String? ?? '').trim();
    switch (name) {
      case 'get_campus_polls':
        final page = await PollService(_campusApi).listPolls(
            sort: args['sort'] ?? 'latest',
            category: args['category'] ?? 'all',
            limit: 8);
        final items = [
          for (final post in page.items)
            if (post.pollMeta case final poll?)
              {
                'title': post.title.characters.take(100).join(),
                'participants': poll.participantCount,
                if (poll.endsAt.millisecondsSinceEpoch > 0)
                  'ends_at': poll.endsAt.toLocal().toIso8601String(),
                if (poll.isClosed) 'closed': true,
              }
        ];
        return {
          'source': '校园 → 工具箱 → 投票',
          'queried_at': DateTime.now().toIso8601String(),
          'count': items.length,
          'total': page.matchedTotal ?? page.total,
          'items': items,
        };
      case 'search_teams':
        final page = await TeamRecruitmentService(_campusApi).list(
            keyword: q, availableOnly: true, limit: 8, cancelToken: cancel);
        return [
          for (final team in page.items)
            {
              'title': team.title,
              'remaining': team.remainingCount,
              if (team.deadline case final deadline?)
                'deadline': deadline.toLocal().toIso8601String()
            }
        ];
      case 'search_exam_papers':
        final page =
            await ExamPaperService(_campusApi).list(keyword: q, pageSize: 8);
        return {
          'count': page.total,
          'items': [
            for (final paper in page.items)
              {
                'title': paper.title,
                'course': paper.courseName,
                'year': paper.academicYear,
                'semester': paper.semesterLabel,
                'type': paper.examTypeLabel,
              }
          ]
        };
      case 'search_teachers':
        if (q.isEmpty) return {'error': '请填写教师姓名或其中的几个字'};
        final provider = TeacherProvider(_campusApi);
        try {
          await provider.loadTeachers(query: q);
          if (provider.errorMessage != null) {
            return {'error': '教师列表查询失败，请到校园榜单查看'};
          }
          return [
            for (final t in provider.teachers.take(8))
              {
                'name': t.name,
                'course': t.course,
                'rating_count': t.ratingCount,
                if (t.ratingCount > 0)
                  'average_star': t.averageStar.toStringAsFixed(2),
              }
          ];
        } finally {
          provider.dispose();
        }
      case 'search_campus_cats':
        final atlas = await CatApi(_campusApi)
            .home(term: q, recent: true, cancel: cancel);
        return [
          for (final cat in atlas.page.items.take(8))
            {
              'id': cat.id,
              'name': cat.name,
              'tags': cat.metaTags,
              'last_seen': _day(cat.lastSeen),
              'sightings': cat.sightings
            }
        ];
      case 'search_competitions':
        try {
          final events = await _competitions.read(_loadCompetitions);
          return matchCompetitions(events, q, DateTime.now());
        } on FormatException {
          return {'error': '竞赛目录不完整，请稍后重新查询'};
        }
      case 'search_policies':
        final response = await _campusApi.get('/ai/agent/policies',
            queryParameters: {'query': q}, cancelToken: cancel);
        return response.data['items'] as List;
      case 'search_posts':
      case 'search_marketplace':
        final market = name == 'search_marketplace';
        final response = await PostRepository(_campusApi).search(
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
            _active()) {
          final cache = PostReplyCache.forClient(_campusApi)
            ..useScope('$user|$epoch');
          // 轮内复用和写入失效由运行时统一处理，重查时评论须与帖子一起刷新。
          final page = await cache.load(posts.first['id'], 'hot', force: true);
          posts.first['replies'] =
              _rows(page['replies'], ['content', 'created_at']);
        }
        return posts;
      case 'search_canteens':
        final provider = CanteenProvider(_campusApi);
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
        final service = CampusArticleService(_campusApi, validatePages: true);
        // 接口按日期倒序，单页最多 50 条，取最近 200 条，约半年。
        final articles = await _articles.read(() => _loadNotices(service));
        final matches = matchNotices(articles, q).take(6).toList();
        if (matches.isEmpty) {
          return {
            'count': 0,
            'scope':
                '已查最近 ${articles.length} 条教务通知${articles.isEmpty ? '' : '，最早到 ${articles.last.publishDate}'}，可换关键词再查'
          };
        }
        if (!_active()) throw const AiEndpointException('会话已结束');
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
        final data = await CampusCalendarService(_campusApi).fetchCurrent();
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
      case 'get_lottery_status':
        try {
          final response = await LotteryRepository(_campusApi).current();
          final data = response.data as Data;
          final raw = data['event'];
          if (raw is! Data ||
              raw['status'] is! int ||
              DateTime.tryParse('${raw['draw_time']}') == null) {
            return {'error': '抽奖信息不完整，请到校园 → 工具箱 → 抽奖查看'};
          }
          final event = LotteryEvent.fromJson(raw);
          return {
            'source': '校园 → 工具箱 → 抽奖',
            'queried_at': DateTime.now().toIso8601String(),
            'title': hideContacts(name, event.title),
            'prize': hideContacts(name, event.prizeName),
            'draw_at': event.drawTime.toLocal().toIso8601String(),
            'state': event.statusLabel,
            if (data['joined'] is bool) 'joined': data['joined'],
            if (data['participant_count'] is int)
              'participants': data['participant_count'],
          };
        } on DioException catch (error) {
          if (error.response?.data case {'code': 'lottery_not_found'}) {
            return {'status': '校园 → 工具箱 → 抽奖暂无活动'};
          }
          rethrow;
        }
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
        if (!examsOnly && schedule.usesProviderPeriodLayout) {
          _studySlots.clear();
          if (free) {
            return {'status': _noPeriodTimes, 'action': '请按教务原节次手动核对，不能据此安排日程'};
          }
          // 研究生行号只表示排课顺序。按天查原标签，不按本科作息裁剪或补钟点。
          final rows = <Data>[];
          for (var day = DateUtils.dateOnly(range.start);
              day.isBefore(range.end) && rows.length < 30;
              day = DateUtils.addDaysToDate(day, 1)) {
            final week = schedule.getAcademicWeek(day);
            if (week == null) continue;
            for (final c in schedule.courses) {
              if (c.weekday != day.weekday ||
                  !schedule.isCourseActive(c, week)) {
                continue;
              }
              rows.add({
                'date': _day(day),
                'title': c.name,
                'section': c.periodLabel,
                'location': c.location
              });
              if (rows.length == 30) break;
            }
          }
          return {'status': '按整天列出原节次。$_noPeriodTimes', 'courses': rows};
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
