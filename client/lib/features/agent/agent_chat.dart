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
import '../../utils/app_feedback.dart';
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
import 'agent_study.dart';
import 'agent_tools.dart';
import 'agent_turn.dart';
import 'agent_messages.dart';
import 'dijkstra_view.dart';
import 'figure/blocks.dart';
import 'figure/figure_view.dart' show StudyProgress;
import 'lesson_course.dart';
import 'lesson.dart';
import 'lesson_examples.dart';
import 'study_entry.dart';

enum _Menu { attachments, effort, chat }

class AgentChat extends StatefulWidget {
  const AgentChat(
      {super.key,
      this.studyRequest,
      required this.repo,
      required this.initial,
      required this.prefs});
  final AgentConfigRepository repo;
  final AgentConfig initial;
  final StudyRequest? studyRequest;
  final AppPreferencesStore prefs;
  @override
  State<AgentChat> createState() => _AgentChatState();
}

class _AgentChatState extends State<AgentChat> with WidgetsBindingObserver {
  final input = TextEditingController();
  final scroll = ScrollController();
  final consentKey = GlobalKey();
  final lessonKeys = List.generate(campusLessons.length, (_) => GlobalKey());
  bool waitingForConsent = false;
  final turns = <AgentTurn>[];
  bool temporary = false;
  ({StudyRequest request, bool attached})? studyDraft;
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
  late StudyRequest? pendingStudy = widget.studyRequest;

