import 'dart:async';
import 'dart:convert';
import 'package:agent_core/agent_core.dart';
import '../../models/campus_timeline.dart';
import 'agent_attachment.dart';
import 'agent_consent.dart';
import 'agent_figures.dart' show agentDeviceHistorySources, archivedAgentAnswer;
import 'agent_memory.dart' show recallName;
import 'agent_skills.dart';
import 'agent_store.dart';
import 'agent_study.dart';
import 'lesson.dart';

String weekday(DateTime day) => '周${'一二三四五六日'[day.weekday - 1]}';
String clock(DateTime date) => date.toIso8601String().substring(11, 16);

String stepSummary(String name, Object? result) {
  if (result == null || result is Map && result.containsKey('error')) {
    return result is Map ? '${result['error']}' : '失败';
  }
  if (name == loadSkillName) return '';
  if (result case {'status': String status}) return status;
  if (result case {'free_count': int free, 'unknown_count': int unknown}) {
    return '$free 台空闲反馈，$unknown 台无反馈';
  }
  if ((name, result)
      case (
        'get_erke',
        {'earned': num earned, 'required': num required, 'count': int count}
      )) {
    return '$earned / $required 学分 · $count 项活动';
  }
  if (result case {'sides': List sides}) {
    final idle = sides.where((s) => s['available'] == true).length;
    return '${sides.length} 个机位 · $idle 个可用';
  }
  if (result case {'items': List items}) return '${items.length} 条';
  if (result case {'rows': List rows}) {
    return '${result['count'] ?? rows.length} 行';
  }
  if (name == 'calculate_academics' && result is Map) {
    final gpa = result['gpa'];
    return gpa is num ? gpa.toStringAsFixed(2) : '无可计算课程';
  }
  if (result case {'modules': List modules}) {
    final short = modules.where((m) {
      final gap = m['gap'];
      return m['optional'] != true && gap is num && gap > 0;
    }).length;
    return short == 0 ? '学分已满足' : '学分差 $short 类';
  }
  if (result case {'count': int count}) {
    return '$count ${name == 'get_grades' ? '门' : '项'}';
  }
  if (result case {'total': Object total}) return '$total 分';
  if (result case {'slots': List slots}) return '${slots.length} 段';
  if (result case {'canteens': List places, 'dishes': List dishes}) {
    return '${places.length + dishes.length} 条';
  }
  final rows = result is Map
      ? result['grades'] ?? result['activities'] ?? result['scores']
      : result;
  if (rows is! List) return '完成';
  if (name == 'get_schedule' && rows.isNotEmpty) {
    final day = DateTime.parse(rows.first['from']);
    final single = rows.every((e) =>
        e['from'].substring(0, 10) == rows.first['from'].substring(0, 10));
    return '${single ? '${weekday(day)} ' : ''}${rows.length} 节课';
  }
  final unit = switch (name) {
    'get_schedule' => '节课',
    'get_exams' => '场',
    'get_personal_calendar' => '个日程',
    _ => '条'
  };
  return '${rows.length} $unit';
}

/// 数据来自学校还是本机缓存，非学校数据返回空。
String stepSource(Object? result) => switch (result) {
      {'source': 'cache', 'refresh_error': String reason} =>
        '使用缓存（${reason.split('，').first}）',
      {'source': 'live'} => '学校最新数据',
      _ => ''
    };

/// 本步查了什么，参数不完整时返回空，由工具自身报告错误。
String stepQuery(Data args) {
  final from = DateTime.tryParse('${args['from']}')?.toLocal();
  final to = DateTime.tryParse('${args['to']}')?.toLocal();
  String day(DateTime d) => '${d.month} 月 ${d.day} 日';
  String? range;
  if (from != null && to != null) {
    // 结束时间不含在内，次日零点应显示为前一天。
    final last = day(to.subtract(const Duration(seconds: 1)));
    range = day(from) == last ? last : '${day(from)}至 $last';
  }
  return [
    range,
    if (args['minutes'] case final int minutes when minutes > 1)
      '至少 $minutes 分钟',
    args['query'] ?? args['course'] ?? args['title'],
    args['category'],
    if (args['floor'] != null) '${args['floor']} 楼',
    if (args['position'] != null) '${args['position']} 号位',
    if (args['scan'] == true) '确认后扫码',
    switch (args['view']) {
      'programs' => '程序和价格',
      'orders' => '本人进度',
      'devices' => '已登记机位',
      _ => null,
    },
    if (args['year'] != null) '${args['year']} 学年',
    if (args['target_gpa'] != null) '目标 ${args['target_gpa']}',
  ].nonNulls.where((v) => '$v'.trim().isNotEmpty).join('，');
}

