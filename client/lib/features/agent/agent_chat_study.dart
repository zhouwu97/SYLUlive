part of 'agent_chat.dart';

mixin _ChatStudy on _ChatHistory, _ChatInput {
  void readyForStudy() {
    final request = pendingStudy;
    if (request == null || failed) return;
    pendingStudy = null;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (current) prepareStudy(request);
    });
  }

  Future<void> preview() async {
    focus.unfocus();
    final use = await covered(() => previewAgentChart(context,
        canAsk: !exhausted && config.tools.containsKey('get_erke')));
    if (current && use == true) fill(erkeChartQuestion);
  }

  Map<int, List<int>> get scores => {
        for (final t in turns)
          if (t.lesson != null && t.mistakes != null) t.lesson!: t.mistakes!
      };

  Future<void> study() async {
    if (!canStart) return;
    focus.unfocus();
    final request = await covered(() => Navigator.push<StudyRequest>(
        context,
        MaterialPageRoute(
            builder: (_) => StudyEntry(
                inChat: true,
                visual: visual,
                hasAttachment: file != null || photos.isNotEmpty))));
    if (current && request != null) await prepareStudy(request);
  }

  Future<void> prepareStudy(StudyRequest request) async {
    if (request.mode == StudyMode.dijkstra) {
      await openDijkstra();
      return;
    }
    if (request.mode == StudyMode.offline) {
      await offlineCourse();
      return;
    }
    if (exhausted || model.trim().isEmpty) {
      AppFeedback.info(exhausted ? '内置次数已用完，可在模型与接口切换服务。' : '请先在模型与接口选择可用的模型。',
          context: context);
      return;
    }
    if (input.text.trim().isNotEmpty &&
        !await covered(
            () => confirmRemoval(context, '用学习问题替换输入框中的文字？', '替换'))) {
      return;
    }
    if (!current || busy || picking) return;
    if (request.mode == StudyMode.material && file == null && photos.isEmpty) {
      await attach(AttachmentSource.file);
      if (!current || file == null) return;
    }
    final topic = request.topic;
    final subject = topic.isEmpty ? '本次所选材料' : '《$topic》';
    final prompt = switch (request.mode) {
      StudyMode.trace => visual
          ? '请围绕$subject做一次分步交互推演。给出可选的输入参数，每一步先让我预测，再揭晓状态变化并解释原因，允许回退和重来。'
          : '请围绕$subject做一次分步文字推演。给出可选的输入参数，每一步先让我预测，等我回答后再揭晓状态变化并解释原因。',
      StudyMode.practice => '围绕$subject只出练习题。',
      _ => topic.isEmpty ? '请按本次所选材料组课，先讲解，再练习。' : '从零学$subject，先讲解，再练习。',
    };
    input.clear();
    final attached = file != null || photos.isNotEmpty;
    fill(topic.isNotEmpty && attached ? '$prompt请使用本次所选材料。' : prompt);
    studyDraft = (request: request, attached: attached);
  }

  Future<void> openDijkstra() async {
    if (!canStart || ModalRoute.of(context)?.isCurrent != true) return;
    focus.unfocus();
    await covered(() => Navigator.push<void>(
        context, MaterialPageRoute(builder: (_) => const DijkstraView())));
  }

  Future<void> offlineCourse() async {
    if (!visual) {
      await covered(() => Navigator.push<void>(
          context,
          MaterialPageRoute(
              builder: (_) => LessonCourse(temporary: temporary))));
      return;
    }
    final i = await covered(() => Navigator.push<int>(
        context,
        MaterialPageRoute(
            builder: (_) =>
                LessonCourse(results: scores, temporary: temporary))));
    if (current && i != null) openLesson(i);
  }

  void openLesson(int i) {
    if (!current || busy || picking) return;
    focus.unfocus();
    if (!turns.any((t) => t.lesson == i)) {
      final lesson = campusLessons[i];
      final turn = AgentTurn('高频电路 · 第 ${i + 1} 课')
        ..lesson = i
        ..answer =
            '${lesson.title}（本机自编示例）\n${lesson.overview}\n${lesson.formulas.join("\n")}'
        ..finish();
      setState(() => turns.add(turn));
      saveChat();
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final card = lessonKeys[i].currentContext;
      if (card != null) Scrollable.ensureVisible(card);
    });
  }
}
