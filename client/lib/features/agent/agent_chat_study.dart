part of 'agent_chat.dart';

mixin _ChatStudy on _ChatHistory, _ChatInput {
  void readyForStudy() {
    if (!pendingReview || failed) return;
    pendingReview = false;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (current) study();
    });
  }

  Map<int, List<int>> get scores => {
        for (final t in turns)
          if (t.lesson != null && t.mistakes != null) t.lesson!: t.mistakes!
      };

  void study() {
    if (!canStart) return;
    if (exhausted || model.trim().isEmpty) {
      AppFeedback.info(exhausted ? '内置次数已用完，可在模型与接口切换服务。' : '请先在模型与接口选择可用的模型。',
          context: context);
      return;
    }
    if (input.text.trim().isEmpty) {
      fill('我想复习');
      setState(() => reviewHint = true);
    } else {
      focus.requestFocus();
    }
  }
}