List<String> followUps(List<AgentTurn> turns, {bool visual = true}) {
  final turn = turns.last;
  if (!turn.done || turn.error != null) return const [];
  if (turn.study case final path?) {
    final quiz = turn.answer.contains('<quiz ');
    return [
      if (!quiz && path.intent != StudyIntent.hint) '出几道同类练习题',
      if (path.intent != StudyIntent.hint &&
          path.intent != StudyIntent.practice)
        '换个例子讲讲',
    ];
  }
  final names = turn.steps.where((s) => s.success == true).map((s) => s.name);
  // 仅用本机记录的成功调用判断已经覆盖的时间范围与明细。
  // 不从措辞猜测意图。旧记录没有查询参数时，宁可少给建议。
  final recent = turns.reversed.take(3);
  final queries = recent.expand((t) => t.queries);
  Iterable<Map> arguments(String name) sync* {
    for (final query in queries) {
      if (query['name'] != name || query['arguments'] is! String) continue;
      try {
        final args = jsonDecode(query['arguments']);
        if (args is Map) yield args;
      } on FormatException {
        // 早期记录可能缺少完整参数。
      }
    }
  }

  final now = DateTime.now();
  DateTime day(int offset) => DateTime(now.year, now.month, now.day + offset);
  bool covered(String name, int start, int days) => arguments(name).any((args) {
        final from = DateTime.tryParse('${args['from']}')?.toLocal();
        final to = DateTime.tryParse('${args['to']}')?.toLocal();
        if (from == null || to == null || !to.isAfter(from)) return false;
        // 单日与整周是不同的问题。以查询起止日判断，不依赖具体小时。
        final first = day(start);
        final last = day(start + days - 1);
        return !from.isBefore(first) &&
            from.isBefore(day(start + 1)) &&
            to.isAfter(last) &&
            !to.isAfter(day(start + days));
      });
  final asked = recent.map((t) => t.question.trim()).toSet();
  List<String> suggest(List<String> items) =>
      items.where((s) => !asked.contains(s)).take(2).toList();

  // 旧记录不再保留筛选条件，恢复后不猜测刚才查过的范围。
  bool hasScope(String name) =>
      !turn.queries.any((q) => q['name'] == name && q['arguments'] == null);
  if (names.contains('get_erke')) {
    return suggest([
      if (visual &&
          turn.answer.contains('```figure') &&
          turn.answer.contains(RegExp(r'<chart\s+type="bar"')) &&
          turn.answer.contains(RegExp(r'data_\d+_get_erke\b')))
        '重新查二课学分，画成折线图',
      if (hasScope('get_erke') &&
          !arguments('get_erke').any((a) => a.containsKey('category')))
        '我还差哪几项学分？',
      if (hasScope('get_erke') &&
          !arguments('get_erke')
              .any((a) => a.containsKey('offset') || a.containsKey('query')))
        '我最近参加了哪些活动？',
    ]);
  }
  if (names.contains('get_laundry_status') &&
      hasScope('get_laundry_status') &&
      !arguments('get_laundry_status').any((a) => a['view'] == 'orders')) {
    return suggest(['我的洗衣进度怎么样了？']);
  }
  if (names.contains('find_free_slots') &&
      arguments('find_free_slots').isNotEmpty) {
    return suggest([
      if (!covered('find_free_slots', 2, 1)) '后天呢？',
      if (!covered('find_free_slots', 1 - now.weekday, 7)) '这周哪天最空？',
    ]);
  }
  if (names.contains('get_exams') && arguments('get_exams').isNotEmpty) {
    return suggest(['按考试时间帮我排个复习顺序']);
  }
  if (names.contains('search_competitions') &&
      arguments('search_competitions').any((a) => !a.containsKey('query'))) {
    return suggest(['这些竞赛有哪些报名限制？']);
  }
  if (names.contains('get_schedule') &&
      arguments('get_schedule').isNotEmpty &&
      !covered('get_schedule', 1, 1)) {
    return suggest(['明天的课呢？']);
  }
  return const [];
}

