import 'dart:async';
import 'dart:convert';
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
import '../../platform/contracts/preferences_store.dart';
import '../../theme/app_theme_tokens.dart';
import 'agent_api.dart';
import 'agent_api_settings.dart';
import 'agent_attachment.dart';
import 'agent_composer.dart';
import 'agent_effort.dart';
import 'agent_icon.dart';
import 'agent_sidebar.dart';
import 'agent_consent.dart';
import 'agent_surface.dart';
import 'agent_welcome.dart';
import '../../widgets/app_action_sheet.dart';
import '../../widgets/app_bottom_sheet.dart';
import '../academic/application/academic_session_controller.dart';
import '../academic/application/academic_login_coordinator.dart';
import '../academic/presentation/academic_login_dialog.dart';
import 'agent_sync_sheet.dart';
import 'agent_library.dart';
import 'agent_repository.dart';
import 'agent_run.dart';
import 'agent_store.dart';
import 'agent_tools.dart';
import 'agent_turn.dart';
import 'agent_messages.dart';

enum _Menu { attachments, effort, chat }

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
  bool temporary = false;
  late AgentConfig config = widget.initial;
  late final academic = context.read<AcademicSessionController>();
  late int generation;
  bool Function()? sameLoginIdentity;
  Route<bool>? syncRoute;
  late final registry = proposalRegistry(() => current ? generation : -1);
  String? error;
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
  bool get busy => running != null;
  bool get exhausted => config.exhausted(api);

  Future<void> loadApi() async {
    setState(() => loading = true);
    try {
      savedApi = await apiStore.load();
      failed = false;
    } catch (_) {
      failed = true;
    }
    if (current) setState(() => loading = false);
  }

  Future<void> settings() async {
    if (!current || busy || picking || savingEffort) return;
    focus.unfocus();
    library = true;
    final result = await Navigator.push<(AgentApi?,)>(
        context,
        MaterialPageRoute(
            builder: (_) => AgentApiSettings(
                config: config,
                saved: savedApi,
                store: apiStore,
                prefs: widget.prefs,
                current: () => current)));
    library = false;
    if (!current || result == null) return;
    setState(() {
      final before = api;
      savedApi = result.$1;
      if (before?.recipient != api?.recipient) {
        newChat();
        access = newAccess();
      }
    });
  }

  Future<void> selectEffort(String level) async {
    if (!current || busy || savingEffort) return;
    final next = api?.select(effort: level);
    setState(() => savingEffort = true);
    try {
      if (next == null) {
        await widget.prefs.setString(agentEffortKey, level);
      } else {
        await apiStore.save(next);
        if (current) savedApi = next;
      }
    } catch (_) {
      if (current) error = '思考强度保存失败，请重试';
    }
    if (current) setState(() => savingEffort = false);
  }

  @override
  void initState() {
    super.initState();
    generation = academic.contextGeneration;
    academic.addListener(checkSession);
    loadApi();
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
    chatId = null;
    turns.clear();
    photos.clear();
    input.clear();
    file = null;
    error = null;
    menu = null;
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
    running?.stop();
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

  void toggleMenu(_Menu value) {
    if (!current) return;
    focus.unfocus();
    setState(() => menu = menu == value ? null : value);
  }

  Future<void> attach(AttachmentSource source) async {
    setState(() {
      menu = null;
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

  Future<void> openMemory() async {
    await store.ready;
    if (!mounted || !current) return;
    await covered(() => Navigator.push<void>(
        context,
        MaterialPageRoute(
            builder: (_) => AgentMemoryPage(store, widget.prefs))));
    if (current) setState(() {});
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

  Future<void> manage(Data chat) => covered(() async {
        final action = await showAppActionSheet<String>(
            context: context,
            title: AgentStore.nameOf(chat),
            actions: [
              AppSheetAction('pin', chat['pinned'] == true ? '取消置顶' : '置顶'),
              const AppSheetAction('rename', '重命名'),
              const AppSheetAction('delete', '删除', danger: true),
            ]);
        if (!mounted || !current) return;
        switch (action) {
          case 'pin':
            await pinChat(context, store, chat);
          case 'rename':
            await renameChat(context, store, chat);
          case 'delete':
            if (await deleteChat(context, store, chat)) chatRemoved(chat);
        }
      });

  Future<void> clearChats() => covered(() async {
        if (!await confirmRemoval(context, '清除全部对话？', '清除') ||
            !mounted ||
            !current) {
          return;
        }
        await attemptStore(context, store.clearChats);
        chatRemoved(null);
      });

  void openChat(Data chat) {
    if (!current || busy || picking) return;
    if (chat['id'] == chatId) return;
    setState(() {
      newChat();
      temporary = false;
      chatId = chat['id'];
      for (final data in chat['turns']) {
        turns.add(AgentTurn.fromJson(data));
      }
    });
    bottom(force: true);
  }

  /// 正在看的对话被删除后回到新对话，避免下次提问又把它存回来。
  void chatRemoved(Data? chat) {
    if (current && (chat == null || chat['id'] == chatId) && !temporary) {
      setState(newChat);
    }
  }

  Future<void> chooseAccess() async {
    final always = widget.prefs.getBool(access.key) == true;
    final value = await covered(() => showAppActionSheet<bool>(
            context: context,
            title: '读取个人资料 · ${api?.base.host ?? '内置 AI'}',
            actions: [
              AppSheetAction(false, '每次询问',
                  subtitle: '用到课表、成绩等资料时先问你', selected: !always),
              AppSheetAction(true, '始终允许',
                  subtitle: '不再询问，用到的资料直接发给当前模型服务', selected: always),
            ]));
    if (value == null || !current) return;
    await widget.prefs.setBool(access.key, value);
    if (!current) return;
    setState(() {
      if (!value) access.conversation = false;
    });
  }

  AgentSidebar sidebar(void Function([VoidCallback? after]) close) {
    final memory = widget.prefs.getBool(AgentStore.memoryKey(store.user));
    return AgentSidebar(
        store: store,
        currentId: chatId,
        entries: [
          (
            AgentIcons.server,
            '模型与接口',
            api == null ? '内置 AI' : '自己的 API',
            () => close(settings)
          ),
          (
            AgentIcons.bookmark,
            '记忆',
            memory == true ? '${store.memories.length} 条' : '未开启',
            () => close(openMemory)
          ),
          (
            AgentIcons.lock,
            '资料授权',
            widget.prefs.getBool(access.key) == true
                ? '始终允许'
                : access.conversation
                    ? '本次对话'
                    : '每次询问',
            chooseAccess
          ),
        ],
        onOpen: (chat) => close(() => openChat(chat)),
        manage: manage,
        clear: clearChats,
        onNew: () => close(() {
              if (current && !busy) setState(newChat);
            }));
  }

  Widget chatMenu() {
    final chat =
        store.chats.where((c) => !temporary && c['id'] == chatId).firstOrNull;
    AgentMenuItem item(AgentIcons icon, String label, VoidCallback run,
            {bool danger = false}) =>
        (
          icon: icon,
          label: label,
          danger: danger,
          onTap: () {
            setState(() => menu = null);
            run();
          }
        );
    return AgentMenuList([
      item(
          AgentIcons.temporary,
          temporary ? '退出临时对话' : '临时对话',
          () => setState(() {
                newChat();
                temporary = !temporary;
              })),
      if (chat != null) ...[
        item(AgentIcons.pin, chat['pinned'] == true ? '取消置顶' : '置顶',
            () => pinChat(context, store, chat)),
        item(AgentIcons.pencil, '重命名',
            () => covered(() => renameChat(context, store, chat))),
        item(
            AgentIcons.trash,
            '删除',
            () => covered(() async {
                  if (await deleteChat(context, store, chat)) chatRemoved(chat);
                }),
            danger: true),
      ]
    ], width: 190);
  }

  /// 每轮结束后保存，失败的提问不进历史。
  Future<void> saveChat() async {
    if (temporary) return;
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
      'turns': [for (final t in done) t.toJson()]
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
    if (!current || busy || picking || exhausted || savingEffort || library) {
      return;
    }
    if (retry != null && !retry.canResend(api?.recipient, access)) return;
    final fromInput = retry == null && prompt == null;
    final question = retry?.question ?? prompt ?? input.text.trim();
    final turn = AgentTurn(question.isEmpty ? '请根据附件内容帮我处理' : question,
        photos: fromInput ? List.of(photos) : retry?.photos ?? const [],
        file: fromInput ? file : retry?.file)
      ..personal = retry?.needsConsent(api?.recipient) ?? false;
    final repo = widget.repo;
    final edu = context.read<EduProvider>();
    final schedule = context.read<CourseScheduleProvider>();
    focus.unfocus();
    setState(() {
      menu = null;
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
        cancel: CancelToken(),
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
        tools: tools,
        store: store,
        previous: turns.take(turns.length - 1),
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
    if (turn.error == null) {
      for (final old
          in turns.reversed.where((t) => t.done && t.error == null).skip(3)) {
        old.queries.clear();
      }
    }
    setState(() {});
    bottom();
    await Future.wait([if (turn.error == null) saveChat(), refresh()]);
    if (current) setState(() => running = null);
  }

  @override
  Widget build(BuildContext context) {
    if (closed) return const SizedBox.shrink();
    if (loading || failed) {
      return AgentLayout(
          quota: loading ? '正在准备' : '读取失败',
          onClear: null,
          composer: const SizedBox.shrink(),
          content: Center(
              child: loading
                  ? const CircularProgressIndicator()
                  : Column(mainAxisSize: MainAxisSize.min, children: [
                      const Text('无法读取系统安全存储'),
                      TextButton(onPressed: loadApi, child: const Text('重试')),
                      TextButton(
                          onPressed: () => setState(() => failed = false),
                          child: const Text('本次使用内置 AI'))
                    ])));
    }
    final ready = !busy && !picking && !exhausted && !savingEffort;
    final ask = ready ? (String prompt) => send(prompt: prompt) : null;
    final idle = !busy && !picking && !savingEffort;
    return AgentLayout(
        quota: api == null ? config.quota : '自己的 API',
        temporary: temporary,
        sidebar: idle ? sidebar : null,
        onClear: idle ? () => setState(newChat) : null,
        onMore: idle ? () => toggleMenu(_Menu.chat) : null,
        dismiss: () => setState(() => menu = null),
        menuAt: switch (menu) {
          _Menu.chat => Alignment.topRight,
          _Menu.effort => Alignment.bottomRight,
          _ => Alignment.bottomLeft
        },
        menu: switch (menu) {
          null => null,
          _Menu.chat => chatMenu(),
          _Menu.attachments => AttachmentMenu(
              pick: attach, canPhoto: photos.length < 3, canFile: file == null),
          _Menu.effort => effort == null
              ? null
              : EffortMenu(
                  model: model,
                  levels: api == null ? config.levels : null,
                  value: effort!,
                  onConfig: idle
                      ? () {
                          setState(() => menu = null);
                          settings();
                        }
                      : null,
                  select: selectEffort)
        },
        content: turns.isEmpty
            ? AgentWelcome(
                data: scheduleOverview(context.watch<CourseScheduleProvider>()),
                temporary: temporary,
                showPrompts: menu == null,
                pickNotice: ready &&
                        !temporary &&
                        api == null &&
                        config.tools.containsKey('propose_exam_import')
                    ? () => attach(AttachmentSource.gallery)
                    : null,
                openDraft: temporary || savedDraft == null
                    ? null
                    : () => openDraft(savedDraft!),
                onSelect: ask)
            : Builder(
                builder: (context) => SingleChildScrollView(
                    controller: scroll,
                    keyboardDismissBehavior:
                        ScrollViewKeyboardDismissBehavior.onDrag,
                    padding: EdgeInsets.fromLTRB(
                        20,
                        MediaQuery.paddingOf(context).top + 8,
                        20,
                        MediaQuery.paddingOf(context).bottom + 8),
                    child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          for (final turn in turns)
                            AgentMessages(turn,
                                key: ObjectKey(turn),
                                registry: registry,
                                undo: undoMemory,
                                retry: ready &&
                                        turn.canResend(api?.recipient, access)
                                    ? () => send(retry: turn)
                                    : null,
                                edit: ready ? () => edit(turn) : null,
                                ask: ask, onResult: (result) {
                              final wait = turn.pendingReceipt;
                              if (current &&
                                  wait != null &&
                                  !wait.isCompleted) {
                                wait.complete(result);
                              }
                            })
                        ]))),
        composer: Column(mainAxisSize: MainAxisSize.min, children: [
          if (exhausted)
            TextButton(
                onPressed: settings, child: const Text('内置次数已用完，使用自己的 API')),
          if (error != null || exhausted)
            _Notice(
                exhausted
                    ? const AgentProblem('agent_daily_limit').message
                    : error!, () {
              setState(() => error = null);
              refresh();
            }),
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
              menu: menu == _Menu.attachments,
              toggleMenu: () => toggleMenu(_Menu.attachments),
              model: model,
              effort: effort,
              effortOpen: menu == _Menu.effort,
              toggleEffort: () => toggleMenu(_Menu.effort),
              send: ready ? send : null,
              stop: busy ? stop : null,
              picking: picking)
        ]));
  }
}

/// 输入框上方的一条提示，额度用完或读取附件失败时出现。
class _Notice extends StatelessWidget {
  const _Notice(this.text, this.refresh);
  final String text;
  final VoidCallback refresh;

  @override
  Widget build(BuildContext context) {
    final t = AppThemeTokens.of(context);
    return Padding(
        padding: const EdgeInsets.fromLTRB(12, 10, 12, 0),
        child: AgentGlass(
            height: null,
            radius: 18,
            child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 4, 6, 4),
                child: Row(children: [
                  Expanded(
                      child: Text(text,
                          style: TextStyle(
                              fontSize: 14,
                              height: 1.45,
                              color: t.textPrimary))),
                  TextButton(onPressed: refresh, child: const Text('刷新'))
                ]))));
  }
}
