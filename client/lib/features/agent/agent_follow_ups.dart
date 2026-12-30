part of 'agent_turn.dart';

List<String> followUps(List<AgentTurn> turns, {bool visual = true}) {
  final turn = turns.last;
  if (!turn.done || turn.error != null) return const [];
  if (turn.study case final path? when path.intent != StudyIntent.follow) {
    final quiz = turn.answer.contains('<quiz ');
    return [
      if (!quiz && path.intent != StudyIntent.hint) '出几道同类练习题',
      if (path.intent != StudyIntent.hint &&
          path.intent != StudyIntent.practice)
        '换个例子讲讲',
    ];
  }
  // 仅用本机记录的成功调用判断已经覆盖的时间范围与明细。
  // 不从措辞猜测意图。旧记录没有查询参数时，宁可少给建议。
  final recent = turns.reversed.take(3);
  final queries = recent.expand((t) => t.queries);
  Iterable<Map> arguments(String name, {bool currentOnly = false}) sync* {
    for (final query in currentOnly ? turn.queries : queries) {
      if (query['name'] != name || query['arguments'] is! String) continue;
      try {
        final args = jsonDecode(query['arguments']);
        if (args is Map) yield args;
      } on FormatException {
        // 早期记录可能缺少完整参数。
      }
    }
  }

  // 继承学习上下文时，只凭本轮成功且有查询条件的工具给建议。旧轮仅用于去重。
  final names = {
    for (final step in turn.steps)
      if (step.success == true &&
          (turn.study == null ||
              arguments(step.name, currentOnly: true).isNotEmpty))
        step.name,
  };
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
      arguments('search_competitions', currentOnly: turn.study != null)
          .any((a) => !a.containsKey('query'))) {
    return suggest(['这些竞赛有哪些报名限制？']);
  }
  if (names.contains('get_schedule') &&
      arguments('get_schedule').isNotEmpty &&
      !covered('get_schedule', 1, 1)) {
    return suggest(['明天的课呢？']);
  }
  return const [];
}
