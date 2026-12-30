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
import 'agent_pdf_session.dart';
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
import 'figure/blocks.dart';
import 'figure/figure_view.dart' show StudyProgress;
import 'lesson_course.dart';
import 'lesson.dart';

part 'agent_chat_history.dart';
part 'agent_chat_input.dart';
part 'agent_chat_send.dart';
part 'agent_chat_session.dart';
part 'agent_chat_settings.dart';
part 'agent_chat_study.dart';

enum _Menu { attachments, effort, chat }

class AgentChat extends StatefulWidget {
  const AgentChat(
      {super.key,
      this.startReview = false,
      required this.repo,
      required this.initial,
      required this.prefs});
  final AgentConfigRepository repo;
  final AgentConfig initial;
  final bool startReview;
  final AppPreferencesStore prefs;
  @override
  State<AgentChat> createState() => _AgentChatState();
}

class _AgentChatState extends State<AgentChat>
    with
        WidgetsBindingObserver,
        _ChatSession,
        _ChatHistory,
        _ChatInput,
        _ChatStudy,
        _ChatSettings,
        _ChatSend {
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

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    AccountSessionCleanupCoordinator.instance.unregister(this);
    academic.removeListener(checkSession);
    closed = true;
    stop();
    forgetPdf();
    focus.dispose();
    input.dispose();
    scroll.dispose();
    super.dispose();
  }

  void toggleMenu(_Menu value) {
    if (!current) return;
    focus.unfocus();
    setState(() => menu = menu == value ? null : value);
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
      item(AgentIcons.bookmark, '复习', study),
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
    final hadDraft = hasDraft;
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
              pick: attach, canPhoto: photoSlots > 0, canFile: file == null),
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
                openSettings: idle ? settings : null,
                study: idle ? study : null,
                reviewHint: reviewHint,
                temporary: temporary,
                showPrompts: menu == null &&
                    (temporary || file == null && photos.isEmpty),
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
                                  key: ObjectKey(turn),
                                  padding: const EdgeInsets.only(bottom: 24),
                                  child: LessonBody(i, results: scores,
                                      complete: (missed) {
                                    setState(() => turn.mistakes = missed);
                                    saveChat();
                                  }, next: null, plan: null))
                            else
                              StudyProgress(
                                  turn.studyProgress,
                                  () {
                                    if (turn.done && !busy) saveChat();
                                  },
                                  key: GlobalObjectKey(turn),
                                  focusQuestion: (offset, index) {
                                    turns.last
                                        .focusQuestion(turn, offset, index);
                                  },
                                  similar: ready && canPractice(turn)
                                      ? (offset, index) =>
                                          practice(turn, offset, index)
                                      : null,
                                  child: AgentMessages(turn,
                                      consentKey:
                                          turn == turns.last && waitingForConsent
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
                                      chooseFile: ready &&
                                              turn == turns.last &&
                                              turn.file?.allImages == true &&
                                              !hasDraft
                                          ? () => attach(AttachmentSource.file)
                                          : null,
                                      edit: idle &&
                                              turn.replyTo == null &&
                                              turn.file?.fullText != true
                                          ? () => edit(turn)
                                          : null,
                                      ask: ready
                                          ? (prompt) =>
                                              send(prompt: prompt, source: turn)
                                          : null,
                                      onFigure: ready ? (prompt, offset) => send(prompt: prompt, source: turn, figureAt: offset) : null,
                                      onStudy: ready ? (prompt, intent, offset) => send(prompt: prompt, source: turn, figureAt: offset, intent: intent) : null, onResult: (result) {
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
              if (model.trim().isEmpty) {
                settings();
              } else {
                focus.requestFocus();
              }
            }, label: model.trim().isEmpty ? '去设置' : '补充'),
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
              editFile: pdfDraft != null
                  ? editPdf
                  : csvSource == null
                      ? null
                      : editColumns,
              remove: (i) => setState(() {
                    final page = i - photos.length;
                    if (page < 0) {
                      photos.removeAt(i);
                    } else if (file case final f?
                        when page < f.pageImages.length) {
                      file =
                          f.removePageImage(f.pageImages.keys.elementAt(page));
                      if (file == null) pdfDraft = null;
                    } else {
                      file = null;
                      csvSource = null;
                      pdfDraft = null;
                    }
                  }),
              menu: menu == _Menu.attachments,
              toggleMenu: () => toggleMenu(_Menu.attachments),
              model: model,
              effort: effort,
              effortOpen: menu == _Menu.effort,
              toggleEffort: () => toggleMenu(_Menu.effort),
              send: ready ? send : null,
              onChanged: (_) {
                if (reviewHint ||
                    turns.lastOrNull?.study != null && hadDraft != hasDraft) {
                  setState(() => reviewHint = false);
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
