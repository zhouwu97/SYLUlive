import 'dart:async';

import 'package:dio/dio.dart' show CancelToken;
import 'package:timetable/campus_theme.dart' show AppSheetHandle;
import 'package:flutter/material.dart';

import '../../screens/scan_screen.dart';
import '../../theme/app_theme_tokens.dart';
import '../../widgets/app_dialog.dart';
import '../../widgets/settings/settings_section.dart';
import '../../widgets/settings/settings_switch.dart';
import '../dorm_devices/dorm_platform.dart';
import 'agent_surface.dart';
import 'package:shenliyuan/theme/app_icons.dart';

/// 即使对话已有资料授权，每次启动相机也须本人确认。这里只接收企鹅设备码，
/// 不走通用扫码页的业务跳转和交易流程。
Future<String?> scanAgentDryer(BuildContext context, CancelToken cancel) async {
  final navigator = Navigator.of(context);
  Future<T?> present<T>(Route<T> route) {
    unawaited(cancel.whenCancel.then((_) {
      if (route.isActive) navigator.removeRoute(route);
    }));
    return navigator.push(route);
  }

  if (cancel.isCancelled) return null;
  final accepted = await present(DialogRoute<bool>(
      context: context,
      settings: const RouteSettings(name: 'agent/confirm-dryer'),
      builder: (ctx) => AppAlertDialog(
            title: const Text('扫码查询吹风机？'),
            content: const Text('请扫面板上的企鹅共享码。手机直接向胖乖生活查询，助手只会收到设备名称、位置、机位和价目。'
                '设备码和登录凭据不会发给模型。不会下单或付款。'),
            actions: [
              TextButton(
                  onPressed: () => Navigator.pop(ctx, false),
                  child: const Text('取消')),
              FilledButton(
                  onPressed: () => Navigator.pop(ctx, true),
                  child: const Text('去扫码')),
            ],
          )));
  if (accepted != true || !context.mounted || cancel.isCancelled) return null;
  return present(MaterialPageRoute<String>(
      settings: const RouteSettings(name: 'agent/scan-dryer'),
      builder: (ctx) => ScanScreen(
          title: '查询吹风机',
          deviceOnly: DormDevice.dryer,
          onDevice: (device) => Navigator.pop(ctx, device.code))));
}

enum SyncLoginError {
  cas('统一认证拒绝登录，请检查统一认证密码', 0),
  erke('第二课堂登录未完成，请检查第二课堂密码后重试', 1),
  physical('体测密码不正确，请重新输入', 0),
  network('学校服务连接失败，请检查网络后重试'),
  save('已拉取数据，本机密码保存失败'),
  delete('已拉取数据，本机密码删除失败'),
  failed('同步失败，请稍后重试');

  const SyncLoginError(this.message, [this.field]);
  final String message;
  final int? field;
}

typedef SyncSubmit = Future<SyncLoginError?> Function(
    List<String> passwords, bool save);
typedef OpenSyncLogin = Future<bool> Function(String system, String student,
    List<String> fields, bool expired, SyncSubmit submit);

class AgentSyncSheet extends StatefulWidget {
  const AgentSyncSheet({
    super.key,
    required this.system,
    required this.student,
    required this.fields,
    required this.expired,
    required this.submit,
  });
  final String system;
  final String student;
  final List<String> fields;
  final bool expired;
  final SyncSubmit submit;

  @override
  State<AgentSyncSheet> createState() => _AgentSyncSheetState();
}

class _AgentSyncSheetState extends State<AgentSyncSheet> {
  late final controllers = [
    for (final _ in widget.fields) TextEditingController()
  ];
  late final visible = List.filled(widget.fields.length, false);
  bool save = true, busy = false;
  SyncLoginError? error;

  @override
  void dispose() {
    for (final controller in controllers) {
      controller.dispose();
    }
    super.dispose();
  }

