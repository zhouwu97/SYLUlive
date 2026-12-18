import 'dart:io';
import 'dart:convert';

import 'package:agent_core/agent_core.dart';
import 'package:dio/dio.dart' show CancelToken;
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:provider/provider.dart';

import '../../providers/course_schedule_provider.dart';
import '../../providers/edu_provider.dart';
import '../../screens/publish/market_publish_form.dart';
import '../../services/post_draft_service.dart';
import '../../services/account_session_cleanup_coordinator.dart';
import '../../services/schedule/notice_import.dart';
import '../../theme/app_theme_tokens.dart';
import '../../widgets/app_card.dart';
import '../../widgets/app_page_background.dart';
import '../academic/application/academic_session_controller.dart';
import 'agent_repository.dart';
import 'agent_tools.dart';
import 'agent_proposal_card.dart';

class AgentChat extends StatefulWidget {
  const AgentChat(
      {super.key,
      required this.repo,
      required this.initial,
      required this.personal});
  final AgentConfigRepository repo;
  final AgentConfig initial;
  final bool personal;
  @override
  State<AgentChat> createState() => _AgentChatState();
}

class _Line {
  _Line(this.text, {this.user = false, this.card, this.image});
  String text;
  final bool user;
  final AgentProposal? card;
  final Uint8List? image;
}

