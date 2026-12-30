part of 'agent_chat.dart';

mixin _ChatSend on _ChatHistory, _ChatSettings {
  Future<bool> openAcademicLogin(String student) async {
    final identity = academic.identity;
    final userId = academic.appUserId;
    sameLoginIdentity = () =>
        academic.appUserId == userId &&
        academic.identity == identity &&
        (academic.studentId == null || academic.studentId == student);
    try {
      final ok = await AcademicLoginDialog.show(context,
          controller: academic,
          coordinator: context.read<AcademicLoginCoordinator?>(),
          initialStudentId: student);
      return ok == true && current;
    } finally {
      sameLoginIdentity = null;
    }
  }

  Future<bool> openSyncLogin(String system, String student, List<String> fields,
      bool expired, SyncSubmit submit) async {
    focus.unfocus();
    final ok = await showAppModalBottomSheet<bool>(
        context: context,
        isScrollControlled: true,
        isDismissible: false,
        enableDrag: false,
        useSafeArea: true,
        backgroundColor: AppThemeTokens.of(context).background,
        shape: const RoundedRectangleBorder(
            borderRadius: BorderRadius.vertical(top: Radius.circular(28))),
        builder: (ctx) {
          syncRoute = ModalRoute.of<bool>(ctx);
          return AgentSyncSheet(
              system: system,
              student: student,
              fields: fields,
              expired: expired,
              submit: submit);
        });
    syncRoute = null;
    return ok == true;
  }

  Future<String> openDraft(PostDraft draft) async {
    if (draft != savedDraft) {
      await draftStore.save(draft);
      if (!current) return '会话已结束';
      setState(() => savedDraft = draft);
    }
    final path = draft.draftImagePaths.firstOrNull;
    final photo =
        path != null && await File(path).exists() ? XFile(path) : null;
    if (!mounted || !current) return '会话已结束';
    draftRoute = MaterialPageRoute<bool>(
        builder: (_) => MarketPublishForm(initialDraft: (
              title: draft.title,
              content: draft.content,
              image: photo
            )));
    final published = await Navigator.of(context).push(draftRoute!);
    draftRoute = null;
    if (published == true) {
      await draftStore.clear();
      if (current) setState(() => savedDraft = null);
      return '已在集市发布';
    }
    return '草稿已保存，尚未发布';
  }

  Future<void> send(
      {AgentTurn? retry,
      String? prompt,
      AgentTurn? source,
      int? figureAt,
      StudyIntent? intent}) async {
    if (!canStart || exhausted || refreshing) return;
    if (blocked != null) {
      setState(() {});
      return;
    }
    if (retry != null && !canRetry(retry)) {
      setState(() => clarification = '原问题的资料授权已变化，请重新提问。');
      return;
    }
    if (source != null && !turns.contains(source)) return;
    final fromInput = retry == null && prompt == null;
    final question = retry?.question ?? prompt ?? input.text.trim();
    if (model.trim().isEmpty) {
      setState(() => clarification = '请先在「模型与接口」选择可用的模型。');
      return;
    }
    if (fromInput && file?.allImages == true) {
      final selected = file!;
      final target = api;
      final recipient = model;
      focus.unfocus();
      final confirmed = await covered(() => confirmAgentPdf(context, selected,
          recipient: '${target == null ? "内置模型" : "自带接口"} $recipient',
          seconds: target?.seconds ?? config.seconds));
      if (!mounted ||
          !confirmed ||
          !canStart ||
          exhausted ||
          refreshing ||
          blocked != null ||
          file != selected ||
          api != target ||
          model != recipient ||
          input.text.trim() != question) {
        return;
      }
    }
    final turn = AgentTurn(question.isEmpty ? '（仅发送附件）' : question,
        attachmentOnly: question.isEmpty,
        fromInput: fromInput || retry?.fromInput == true,
        photos: fromInput ? List.of(photos) : retry?.photos ?? const [],
        file: fromInput ? file : retry?.file);
    final parent = source ?? turns.lastOrNull;
    if (retry != null) {
      turn.study = retry.study;
      turn.replyTo = retry.replyTo;
      turn.figureAt = retry.figureAt;
    } else if (!turn.attached) {
      turn.study = parent?.study?.follow(intent ?? StudyIntent.follow);
    }
    // 明确点选图解或题卡时，生成的问题本身也要继承资料权限。
    final linked = source != null && (source.study != null || figureAt != null);
    if (linked) turn.linkSource(source, offset: figureAt);
    final history = turn.branchBefore(turns, retry: retry);
    if (turn.replyTo != null) {
      final material =
          history.reversed.where((t) => t.attached || t.lost).firstOrNull;
      if (history.isEmpty ||
          !history.last.sourcesKnown ||
          turn.replacedFiles.contains(material?.fileName)) {
        setState(() => clarification = '原资料已更换或失效，请重新提问。');
        return;
      }
    }
    final origin = retry ?? (linked ? source : null);
    if (origin != null) {
      turn.personal = origin.needsConsent(api?.recipient);
      turn.deviceData = origin.deviceData;
      turn.memorySources.addAll(origin.memorySources);
    }
    final repo = widget.repo;
    final confirmedPdf =
        fromInput && turn.file?.allImages == true ? pdfDraft : null;
    if (turn.attached) forgetPdf();
    final edu = context.read<EduProvider>();
    final schedule = context.read<CourseScheduleProvider>();
    focus.unfocus();
    setState(() {
      menu = null;
      if (fromInput) {
        reviewHint = false;
        input.clear();
        photos.clear();
        file = null;
        csvSource = null;
        pdfDraft = null;
      } else if (retry?.error != null) {
        turns.remove(retry);
      }
      turns.add(turn);
      clarification = null;
      error = null;
      failedAttachment = null;
    });
    bottom(force: true);
    final cancel = CancelToken();
    final tools = AgentTools(
        dio: repo.auth.dio,
        edu: edu,
        schedule: schedule,
        user: repo.user,
        epoch: repo.epoch,
        student: [
              academic.identity?.studentId,
              academic.studentId,
              edu.studentId,
              repo.auth.user?.studentId
            ]
                .whereType<String>()
                .map((value) => value.trim())
                .where((value) => value.isNotEmpty)
                .firstOrNull ??
            '',
        revision: generation,
        current: () => current && turns.contains(turn),
        admissionRevoked: () => repo.revoked,
        cancel: cancel,
        deviceAccess: () => deviceAllowed,
        scanDryer: () => covered(() => scanAgentDryer(context, cancel)),
        openDraft: openDraft,
        openSyncLogin: openSyncLogin,
        openAcademicLogin: openAcademicLogin,
        turn: turn,
        access: access,
        onProgress: () {
          if (running?.active != true) return;
          setState(() => turn.answer = '');
          bottom(force: turn.access.pending != null);
        });
    final run = running = CampusAgentRun(
        config: config,
        api: api,
        pdfSession: pdfSession,
        tools: tools,
        store: store,
        previous: history,
        temporary: temporary,
        effort: effort,
        changed: () {
          if (!current) return;
          setState(() {});
          bottom(
              force: turn.pendingReceipt != null ||
                  turn.memoryAsk?.isCompleted == false);
        });
    await run.execute(() async {
      final version = await repo.version;
      if (!current) throw const AgentProblem('login_required');
      return AgentEndpoint(repo.auth.token!, config.model, version);
    });
    if (!current || running != run) return;
    if (confirmedPdf != null && turn.error == null) {
      final count = turn.file!.pages!;
      pdfSession = AgentPdfSession(turn, model, repo.user, repo.epoch,
          (page, check) => confirmedPdf.page(page, count, check));
    } else if (turn.file?.allImages == true) {
      turn.file!.releasePdf();
    }
    if (turn.access.denied) forgetPdf();
    if (turn.error == null) {
      if (retry != null) turns.remove(retry);
      for (final old
          in turns.reversed.where((t) => t.done && t.error == null).skip(3)) {
        old.queries.clear();
      }
    }
    setState(() {});
    bottom();
    await Future.wait([
      if (turn.error == null) saveChat(),
      refresh(rejection: run.admissionFailure)
    ]);
    if (!current) return;
    setState(() => running = null);
    // 刷新结束才恢复旧题的追问按钮。仅在仍贴底时随这次布局更新位置。
    if (scroll.hasClients && scroll.position.extentAfter == 0) bottom();
  }
}