  Future<void> submit() async {
    if (busy) return;
    setState(() {
      busy = true;
      error = null;
    });
    SyncLoginError? failure;
    try {
      failure =
          await widget.submit([for (final c in controllers) c.text], save);
    } catch (_) {
      failure = SyncLoginError.failed;
    }
    if (!mounted) return;
    if (failure == null) {
      final route = ModalRoute.of<bool>(context)!;
      if (route.isCurrent) {
        Navigator.pop(context, true);
      } else if (route.isActive) {
        Navigator.of(context).removeRoute(route, true);
      }
    } else {
      setState(() {
        busy = false;
        error = failure;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = AppThemeTokens.of(context);
    final ready = !busy && controllers.every((c) => c.text.isNotEmpty);
    final main = TextStyle(fontSize: 16, height: 1.4, color: t.textPrimary);
    final failed = TextStyle(fontSize: 13.5, height: 1.45, color: t.error);
    Widget row(String label, Widget field) => ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 56),
        child: Row(children: [
          const SizedBox(width: 16),
          Expanded(flex: 9, child: Text(label, style: main)),
          Expanded(flex: 18, child: field)
        ]));
    return PopScope(
      canPop: !busy,
      child: SafeArea(
        child: SingleChildScrollView(
          padding: EdgeInsets.fromLTRB(
              16, 10, 16, MediaQuery.viewInsetsOf(context).bottom + 8),
          child:
              Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            const Center(child: AppSheetHandle()),
            const SizedBox(height: 20),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8),
              child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('登录${widget.system}',
                        style: main.copyWith(
                            fontSize: 22, fontWeight: FontWeight.w700)),
                    const SizedBox(height: 4),
                    Text('密码只用来在本机登录学校系统，不会发给助手或模型。',
                        style: TextStyle(
                            fontSize: 13.5,
                            height: 1.5,
                            color: t.textSecondary)),
                    if (widget.expired) ...[
                      const SizedBox(height: 6),
                      Row(children: [
                        Icon(AppIcons.warn,
                            size: 17, color: t.error),
                        const SizedBox(width: 6),
                        Expanded(child: Text('保存的密码已失效，请重新输入', style: failed))
                      ]),
                    ],
                  ]),
            ),
            const SizedBox(height: 14),
            SettingsSection(children: [
              row(
                  '学号',
                  Padding(
                    padding: const EdgeInsets.only(right: 16),
                    child: Wrap(
                        alignment: WrapAlignment.spaceBetween,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        spacing: 8,
                        children: [
                          Text(widget.student,
                              style: main.copyWith(color: t.textSecondary)),
                          Text('当前绑定',
                              style: TextStyle(
                                  fontSize: 12.5, color: t.textTertiary)),
                        ]),
                  )),
              for (final (i, name) in widget.fields.indexed)
                row(
                    name,
                    TextField(
                      controller: controllers[i],
                      enabled: !busy,
                      obscureText: !visible[i],
                      enableSuggestions: false,
                      autocorrect: false,
                      enableIMEPersonalizedLearning: false,
                      keyboardType: TextInputType.visiblePassword,
                      style: main,
                      onChanged: (_) => setState(() => error = null),
                      decoration: InputDecoration(
                        hintText: '输入密码',
                        hintStyle: main.copyWith(color: t.textTertiary),
                        isDense: true,
                        filled: false,
                        contentPadding:
                            const EdgeInsets.symmetric(vertical: 16),
                        border: InputBorder.none,
                        enabledBorder: InputBorder.none,
                        disabledBorder: InputBorder.none,
                        focusedBorder: InputBorder.none,
                        errorBorder: InputBorder.none,
                        focusedErrorBorder: InputBorder.none,
                        errorText: error?.field == i ? error!.message : null,
                        errorStyle: failed.copyWith(fontSize: 12.5),
                        errorMaxLines: 3,
                        suffixIcon: IconButton(
                          tooltip: visible[i] ? '隐藏密码' : '显示密码',
                          onPressed: busy
                              ? null
                              : () => setState(() => visible[i] = !visible[i]),
                          icon: Icon(
                              visible[i]
                                  ? AppIcons.eyeOff
                                  : AppIcons.eye,
                              size: 20,
                              color: t.textTertiary),
                        ),
                      ),
                    )),
            ]),
            SettingsSwitchRow(
                value: save,
                contentPadding: const EdgeInsets.only(left: 16),
                onChanged:
                    busy ? null : (value) => setState(() => save = value),
                title:
                    Text('在本机安全保存，下次自动同步', style: main.copyWith(fontSize: 15))),
            const SizedBox(height: 10),
            if (error case SyncLoginError(field: null, :final message))
              Padding(
                  padding: const EdgeInsets.fromLTRB(8, 0, 8, 10),
                  child: Text(message, style: failed)),
            FilledButton(
              style: agentButton(context).copyWith(
                  minimumSize:
                      const WidgetStatePropertyAll(Size.fromHeight(50))),
              onPressed: ready ? submit : null,
              child: Text(busy ? '正在登录…' : '登录并同步'),
            ),
            const SizedBox(height: 4),
            TextButton(
              style: TextButton.styleFrom(
                  minimumSize: const Size.fromHeight(46),
                  foregroundColor: t.textSecondary),
              onPressed: busy ? null : () => Navigator.pop(context, false),
              child: Text('跳过${widget.system}',
                  style: const TextStyle(fontSize: 15)),
            ),
          ]),
        ),
      ),
    );
  }
}
