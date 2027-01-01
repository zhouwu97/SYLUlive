import 'dart:async';
import 'dart:io';

import 'package:agent_core/agent_core.dart';
import 'package:flutter/material.dart';

import '../../platform/contracts/preferences_store.dart';
import '../../platform/contracts/secure_store.dart';
import '../../theme/app_theme_tokens.dart';
import '../../utils/app_feedback.dart';
import '../../widgets/app_bottom_sheet.dart';
import '../../widgets/app_dialog.dart';
import '../../widgets/settings/settings_switch.dart';
import '../../widgets/settings/settings_tile.dart';
import 'agent_api.dart';
import 'agent_library.dart';
import 'agent_repository.dart';
import 'agent_surface.dart';
import 'package:shenliyuan/theme/app_icons.dart';

class AgentApiSettings extends StatefulWidget {
  const AgentApiSettings(
      {super.key,
      required this.config,
      required this.saved,
      required this.store,
      required this.prefs,
      required this.current});
  final AgentConfig config;
  final AgentApi? saved;
  final AgentApiStore store;
  final AppPreferencesStore prefs;
  final bool Function() current;
  @override
  State<AgentApiSettings> createState() => _AgentApiSettingsState();
}

class _AgentApiSettingsState extends State<AgentApiSettings> {
  late final original = widget.saved;
  late bool custom = original?.enabled == true;
  late String effort = original?.effort ?? 'low';
  late final fields = {
    'url': TextEditingController(text: original?.base.toString()),
    'key': TextEditingController(),
    'model': TextEditingController(text: original?.model),
    'window': TextEditingController(
        text: '${original?.window ?? AgentApi.defaultWindow}'),
    'output': TextEditingController(
        text: '${original?.output ?? AgentApi.defaultOutput}'),
    'seconds': TextEditingController(text: '${original?.seconds ?? 180}'),
    'calls': TextEditingController(text: '${original?.calls ?? 9}'),
  };
  HttpClient? client;
  bool saving = false;
  bool get busy => client != null || saving;
  bool get current => mounted && widget.current();
  bool get visualization => widget.prefs.getBool(agentVisualizationKey) ?? true;

  Future<void> setVisualization(bool value) async {
    if (busy || !current) return;
    setState(() => saving = true);
    try {
      if (!await widget.prefs.setBool(agentVisualizationKey, value)) {
        throw StateError('无法保存偏好');
      }
    } catch (_) {
      if (mounted && current) {
        AppFeedback.info('可视化设置保存失败，请重试', context: context);
      }
    } finally {
      if (current) setState(() => saving = false);
    }
  }

  String? feedback, working;
  bool failed = false;
  String value(String key) => fields[key]!.text.trim();
  bool get sameAddress {
    try {
      return original != null &&
          AgentApi.address(value('url')) == original!.base;
    } on FormatException {
      return false;
    }
  }

  @override
  void dispose() {
    client?.close(force: true);
    for (final c in fields.values) {
      c.dispose();
    }
    super.dispose();
  }

  AgentApi read({bool listing = false}) {
    int number(String name) => parseApiTokens(value(name)) ?? -1;
    return AgentApi.configure(
        previous: original,
        addressText: value('url'),
        key: value('key'),
        model: value('model'),
        effort: effort,
        listing: listing,
        window: listing ? AgentApi.defaultWindow : number('window'),
        output: listing ? AgentApi.defaultOutput : number('output'),
        seconds: listing ? 180 : int.tryParse(value('seconds')) ?? -1,
        calls: listing ? 9 : int.tryParse(value('calls')) ?? -1);
  }

  Future<void> commit({bool builtin = false, bool delete = false}) async {
    if (busy || !current) return;
    FocusScope.of(context).unfocus();
    setState(() => saving = true);
    try {
      final next = builtin
          ? original?.select(enabled: false)
          : delete
              ? null
              : read();
      if (next == null) {
        if (delete) await widget.store.clear();
      } else {
        await widget.store.save(next);
      }
      if (mounted && current) Navigator.pop(context, (next,));
    } catch (e) {
      if (!mounted || !current) return;
      final text = switch (e) {
        FormatException f => f.message,
        SecretTooLargeException _ => '配置超过安全存储的 1024 字节上限，请缩短地址、密钥或模型名',
        _ => '无法更新安全存储，请重试',
      };
      AppFeedback.info(text, context: context);
    } finally {
      if (mounted) setState(() => saving = false);
    }
  }

