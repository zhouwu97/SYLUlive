import 'dart:convert';
import 'package:agent_core/agent_core.dart';
import '../../models/campus_timeline.dart';
import 'agent_attachment.dart';
import 'agent_consent.dart';

String weekday(DateTime day) => '周${'一二三四五六日'[day.weekday - 1]}';
String clock(DateTime date) => date.toIso8601String().substring(11, 16);

String stepSummary(String name, Object? result) {
  if (result == null || result is Map && result.containsKey('error')) {
    return '失败';
  }
  if (result case {'status': String status}) return status;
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

List<String> followUps(Iterable<String> names) {
  if (names.contains('find_free_slots')) return ['后天呢？', '这周哪天最空？'];
  if (names.contains('get_exams')) return ['哪门最近？'];
  if (names.contains('search_competitions')) return ['哪些适合大一？'];
  if (names.contains('get_schedule')) return ['明天的课呢？'];
  return const [];
}

class AgentStep {
  AgentStep(this.label, {required this.name});
  final String label, name;
  final watch = Stopwatch()..start();
  bool? success;
  String detail = '完成';
  void finish(bool ok) {
    watch.stop();
    success = ok;
    if (!ok) detail = '失败';
  }
}

class AgentTurn {
  AgentTurn(this.question, {this.photos = const [], this.file});
  final String question;
  final List<AgentPhoto> photos;
  final AgentFile? file;
  final watch = Stopwatch()..start();
  final access = TurnAccess();
  final steps = <AgentStep>[];
  final cards = <String, Object>{};
  final proposals = <Proposal>[];
  final thoughts = <int, String>{};
  final missing = <String, List<String>>{};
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

  List<Data> get history => !done || error != null
      ? const []
      : [
          {'role': 'user', 'content': question},
          {'role': 'assistant', 'content': answer},
        ];

  void record(String name, Object? result) {
    cards.remove(name);
    missing.remove(name);
    if (name == 'find_free_slots' && result is Map && result['slots'] is List ||
        (name == 'get_schedule' || name == 'get_exams') && result is List) {
      cards[name] = result!;
    }
    if (result is Map) {
      missing[name] = [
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

  void finish({String? failure}) {
    watch.stop();
    access.cancel();
    done = true;
    error = failure;
    for (final step in steps.where((s) => s.success == null)) {
      step.finish(false);
    }
  }
}