class AgentStep {
  AgentStep(this.label, {required this.name, this.query = '', this.round = 0});
  final String label, name, query;
  final started = DateTime.now();
  final int round;
  final watch = Stopwatch()..start();
  bool? success;
  String detail = '进行中', source = '';

  /// 未授权或中途停止，不算失败。
  bool skipped = false;

  /// 从历史恢复，没有用时。
  bool saved = false;
  bool get failed => success == false && !skipped;

  /// 载入技能和参考记忆只是准备，不算查过资料。
  bool get guide => name == loadSkillName || name == recallName;
  void finish(bool ok) {
    watch.stop();
    success = ok;
    detail = ok ? '完成' : '失败';
  }
}

class AgentTurn {
  AgentTurn(this.question,
      {this.photos = const [], this.file, this.lostPhotos = 0, this.lostFile});
  final String question;
  StudyPath? study;
  int? lesson;
  List<int>? mistakes;
  final studyProgress = <String, List<int>>{};
  final List<AgentPhoto> photos;
  final AgentFile? file;

  /// 从历史恢复的轮次只留照片数量和文件名。
  final int lostPhotos;
  final String? lostFile;
  bool get lost => lostPhotos > 0 || lostFile != null;
  Duration? _elapsed;
  Duration get elapsed => _elapsed ?? watch.elapsed;

  /// 首次使用时等待用户选择是否开启记忆，停止时没有值。
  Completer<bool?>? memoryAsk;
  final remembered = <Remembered>[];
  bool _hadProposal = false;
  bool get lostProposal => _hadProposal && proposals.isEmpty;
  final watch = Stopwatch()..start();
  final access = TurnAccess();
  final steps = <AgentStep>[];
  final cards = <String, Object>{};
  final proposals = <Proposal>[];
  Completer<String>? pendingReceipt;
  final receipts = <Data>[];
  String? waitMessage;
  String? recipient;
  final queries = <Data>[];

  static const _devices = agentDeviceHistorySources;

  // 设备反馈与标价有时效。明细只在本轮交付，历史保留可核对的来源，
  // 没有经过当前投影的旧缓存同样不能带着整页记录再次出站。
  static bool _summaryOnly(Object? name) =>
      _devices.contains(name) || name == 'get_erke';

  static Data _historyQuery(Data query, {bool inMemory = false}) {
    final name = query['name'];
    if (!_summaryOnly(name)) return query;
    final data = query['data'];
    return {
      'name': name,
      'queried_at': query['queried_at'],
      // 当前界面能按已查范围去重。持久化与读取旧档均只保留允许的字段。
      if (inMemory) 'arguments': query['arguments'],
      'data': _devices.contains(name)
          ? {'source': '历史设备查询，当前情况需要重新查询'}
          : {
              if (data is Map && data.containsKey('count'))
                'scope': '活动数量按当时的查询条件统计，明细和筛选条件未回放',
              if (data is Map)
                for (final key in [
                  'source',
                  'synced_at',
                  'refresh_error',
                  'partial',
                  'year',
                  'earned',
                  'required',
                  'gap',
                  'percentage',
                  'count',
                ])
                  if (data.containsKey(key)) key: data[key],
            }
    };
  }

