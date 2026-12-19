import 'dart:io';

import 'package:agent_core/agent_core.dart';
import 'package:dio/dio.dart' show CancelToken;

import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:provider/provider.dart';

import '../../providers/course_schedule_provider.dart';
import '../../providers/edu_provider.dart';
import '../../screens/publish/market_publish_form.dart';
import '../../services/post_draft_service.dart';
import '../../services/account_session_cleanup_coordinator.dart';
import '../../services/schedule/notice_import.dart';
import '../../platform/contracts/preferences_store.dart';
import 'agent_attachment.dart';
import 'agent_composer.dart';
import 'agent_effort.dart';
import 'agent_consent.dart';
import 'agent_surface.dart';
import 'agent_motion.dart';
import 'agent_welcome.dart';
import '../../widgets/app_page_background.dart';
import '../../widgets/global_background_wrapper.dart';
import '../academic/application/academic_session_controller.dart';
import 'agent_repository.dart';
import 'agent_tools.dart';
import 'agent_turn.dart';
import 'agent_messages.dart';

class AgentChat extends StatefulWidget {
  const AgentChat(
      {super.key,
      required this.repo,
      required this.initial,
      required this.prefs});
  final AgentConfigRepository repo;
  final AgentConfig initial;
  final AppPreferencesStore prefs;
  @override
  State<AgentChat> createState() => _AgentChatState();
}

class _AgentChatState extends State<AgentChat> {
  final input = TextEditingController();
  final scroll = ScrollController();
  final turns = <AgentTurn>[];
  final history = <(AgentTurn, Data)>[];
  late AgentConfig config = widget.initial;
  late final academic = context.read<AcademicSessionController>();
  late final int generation;
  late final registry = proposalRegistry(() => current ? generation : -1);
  String? error;
  late final access = AgentAccess(
      widget.prefs, AgentConfigRepository.consentKey(widget.repo.user));
  String? get effort => selectedEffort(
      config.model, widget.prefs.getString(agentEffortKey) ?? 'medium');
  final photos = <AgentPhoto>[];
  AgentFile? file;
  bool menu = false;
  bool effortMenu = false;
  final focus = FocusNode();
  late final draftStore = PostDraftService.marketplace(widget.repo.user);
  PostDraft? savedDraft;
  Route<bool>? draftRoute;
  AgentBudget? budget;
  HttpClient? client;
  CancelToken? cancel;
  bool picking = false, closed = false;
  bool get current =>
      mounted &&
      !closed &&
      widget.repo.current &&
      academic.contextGeneration == generation;
  bool get busy => budget != null;
  bool get exhausted =>
      !config.unlimited &&
      config.remaining == 0 &&
      DateTime.now().isBefore(config.resetAt);

  @override
  void initState() {
    super.initState();
    generation = academic.contextGeneration;
    academic.addListener(checkSession);
    loadLocal();
    AccountSessionCleanupCoordinator.instance.register(this, closeSession);
  }