  void readyForStudy() {
    final request = pendingStudy;
    if (request == null || failed) return;
    pendingStudy = null;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (current) prepareStudy(request);
    });
  }

  Future<void> loadApi() async {
    setState(() => loading = true);
    try {
      savedApi = await apiStore.load();
      failed = false;
    } catch (_) {
      failed = true;
    }
    if (!current) return;
    setState(() => loading = false);
    readyForStudy();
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
    if (!current) return;
    setState(() {
      if (result == null) return;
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
    WidgetsBinding.instance.addObserver(this);
    generation = academic.contextGeneration;
    academic.addListener(checkSession);
    loadApi();
    loadLocal();
    AccountSessionCleanupCoordinator.instance.register(this, closeSession);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && current && turns.isEmpty) {
      setState(() {});
    }
  }

  void loadLocal() {
    store.ready.then((_) {
      if (current && !temporary && turns.isEmpty && store.chats.isNotEmpty) {
        setState(() {});
      }
    });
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
    studyDraft = null;
    clarification = null;
    turns.clear();
    photos.clear();
    input.clear();
    file = null;
    csvSource = null;
    failedAttachment = null;
    waitingForConsent = false;
    error = null;
    menu = null;
  }

  bool get hasDraft =>
      input.text.isNotEmpty || photos.isNotEmpty || file != null;

  Future<void> changeChat({Data? saved, bool toggleTemporary = false}) async {
    if (!current ||
        busy ||
        picking ||
        (saved != null && saved['id'] == chatId)) {
      return;
    }
    final loseChat = temporary && turns.isNotEmpty;
    if (hasDraft || loseChat) {
      final what = [if (loseChat) '临时对话', if (hasDraft) '未发送的内容'].join('和');
      if (!await covered(() => confirmRemoval(context, '放弃$what？', '放弃'))) {
        return;
      }
    }
    if (!current || busy || picking) return;
    setState(() {
      newChat();
      if (toggleTemporary) temporary = !temporary;
      if (saved != null) {
        temporary = false;
        chatId = saved['id'];
        for (final data in saved['turns']) {
          turns.add(AgentTurn.fromJson(data));
        }
      }
    });
    if (saved != null) bottom(force: true);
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
        // 关闭图解预览和追问弹窗。仅在助手打开资料库等页面时退出上层页面。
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

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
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
    if (!force && scroll.hasClients && scroll.position.extentAfter > 72) return;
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

  void toggleMenu(_Menu value) {
    if (!current) return;
    focus.unfocus();
    setState(() => menu = menu == value ? null : value);
  }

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
        var selected = await pickAgentFile();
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
        final selected =
            await pickAgentPhotos(context, source, 3 - photos.length);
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

  void fill(String prompt) {
    studyDraft = null;
    if (clarification == studyNeedsFile) setState(() => clarification = null);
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
      studyDraft = null;
      input.text = turn.question;
      photos
        ..clear()
        ..addAll(turn.photos);
      file = turn.file;
      csvSource = null;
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

  /// 正在看的对话被删除后回到新对话，避免下次提问又把它存回来。
  void chatRemoved(Data? chat) {
    if (!current || temporary) return;
    if (chat == null || chat['id'] == chatId) {
      setState(newChat);
    } else if (turns.isEmpty) {
      setState(() {});
    }
  }

  Future<void> chooseAccess() async {
    final always = widget.prefs.getBool(access.key) == true;
    final value = await covered(() => showAppActionSheet<bool>(
            context: context,
            title: '读取个人资料 · ${api?.base.host ?? '内置 AI'}',
            actions: [
              AppSheetAction(false, access.conversation ? '取消本次对话授权' : '每次询问',
                  subtitle: '用到课表、成绩等资料时先问你',
                  selected: !always && !access.conversation),
              AppSheetAction(true, '始终允许',
                  subtitle: '不再询问，用到的资料直接发给当前模型服务', selected: always),
            ]));
    if (value == null || !current) return;
    try {
      if (!await widget.prefs.setBool(access.key, value)) {
        throw StateError('授权偏好保存失败');
      }
    } catch (_) {
      if (mounted && current) {
        AppFeedback.warning('资料授权保存失败，请重试', context: context);
      }
      return;
    }
    if (!current) return;
    setState(() => access.conversation = false);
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
        onOpen: (chat) => close(() => changeChat(saved: chat)),
        manage: manage,
        clear: clearChats,
        onNew: () => close(changeChat));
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
      item(AgentIcons.bookmark, '互动复习', study),
      item(AgentIcons.temporary, temporary ? '退出临时对话' : '临时对话',
          () => changeChat(toggleTemporary: true)),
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
      'preview': copyAgentAnswer(done.last.answer)
          .replaceAll(RegExp(r'[*#`|>]'), '')
          .replaceAll(RegExp(r'\s+'), ' ')
          .trim(),
      'turns': [for (final t in done) t.toJson()]
    };
    try {
      // 立即转成普通数据，之后的界面变化不影响已存内容。
      await store.saveChat(jsonDecode(jsonEncode(chat)));
    } catch (_) {
      if (mounted && current) {
        AppFeedback.warning('对话未能保存到本机，退出前请复制需要的内容', context: context);
      }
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

  Future<void> refresh({AgentProblem? rejection}) async {
    if (!current || refreshing) return;
    setState(() => refreshing = true);
    try {
      if (rejection != null) {
        // 本站已拒绝本账号。不得用下一次断网时读到的旧配置恢复发送。
        await widget.repo.revoke();
        throw rejection;
      }
      final latest = await widget.repo.load();
      if (!current) return;
      config = latest;
      configError = null;
    } on AgentProblem catch (e) {
      if (!current) return;
      if (e.code == 'login_required') {
        closeSession();
        return;
      }
      // 本人仍在当前会话，可以编辑失败的问题和草稿，重新放行后手动发送。
      configError = e.message;
    } catch (_) {
      configError = '配置加载失败，请重试';
    } finally {
      if (current) setState(() => refreshing = false);
    }
  }

  Future<void> send(
      {AgentTurn? retry,
      String? prompt,
      AgentTurn? source,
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
    final turn = AgentTurn(question.isEmpty ? '请根据附件内容帮我处理' : question,
        photos: fromInput ? List.of(photos) : retry?.photos ?? const [],
        file: fromInput ? file : retry?.file);
    final draft = fromInput ? studyDraft : null;
    final parent = source ?? turns.lastOrNull;
    if (retry != null) {
      turn.study = retry.study;
    } else if (draft != null) {
      final choice = draft.request;
      if (!turn.attached && draft.attached) {
        setState(() => clarification = studyNeedsFile);
        return;
      }
      turn.study = StudyPath.start(
          topic: choice.topic.isEmpty ? null : choice.topic,
          material: turn.attached,
          intent: switch (choice.mode) {
            StudyMode.practice => StudyIntent.practice,
            StudyMode.trace => StudyIntent.trace,
            _ => StudyIntent.learn,
          });
    } else if (!turn.attached) {
      turn.study = parent?.study?.follow(intent ?? StudyIntent.follow);
    }
    // 题卡生成的提问本身就可能含有资料，重试仍需在每次发包前复核原来源。
    final origin = retry ?? (source?.study == null ? null : source);
    if (origin != null) {
      turn.personal = origin.needsConsent(api?.recipient);
      turn.deviceData = origin.deviceData;
      turn.memorySources.addAll(origin.memorySources);
    }
    final history = turns.takeWhile((t) => t != retry).toList();
    if (source?.study != null) history.length = history.indexOf(source!) + 1;
    final repo = widget.repo;
    final edu = context.read<EduProvider>();
    final schedule = context.read<CourseScheduleProvider>();
    focus.unfocus();
    setState(() {
      menu = null;
      if (fromInput) {
        studyDraft = null;
        input.clear();
        photos.clear();
        file = null;
        csvSource = null;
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
                          onPressed: () {
                            setState(() => failed = false);
                            readyForStudy();
                          },
                          child: const Text('本次使用内置 AI'))
                    ])));
    }
    final idle = !busy && !picking && !savingEffort;
    final ready = idle && !exhausted && !refreshing && blocked == null;
    return AgentLayout(
        quota: api == null ? config.quota : '自己的 API',
        temporary: temporary,
        sidebar: idle ? sidebar : null,
        onClear: idle ? changeChat : null,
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
                recentChats: temporary || store.broken ? const [] : store.chats,
                tools: config.tools,
                visual: visual,
                preview: idle ? (visual ? preview : settings) : null,
                study: idle ? study : null,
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
                onSelect: ready ? fill : null)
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
                            if (turn.lesson case final i?)
                              Padding(
                                  key: lessonKeys[i],
                                  padding: const EdgeInsets.only(bottom: 24),
                                  child: LessonBody(i, results: scores,
                                      complete: (missed) {
                                    setState(() => turn.mistakes = missed);
                                    saveChat();
                                  },
                                      next: idle ? openLesson : null,
                                      plan: idle ? offlineCourse : null))
                            else
                              StudyProgress(turn.studyProgress, () {
                                if (turn.done && !busy) saveChat();
                              },
                                  key: GlobalObjectKey(turn),
                                  child: AgentMessages(turn,
                                      consentKey: turn == turns.last &&
                                              waitingForConsent
                                          ? consentKey
                                          : null,
                                      prompts: turn == turns.last
                                          ? followUps(turns, visual: visual)
                                          : const [],
                                      registry: registry,
                                      undo: undoMemory,
                                      retry: ready && canRetry(turn)
                                          ? () => send(retry: turn)
                                          : null,
                                      edit: idle ? () => edit(turn) : null,
                                      ask: ready
                                          ? (prompt) =>
                                              send(prompt: prompt, source: turn)
                                          : null,
                                      onStudy: ready
                                          ? (prompt, intent) => send(
                                              prompt: prompt,
                                              source: turn,
                                              intent: intent)
                                          : null, onResult: (result) {
                                    final wait = turn.pendingReceipt;
                                    if (current &&
                                        wait != null &&
                                        !wait.isCompleted) {
                                      wait.complete(result);
                                    }
                                  }))
                        ]))),
        composer: Column(mainAxisSize: MainAxisSize.min, children: [
          if (clarification case final text?)
            _Notice(text, () {
              setState(() => clarification = null);
              if (text == studyNeedsFile) {
                toggleMenu(_Menu.attachments);
              } else if (model.trim().isEmpty) {
                settings();
              } else {
                focus.requestFocus();
              }
            },
                label: text == studyNeedsFile
                    ? '选材料'
                    : model.trim().isEmpty
                        ? '去设置'
                        : '补充'),
          if (blocked case final message?)
            _Notice(message, refresh, label: refreshing ? '刷新中' : '刷新')
          else if (exhausted)
            TextButton(
                onPressed: settings, child: const Text('内置次数已用完，使用自己的 API')),
          if (blocked == null && (error != null || exhausted))
            _Notice(
                exhausted
                    ? const AgentProblem('agent_daily_limit').message
                    : error!, () {
              setState(() => error = null);
              if (!exhausted && failedAttachment != null) {
                attach(failedAttachment!);
              } else {
                refresh();
              }
            }, label: !exhausted && failedAttachment != null ? '重新选择' : '刷新'),
          AgentComposer(
              messages: turns.isEmpty || waitingForConsent ? null : scroll,
              input: input,
              focus: focus,
              photos: photos,
              file: file,
              editColumns: csvSource == null ? null : editColumns,
              remove: (i) => setState(() {
                    if (i == photos.length) {
                      file = null;
                      csvSource = null;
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
              // 用户编辑过的正文只按实际输入发送，不能沿用预填时的主题。
              onChanged: (_) {
                studyDraft = null;
                if (clarification == studyNeedsFile) {
                  setState(() => clarification = null);
                }
              },
              stop: busy ? stop : null,
              picking: picking)
        ]));
  }
}

/// 输入框上方的一条提示，额度用完或读取附件失败时出现。
class _Notice extends StatelessWidget {
  const _Notice(this.text, this.refresh, {required this.label});
  final String label;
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
                  TextButton(onPressed: refresh, child: Text(label))
                ]))));
  }
}