class _AgentChatState extends State<AgentChat> {
  final input = TextEditingController();
  final scroll = ScrollController();
  final lines = <_Line>[];
  final history = <Data>[];
  late AgentConfig config = widget.initial;
  late final academic = context.read<AcademicSessionController>();
  late final int generation;
  late final registry = proposalRegistry(() => current ? generation : -1);
  String? stage, error;
  Uint8List? image;
  String? photoPath;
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
    if (widget.personal) {
      draftStore.load().then((value) {
        if (current && value != null) setState(() => savedDraft = value);
      });
    }
    AccountSessionCleanupCoordinator.instance.register(this, closeSession);
  }

  void checkSession() {
    if (!current) closeSession();
  }

  void closeSession() {
    if (closed) return;
    closed = true;
    stop();
    history.clear();
    lines.clear();
    image = null;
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
    input.dispose();
    scroll.dispose();
    super.dispose();
  }

  void bottom() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (scroll.hasClients) scroll.jumpTo(scroll.position.maxScrollExtent);
    });
  }

  Future<void> attach() async {
    final source = await showModalBottomSheet<ImageSource>(
        context: context,
        builder: (ctx) => SafeArea(
                child: Column(mainAxisSize: MainAxisSize.min, children: [
              ListTile(
                  leading: const Icon(Icons.photo_camera_outlined),
                  title: const Text('拍照'),
                  onTap: () => Navigator.pop(ctx, ImageSource.camera)),
              ListTile(
                  leading: const Icon(Icons.photo_outlined),
                  title: const Text('从相册选择'),
                  onTap: () => Navigator.pop(ctx, ImageSource.gallery)),
            ])));
    if (source == null || !current) return;
    setState(() => picking = true);
    try {
      final file = await ImagePicker().pickImage(
          source: source,
          maxWidth: 1280,
          maxHeight: 1280,
          imageQuality: 82,
          requestFullMetadata: false);
      if (file == null || !current) return;
      final bytes =
          await compute(prepareNoticeImportImage, await file.readAsBytes());
      if (!current) return;
      if (bytes.length > 650000) throw const FormatException('图片过大，请裁剪后重试');
      setState(() {
        photoPath = file.path;
        image = bytes;
        error = null;
      });
    } catch (e) {
      if (current) {
        setState(
            () => error = e is FormatException ? e.message : '无法读取图片，请重新选择');
      }
    } finally {
      if (current) setState(() => picking = false);
    }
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

  Future<void> send() async {
    final question = input.text.trim();
    final photo = image;
    if (!current ||
        busy ||
        picking ||
        exhausted ||
        question.isEmpty && photo == null) {
      return;
    }
    final text = question.isEmpty ? '请根据图片内容帮我处理' : question;
    final repo = widget.repo;
    final edu = context.read<EduProvider>();
    final schedule = context.read<CourseScheduleProvider>();
    final answer = _Line('');
    final connection = client = HttpClient();
    final task = budget = AgentBudget(
        deadline: Duration(seconds: config.seconds), maxRequests: config.calls);
    final token = cancel = CancelToken();
    bool active() => current && task.active;
    setState(() {
      lines.addAll([_Line(text, user: true, image: photo), answer]);
      input.clear();
      image = null;
      error = null;
      stage = '正在思考…';
    });
    bottom();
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
        question: text,
        image: photo,
        cancel: token,
        photoPath: photo == null ? null : photoPath,
        openDraft: openDraft,
        preview: (card) {
          if (active()) {
            setState(() => lines.insert(
                lines.indexOf(answer), _Line('', card: card as AgentProposal)));
            bottom();
          }
        });

    final exchange = ModelExchange(connection, task);
    try {
      final endpoint =
          AgentEndpoint(repo.auth.token!, config.model, await repo.version);
      final result = await AgentRuntime(
          tools: tools.register(config.tools, widget.personal),
          maxSteps: config.rounds,
          maxToolsPerRound: config.perRound,
          budget: task,
          active: active,
          offered: tools.offered,
          onTool: (_) {},
          onStage: (label) {
            if (active()) setState(() => stage = '$label…');
          },
          validate: (_, __) {},
          model: (messages, schemas, round) {
            if (round > 0) {
              setState(() {
                answer.text = '';
                stage = '正在整理结果…';
              });
            }
            return requestAgentModel(exchange, endpoint, messages, schemas,
                (partial) {
              if (!active() || partial.text.isEmpty) return;
              setState(() {
                stage = null;
                answer.text = beforeToolProtocol(partial.text);
              });
              bottom();
            });
          }).execute([
        {
          'role': 'system',
          'content':
              '${config.prompt}\n当前时间 ${DateTime.now().toIso8601String()}。日期范围左闭右开。不得声称提案已执行。工具未同步时请说明同步入口。提案有效期五分钟。'
        },
        ...history.skip(history.length > 10 ? history.length - 10 : 0),
        {
          'role': 'user',
          'content': photo == null
              ? text
              : [
                  {'type': 'text', 'text': text},
                  {
                    'type': 'image_url',
                    'image_url': {
                      'url': 'data:image/jpeg;base64,${base64Encode(photo)}'
                    }
                  }
                ]
        },
      ]);
      if (!active()) return;
      answer.text = result.text;
      history.addAll([
        {'role': 'user', 'content': text},
        {'role': 'assistant', 'content': result.text}
      ]);
    } catch (e) {
      if (!current) return;
      answer.text = task.active
          ? switch (e) {
              AgentProblem p => p.message,
              NoticeImportException n => n.message,
              AiEndpointException a => a.message,
              _ => '请求未完成，请检查网络后重试',
            }
          : task.stopReason ?? '已停止';
      if (task.active && input.text.isEmpty) {
        input.text = question;
        image = photo;
      }
    } finally {
      connection.close(force: true);
      if (current) {
        setState(() => stage = null);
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

  Widget message(_Line line) {
    final tokens = AppThemeTokens.of(context);
    if (line.card case final proposal?) {
      return AgentProposalCard(
          key: ObjectKey(proposal),
          card: proposal,
          registry: registry,
          onResult: (result) => history.add({
                'role': 'system',
                'content': '用户处理了提案 ${proposal.type}，实际结果为 $result'
              }));
    }
    if (line.text.isEmpty) return const SizedBox.shrink();
    return Align(
        alignment: line.user ? Alignment.centerRight : Alignment.centerLeft,
        child: FractionallySizedBox(
            widthFactor: 0.9,
            child: AppCard(
                color: line.user ? tokens.primaryContainer : tokens.card,
                margin: const EdgeInsets.symmetric(vertical: 6),
                child: Padding(
                    padding: const EdgeInsets.all(14),
                    child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          if (line.image != null)
                            Image.memory(line.image!, height: 96),
                          SelectableText(line.text,
                              style: TextStyle(
                                  color: tokens.textPrimary, height: 1.5)),
                        ])))));
  }

  @override
  Widget build(BuildContext context) {
    if (closed) return const SizedBox.shrink();
    final tokens = AppThemeTokens.of(context);
    return AppPageBackground(
        builder: (ctx) => Scaffold(
            backgroundColor: AppPageBackground.color(
                ctx, Theme.of(ctx).scaffoldBackgroundColor),
            appBar: AppBar(title: const Text('校园助手'), actions: [
              if (savedDraft case final draft?)
                IconButton(
                    tooltip: '继续编辑二手帖草稿',
                    onPressed: () => openDraft(draft),
                    icon: const Icon(Icons.edit_note)),
              Padding(
                  padding: const EdgeInsets.only(right: 16),
                  child: Text(config.quota,
                      style: Theme.of(ctx).textTheme.labelLarge))
            ]),
            body: SafeArea(
                child: Column(children: [
              Expanded(
                  child: lines.isEmpty
                      ? Center(
                          child: SingleChildScrollView(
                              padding: const EdgeInsets.all(24),
                              child: Column(children: [
                                Icon(Icons.auto_awesome_rounded,
                                    size: 36, color: tokens.primary),
                                const SizedBox(height: 16),
                                Text(widget.personal ? '今天想了解什么？' : '仅查询公共信息',
                                    style: Theme.of(ctx).textTheme.titleLarge),
                                const SizedBox(height: 8),
                                Text('离开页面后清除对话',
                                    style:
                                        TextStyle(color: tokens.textSecondary)),
                                const SizedBox(height: 20),
                                for (final example in [
                                  if (widget.personal) '明天什么时候有空？',
                                  '最近有哪些竞赛可以报名？',
                                  '帮我查一下最新校园通知'
                                ])
                                  TextButton(
                                      onPressed: () => input.text = example,
                                      child: Text(example)),
                              ])))
                      : SingleChildScrollView(
                          controller: scroll,
                          padding: const EdgeInsets.symmetric(
                              horizontal: 16, vertical: 8),
                          child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: lines.map(message).toList()))),
              if (stage != null)
                Padding(
                    padding: const EdgeInsets.all(8),
                    child:
                        Text(stage!, style: TextStyle(color: tokens.primary))),
              if (exhausted || error != null)
                ListTile(
                    title: Text(exhausted
                        ? const AgentProblem('agent_daily_limit').message
                        : error!),
                    trailing: TextButton(
                        onPressed: () {
                          setState(() => error = null);
                          refresh();
                        },
                        child: const Text('刷新'))),
              if (image != null)
                Row(children: [
                  Image.memory(image!, height: 60),
                  IconButton(
                      tooltip: '移除图片',
                      onPressed: () => setState(() => image = null),
                      icon: const Icon(Icons.close))
                ]),
              AppCard(
                  margin: const EdgeInsets.all(12),
                  child: Padding(
                      padding: const EdgeInsets.all(6),
                      child: Row(children: [
                        if (widget.personal)
                          IconButton(
                              tooltip: '添加图片',
                              onPressed:
                                  busy || picking || exhausted ? null : attach,
                              icon: const Icon(
                                  Icons.add_photo_alternate_outlined)),
                        Expanded(
                            child: TextField(
                                controller: input,
                                enabled: !busy && !exhausted,
                                minLines: 1,
                                maxLines: 4,
                                decoration: InputDecoration(
                                    hintText: picking ? '正在处理图片…' : '输入问题',
                                    border: InputBorder.none))),
                        IconButton.filled(
                            tooltip: busy ? '停止' : '发送',
                            onPressed: busy
                                ? stop
                                : picking || exhausted
                                    ? null
                                    : send,
                            icon: Icon(busy
                                ? Icons.stop_rounded
                                : Icons.arrow_upward_rounded)),
                      ]))),
            ]))));
  }
}