  void loadLocal() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!current) return;
      final schedule = context.read<CourseScheduleProvider>();
      if (schedule.courses.isEmpty) schedule.loadCachedCoursesIfAvailable();
    });
    draftStore.load().then((value) {
      if (current && value != null) {
        setState(() => savedDraft = value);
      }
    });
  }

  void newChat() {
    access.conversation = false;
    history.clear();
    turns.clear();
    photos.clear();
    input.clear();
    file = null;
    error = null;
    menu = false;
    effortMenu = false;
  }

  void checkSession() {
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
        final chat = ModalRoute.of(context);
        if (chat != null && chat.isActive) navigator.removeRoute(chat);
      });
      setState(() {});
    }
  }

  void stop() {
    turns.lastOrNull?.access.cancel();
    budget?.cancel();
    client?.close(force: true);
    cancel?.cancel();
  }

  @override
  void dispose() {
    AccountSessionCleanupCoordinator.instance.unregister(this);
    academic.removeListener(checkSession);
    closed = true;
    stop();
    focus.dispose();
    input.dispose();
    scroll.dispose();
    super.dispose();
  }

  void bottom({bool force = false}) {
    if (!force && scroll.hasClients && scroll.position.extentAfter > 72) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      // 结果卡出现时保留正文位置，避免长课表把回答推到屏幕外。
      if (!mounted || closed || !scroll.hasClients || turns.isEmpty) return;
      final turn = turns.last;
      if (force || !turn.done || turn.cards.isEmpty || turn.error != null) {
        scroll.jumpTo(scroll.position.maxScrollExtent);
      }
    });
  }

  void toggleMenu() {
    if (!current) return;
    focus.unfocus();
    setState(() {
      menu = !menu;
      effortMenu = false;
    });
  }

  Future<void> attach(AttachmentSource source) async {
    setState(() {
      menu = false;
      picking = true;
      error = null;
    });
    try {
      if (source == AttachmentSource.file) {
        final selected = await pickAgentFile();
        if (current) file = selected;
      } else {
        final selected = await pickAgentPhotos(source, 3 - photos.length);
        if (current) photos.addAll(selected);
      }
    } catch (e) {
      if (current) error = e is FormatException ? e.message : '无法读取附件，请重新选择';
    } finally {
      if (current) setState(() => picking = false);
    }
  }

  void edit(AgentTurn turn) {
    setState(() {
      turns.remove(turn);
      input.text = turn.question;
      photos
        ..clear()
        ..addAll(turn.photos);
      file = turn.file;
      focus.requestFocus();
    });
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

  Future<void> refresh() async {
    try {
      final latest = await widget.repo.load();
      if (current) setState(() => config = latest);
    } on AgentProblem catch (e) {
      if (!current) return;
      if (e.hidden ||
          e.code == 'agent_edu_required' ||
          e.code == 'agent_version_required') {
        closeSession();
      } else {
        setState(() => error = e.message);
      }
    } catch (_) {
      if (current) setState(() => error = '配置加载失败，请重试');
    }
  }

  Future<void> send({AgentTurn? retry, String? prompt}) async {
    if (!current || busy || picking || exhausted) return;
    final fromInput = retry == null && prompt == null;
    final question = retry?.question ?? prompt ?? input.text.trim();
    final turn = AgentTurn(question.isEmpty ? '请根据附件内容帮我处理' : question,
        photos: fromInput ? List.of(photos) : retry?.photos ?? const [],
        file: fromInput ? file : retry?.file);
    final repo = widget.repo;
    final edu = context.read<EduProvider>();
    final schedule = context.read<CourseScheduleProvider>();
    focus.unfocus();
    effortMenu = false;
    final connection = client = HttpClient();
    final task = budget = AgentBudget(
        deadline: Duration(seconds: config.seconds), maxRequests: config.calls);
    final token = cancel = CancelToken();
    bool active() => current && task.active;
    setState(() {
      menu = false;
      if (fromInput) {
        input.clear();
        photos.clear();
        file = null;
      } else if (retry != null) {
        turns.remove(retry);
        history.removeWhere((e) => e.$1 == retry && e.$2['role'] != 'system');
      }
      turns.add(turn);
      error = null;
    });
    bottom(force: true);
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
        current: () => current,
        cancel: token,
        openDraft: openDraft,
        turn: turn,
        access: access,
        onProgress: () {
          if (!active()) return;
          setState(() => turn.answer = '');
          bottom(force: turn.access.pending != null);
        });

    final exchange = ModelExchange(connection, task);
    var firstCall = true;
    try {
      final endpoint =
          AgentEndpoint(repo.auth.token!, config.model, await repo.version);
      final result = await AgentRuntime(
          tools: tools.register(config.tools, task),
          maxSteps: config.rounds,
          maxToolsPerRound: config.perRound,
          budget: task,
          active: active,
          offered: tools.offered,
          onTool: (_) {},
          onStage: (_) {},
          validate: (_, __) {},
          model: (messages, schemas, round) {
            firstCall = round == 0;
            return requestAgentModel(
                exchange, endpoint, messages, schemas, effort, (partial) {
              if (!active()) return;
              setState(() {
                final thought = partial.publicReasoning.trim();
                if (thought.isNotEmpty) turn.thoughts[round] = thought;
                turn.answer = beforeToolProtocol(partial.text);
              });
              bottom();
            });
          }).execute([
        {
          'role': 'system',
          'content':
              '${config.prompt}\n当前时间 ${DateTime.now().toIso8601String()}。日期范围左闭右开。不得声称提案已执行。工具未同步时请说明同步入口。提案有效期五分钟。'
        },
        ...history
            .skip(history.length > 10 ? history.length - 10 : 0)
            .map((e) => e.$2),
        turn.userMessage,
      ]);
      task.check();
      if (!current) return;
      turn.answer = result.text;
      turn.finish();
      history.addAll(turn.history.map((m) => (turn, m)));
    } catch (e) {
      if (!current) return;
      turn.finish(
          failure: task.active
              ? switch (e) {
                  AgentProblem p => p.failureMessage(firstCall),
                  NoticeImportException n => n.message,
                  AiEndpointException a => a.message,
                  _ => '请求未完成，请检查网络后重试',
                }
              : task.stopReason ??
                  (task.expired ? task.timeoutMessage : '已停止'));
    } finally {
      connection.close(force: true);
      if (current) {
        setState(() {});
        bottom();
        await refresh();
        if (current) {
          setState(() {
            budget = null;
            client = null;
            cancel = null;
          });
        }
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    if (closed) return const SizedBox.shrink();
    final ready = !busy && !picking && !exhausted;
    final ask = ready ? (String prompt) => send(prompt: prompt) : null;
    return AppPageBackground(builder: (ctx) {
      final wall = AppPageBackground.showsWallpaper(ctx);
      final theme = Theme.of(ctx);
      return AgentStyle(
          wallpaper: wall,
          child: Theme(
              data: wall ? theme : AgentStyle.plain(theme),
              child: Scaffold(
                  backgroundColor: wall ? Colors.transparent : null,
                  body: AgentLayout(
                      headerBackdrop:
                          wall ? const CustomBackgroundLayer() : null,
                      right: effortMenu,
                      quota: config.quota,
                      onClear: busy || picking ? null : () => setState(newChat),
                      dismiss: () => setState(() => menu = effortMenu = false),
                      menu: menu
                          ? AttachmentMenu(
                              pick: attach,
                              canPhoto: photos.length < 3,
                              canFile: file == null)
                          : effortMenu && effort != null
                              ? EffortMenu(
                                  model: config.model,
                                  value: effort!,
                                  select: (level) {
                                    widget.prefs
                                        .setString(agentEffortKey, level);
                                    setState(() {});
                                  })
                              : null,
                      content: turns.isEmpty
                          ? AgentWelcome(
                              data: scheduleOverview(
                                  ctx.watch<CourseScheduleProvider>()),
                              openDraft: savedDraft == null
                                  ? null
                                  : () => openDraft(savedDraft!),
                              onSelect: ask)
                          : SingleChildScrollView(
                              controller: scroll,
                              keyboardDismissBehavior:
                                  ScrollViewKeyboardDismissBehavior.onDrag,
                              padding: EdgeInsets.fromLTRB(
                                  16, agentHeaderHeight(ctx), 16, 16),
                              child: Column(
                                  crossAxisAlignment:
                                      CrossAxisAlignment.stretch,
                                  children: [
                                    for (final turn in turns)
                                      AgentMessages(turn,
                                          key: ObjectKey(turn),
                                          registry: registry,
                                          retry: ready
                                              ? () => send(retry: turn)
                                              : null,
                                          edit: ready ? () => edit(turn) : null,
                                          ask: ask,
                                          onResult: (data) =>
                                              history.add((turn, data)))
                                  ])),
                      composer:
                          Column(mainAxisSize: MainAxisSize.min, children: [
                        if (exhausted || error != null)
                          AgentGlass(
                              child: ListTile(
                                  title: Text(exhausted
                                      ? const AgentProblem('agent_daily_limit')
                                          .message
                                      : error!),
                                  trailing: AiPressable(
                                      onTap: () {
                                        setState(() => error = null);
                                        refresh();
                                      },
                                      child: const Padding(
                                          padding: EdgeInsets.all(12),
                                          child: Text('刷新'))))),
                        AgentComposer(
                            input: input,
                            focus: focus,
                            photos: photos,
                            file: file,
                            remove: (i) => setState(() {
                                  if (i == photos.length) {
                                    file = null;
                                  } else {
                                    photos.removeAt(i);
                                  }
                                }),
                            menu: menu,
                            toggleMenu: toggleMenu,
                            effort: effort,
                            effortOpen: effortMenu,
                            toggleEffort: () {
                              setState(() {
                                effortMenu = !effortMenu;
                                menu = false;
                              });
                            },
                            send: ready ? send : null,
                            stop: busy ? stop : null,
                            picking: picking)
                      ])))));
    });
  }
}