  Future<void> probe(BuildContext context, bool listing) async {
    if (!current || busy) return;
    FocusScope.of(context).unfocus();
    final http = HttpClient()..connectionTimeout = const Duration(seconds: 15);
    setState(() {
      client = http;
      working = listing ? '正在获取模型' : '正在测试连接';
      feedback = null;
      failed = false;
    });
    bool active() => current && identical(client, http);
    void check() {
      if (!active()) throw const AiEndpointException('已取消');
    }

    try {
      final api = read(listing: listing);
      if (listing) {
        final models = await api
            .listModels(http, check)
            .timeout(const Duration(seconds: 20));
        if (!context.mounted || !active()) return;
        if (models.isEmpty) {
          throw const AiEndpointException('没有可选的对话模型，请手动填写');
        }
        final picked = await showAppModalBottomSheet<String>(
            context: context,
            isScrollControlled: true,
            useSafeArea: true,
            showDragHandle: true,
            glass: false,
            backgroundColor: AppThemeTokens.of(context).background,
            builder: (_) => _ModelList(models));
        if (active() && picked != null) fields['model']!.text = picked;
      } else {
        final result = await api.testConnection(http, check);
        if (active()) feedback = result;
      }
    } catch (e) {
      if (!active()) return;
      failed = true;
      feedback = switch (e) {
        FormatException f when f.source == null => f.message,
        AiEndpointException a => a.message,
        TimeoutException _ => '连接超时，请检查接口地址和网络',
        HandshakeException _ => '无法验证接口的 HTTPS 证书',
        _ => '连接失败，请检查接口地址、密钥和网络后重试',
      };
    } finally {
      http.close(force: true);
      if (active()) setState(() => client = null);
    }
  }

  Future<void> forget() async {
    final yes = await showAppDialog<bool>(
        context: context,
        builder: (ctx) => AppAlertDialog(
                title: const Text('删除自己的 API？'),
                content: const Text('清除本机的接口设置、密钥和授权，并切回内置 AI。'),
                actions: [
                  TextButton(
                      onPressed: () => Navigator.pop(ctx),
                      child: const Text('取消')),
                  TextButton(
                      onPressed: () => Navigator.pop(ctx, true),
                      child: const Text('删除')),
                ]));
    if (yes == true) await commit(delete: true);
  }

