import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:agent_core/agent_core.dart';
import 'package:dio/dio.dart' show CancelToken;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show SystemUiOverlayStyle;
import 'package:image_picker/image_picker.dart';
import 'package:provider/provider.dart';

import '../../providers/course_schedule_provider.dart';
import '../../providers/edu_provider.dart';
import '../../screens/publish/market_publish_form.dart';
import '../../services/post_draft_service.dart';
import '../../services/account_session_cleanup_coordinator.dart';
import '../../services/schedule/notice_import.dart';
import '../../platform/contracts/preferences_store.dart';
import '../../theme/app_theme_tokens.dart';
import 'agent_attachment.dart';
import 'agent_composer.dart';
import 'agent_effort.dart';
import 'agent_consent.dart';
import 'agent_surface.dart';
import 'agent_motion.dart';
import 'agent_welcome.dart';
import '../../widgets/app_page_background.dart';
import '../../widgets/app_bottom_sheet.dart';
import '../../widgets/global_background_wrapper.dart';
import '../academic/application/academic_session_controller.dart';
import '../academic/application/academic_login_coordinator.dart';
import '../academic/presentation/academic_login_dialog.dart';
import 'agent_sync_sheet.dart';
import 'agent_library.dart';
import 'agent_memory.dart';
import 'agent_repository.dart';
import 'agent_skills.dart';
import 'agent_store.dart';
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
  // 提案执行结果，随所属轮次带入后续提问。
  final results = <(AgentTurn, Data)>[];
  late AgentConfig config = widget.initial;
  late final academic = context.read<AcademicSessionController>();
  late int generation;
  bool Function()? sameLoginIdentity;
  Route<bool>? syncRoute;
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
  late final store = AgentStore(widget.repo.user);
  String? chatId;
  bool library = false;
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
    store.ready;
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
    results.clear();
    chatId = null;
    turns.clear();
    photos.clear();
    input.clear();
    file = null;
    error = null;
    menu = false;
    effortMenu = false;
  }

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
        // 记忆和历史页可能叠了几层，一并关掉，不给下一个账号看到。
        if (library) navigator.popUntil((r) => r == chat || r.isFirst);
        if (chat != null && chat.isActive) navigator.removeRoute(chat);
      });
      setState(() {});
    }
  }

  void stop() {
    turns.lastOrNull?.cancelWait();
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
        final selected =
            await pickAgentPhotos(context, source, 3 - photos.length);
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

  Future<void> openLibrary() async {
    focus.unfocus();
    await store.ready;
    if (!mounted || !current) return;
    library = true;
    final chat = await showAgentLibrary(context, store, widget.prefs);
    library = false;
    if (chat == null || !current || busy) return;
    setState(() {
      newChat();
      chatId = chat['id'];
      for (final data in chat['turns']) {
        final turn = AgentTurn.fromJson(data);
        turns.add(turn);
        results.addAll(
            [for (final r in data['results']) (turn, Data.from(r as Map))]);
      }
    });
    bottom(force: true);
  }

  /// 每轮结束后保存，失败的提问不进历史。
  Future<void> saveChat() async {
    final done = turns.where((t) => t.done && t.error == null).toList();
    if (done.isEmpty) return;
    final now = DateTime.now();
    final chat = <String, dynamic>{
      'id': chatId ??= '${now.microsecondsSinceEpoch}',
      'at': now.toIso8601String(),
      'title': done.first.question.replaceAll(RegExp(r'\s+'), ' '),
      'preview': done.last.answer
          .replaceAll(RegExp(r'[*#`|>]'), '')
          .replaceAll(RegExp(r'\s+'), ' ')
          .trim(),
      'turns': [
        for (final t in done)
          t.toJson([
            for (final (owner, data) in results)
              if (owner == t) data
          ])
      ]
    };
    try {
      // 立即转成普通数据，之后的界面变化不影响已存内容。
      await store.saveChat(jsonDecode(jsonEncode(chat)));
    } catch (_) {
      // 历史没存上不影响本次回答，下一轮结束会再存。
    }
  }

  Future<void> undoMemory(Remembered change) async {
    try {
      await store.undo(change);
    } catch (_) {
      if (current) error = '没有撤销成功，请到“助手的记忆”里删除';
    }
    if (current) setState(() {});
  }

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
        backgroundColor: AppThemeTokens.of(context).card,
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

  /// 只在对话授权或始终授权后附上，不含姓名和学号。
  String _profile(EduProvider edu) {
    final items = [
      if (edu.college.isNotEmpty) '学院 ${edu.college}',
      if (edu.major.isNotEmpty) '专业 ${edu.major}',
      if (edu.grade.isNotEmpty) '年级 ${edu.grade}'
    ];
    return items.isEmpty
        ? ''
        : '用户的教务资料：${items.join('，')}。涉及本人学院、专业或年级时直接使用，不要再问。';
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
        current: () => current && turns.contains(turn),
        cancel: token,
        openDraft: openDraft,
        openSyncLogin: openSyncLogin,
        openAcademicLogin: openAcademicLogin,
        turn: turn,
        access: access,
        onProgress: () {
          if (!active()) return;
          setState(() => turn.answer = '');
          bottom(force: turn.access.pending != null);
        });

    final skill = AgentSkill.command(turn.question, config.skills);
    if (skill != null) {
      turn.steps.add(AgentStep(agentToolLabel(loadSkillName),
          name: loadSkillName, query: skill.name)
        ..finish(true)
        ..detail = '');
    }
    final skills = skill == null ? config.skills : const <AgentSkill>[];
    // 最近五轮问答。最近一次附件随历史重发，追问时仍看得到，更早的只留名称。
    final previous =
        turns.where((t) => t != turn && t.done && t.error == null).toList();
    final recent =
        previous.skip(previous.length > 5 ? previous.length - 5 : 0).toList();
    final withFiles = recent.where((t) => t.attached).lastOrNull;
    final past = [
      for (final t in recent) ...[
        ...t.history(attachments: t == withFiles),
        for (final (owner, data) in results)
          if (owner == t) data
      ]
    ];
    var firstCall = true;
    try {
      await store.ready;
      final memoryKey = AgentStore.memoryKey(repo.user);
      if (!store.broken && widget.prefs.getBool(memoryKey) == null) {
        final ask = turn.memoryAsk = Completer();
        turn.watch.stop();
        if (active()) setState(() {});
        final choice = await task.userWait(ask.future);
        turn.watch.start();
        if (choice != null) await widget.prefs.setBool(memoryKey, choice);
        if (active()) setState(() {});
      }
      final useMemory =
          !store.broken && widget.prefs.getBool(memoryKey) == true;
      final known = List.of(store.memories);
      final endpoint =
          AgentEndpoint(repo.auth.token!, config.model, await repo.version);
      final result = await AgentRuntime(
          tools: tools.register(config.tools, task, skills: skills),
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
            turn.round = round;
            return requestAgentModel(ModelExchange(connection, task), endpoint,
                messages, schemas, effort, (partial) {
              if (!active()) return;
              setState(() {
                // 推理摘要可能是英文过程标签或带 Markdown 记号，只展示中文说明。
                final thought = partial.publicReasoning
                    .replaceAll(RegExp(r'[*#`]'), '')
                    .trim();
                if (thought.contains(RegExp(r'[\u4e00-\u9fff]'))) {
                  turn.thoughts[round] = thought;
                }
                turn.answer = beforeToolProtocol(
                    splitMemory(partial.text, streaming: true).$1);
              });
              bottom();
            });
          }).execute([
        {
          'role': 'system',
          'content':
              '${config.prompt}\n当前时间 ${DateTime.now().toIso8601String()}。日期范围左闭右开。不得声称提案已执行。工具未同步时请说明同步入口。提案有效期五分钟。${access.allowed ? _profile(edu) : ''}${skill?.instruction ?? AgentSkill.directory(skills)}${useMemory ? memoryPrompt(known) : ''}'
        },
        ...past,
        turn.userMessage,
      ]);
      task.check();
      if (!current) return;
      final (answer, note) = splitMemory(result.text);
      turn.answer = answer.isEmpty ? '好的。' : answer;
      if (useMemory) {
        final used = [
          for (final i in note.used.toSet())
            if (i > 0 && i <= known.length) known[i - 1].text
        ];
        if (used.isNotEmpty) {
          turn.steps.insert(
              turn.steps.lastIndexWhere((s) => s.name == loadSkillName) + 1,
              AgentStep(agentToolLabel(recallName),
                  name: recallName, query: used.join('；'))
                ..finish(true)
                ..detail = '${used.length} 条');
        }
        turn.remembered
            .addAll(await remember(store, note.drafts, turn.question, known));
        if (!current) return;
      }
      turn.finish();
      unawaited(saveChat());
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
              child: AnnotatedRegion<SystemUiOverlayStyle>(
                  value: (theme.brightness == Brightness.dark
                          ? SystemUiOverlayStyle.light
                          : SystemUiOverlayStyle.dark)
                      .copyWith(
                          statusBarColor: Colors.transparent,
                          systemNavigationBarColor: Colors.transparent),
                  child: Scaffold(
                      backgroundColor: wall ? Colors.transparent : null,
                      body: AgentLayout(
                          headerBackdrop:
                              wall ? const CustomBackgroundLayer() : null,
                          right: effortMenu,
                          quota: config.quota,
                          onTitle: busy || picking ? null : openLibrary,
                          onClear:
                              busy || picking ? null : () => setState(newChat),
                          dismiss: () =>
                              setState(() => menu = effortMenu = false),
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
                                              undo: undoMemory,
                                              retry: ready && !turn.lost
                                                  ? () => send(retry: turn)
                                                  : null,
                                              edit: ready
                                                  ? () => edit(turn)
                                                  : null,
                                              ask: ask, onResult: (data) {
                                            if (current) {
                                              results.add((turn, data));
                                              saveChat();
                                            }
                                          })
                                      ])),
                          composer:
                              Column(mainAxisSize: MainAxisSize.min, children: [
                            if (exhausted || error != null)
                              AgentGlass(
                                  child: ListTile(
                                      title: Text(exhausted
                                          ? const AgentProblem(
                                                  'agent_daily_limit')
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
                          ]))))));
    });
  }
}
