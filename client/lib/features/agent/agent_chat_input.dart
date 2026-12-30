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
        final limit = photoSlots;
        var selected = await pickAgentFile(
          pageLimit: limit,
          active: () => current,
          choosePages: (pdf, name, pages) => covered(() => selectAgentPdfPages(
                  context, pdf, name, pages, limit,
                  reservedOutput: api?.output ??
                      AgentContext.defaultOutput(config.contextTokens),
                  budget: (
                    custom: api != null,
                    seconds: api?.seconds ?? config.seconds,
                    calls: api?.calls ?? config.calls
                  ))),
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
        if (selected != null && current) file = selected;
      } else {
        if (photoSlots <= 0) return;
        final selected = await pickAgentPhotos(context, source, photoSlots);
        for (final photo in selected) {
          if (!current) return;
          await checkAgentPhoto(photo.path);
        }
        if (current) photos.addAll(selected);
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
      reviewHint = false;
      input.text = turn.question;
      photos
        ..clear()
        ..addAll(turn.photos);
      file = turn.file;
      csvSource = null;
      focus.requestFocus();
    });
  }
}