  // 只留实际执行成功的查询。重建协议时不允许旧记录插入角色、指令或推理。
  void captureQueries(List<Data> history, bool Function(String) readable) {
    if (attached) return;
    final results = <Data>[];
    final completed = steps.where((s) => s.success == true).toList();
    for (var i = 1; i < history.length; i++) {
      final calls = history[i]['tool_calls'];
      if (calls is! List) continue;
      for (final call in calls) {
        final row = history[++i];
        final fn = call['function'];
        final name = fn['name'] as String;
        if (!readable(name) || row['tool_call_id'] != call['id']) continue;
        final result = jsonDecode(row['content']);
        if (result is Map) result.remove('figure_ref');
        if (result is Map &&
            (result.containsKey('error') ||
                result['reused'] == true ||
                result['already_queried'] == true ||
                result['status'] != null)) {
          continue;
        }
        final step = completed.where((s) => s.name == name).firstOrNull;
        if (step == null) continue;
        completed.remove(step);
        results.add({
          'name': name,
          'arguments': fn['arguments'],
          'queried_at': step.started.toIso8601String(),
          'data': result,
        });
      }
    }
    var left = 16384;
    for (final query in results.reversed) {
      final retained = _historyQuery(query, inMemory: true);
      final size = utf8.encode(jsonEncode(retained)).length;
      if (size > left) continue;
      queries.insert(0, retained);
      left -= size;
    }
  }

  bool personal = false;
  bool deviceData = false;
  bool sourcesKnown = true;
  bool needsConsent(String? target) => personal || recipient != target;
  bool canResend(String? target, AgentAccess access) =>
      sourcesKnown && !lost && (!needsConsent(target) || access.allowed);
  final memorySources = <int>{};
  bool get hasProposal => proposals.isNotEmpty || _hadProposal;
  final thoughts = <int, String>{};
  int round = 0;
  final missing = <String, List<String>>{};
  final sourceNotes = <String, String>{};
  Iterable<String> get notices => missing.values.expand((e) => e).toSet();
  List<CampusTimelineItem> busy = [];
  String answer = '';
  String? error;
  bool done = false;

  Data get userMessage {
    final text = file == null ? question : '$question\n\n${file!.message}';
    return {
      'role': 'user',
      'content': photos.isEmpty
          ? text
          : [
              {'type': 'text', 'text': text},
              for (final photo in photos)
                {
                  'type': 'image_url',
                  'image_url': {
                    'url': 'data:image/jpeg;base64,${base64Encode(photo.bytes)}'
                  }
                }
            ]
    };
  }

  bool get attached => photos.isNotEmpty || file != null;

  // 明细也会出现在模型写的正文里。附件轮没有查询快照，旧记录也会缺步骤。
  // 只看本轮实际读过的来源，不能因为追问继承了授权标记而丢掉后续普通回答。
  bool get summaryOnlyAnswer =>
      steps.any((s) => s.success == true && _summaryOnly(s.name)) ||
      queries.any((q) => _summaryOnly(q['name']));

  // 同一轮里，模型可能把刚查到的明细填入其他工具的参数，结果也会转述它。
  List<Data> get replayQueries => summaryOnlyAnswer
      ? queries.where((q) => _summaryOnly(q['name'])).toList()
      : queries;

  List<Data> history(
      {String? historyAnswer, List<Data> replay = const [], int index = 0}) {
    if (!done || error != null) return const [];
    final checked = {
      for (final step in steps)
        if (step.success == true &&
            !step.guide &&
            !step.name.startsWith('propose_') &&
            !replay.any((q) => q['name'] == step.name))
          step.label
    };
    return [
      {
        'role': 'user',
        'content': [
          if (study?.intent == StudyIntent.next)
            '〔上次已继续学习，成绩和错题未重发〕'
          else
            question,
          if (photos.isNotEmpty || lostPhotos > 0)
            '（当时附有 ${photos.length + lostPhotos} 张照片，未随历史保留）',
          if (file?.name ?? lostFile case final name?) '（当时附有文件《$name》，未随历史保留）',
        ].join('\n')
      },
      for (final (i, query) in replay.indexed) ...[
        {
          'role': 'assistant',
          'content': '',
          'tool_calls': [
            {
              'id': 'history_${index}_$i',
              'type': 'function',
              'function': {
                'name': query['name'],
                // 本机追问去重用的机位和活动筛选条件不随历史摘要出站。
                'arguments':
                    _summaryOnly(query['name']) ? '{}' : query['arguments']
              }
            }
          ]
        },
        {
          'role': 'tool',
          'tool_call_id': 'history_${index}_$i',
          'content': jsonEncode(
              {'queried_at': query['queried_at'], 'data': query['data']})
        },
      ],
      {
        'role': 'assistant',
        'content': summaryOnlyAnswer
            ? '〔上次回答涉及限本轮查看的数据，明细需要重新查询〕'
            : archivedAgentAnswer(historyAnswer ?? answer)
      },
      if (checked.isNotEmpty)
        {
          'role': 'system',
          'content': '上一轮已查过：${checked.join('、')}。结果未随历史保留，需要具体数据时重新查询。'
        },
    ];
  }