  Widget field(BuildContext context, String name, String label, String hint,
      {bool number = false}) {
    final secret = name == 'key';
    final t = AppThemeTokens.of(context);
    return Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 5),
        child: TextField(
          key: ValueKey('api-$name'),
          controller: fields[name],
          readOnly: busy,
          obscureText: secret,
          enableSuggestions: false,
          autocorrect: false,
          enableIMEPersonalizedLearning: !secret,
          autofillHints: null,
          keyboardType: number
              ? TextInputType.number
              : name == 'url'
                  ? TextInputType.url
                  : secret
                      ? TextInputType.visiblePassword
                      : TextInputType.text,
          style: TextStyle(color: t.textPrimary, fontSize: 16),
          textInputAction: TextInputAction.next,
          decoration: InputDecoration(
              filled: false,
              contentPadding: const EdgeInsets.symmetric(vertical: 10),
              labelText: label,
              labelStyle: TextStyle(color: t.textSecondary),
              hintText: hint,
              hintStyle: TextStyle(color: t.textSecondary),
              floatingLabelBehavior: FloatingLabelBehavior.always,
              border: InputBorder.none),
          onChanged: (_) => setState(() {
            if (name == 'url') fields['key']!.clear();
            feedback = null;
          }),
        ));
  }

  @override
  Widget build(BuildContext context) => AgentPageTheme(builder: _page);

  Widget _page(BuildContext context) {
    final t = AppThemeTokens.of(context);
    final options = effortOptions(value('model'));
    final selected = selectedEffort(value('model'), effort);
    final consent = original?.consentKey(widget.store.user);
    Widget source(bool own, String title, String subtitle) => Semantics(
        selected: custom == own,
        child: SettingsTile(
            title: title,
            subtitle: subtitle,
            maxSubtitleLines: 4,
            trailing: Icon(
                custom == own
                    ? AppIcons.okFill
                    : AppIcons.radioOff,
                color: custom == own ? t.textPrimary : t.textSecondary),
            onTap: busy
                ? null
                : () {
                    if (!own && original?.enabled == true) {
                      commit(builtin: true);
                    } else {
                      setState(() => custom = own);
                    }
                  }));
    return PopScope(
        canPop: !saving,
        child: AgentSettingsPage(
          title: '模型与接口',
          trailing: saving
              ? const Padding(
                  padding: EdgeInsets.symmetric(horizontal: 12),
                  child: Center(
                      widthFactor: 1,
                      child: SizedBox.square(
                          dimension: 20,
                          child: CircularProgressIndicator(strokeWidth: 2))))
              : custom
                  ? TextButton(
                      onPressed: busy ? null : commit,
                      style: TextButton.styleFrom(
                        foregroundColor: t.textPrimary,
                        padding: const EdgeInsets.symmetric(horizontal: 14),
                        minimumSize: const Size(60, 44),
                        textStyle: Theme.of(context)
                            .textTheme
                            .labelLarge
                            ?.copyWith(
                                fontSize: 15, fontWeight: FontWeight.w600),
                      ),
                      child: const FittedBox(
                          fit: BoxFit.scaleDown, child: Text('保存')))
                  : null,
          children: [
            AgentSettingsGroup(
                footer: custom
                    ? '保存后，手机将问题、附件和工具结果直发给所选服务商。个人资料按接口单独授权。费用和留存由服务商决定。'
                    : '内置 AI 的思考强度最高为中。切换来源会清空未发送内容并开始新对话，已保存的接口配置会保留。',
                children: [
                  source(false, '内置 AI',
                      '${widget.config.model} · ${widget.config.quota}'),
                  source(true, '自己的 API', '手机直连 · 不占用内置次数'),
                ]),
            AgentSettingsGroup(title: '回答显示', children: [
              SettingsTile(
                title: '可视化',
                subtitle: '新回答可显示图解和静态网页。关闭后保留已有图解。',
                maxSubtitleLines: 8,
                onTap: busy ? null : () => setVisualization(!visualization),
                trailing: SettingsSwitch(
                    value: visualization,
                    onChanged: busy ? null : setVisualization),
              ),
            ]),
            if (custom) ...[
              AgentSettingsGroup(
                  title: 'OpenAI 兼容接口',
                  footer: '密钥只保存在系统安全存储中。退出登录或切换账号会清除配置和授权。更换地址需重新填写密钥。',
                  children: [
                    field(context, 'url', '接口地址', 'https://…/v1'),
                    field(context, 'key', 'API Key',
                        sameAddress ? '已保存，留空不修改' : '填写服务商提供的密钥'),
                    field(context, 'model', '模型', '手动填写或从列表选择'),
                    Padding(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 12, vertical: 8),
                        child: Wrap(spacing: 12, runSpacing: 6, children: [
                          TextButton.icon(
                              onPressed:
                                  busy ? null : () => probe(context, true),
                              icon: const Icon(AppIcons.list),
                              label: const Text('获取模型')),
                          TextButton.icon(
                              onPressed:
                                  busy ? null : () => probe(context, false),
                              icon: const Icon(AppIcons.wifi),
                              label: const Text('测试连接')),
                        ])),
                    if (client != null)
                      SettingsTile(
                          title: working!,
                          customIcon: const SizedBox.square(
                              dimension: 18,
                              child: CircularProgressIndicator(strokeWidth: 2)),
                          trailing: TextButton(
                              onPressed: () => setState(() {
                                    client!.close(force: true);
                                    client = null;
                                  }),
                              child: const Text('取消'))),
                    if (feedback != null)
                      Padding(
                          padding: const EdgeInsets.all(14),
                          child: Semantics(
                              liveRegion: true,
                              child: Text(feedback!,
                                  style: TextStyle(
                                      color: failed ? t.error : t.primary)))),
                  ]),
              if (options.isNotEmpty)
                AgentSettingsGroup(title: '思考强度', children: [
                  Padding(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 16, vertical: 4),
                      child: Wrap(spacing: 8, runSpacing: 4, children: [
                        for (final option in options)
                          ChoiceChip(
                              label: Text(effortLabels[option]!),
                              shape: const StadiumBorder(),
                              backgroundColor: t.surfaceMuted,
                              selectedColor: t.primaryFill,
                              checkmarkColor: t.onPrimaryFill,
                              side: BorderSide.none,
                              labelStyle: TextStyle(
                                  color: selected == option
                                      ? t.onPrimaryFill
                                      : t.textPrimary),
                              selected: selected == option,
                              onSelected: busy
                                  ? null
                                  : (_) => setState(() {
                                        effort = option;
                                        feedback = null;
                                      }))
                      ]))
                ]),
              AgentSettingsGroup(
                  title: '任务预算',
                  footer: '上下文可填 258K 等简写。最大输出按每次请求计算。兼容重试也占请求次数，等待你确认时暂停计时。',
                  children: [
                    field(context, 'window', '上下文长度（Token）', '1024–10000000'),
                    field(context, 'output', '最大输出（Token）', '1–100000',
                        number: true),
                    field(context, 'seconds', '任务时限（秒）', '10–1800',
                        number: true),
                    field(context, 'calls', '模型请求次数', '1–50', number: true),
                  ]),
              if (original != null)
                AgentSettingsGroup(title: '已保存的接口', children: [
                  if (consent != null && widget.prefs.getBool(consent) == true)
                    SettingsTile(
                        title: '撤销始终允许',
                        subtitle: original!.base.toString(),
                        maxSubtitleLines: 5,
                        onTap: busy
                            ? null
                            : () async {
                                await widget.prefs.remove(consent);
                                if (current) setState(() {});
                              }),
                  SettingsTile(
                      title: '删除接口和密钥',
                      danger: true,
                      showChevron: false,
                      onTap: busy ? null : forget),
                ])
            ],
          ],
        ));
  }
}

