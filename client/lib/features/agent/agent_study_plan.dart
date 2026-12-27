part of 'agent_tools.dart';

const _maxStudyTasks = 14 * 3;
const _planTitle = {'type': 'string', 'minLength': 1, 'maxLength': 160};

class AgentStudyTask {
  AgentStudyTask._(this.title, this.range, this.inSlot);
  final String title;
  final DateTimeRange range;
  final bool inSlot;
  bool selected = false;
  String? outcome;
}

class AgentStudyPlan {
  AgentStudyPlan._(this.title, this.tasks);
  final String title;
  final List<AgentStudyTask> tasks;

  factory AgentStudyPlan.parse(Data args, List<DateTimeRange> slots) {
    String title(Object? raw) {
      if (raw is! String ||
          raw.trim().isEmpty ||
          raw.trim().runes.length > 160) {
        throw const FormatException();
      }
      return raw.trim();
    }

    DateTime minute(Object? raw) {
      if (raw is! String || raw.length < 16) throw const FormatException();
      final value = DateTime.parse(raw).toLocal();
      // 不把溢出的日期或未显示的秒数写入日历。
      if (_stamp(value) != raw.substring(0, 16).replaceFirst('T', ' ') ||
          value.second != 0 ||
          value.millisecond != 0 ||
          value.microsecond != 0) {
        throw const FormatException();
      }
      return value;
    }

    final rows = args['tasks'];
    if (rows is! List || rows.isEmpty || rows.length > _maxStudyTasks) {
      throw const FormatException();
    }
    final tasks = <AgentStudyTask>[];
    final counts = <DateTime, int>{};
    for (final row in rows) {
      if (row is! Map) throw const FormatException();
      final start = minute(row['start']), end = minute(row['end']);
      final day = DateUtils.dateOnly(start);
      if (!end.isAfter(start) ||
          end.difference(start) > const Duration(hours: 2) ||
          !DateUtils.isSameDay(start, end) ||
          counts.update(day, (n) => n + 1, ifAbsent: () => 1) > 3) {
        throw const FormatException();
      }
      tasks.add(AgentStudyTask._(
          title(row['title']),
          DateTimeRange(start: start, end: end),
          slots.any((s) => !start.isBefore(s.start) && !end.isAfter(s.end))));
    }
    tasks.sort((a, b) => a.range.start.compareTo(b.range.start));
    final first = tasks.first.range.start;
    if (!tasks.last.range.start
        .isBefore(DateTime(first.year, first.month, first.day + 14))) {
      throw const FormatException();
    }
    final plan = AgentStudyPlan._(title(args['title']), tasks);
    for (final task in tasks) {
      task.selected = plan.conflict(task) == null;
    }
    return plan;
  }

  String? conflict(AgentStudyTask task) {
    if (!task.inSlot) return '不在查到的空档内';
    if (tasks.any((other) =>
        other != task &&
        other.selected &&
        task.range.start.isBefore(other.range.end) &&
        task.range.end.isAfter(other.range.start))) {
      return '与已选任务冲突，可先取消另一项';
    }
    return null;
  }
}

extension _StudyPlans on AgentTools {
  Future<String> _savePlan(AgentStudyPlan plan) async {
    final selected = plan.tasks.where((t) => t.selected).toList();
    if (selected.isEmpty) throw StateError('未选择任务');
    final range = DateTimeRange(
        start: selected.first.range.start, end: selected.last.range.end);
    final List<UserCalendarEvent> latest;
    try {
      latest = await calendar.listEvents(from: range.start, to: range.end);
    } on DioException {
      return '日历复核失败，未保存任何任务。请检查网络后重新生成计划';
    }
    if (!_active()) throw StateError('会话已结束');
    final exams = await ExamScheduleRepository().load();
    if (!_active()) throw StateError('会话已结束');
    if (!hasAgentSchedule(schedule)) return '课表已变化，未保存任务。请同步课表后重新生成计划';
    if (schedule.usesProviderPeriodLayout) return '$_noPeriodTimes，未保存任务';
    final timeline = const UnifiedTimelineService().build(
        range: range,
        courses: schedule.courses,
        semesterStart: schedule.semesterStart,
        exams: exams,
        personalEvents: latest);

    var added = 0, skipped = 0;
    String? failure;
    for (final task in selected) {
      if (!_active()) break;
      if (!task.range.start.isAfter(DateTime.now()) ||
          timeline.any((item) => item.intersects(task.range))) {
        task.outcome = '时间已过或日程冲突，已跳过';
        skipped++;
        continue;
      }
      try {
        await calendar.createEvent(
            title: task.title,
            startAt: task.range.start,
            endAt: task.range.end,
            idempotencyKey: newIdempotencyKey('agent'));
        task.outcome = '已加入个人日历';
        added++;
      } on DioException catch (e) {
        // 请求已发出，断线时无法确定是否落库，停止后续写入。
        failure = switch (e.response?.statusCode) {
          400 || 401 || 403 || 422 || 429 => '有 1 项保存失败，请核对日历权限和任务内容',
          _ => '有 1 项结果未确认，请到个人日历核对'
        };
        task.outcome = failure;
        break;
      }
    }
    final pending =
        selected.length - added - skipped - (failure == null ? 0 : 1);
    for (final task in selected) {
      task.outcome ??= '未提交';
    }
    return [
      '已加入个人日历 $added 项',
      if (skipped > 0) '跳过冲突或已过时段 $skipped 项',
      if (failure != null) failure,
      if (pending > 0) '其余 $pending 项未提交',
    ].join('，');
  }
}
