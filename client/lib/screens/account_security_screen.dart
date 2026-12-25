import 'package:shenliyuan/utils/app_feedback.dart';
import 'dart:async';

import 'package:shenliyuan/widgets/app_dialog.dart';
import 'academic_data_settings_screen.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../features/academic/application/academic_session_controller.dart';
import '../providers/auth_provider.dart';
import '../services/publish_session_scope.dart';
import '../widgets/security_session_guard.dart';
import '../widgets/campus/campus_theme.dart';
import '../widgets/settings/settings_page_scaffold.dart';
import '../widgets/settings/settings_section.dart';
import '../widgets/settings/settings_tile.dart';
import '../widgets/app_card.dart';

/// 账号身份、邮箱与教务连接的私有设置页。
class AccountSecurityScreen extends StatefulWidget {
  const AccountSecurityScreen({super.key});

  @override
  State<AccountSecurityScreen> createState() => _AccountSecurityScreenState();
}

class _AccountSecurityScreenState extends State<AccountSecurityScreen> {
  Map<String, dynamic>? _security;
  bool _loading = true;
  bool _editing = false;
  String? _error;
  int _generation = 0;
  PublishSessionScope? _session;
  int? _observedEpoch;
  int? _observedUserId;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final auth = context.watch<AuthProvider>();
    if (_observedEpoch == auth.accountSessionEpoch &&
        _observedUserId == auth.user?.id) {
      return;
    }
    _observedEpoch = auth.accountSessionEpoch;
    _observedUserId = auth.user?.id;
    _session = auth.isLoggedIn && auth.user != null
        ? PublishSessionScope(
            accountId: auth.user!.id,
            accountSessionEpoch: auth.accountSessionEpoch)
        : null;
    _generation++;
    _security = null;
    _editing = false;
    _loading = _session != null;
    _error = _session == null ? '请先登录后查看账号与安全' : null;
    final session = _session;
    if (session != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (_owns(session)) _reload();
      });
    }
  }

  bool _owns(PublishSessionScope session) =>
      mounted &&
      SecuritySessionGuard.owns(context.read<AuthProvider>(), session);

  Future<void> _reload() async {
    final session = _session;
    if (session == null || !_owns(session)) return;
    final generation = ++_generation;
    setState(() {
      _loading = true;
      _error = null;
      _security = null;
    });
    Map<String, dynamic>? data;
    try {
      data = await context.read<AuthProvider>().getAccountSecurity();
    } catch (_) {/* 显式错误态可重试。 */}
    if (!_owns(session) || generation != _generation) return;
    setState(() {
      _security = data;
      _loading = false;
      _error = data == null ? '账号安全信息加载失败，请重试' : null;
    });
  }

  bool get _emailBound => _security?['email_bound'] as bool? ?? false;
  String get _emailLabel => _security?['email']?.toString().isNotEmpty == true
      ? _security!['email'].toString()
      : context.read<AuthProvider>().user?.emailMasked ?? '';

  Future<void> _showEmailEditor() async {
    final session = _session;
    if (_editing || session == null || !_owns(session)) return;
    _editing = true;
    final auth = context.read<AuthProvider>();
    var email = _security?['email']?.toString() ?? '';
    var code = '';
    var password = '';
    var sending = false;
    var submitting = false;
    final bound = _emailBound;
    final formKey = GlobalKey<FormState>();
    final emailKey = GlobalKey<FormFieldState<String>>();
    try {
      await showAppDialog<void>(
        context: context,
        barrierDismissible: false,
        builder: (_) => SecuritySessionGuard(
          auth: auth,
          session: session,
          child: StatefulBuilder(
              builder: (dialogContext, update) => PopScope(
                    canPop: !submitting,
                    child: AppAlertDialog(
                      title: Text(bound ? '修改邮箱' : '绑定邮箱'),
                      content: SingleChildScrollView(
                          child: Form(
                              key: formKey,
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                spacing: 12,
                                children: [
                                  TextFormField(
                                      key: emailKey,
                                      initialValue: email,
                                      onChanged: (value) => email = value,
                                      enabled: !submitting && !sending,
                                      keyboardType: TextInputType.emailAddress,
                                      autocorrect: false,
                                      decoration: const InputDecoration(
                                          labelText: '邮箱'),
                                      validator: (value) =>
                                          RegExp(r'^[^\s@]+@[^\s@]+\.[^\s@]+$')
                                                  .hasMatch(value?.trim() ?? '')
                                              ? null
                                              : '请输入有效邮箱'),
                                  TextFormField(
                                      onChanged: (value) => code = value,
                                      enabled: !submitting,
                                      keyboardType: TextInputType.number,
                                      decoration: const InputDecoration(
                                          labelText: '验证码'),
                                      validator: (value) => RegExp(r'^\d{6}$')
                                              .hasMatch(value?.trim() ?? '')
                                          ? null
                                          : '请输入 6 位数字验证码'),
                                  Align(
                                      alignment: Alignment.centerRight,
                                      child: _EmailCodeButton(
                                        disabled: submitting,
                                        onBusyChanged: (value) {
                                          if (dialogContext.mounted) {
                                            update(() => sending = value);
                                          }
                                        },
                                        send: () async {
                                          if (!_owns(session)) {
                                            return AuthResult.failure(
                                                '登录状态已变化');
                                          }
                                          if (emailKey.currentState
                                                  ?.validate() !=
                                              true) {
                                            return AuthResult.failure(
                                                '请输入有效邮箱');
                                          }
                                          return auth.requestUserEmailCode(
                                              email.trim());
                                        },
                                      )),
                                  TextFormField(
                                      onChanged: (value) => password = value,
                                      enabled: !submitting,
                                      obscureText: true,
                                      enableSuggestions: false,
                                      autocorrect: false,
                                      decoration: const InputDecoration(
                                          labelText: '当前密码'),
                                      validator: (value) =>
                                          value == null || value.isEmpty
                                              ? '请输入当前密码'
                                              : null),
                                ],
                              ))),
                      actions: [
                        TextButton(
                            onPressed: submitting
                                ? null
                                : () => Navigator.pop(dialogContext),
                            child: const Text('取消')),
                        FilledButton(
                            onPressed: submitting || sending
                                ? null
                                : () async {
                                    if (submitting ||
                                        sending ||
                                        !_owns(session) ||
                                        !formKey.currentState!.validate()) {
                                      return;
                                    }
                                    update(() => submitting = true);
                                    final result = await auth.updateUserEmail(
                                        email: email.trim(),
                                        code: code.trim(),
                                        password: password);
                                    if (!dialogContext.mounted ||
                                        !_owns(session)) {
                                      return;
                                    }
                                    if (result.success) {
                                      Navigator.pop(dialogContext);
                                      _message(bound ? '邮箱已修改' : '邮箱已绑定');
                                      await _reload();
                                    } else {
                                      update(() => submitting = false);
                                      _message(result.errorMessage ?? '更新失败');
                                    }
                                  },
                            child: Text(submitting ? '提交中…' : '确认')),
                      ],
                    ),
                  )),
        ),
      );
    } finally {
      if (_owns(session)) _editing = false;
    }
  }

  Future<void> _removeEmail() async {
    final session = _session;
    if (_editing || session == null || !_owns(session)) return;
    _editing = true;
    final auth = context.read<AuthProvider>();
    var password = '';
    var submitting = false;
    final formKey = GlobalKey<FormState>();
    try {
      await showAppDialog<void>(
        context: context,
        barrierDismissible: false,
        builder: (_) => SecuritySessionGuard(
          auth: auth,
          session: session,
          child: StatefulBuilder(
              builder: (dialogContext, update) => PopScope(
                    canPop: !submitting,
                    child: AppAlertDialog(
                      title: const Text('解除邮箱'),
                      content: SingleChildScrollView(
                          child: Form(
                              key: formKey,
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                spacing: 12,
                                children: [
                                  const Text(
                                      '解除后将无法使用此邮箱登录或找回密码，请确认仍可使用其他登录方式。'),
                                  TextFormField(
                                      onChanged: (value) => password = value,
                                      obscureText: true,
                                      enabled: !submitting,
                                      enableSuggestions: false,
                                      autocorrect: false,
                                      decoration: const InputDecoration(
                                          labelText: '当前密码'),
                                      validator: (value) =>
                                          value == null || value.isEmpty
                                              ? '请输入当前密码'
                                              : null),
                                ],
                              ))),
                      actions: [
                        TextButton(
                            onPressed: submitting
                                ? null
                                : () => Navigator.pop(dialogContext),
                            child: const Text('取消')),
                        FilledButton(
                            onPressed: submitting
                                ? null
                                : () async {
                                    if (submitting ||
                                        !_owns(session) ||
                                        !formKey.currentState!.validate()) {
                                      return;
                                    }
                                    update(() => submitting = true);
                                    final result =
                                        await auth.removeUserEmail(password);
                                    if (!dialogContext.mounted ||
                                        !_owns(session)) {
                                      return;
                                    }
                                    if (result.success) {
                                      Navigator.pop(dialogContext);
                                      _message('邮箱已解除');
                                      await _reload();
                                    } else {
                                      update(() => submitting = false);
                                      _message(result.errorMessage ?? '解除失败');
                                    }
                                  },
                            style: FilledButton.styleFrom(
                                backgroundColor: CampusTheme.red),
                            child: Text(submitting ? '解除中…' : '解除')),
                      ],
                    ),
                  )),
        ),
      );
    } finally {
      if (_owns(session)) _editing = false;
    }
  }

  Future<void> _showChangePasswordDialog() async {
    final session = _session;
    if (_editing || session == null || !_owns(session)) return;
    _editing = true;
    final auth = context.read<AuthProvider>();
    var oldPassword = '';
    var newPassword = '';
    var submitting = false;
    final formKey = GlobalKey<FormState>();
    try {
      await showAppDialog<void>(
        context: context,
        barrierDismissible: false,
        builder: (_) => SecuritySessionGuard(
          auth: auth,
          session: session,
          child: StatefulBuilder(
              builder: (dialogContext, update) => PopScope(
                    canPop: !submitting,
                    child: AppAlertDialog(
                      title: const Text('修改密码'),
                      content: SingleChildScrollView(
                          child: Form(
                              key: formKey,
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                spacing: 12,
                                children: [
                                  TextFormField(
                                      onChanged: (value) => oldPassword = value,
                                      obscureText: true,
                                      enabled: !submitting,
                                      enableSuggestions: false,
                                      autocorrect: false,
                                      decoration: const InputDecoration(
                                          labelText: '当前密码'),
                                      validator: (value) =>
                                          value == null || value.isEmpty
                                              ? '请输入当前密码'
                                              : null),
                                  TextFormField(
                                      onChanged: (value) => newPassword = value,
                                      obscureText: true,
                                      enabled: !submitting,
                                      enableSuggestions: false,
                                      autocorrect: false,
                                      decoration: const InputDecoration(
                                          labelText: '新密码'),
                                      validator: (value) => value == null ||
                                              value.runes.length < 8 ||
                                              value.runes.length > 32
                                          ? '请输入 8–32 位密码'
                                          : null),
                                ],
                              ))),
                      actions: [
                        TextButton(
                            onPressed: submitting
                                ? null
                                : () => Navigator.pop(dialogContext),
                            child: const Text('取消')),
                        FilledButton(
                            onPressed: submitting
                                ? null
                                : () async {
                                    if (submitting ||
                                        !_owns(session) ||
                                        !formKey.currentState!.validate()) {
                                      return;
                                    }
                                    update(() => submitting = true);
                                    final result = await auth.changePassword(
                                        oldPassword, newPassword);
                                    if (!dialogContext.mounted ||
                                        !_owns(session)) {
                                      return;
                                    }
                                    if (result.success) {
                                      Navigator.pop(dialogContext);
                                      _message('密码已修改');
                                    } else {
                                      update(() => submitting = false);
                                      _message(result.errorMessage ?? '修改失败');
                                    }
                                  },
                            child: Text(submitting ? '提交中…' : '确认')),
                      ],
                    ),
                  )),
        ),
      );
    } finally {
      if (_owns(session)) _editing = false;
    }
  }

  void _message(String message) {
    if (mounted) {
      AppFeedback.info(message, context: context);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_error != null) {
      return SettingsPageScaffold(
          title: '账号与安全',
          onRefresh: _reload,
          children: [
            AppContentSurface.card(
                child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Column(children: [
                      Text(_error!, textAlign: TextAlign.center),
                      if (_session != null)
                        TextButton(onPressed: _reload, child: const Text('重试')),
                    ])))
          ]);
    }
    if (_loading) {
      return const SettingsPageScaffold(
        title: '账号与安全',
        children: [
          Center(
            child: Padding(
              padding: EdgeInsets.all(40),
              child: CircularProgressIndicator(),
            ),
          ),
        ],
      );
    }

    final localAcademic = context.watch<AcademicSessionController>();
    final supportsGrades = localAcademic.capabilities.supportsGrades;
    final identity = localAcademic.identity;
    final user = context.watch<AuthProvider>().user;
    final loginAccount =
        _security?['login_account']?.toString() ?? user?.loginAccount ?? '';
    final accountLabel =
        loginAccount.isNotEmpty ? loginAccount : 'App ID ${user?.id ?? ''}';
    final loginMethods =
        (_security?['login_methods'] as List? ?? user?.loginMethods ?? const [])
            .map((method) => method == 'student_id' ? '学号' : '邮箱')
            .join('、');

    return SettingsPageScaffold(
      title: '账号与安全',
      onRefresh: _reload,
      children: [
        SettingsSection(
          title: '登录',
          footer: loginMethods.isEmpty ? null : '可以用$loginMethods登录。',
          children: [
            SettingsTile(
              title: 'App 账号',
              value: accountLabel,
            ),
            SettingsTile(
              title: '邮箱',
              value: _emailBound ? _emailLabel : '未绑定',
              onTap: _showEmailEditor,
            ),
            SettingsTile(
              title: '修改密码',
              onTap: _showChangePasswordDialog,
            ),
            if (_emailBound &&
                (_security?['login_methods'] as List? ?? const [])
                    .contains('student_id'))
              SettingsTile(
                title: '解除邮箱',
                onTap: _removeEmail,
                danger: true,
              ),
          ],
        ),
        SettingsSection(
          title: '教务',
          footer: supportsGrades
              ? '课表和成绩加密保存在这台手机上，离线也能看。更换教务账号不影响 App 账号。'
              : '课表加密保存在这台手机上，离线也能看。更换教务账号不影响 App 账号。',
          children: [
            SettingsTile(
              title: '教务账号',
              subtitle: identity == null
                  ? null
                  : '${identity.providerId.displayName} · ${identity.studentId}',
              value: identity == null
                  ? '未绑定'
                  : localAcademic.isAuthenticated
                      ? '已连接'
                      : '未连接',
              onTap: () async {
                await Navigator.of(context).push(MaterialPageRoute<void>(
                    builder: (_) => const AcademicDataSettingsScreen()));
                if (mounted) await _reload();
              },
            ),
          ],
        ),
      ],
    );
  }
}

