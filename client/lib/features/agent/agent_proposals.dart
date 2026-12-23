part of 'agent_tools.dart';

class AgentProposal extends Proposal {
  AgentProposal(String type, String details, int revision, this.apply,
      {DateTime? expiresAt})
      : super(
            type: type,
            display: {'title': _writes[type]!.$1, 'details': details},
            revision: revision,
            expiresAt:
                expiresAt ?? DateTime.now().add(const Duration(minutes: 5)));
  final Future<String> Function() apply;
  String? result;
}

ProposalRegistry proposalRegistry(int Function() revision) {
  final registry = ProposalRegistry();
  for (final type in _writes.keys) {
    registry.register(type, currentRevision: revision,
        execute: (proposal) async {
      final card = proposal as AgentProposal;
      card.result = await card.apply();
    });
  }
  return registry;
}

String _stamp(DateTime time) => time.toLocal().toString().substring(0, 16);

extension _Proposals on AgentTools {
  Future<Proposal> _proposal(String name, Data args) async {
    final key = newIdempotencyKey('agent');
    switch (name) {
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
        return AgentProposal(
            name,
            [
              title,
              '${_stamp(start)} 至 ${_stamp(end)}',
              if (location.isNotEmpty) location,
              if (minutes != null) '提前 $minutes 分钟提醒'
            ].join('\n'),
            revision, () async {
          final event = await calendar.createEvent(
              title: title,
              startAt: start,
              endAt: end,
              location: location,
              idempotencyKey: key);
          if (minutes == null) return '已添加到个人日历';
          if (!current()) return '已添加到个人日历，会话结束，未设置提醒';
          try {
            await calendar.createReminder(event.id, minutes,
                idempotencyKey: newIdempotencyKey('agent'));
            return '已添加到个人日历，提前 $minutes 分钟提醒';
          } on DioException {
            return '已添加到个人日历，提醒设置未确认，请到个人日历核对';
          }
        });
      case 'propose_reminder':
        final event = events[args['event_id']];
        final minutes = args['minutes_before'] as int;
        if (event == null || minutes < 1 || minutes > 1440) {
          throw const AiEndpointException('请先查询个人日历，选择事件并指定提前提醒的分钟数');
        }
        return AgentProposal(
            name,
            '${event.title} · ${_stamp(event.startAt)}\n提前 $minutes 分钟提醒',
            revision, () async {
          final latest =
              await calendar.listEvents(from: event.startAt, to: event.endAt);
          if (!current() ||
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
          imageBytes: turn.photos.firstOrNull?.bytes,
          classLabel: args['class_label'],
          referenceDate: now.toIso8601String().substring(0, 10),
          authEpoch: epoch,
          userId: user,
          cancelToken: cancel
        ), term);
        if (result.classes.isNotEmpty) {
          throw AiEndpointException('请注明班级后重新发送通知：${result.classes.join('、')}');
        }
        if (result.items.isEmpty) {
          throw const AiEndpointException('未识别到考试，请补充日期和起止时间');
        }
        final details = result.items
            .map((e) =>
                '${e.name} · ${e.location}\n${_stamp(e.startTime)} 至 ${_stamp(e.endTime)}')
            .join('\n\n');
        return AgentProposal(name, details, revision, () async {
          final count = await ExamScheduleRepository()
              .addRecognized(result.items, isCurrent: current);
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
        return AgentProposal(
            name,
            '${draft.title}\n${draft.content}\n${turn.photos.isEmpty ? '' : '附图 1 张 · '}仅生成草稿，请在集市发布页自行发布',
            revision,
            () => openDraft(draft));
    }
  }
}
