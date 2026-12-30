part of 'agent_chat.dart';

mixin _ChatInput on _ChatSession {
  int get photoSlots => 3 - photos.length - (file?.pageImages.length ?? 0);

  Future<void> attach(AttachmentSource source) async {
    if (!current || picking || busy) return;
    setState(() {
      menu = null;
      picking = true;
      clarification = null;
      error = null;
      failedAttachment = null;
    });
    try {
      if (source == AttachmentSource.file) {
        AgentPdfDraft? draft;
        var selected = await pickAgentFile(
          pageLimit: 3 - photos.length,
          active: () => current,
          onPdfDraft: (value) => draft = value,
        );
        if (mounted && current && selected?.csv != null) {
          final csv = selected!;
          selected = await covered<AgentFile?>(
              () => selectAgentColumns(context, csv, temporary: temporary));
          if (selected != null && current) csvSource = csv;
        }
        if (selected != null && !selected.readable) {
          throw const FormatException('文件没有可读取的正文。扫描件请改选照片，或选择含文字的文件。');
        }
        if (selected != null && current) {
          forgetPdf();
          file = selected;
          pdfDraft = draft;
          if (selected.csv == null) csvSource = null;
        }
      } else {
        if (photoSlots <= 0) return;
        final selected = await pickAgentPhotos(context, source, photoSlots);
        for (final photo in selected) {
          if (!current) return;
          await checkAgentPhoto(photo.path);
        }
        if (current && selected.isNotEmpty) {
          forgetPdf();
          photos.addAll(selected);
        }
      }
    } catch (e) {
      if (current) {
        error = e is FormatException ? e.message : '无法读取附件，请重新选择';
        failedAttachment = source;
      }
    } finally {
      if (current) setState(() => picking = false);
    }
  }

  Future<void> editColumns() async {
    final selected = await covered<AgentFile?>(() => selectAgentColumns(
        context, csvSource!,
        selection: file, temporary: temporary));
    if (current && selected != null) setState(() => file = selected);
  }

  Future<void> editPdf() async {
    final draft = pdfDraft;
    if (draft == null || !canStart) return;
    final limit = 3 - photos.length;
    bool active() => current && pdfDraft == draft;
    setState(() => picking = true);
    try {
      final selected = await draft.read(
          limit: limit,
          active: active,
          choosePages: (pdf, name, pages) => covered(() => selectAgentPdfPages(
              context, pdf, name, pages, limit,
              selected: file!.pageImages.keys)));
      if (active() && selected != null) file = selected;
    } catch (e) {
      if (active()) error = e is FormatException ? e.message : '无法修改发送范围，请重新选择';
    } finally {
      if (current) setState(() => picking = false);
    }
  }

  bool canPractice(AgentTurn turn) =>
      canStart &&
      !hasDraft &&
      turn.done &&
      turn.error == null &&
      turn.study != null &&
      turns.lastOrNull?.study?.id == turn.study!.id &&
      turn.sourcesKnown &&
      !turn.summaryOnlyAnswer &&
      turn.recipient == api?.recipient &&
      (!turn.personal || access.allowed) &&
      (!turn.deviceData || deviceAllowed);

  void practice(AgentTurn turn, int offset, int index) {
    if (!canPractice(turn)) return;
    turns.last.focusQuestion(turn, offset, index);
    fill('围绕第 ${index + 1} 题的考点，换一道条件不同的题让我试试。换个判断角度，重新设计选项。');
    setState(() {});
  }

  void fill(String prompt) {
    if (reviewHint) setState(() => reviewHint = false);
    final start = input.text.trimRight();
    final text = start.isEmpty ? prompt : '$start\n$prompt';
    input.value = TextEditingValue(
        text: text, selection: TextSelection.collapsed(offset: text.length));
    focus.requestFocus();
  }

  Future<void> edit(AgentTurn turn) async {
    if (hasDraft &&
        !await covered(() => confirmRemoval(context, '替换正在编辑的问题和附件？', '替换'))) {
      return;
    }
    if (!current || busy) return;
    setState(() {
      turns.remove(turn);
      if (turn.attached || identical(pdfSession?.source, turn)) forgetPdf();
      reviewHint = false;
      input.text = turn.question;
      photos
        ..clear()
        ..addAll(turn.photos);
      file = turn.file;
      csvSource = null;
      pdfDraft = null;
      focus.requestFocus();
    });
  }
}
