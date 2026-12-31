import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';
import 'package:agent_core/agent_core.dart';
import '../../models/campus_timeline.dart';
import '../../services/request_id.dart';
import 'agent_attachment.dart';
import 'agent_consent.dart';
import 'agent_figures.dart'
    show agentDeviceHistorySources, archivedAgentAnswer, expiredAgentFigure;
import 'agent_memory.dart' show recallName;
import 'agent_skills.dart';
import 'agent_store.dart';
import 'agent_study.dart';
import 'figure/blocks.dart' show traceArchiveMarkers, legacyStudyOffsets;
import 'lesson.dart';

part 'agent_step.dart';
part 'agent_follow_ups.dart';

String weekday(DateTime day) => '周${'一二三四五六日'[day.weekday - 1]}';
String clock(DateTime date) => date.toIso8601String().substring(11, 16);

class AgentTurn {
  AgentTurn(this.question,
      {this.photos = const [],
      this.file,
      this.attachmentOnly = false,
      this.lostPhotos = 0,
      this.lostFile,
      this.fromInput = false});
  final String question;
  // 仅在发起本轮请求时明确知道是否单独发送附件，不解析问题文案。
  final bool attachmentOnly;
  // 只在当前对话内标记输入框里的原话。历史、题卡和快捷追问不能推断为本人手输。
  final bool fromInput;
  bool get plainInput =>
      fromInput &&
      !attached &&
      !lost &&
      replyTo == null &&
      study == null &&
      lesson == null &&
      !deviceData &&
      !hasProposal &&
      receipts.isEmpty &&
      queries.isEmpty &&
      steps.every((s) => s.name == recallName);

  StudyPath? study;

  // 只为被点击的回复分配标识。重试、重开对话时按引用回到原图，不另存图或数据。
  String? _anchor;
  String? replyTo;
  int? figureAt;
  void linkSource(AgentTurn source, {int? offset}) {
    replyTo = source._anchor ??= RequestId.newId();
    // 受限图和推演在存档中会缩成摘要，沿用存档中的位置。
    if (offset != null) {
      figureAt = archivedAgentAnswer(source.answer.substring(0, offset)).length;
    }
  }

  int? selectedFigure(AgentTurn source) =>
      replyTo != null && replyTo == source._anchor ? figureAt : null;

  // 选择旧图时，分支外更新的同名文件仍会使原来的答复失效。
  final replacedFiles = <String>{};
  String? get fileName => file?.name ?? lostFile;
  List<AgentTurn> branchBefore(List<AgentTurn> past, {AgentTurn? retry}) {
    var target = replyTo;
    var afterRetry = retry != null;
    final seen = <String>{};
    final kept = <AgentTurn>[];
    for (final old in past.reversed) {
      if (old == retry) {
        afterRetry = false;
        continue;
      }
      if (!old.done || old.error != null) continue;
      final skip = afterRetry || target != null && old._anchor != target;
      if (old.fileName case final name? when seen.add(name) && skip) {
        replacedFiles.add(name);
      }
      if (skip) continue;
      kept.add(old);
      target = old.replyTo;
    }
    return kept.reversed.toList();
  }

  // 题卡操作会把原题、选项或成绩写进问题，不能脱离其来源重发。
  bool get quotesCard => switch (study?.intent) {
        StudyIntent.hint || StudyIntent.explain || StudyIntent.next => true,
        _ => false,
      };

  // 自动识别的是回复中的卡片，重试仍按生成它之前的原始输入取历史。
  StudyPath? inputStudy(AgentTurn? previous) {
    if (study?.intent != StudyIntent.other) return study;
    return attached ? null : previous?.study;
  }

  int? lesson;
  List<int>? mistakes;
  final studyProgress = <String, List<int>>{};
  // 把点题事件挂在点选时的最新轮，不持有原轮或成绩，不持久化。
  // 此后有新提问就自然失效，回看旧题时重新点选才能恢复。
  final _questionSource = Object();
  ({Object source, int offset, int index})? _focus;
  void focusQuestion(AgentTurn source, int offset, int? index) {
    _focus = index == null
        ? null
        : (source: source._questionSource, offset: offset, index: index);
  }

  int? focusedIndex(AgentTurn source, int offset) {
    final focus = _focus;
    return focus != null &&
            identical(focus.source, source._questionSource) &&
            focus.offset == offset
        ? focus.index
        : null;
  }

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
  // 补回讲解只适用于同一收件人已看过的普通材料，不扩展到个人来源和操作记录。
  bool canShareTeaching(String? target) =>
      (attached || lost) &&
      lesson == null &&
      sourcesKnown &&
      !needsConsent(target) &&
      !deviceData &&
      !summaryOnlyAnswer &&
      memorySources.isEmpty &&
      !quotesCard &&
      replyTo == null &&
      !hasProposal &&
      receipts.isEmpty;