class _EmailCodeButton extends StatefulWidget {
  const _EmailCodeButton(
      {required this.send,
      required this.onBusyChanged,
      required this.disabled});
  final Future<AuthResult> Function() send;
  final ValueChanged<bool> onBusyChanged;
  final bool disabled;
  @override
  State<_EmailCodeButton> createState() => _EmailCodeButtonState();
}

class _EmailCodeButtonState extends State<_EmailCodeButton> {
  bool _sending = false;
  int _cooldown = 0;
  Timer? _timer;
  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  Future<void> _send() async {
    if (_sending || _cooldown > 0 || widget.disabled) return;
    setState(() => _sending = true);
    widget.onBusyChanged(true);
    AuthResult result;
    try {
      result = await widget.send();
    } catch (_) {
      result = AuthResult.failure('发送失败，请稍后重试');
    }
    if (!mounted) return;
    widget.onBusyChanged(false);
    setState(() {
      _sending = false;
      _cooldown = (result.success
              ? result.retryAfterSeconds ?? 60
              : result.retryAfterSeconds ?? 0)
          .clamp(0, 86400);
    });
    if (_cooldown > 0) {
      _timer?.cancel();
      _timer = Timer.periodic(const Duration(seconds: 1), (timer) {
        if (!mounted) {
          timer.cancel();
          return;
        }
        setState(() => _cooldown--);
        if (_cooldown <= 0) timer.cancel();
      });
    }
    AppFeedback.error(result.success ? '验证码已发送' : result.errorMessage ?? '发送失败', context: context);
  }

  @override
  Widget build(BuildContext context) => TextButton(
        onPressed: _sending || _cooldown > 0 || widget.disabled ? null : _send,
        child: Text(_sending
            ? '发送中…'
            : _cooldown > 0
                ? '$_cooldown 秒后重试'
                : '发送验证码'),
      );
}