  /// 存入本机历史。思考过程、照片和文件正文不保存，提案过期后也不能再执行。
  Data toJson() => {
        'question': question,
        'answer': archivedAgentAnswer(answer),
        if (study != null) 'studyPath': study!.toJson(),
        if (lesson != null) 'lesson': lesson,
        if (mistakes != null) 'mistakes': mistakes,
        if (studyProgress.isNotEmpty) 'study': studyProgress,
        'ms': elapsed.inMilliseconds,
        'photos': photos.length + lostPhotos,
        'file': file?.name ?? lostFile,
        'proposal': hasProposal,
        if (sourcesKnown)
          'context': {
            'personal': personal,
            if (deviceData) 'devices': true,
            if (recipient != null) 'recipient': recipient,
            if (replayQueries case final saved when saved.isNotEmpty)
              'queries': [for (final query in saved) _historyQuery(query)],
            'memories': memorySources.toList(),
          },
        'steps': [
          for (final s in steps)
            {
              'label': s.label,
              'name': s.name,
              'query': s.name == recallName ||
                      summaryOnlyAnswer ||
                      _summaryOnly(s.name)
                  ? ''
                  : s.query,
              'round': s.round,
              'ok': s.success,
              'skipped': s.skipped,
              'detail': _devices.contains(s.name) ? '' : s.detail,
              'source': _devices.contains(s.name) ? '' : s.source
            }
        ],
        'cards': cards,
        'missing': missing,
        'sources': sourceNotes,
        'busy': [for (final b in busy) b.toJson()],
        'results': [...receipts],
      };

  factory AgentTurn.fromJson(Map data) {
    final turn = AgentTurn(data['question'],
        lostPhotos: data['photos'], lostFile: data['file'])
      ..watch.stop()
      ..done = true
      ..answer = archivedAgentAnswer(data['answer'])
      ..lesson = data['lesson']
      ..mistakes = (data['mistakes'] as List?)?.cast<int>()
      .._elapsed = Duration(milliseconds: data['ms'])
      .._hadProposal = data['proposal']
      ..busy = [
        for (final b in data['busy'])
          CampusTimelineItem(
              type: CampusTimelineType.values.byName(b['type']),
              title: b['title'],
              startAt: DateTime.parse(b['start_at']),
              endAt: DateTime.parse(b['end_at']),
              allDay: b['all_day'],
              location: b['location'],
              sourceType: b['source_type'],
              sourceId: b['source_id'],
              importance: b['importance'],
              editable: false)
      ];
    final sources = data['context'];
    if (data['studyPath'] case final Map path) {
      turn.study = StudyPath.fromJson(path);
    } else if (turn.lesson == null) {
      turn.study = StudyPath.forExercise(turn.answer, material: turn.lost);
    }
    if (data['study'] case final Map progress) {
      for (final entry in progress.entries) {
        final value = entry.value;
        if (value is List && value.every((i) => i is int)) {
          turn.studyProgress[entry.key] = value.cast<int>();
        }
      }
    }
    turn.sourcesKnown = sources != null;
    if (sources != null) {
      turn.personal = sources['personal'];
      turn.deviceData = sources['devices'] == true ||
          (data['steps'] as List)
              .any((s) => s['ok'] == true && _devices.contains(s['name']));
      turn.recipient = sources['recipient'];
      turn.queries.addAll(
          List<Data>.from(sources['queries'] ?? const []).map(_historyQuery));
      turn.deviceData |= turn.queries.any((q) => _devices.contains(q['name']));
      turn.memorySources.addAll(List<int>.from(sources['memories']));
    }
    turn.receipts.addAll(List<Data>.from(data['results']));
    for (final s in data['steps']) {
      turn.steps.add(AgentStep(s['label'],
          name: s['name'],
          query: s['name'] == recallName || _summaryOnly(s['name'])
              ? ''
              : s['query'],
          round: s['round'])
        ..finish(s['ok'])
        ..saved = true
        ..skipped = s['skipped']
        ..detail = _devices.contains(s['name']) ? '' : s['detail']
        ..source = _devices.contains(s['name']) ? '' : s['source']);
    }
    turn.cards.addAll(Map<String, Object>.from(data['cards']));
    turn.sourceNotes.addAll(Map<String, String>.from(data['sources']));
    (data['missing'] as Map).forEach(
        (name, value) => turn.missing['$name'] = List<String>.from(value));
    return turn;
  }