  bool canResend(String? target, AgentAccess access) =>
      sourcesKnown &&
      !lost &&
      file?.fullText != true &&
      (!needsConsent(target) || access.allowed);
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

  List<Uint8List> get imageBytes => [
        for (final photo in photos) photo.bytes,
        ...?file?.pageImages.values,
      ];
  int get imageCount => photos.length + (file?.pageImages.length ?? 0);

  Data get userMessage => buildUserMessage(fileOverview: true);

  Data buildUserMessage(
      {required bool fileOverview,
      String? pdfReading,
      List<Data> pdfImages = const []}) {
    final text = file == null
        ? question
        : '$question\n\n${file!.messageFor(photos.length, overview: fileOverview, pdfReading: pdfReading, directImages: pdfImages.isNotEmpty)}';
    return {
      'role': 'user',
      'content': imageCount == 0 && pdfImages.isEmpty
          ? text
          : [
              {'type': 'text', 'text': text},
              for (final bytes in imageBytes)
                {
                  'type': 'image_url',
                  'image_url': {
                    'url': 'data:image/jpeg;base64,${base64Encode(bytes)}'
                  }
                },
              ...pdfImages,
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
          if (imageCount + lostPhotos > 0)
            '（当时附有 ${imageCount + lostPhotos} 张照片，未随历史保留）',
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

  // 进度键以围栏起点开头。同题可重复出现，不能只按题面认领成绩。
  static Map<String, List<int>> _alignedStudy(
      Map progress, Map<int, int> offsets,
      {String? legacy}) {
    // 旧档中摘要前的位置仍可靠。摘要后仅凭唯一的内容键还原，受限图已丢失则不猜。
    var boundary = -1;
    Map<String, int> unique = const {};
    if (legacy != null) {
      for (final marker in [expiredAgentFigure, ...traceArchiveMarkers]) {
        final at = legacy.startsWith(marker) ? 0 : legacy.indexOf('\n$marker');
        if (at >= 0 && (boundary < 0 || at < boundary)) boundary = at;
      }
      if (boundary >= 0 && !legacy.contains(expiredAgentFigure)) {
        unique = legacyStudyOffsets(legacy, boundary);
      }
    }
    final result = <String, List<int>>{};
    for (final entry in progress.entries) {
      final key = entry.key, value = entry.value;
      if (key is! String || value is! List || !value.every((i) => i is int)) {
        continue;
      }
      final slash = key.indexOf('/');
      if (slash <= 0) continue;
      final old = int.tryParse(key.substring(0, slash));
      if (old == null) continue;
      final suffix = key.substring(slash);
      final shifted = boundary >= 0 && old >= boundary;
      final offset = offsets[shifted ? unique[suffix] : old];
      if (offset == null) continue;
      final slot = '$offset$suffix';
      if (shifted && result.containsKey(slot)) {
        // 同一题组原位置和重开位置各有一份记录时，不按写入顺序猜测。
        result.remove(slot);
        unique.remove(suffix);
      } else {
        result[slot] = value.cast<int>();
      }
    }
    return result;
  }

  Data _storedAnswer() {
    final offsets = studyProgress.isEmpty ? null : <int, int>{};
    final stored = archivedAgentAnswer(answer, retainedOffsets: offsets);
    return {
      'answer': stored,
      if (offsets != null) ...{
        'study': _alignedStudy(studyProgress, offsets),
        'studyAligned': true,
      },
    };
  }

  /// 存入本机历史。思考过程、照片和文件正文不保存，提案过期后也不能再执行。
  Data toJson() => {
        'question': question,
        ..._storedAnswer(),
        if (_anchor != null) 'anchor': _anchor,
        if (replyTo != null) 'replyTo': replyTo,
        if (figureAt != null) 'figureAt': figureAt,
        if (study != null) 'studyPath': study!.toJson(),
        if (lesson != null) 'lesson': lesson,
        if (mistakes != null) 'mistakes': mistakes,
        'ms': elapsed.inMilliseconds,
        'photos': imageCount + lostPhotos,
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
    final offsets = data['study'] is Map ? <int, int>{} : null;
    final turn = AgentTurn(data['question'],
        lostPhotos: data['photos'], lostFile: data['file'])
      ..watch.stop()
      ..done = true
      ..answer = archivedAgentAnswer(data['answer'], retainedOffsets: offsets)
      .._anchor = data['anchor']
      ..replyTo = data['replyTo']
      ..figureAt = data['figureAt']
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
    if (offsets != null) {
      turn.studyProgress.addAll(_alignedStudy(data['study'], offsets,
          legacy: data['studyAligned'] == true ? null : data['answer']));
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
      if (sources
          case {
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
      final inherited = study?.intent == StudyIntent.follow;
      if (study == null || inherited || study?.intent == StudyIntent.other) {
        study = StudyPath.forExercise(answer, material: attached) ??
            (inherited ? study : null);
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
