part of 'agent_tools.dart';

class AgentProposal extends Proposal {
  AgentProposal(String type, String details, int revision, this.apply,
      {DateTime? expiresAt, this.plan, this.sources = const []})
      : super(
            type: type,
            display: {'title': _writes[type]!.$1, 'details': details},
            revision: revision,
            expiresAt:
                expiresAt ?? DateTime.now().add(const Duration(minutes: 5)));
  final Future<String> Function() apply;
  final AgentStudyPlan? plan;
  final List<String> sources;
  bool applying = false;
  String? result;
}

ProposalRegistry proposalRegistry(int Function() revision) {
  final registry = ProposalRegistry();
  for (final type in _writes.keys) {
    registry.register(type, currentRevision: revision,
        execute: (proposal) async {
      final card = proposal as AgentProposal;
      if (card.result != null) throw StateError('提案已结束');
      card.result = await card.apply();
    });
  }
  return registry;
}

String _stamp(DateTime time) => time.toLocal().toString().substring(0, 16);

String proposalDay(DateTime d) =>
    '${weekday(d)} ${d.year == DateTime.now().year ? '' : '${d.year} 年 '}${d.month} 月 ${d.day} 日';

/// 提案里给人看的起止时间，同一天只写一次日期。
String _span(DateTime start, DateTime end) {
  final from = start.toLocal(), to = end.toLocal();
  return '${proposalDay(from)} ${clock(from)}–${DateUtils.isSameDay(from, to) ? '' : '${proposalDay(to)} '}${clock(to)}';
}

extension _Proposals on AgentTools {
  Future<Proposal> _proposal(String name, Data args) async {
    final selected = (args['source_title'] as String?)?.trim();
    final sources = [
      for (final item in _sources)
        if (selected == null || item.title == selected)
          '${item.tool} · ${item.title.replaceAll(RegExp(r'\s+'), ' ')}'
    ];
    if (selected != null && sources.isEmpty) {
      throw const ToolInputException('未查到此来源，请用查询结果里的原始标题或名称');
    }
    late final AgentProposal card;
    AgentProposal preview(String details, Future<String> Function() apply,
            {AgentStudyPlan? plan}) =>
        card = AgentProposal(name, details, revision, () {
          if (!_active()) throw StateError('会话已结束');
          return apply();
        }, plan: plan, sources: sources);
    late final key = newIdempotencyKey('agent');
    switch (name) {
      case 'propose_study_plan':
        final plan = AgentStudyPlan.parse(args, _studySlots);
        // 本人勾选确定本轮要保存的任务，失败或跳过的部分不得由模型另列计划补交。
        return preview(plan.title, () => _savePlan(plan), plan: plan)
          ..blockFurtherWrites = true;
      case 'propose_calendar_event':
        final title = args['title'] as String;
        final start = DateTime.parse(args['start']).toLocal(),
            end = DateTime.parse(args['end']).toLocal();
        final location = args['location'] as String? ?? '';
        final minutes = args['minutes_before'] as int?;
        if (title.trim().isEmpty ||
            !end.isAfter(start) ||
            minutes != null && (minutes < 1 || minutes > 1440)) {
          throw const FormatException();
        }
        return preview(
            [
              title,
              _span(start, end),
              if (location.isNotEmpty) location,
              if (minutes != null) '提前 $minutes 分钟提醒'
            ].join('\n'), () async {
          final event = await calendar.createEvent(
              title: title,
              startAt: start,
              endAt: end,
              location: location,
              idempotencyKey: key);
          if (minutes == null) return '已添加到个人日历';
          if (!_active()) return '已添加到个人日历，会话结束，未设置提醒';
          try {
            await calendar.createReminder(event.id, minutes,
                idempotencyKey: newIdempotencyKey('agent'));
            return '已添加到个人日历，提前 $minutes 分钟提醒';
          } on DioException {
            card.blockFurtherWrites = true;
            return '已添加到个人日历，提醒设置未确认，请到个人日历核对';
          }
        });
      case 'propose_reminder':
        final event = events[args['event_id']];
        final minutes = args['minutes_before'] as int;
        if (event == null || minutes < 1 || minutes > 1440) {
          throw const ToolInputException('请先查询个人日历，选择事件并指定提前提醒的分钟数');
        }
        return preview(
            '${event.title}\n${_span(event.startAt, event.endAt)}\n提前 $minutes 分钟提醒',
            () async {
          final latest =
              await calendar.listEvents(from: event.startAt, to: event.endAt);
          if (!_active() ||
              !latest
                  .any((e) => e.id == event.id && e.version == event.version)) {
            throw const AiEndpointException('日程已变更，请重新查询');
          }
          await calendar.createReminder(event.id, minutes, idempotencyKey: key);
          return '已设置提前 $minutes 分钟提醒';
        });
      case 'propose_exam_import':
        final now = DateTime.now();
        final term = ExamScheduleRepository.currentSemester(now);
        final result = await ExamNoticeImportService(dio).recognize((
          text: [turn.question, if (turn.file != null) turn.file!.text!]
              .join('\n'),
          imageBytes: turn.photos.singleOrNull?.bytes,
          classLabel: args['class_label'],
          referenceDate: now.toIso8601String().substring(0, 10),
          authEpoch: epoch,
          userId: user,
          cancelToken: cancel
        ), term);
        if (result.classes.isNotEmpty) {
          throw AiEndpointException(
              '请注明班级（${result.classes.join('、')}），连同原通知文字或单张图片重新发送');
        }
        if (result.items.isEmpty) {
          throw const ToolInputException('未识别到考试，请用户补充日期和起止时间');
        }
        final details = result.items
            .map((e) =>
                '${e.name} · ${e.location}\n${_span(e.startTime, e.endTime)}')
            .join('\n\n');
        return preview(details, () async {
          final count = await ExamScheduleRepository()
              .addRecognized(result.items, isCurrent: _active);
          return '新增 $count 场考试，跳过 ${result.items.length - count} 场重复考试';
        });
      default:
        final draft = PostDraft(
            title: args['title'],
            content: args['content'],
            postType: 'sell',
            draftImagePaths: [
              if (turn.photos.firstOrNull?.path case final path?) path
            ],
            updatedAt: DateTime.now());
        if (draft.title.trim().isEmpty || draft.content.trim().isEmpty) {
          throw const FormatException();
        }
        return preview(
            '${draft.title}\n${draft.content}\n${turn.photos.isEmpty ? '' : '附图 1 张 · '}仅生成草稿，请在集市发布页自行发布',
            () => openDraft(draft));
    }
  }
}
