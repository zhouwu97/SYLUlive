part of 'agent_chat.dart';

mixin _ChatSession on State<AgentChat> {
  final input = TextEditingController();
  final scroll = ScrollController();
  final consentKey = GlobalKey();
  bool waitingForConsent = false;
  final turns = <AgentTurn>[];
  bool temporary = false;
  bool reviewHint = false;
  late AgentConfig config = widget.initial;
  late final academic = context.read<AcademicSessionController>();
  late int generation;
  bool Function()? sameLoginIdentity;
  Route<bool>? syncRoute;
  late final registry = proposalRegistry(() => current ? generation : -1);
  String? error;
  String? configError;
  bool refreshing = false;
  String? get blocked =>
      configError ?? (widget.repo.revoked ? '配置已失效，请刷新' : null);
  String? clarification;
  AttachmentSource? failedAttachment;
  late final apiStore = AgentApiStore(widget.repo.user);
  AgentApi? savedApi;
  AgentApi? get api => savedApi?.enabled == true ? savedApi : null;
  bool loading = true, failed = false, savingEffort = false;
  late AgentAccess access = newAccess();
  AgentAccess newAccess() => AgentAccess(
      widget.prefs,
      api?.consentKey(widget.repo.user) ??
          AgentConfigRepository.consentKey(widget.repo.user),
      receiver: api?.base);
  String get model => api?.model ?? config.model;
  String? get effort => api == null
      ? config.builtinEffort(widget.prefs.getString(agentEffortKey))
      : api!.effort;
  final photos = <AgentPhoto>[];
  AgentFile? file;
  AgentFile? csvSource;
  AgentPdfDraft? pdfDraft;
  AgentPdfSession? pdfSession;
  void forgetPdf() {
    pdfSession?.close();
    pdfSession = null;
  }

  bool get visual => widget.prefs.getBool(agentVisualizationKey) ?? true;
  _Menu? menu;
  final focus = FocusNode();
  late final draftStore = PostDraftService.marketplace(widget.repo.user);
  PostDraft? savedDraft;
  late final store = AgentStore(widget.repo.user);
  String? chatId;
  bool library = false;
  Route<bool>? draftRoute;
  CampusAgentRun? running;
  bool picking = false, closed = false;
  bool get current =>
      mounted &&
      !closed &&
      widget.repo.current &&
      academic.contextGeneration == generation;
  bool get deviceAllowed =>
      widget.repo.current &&
      widget.repo.auth.user?.legalConsentsActive == true &&
      widget.repo.auth.user?.legalConsentsRequired == false;
  bool canRetry(AgentTurn turn) =>
      (!turn.deviceData || deviceAllowed) &&
      turn.canResend(api?.recipient, access);

  bool get busy => running != null;
  bool get canStart =>
      current && !busy && !picking && !savingEffort && !library;
  bool get exhausted => config.exhausted(api);
  late bool pendingReview = widget.startReview;

  void newChat() {
    forgetPdf();
    access.conversation = false;
    chatId = null;
    reviewHint = false;
    clarification = null;
    turns.clear();
    photos.clear();
    input.clear();
    file = null;
    csvSource = null;
    pdfDraft = null;
    failedAttachment = null;
    waitingForConsent = false;
    error = null;
    menu = null;
  }

  bool get hasDraft =>
      input.text.isNotEmpty || photos.isNotEmpty || file != null;

  void checkSession() {
    // 取消、刷新验证码和重新登录会改变代次，只允许弹窗原身份延续对话。
    if (sameLoginIdentity != null) {
      if (!sameLoginIdentity!()) return closeSession();
      generation = academic.contextGeneration;
    }
    if (!current) closeSession();
  }

  void closeSession() {
    if (closed) return;
    closed = true;
    stop();
    newChat();
    if (mounted) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        final navigator = Navigator.of(context);
        final draft = draftRoute;
        if (draft != null && draft.isActive) navigator.removeRoute(draft);
        final sheet = syncRoute;
        if (sheet != null && sheet.isActive) navigator.removeRoute(sheet);
        final chat = ModalRoute.of(context);
        // 关闭追问等弹窗。仅在助手打开资料库等页面时退出上层页面。
        if (chat != null && chat.isActive) {
          navigator.popUntil(
              (r) => r == chat || r.isFirst || (!library && r is! PopupRoute));
        }
        if (chat != null && chat.isActive) navigator.removeRoute(chat);
      });
      setState(() {});
    }
  }

  void stop() {
    running?.stop();
  }

  void bottom({bool force = false}) {
    final last = turns.lastOrNull;
    final pending =
        last?.access.pending != null || last?.memoryAsk?.isCompleted == false;
    if (pending) {
      waitingForConsent = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        final card = consentKey.currentContext;
        if (card != null) Scrollable.ensureVisible(card);
      });
      return;
    }
    force |= waitingForConsent;
    waitingForConsent = false;
    if (!force &&
        scroll.hasClients &&
        scroll.position.extentAfter > AgentComposer.followDistance) {
      return;
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      // 结果卡出现时保留正文位置，避免长课表把回答推到屏幕外。
      if (!mounted ||
          closed ||
          !scroll.hasClients ||
          turns.isEmpty ||
          waitingForConsent) {
        return;
      }
      final turn = turns.last;
      if (!force &&
          turn.study != null &&
          turn.error == null &&
          turn.answer.isNotEmpty) {
        final target = GlobalObjectKey(turn).currentContext;
        if (target != null) Scrollable.ensureVisible(target);
        return;
      }
      if (force || !turn.done || turn.cards.isEmpty || turn.error != null) {
        scroll.jumpTo(scroll.position.maxScrollExtent);
      }
    });
  }

  /// 打开盖在对话上的页面或弹窗，换账号时随对话一起关闭。
  Future<T> covered<T>(Future<T> Function() open) async {
    library = true;
    try {
      return await open();
    } finally {
      library = false;
    }
  }
}