  void record(String name, Object? result) {
    cards.remove(name);
    missing.remove(name);
    if (name == 'find_free_slots' && result is Map && result['slots'] is List ||
        (name == 'get_schedule' || name == 'get_exams') && result is List) {
      cards[name] = result!;
    }
    if (result is Map) {
      if (const {'get_water_status', 'get_dryer_status', 'get_laundry_status'}
          .contains(name)) {
        missing[name] = ['宿舍设备'];
        return;
      }
      // 步骤收起后仍显示实际来源，毕业要求按系统分别标注。
      final sources = result['sources'];
      for (final source in schoolSources[name] ?? const <String>[]) {
        final data = sources is Map ? sources[source] : result;
        final label = switch (source) {
          'grades' => '成绩',
          'credit_requirements' => '学分要求',
          'erke' => '第二课堂',
          _ => '体测'
        };
        if (data case {'source': 'cache', 'refresh_error': String reason}) {
          sourceNotes[source] = '$label · $reason';
        } else if (data case {'source': 'live', 'synced_at': String date}) {
          sourceNotes[source] = '$label · 学校实时数据（$date）';
        }
      }
      if (sources case {
        'academic_situation': {'source': 'cache', 'synced_at': String date}
      }) {
        sourceNotes['academic_situation'] = '官方绩点未更新，使用 $date 的缓存';
      }
      missing[name] = [
        if (name == 'get_erke' &&
            result['status'] != '未同步' &&
            (result['action'] != null || result['partial'] != null))
          '二课分',
        if (result['status'] == '未同步')
          switch (name) {
            'get_exams' => '考试安排',
            'get_erke' => '第二课堂',
            'get_physical_tests' => '体测成绩',
            'get_grades' || 'calculate_academics' => '成绩',
            _ => '课表'
          },
        if (result['exams'] != null) '考试安排',
        if (result['credits'] is String) '学分要求',
        if (result['erke'] is String) '第二课堂'
      ];
    }
  }

  void cancelWait() {
    access.cancel();
    if (pendingReceipt case final wait? when !wait.isCompleted) {
      wait.complete('已停止');
    }
    if (memoryAsk case final ask? when !ask.isCompleted) ask.complete(null);
  }

  void finish({String? failure}) {
    watch.stop();
    cancelWait();
    done = true;
    error = failure;
    if (failure == null && lesson == null) {
      // 每份新题单或推演按实际回复划分。普通追问保留上一份上下文。
      if (study == null || study?.intent == StudyIntent.follow) {
        study = StudyPath.forExercise(answer, material: attached) ?? study;
      }
    }
    for (final step in steps.where((s) => s.success == null)) {
      step
        ..finish(false)
        ..skipped = true
        ..detail = '未完成';
    }
  }
}