class _ModelList extends StatefulWidget {
  const _ModelList(this.models);
  final List<String> models;
  @override
  State<_ModelList> createState() => _ModelListState();
}

class _ModelListState extends State<_ModelList> {
  String query = '';
  @override
  Widget build(BuildContext context) {
    final items =
        widget.models.where((s) => s.toLowerCase().contains(query)).toList();
    final t = AppThemeTokens.of(context);
    return Padding(
        padding:
            EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
        child: FractionallySizedBox(
            heightFactor: .8,
            child: CustomScrollView(
                keyboardDismissBehavior:
                    ScrollViewKeyboardDismissBehavior.onDrag,
                slivers: [
                  PinnedHeaderSliver(
                      child: ColoredBox(
                          color: t.background,
                          child: Padding(
                              padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
                              child: TextField(
                                  textInputAction: TextInputAction.search,
                                  style: TextStyle(
                                      color: t.textPrimary, fontSize: 16),
                                  decoration: InputDecoration(
                                      filled: true,
                                      fillColor: t.surfaceMuted,
                                      hintText: '搜索模型',
                                      prefixIcon: const Icon(AppIcons.search),
                                      border: const OutlineInputBorder(
                                        borderSide: BorderSide.none,
                                        borderRadius: BorderRadius.all(
                                            Radius.circular(24)),
                                      )),
                                  onChanged: (s) => setState(
                                      () => query = s.toLowerCase().trim()))))),
                  if (items.isEmpty)
                    const SliverFillRemaining(
                        hasScrollBody: false,
                        child: Center(child: Text('没有匹配的模型')))
                  else
                    SliverSafeArea(
                        top: false,
                        sliver: SliverList.builder(
                            itemCount: items.length,
                            itemBuilder: (context, i) => SettingsTile(
                                title: items[i],
                                showChevron: false,
                                onTap: () => Navigator.pop(context, items[i]))))
                ])));
  }
}
