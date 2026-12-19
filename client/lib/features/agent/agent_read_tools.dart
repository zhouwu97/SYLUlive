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

Data _missing(String page) => {'status': '未同步', 'action': '请到$page同步后重试'};

extension _Reads on AgentTools {
  Future<Object> _remoteData(String name, Data args) async {
    final q = (args['query'] as String? ?? '').trim();
    switch (name) {
      case 'search_competitions':
        final r = await CompetitionRepository(dio).events(
            isFit: false, filters: {'keyword': q}, page: 1, pageSize: 8);
        return _rows(r.data['items'], [
          'id',
          'title',
          'summary',
          'target_audience',
          'registration_time_text',
          'registration_end',
          'event_start',
          'location'
        ]);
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
        final articles = await service.getArticles(pageSize: 30);
        final matches = articles.items
            .where((a) => a.title.contains(q) || a.authorDepartment.contains(q))
            .take(6);
        return [
          for (final a in matches)
            {
              'title': a.title,
              'date': a.publishDate,
              'department': a.authorDepartment,
              'id': a.id,
              if (a == matches.first)
                'text': (await service.getArticleDetail(a.id))
                    .contentText
                    .characters
                    .take(900)
                    .join()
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
    final uid = user.toString();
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
      case 'get_grades':
      case 'calculate_academics':
        final store = AcademicCacheStore(
            appUserId: uid,
            sourceAccountId: student,
            identityNamespace: edu.academicIdentityNamespace);
        final snapshot = await store.readSnapshot();
        await store.close();
        if (!current()) throw const AiEndpointException('会话已结束');
        final terms = {
          for (final term in snapshot?.terms.values ?? <AcademicTermSnapshot>[])
            term.termId:
                edu.getCachedGrades(term.year, term.semester)?.grades ??
                    term.grades.map(EduGrade.fromJson).toList()
        };
        final active = edu.getCachedGrades(
            schedule.selectedYear, schedule.selectedSemester);
        if (active != null) {
          terms['${schedule.selectedYear}_${schedule.selectedSemester}'] =
              active.grades;
        }
        final grades = terms.values.expand((v) => v).toList();
        if (grades.isEmpty) return _missing('教务 · 成绩查询');
        if (name == 'calculate_academics') {
          return AcademicCalculationEngine().calculate(grades,
              target: (args['target_gpa'] as num?)?.toDouble(),
              remainingCredits:
                  (args['remaining_credits'] as num?)?.toDouble());
        }
        final query = args['course'] as String? ?? '';
        return {
          'major': edu.major,
          'grades': [
            for (final g
                in grades.where((g) => g.name.contains(query)).take(40))
              {'name': g.name, 'score': g.scoreLabel, 'credits': g.credits}
          ]
        };
      case 'get_erke':
      case 'check_graduation_requirements':
        final cache = ErkeCacheStore(appUserId: uid, sourceAccountId: student);
        final data = await cache.loadSnapshot();
        await cache.close();
        if (!current()) throw const AiEndpointException('会话已结束');
        if (name == 'check_graduation_requirements') {
          return GraduationRequirementEngine().evaluate(
              (await edu.restoreCachedCreditRequirements())?.data,
              data?.graduation);
        }
        if (data == null) return _missing('第二课堂');
        return {
          'scope': '已同步活动记录，不含开放报名列表',
          'earned': data.graduation?.earnedTotal,
          'gap': data.graduation?.graduationGap,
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
      default:
        final store =
            PhysicalCacheStore(appUserId: uid, sourceAccountId: student);
        final now = DateTime.now();
        final year = args['year'] as String? ??
            (now.year + (now.month >= 9 ? 1 : 0)).toString();
        final result = await store.readYear(year);
        await store.close();
        if (result == null) return _missing('体测成绩页');
        return {
          'year': year,
          'grade': result['total_grade'],
          'total': result['total_score'],
          'scores':
              _rows(result['scores'], ['sub_name', 'result', 'grade', 'score'])
        };
    }
  }
}
