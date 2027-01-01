import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../providers/auth_provider.dart';
import '../../providers/edu_provider.dart';
import '../../theme/app_haptics.dart';
import '../../theme/app_motion.dart';
import '../../theme/app_theme_tokens.dart';
import '../../widgets/glass_capsule.dart';
import '../legal_documents_screen.dart';
import 'auth_form.dart';
import 'package:shenliyuan/theme/app_icons.dart';

/// 注册和找回密码：先填邮箱收验证码，再填验证码和密码。
/// 成功后带着邮箱返回登录页。
class EmailCodeScreen extends StatefulWidget {
  const EmailCodeScreen({
    super.key,
    required this.reset,
    this.initialEmail = '',
  });

  final bool reset;
  final String initialEmail;

  @override
  State<EmailCodeScreen> createState() => _EmailCodeScreenState();
}

class _EmailCodeScreenState extends State<EmailCodeScreen> {
  late final _email = TextEditingController(
      text: widget.initialEmail.contains('@') ? widget.initialEmail : '');
  final _code = TextEditingController();
  final _password = TextEditingController();
  final _nickname = TextEditingController();
  final _emailFocus = FocusNode();
  final _codeFocus = FocusNode();
  final _passwordFocus = FocusNode();
  late final _userAgreement = TapGestureRecognizer()
    ..onTap = () => _openDocument('user_agreement');
  late final _privacyPolicy = TapGestureRecognizer()
    ..onTap = () => _openDocument('privacy_policy');

  bool _codeStep = false;
  bool _agreed = false;
  bool _loading = false;
  bool _done = false;
  bool _obscure = true;
  String? _error;
  int _shakes = 0;
  String _sentTo = '';
  int _cooldown = 0;
  Timer? _cooldownTimer;

  bool get _longEnough => _password.text.length >= 8;
  bool get _hasDigit => _password.text.contains(RegExp(r'[0-9]'));
  bool get _hasLetter => _password.text.contains(RegExp(r'[a-zA-Z]'));

  @override
  void dispose() {
    _cooldownTimer?.cancel();
    for (final controller in [_email, _code, _password, _nickname]) {
      controller.dispose();
    }
    for (final node in [_emailFocus, _codeFocus, _passwordFocus]) {
      node.dispose();
    }
    _userAgreement.dispose();
    _privacyPolicy.dispose();
    super.dispose();
  }

  void _openDocument(String id) =>
      LegalDocumentsScreen.open(context, documentId: id);

  void _fail(String message, [FocusNode? focus]) {
    setState(() {
      _error = message;
      _shakes++;
    });
    focus?.requestFocus();
  }

  void _clearError([String? _]) => setState(() => _error = null);

  void _startCooldown(int seconds) {
    _cooldownTimer?.cancel();
    setState(() => _cooldown = seconds);
    _cooldownTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
      setState(() => _cooldown--);
      if (_cooldown <= 0) timer.cancel();
    });
  }

  Future<void> _sendCode() async {
    if (_loading) return;
    final email = _email.text.trim();
    if (!email.contains('@')) return _fail('请填写有效的邮箱', _emailFocus);
    if (!widget.reset && !_agreed) return _fail('请先阅读并同意用户协议和隐私政策');
    // 刚给这个邮箱发过，直接回到填验证码。
    if (!_codeStep && _cooldown > 0 && _sentTo == email) {
      setState(() {
        _codeStep = true;
        _error = null;
      });
      return;
    }
    setState(() {
      _loading = true;
      _error = null;
    });
    final auth = context.read<AuthProvider>();
    final result = widget.reset
        ? await auth.requestEmailPasswordResetCode(email)
        : await auth.requestEmailRegistrationCode(email);
    if (!mounted) return;
    setState(() => _loading = false);
    if (result.success) {
      _startCooldown(60);
      setState(() {
        _sentTo = email;
        _codeStep = true;
      });
      _codeFocus.requestFocus();
      return;
    }
    if (result.statusCode == 429) {
      _startCooldown(result.retryAfterSeconds ?? 60);
    }
    _fail(result.errorMessage ?? '验证码发送失败，请稍后再试');
  }

  Future<void> _submit() async {
    if (_loading) return;
    if (_code.text.length != 6) return _fail('请填写 6 位验证码', _codeFocus);
    if (!_longEnough || !_hasDigit || !_hasLetter) {
      return _fail('密码还没满足下面的要求', _passwordFocus);
    }
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() {
      _loading = true;
      _error = null;
    });
    final auth = context.read<AuthProvider>();
    final nickname = _nickname.text.trim();
    final result = widget.reset
        ? await auth.resetPasswordWithEmail(
            email: _sentTo, code: _code.text, newPassword: _password.text)
        : await auth.registerWithEmail(
            _sentTo,
            _code.text,
            _password.text,
            nickname: nickname.isEmpty ? null : nickname,
            consents: const RegistrationConsents(
              userAgreementAccepted: true,
              privacyPolicyAccepted: true,
              communityRulesAccepted: false,
              minorProtectionAccepted: false,
              contentComplaintAccepted: false,
              sdkDisclosureAccepted: false,
            ),
          );
    if (!mounted) return;
    if (!result.success) {
      setState(() => _loading = false);
      return _fail(
          result.errorMessage ?? (widget.reset ? '密码重置失败' : '注册失败，请稍后再试'));
    }
    AppHaptics.success();
    if (!widget.reset) syncEduUser(context, auth);
    TextInput.finishAutofillContext();
    setState(() => _done = true);
    await Future<void>.delayed(const Duration(milliseconds: 420));
    if (mounted) Navigator.pop(context, _sentTo);
  }

  void _back() {
    if (!_codeStep) {
      Navigator.pop(context);
      return;
    }
    setState(() {
      _codeStep = false;
      _error = null;
    });
  }

  @override
  Widget build(BuildContext context) => PopScope(
        canPop: !_codeStep,
        onPopInvokedWithResult: (didPop, _) {
          if (!didPop) _back();
        },
        child: AuthScaffold(
          leading: GlassBackButton(onPressed: _back),
          title: _StepIndicator(second: _codeStep),
          footer: _codeStep
              ? (widget.reset
                  ? null
                  : Text('教务账号注册后再绑定',
                      style: TextStyle(
                          fontSize: 13,
                          color: AppThemeTokens.of(context).textTertiary)))
              : AuthFooterLink(
                  text: widget.reset ? '想起来了？' : '已有账号？',
                  action: '登录',
                  onPressed: () => Navigator.pop(context),
                ),
          children: [
            const SizedBox(height: 28),
            AnimatedSwitcher(
              duration: AppMotion.duration(context, AppMotion.normal),
              switchInCurve: AppMotion.incoming,
              switchOutCurve: const Threshold(0),
              layoutBuilder: (current, _) => current ?? const SizedBox.shrink(),
              transitionBuilder: (child, animation) => FadeTransition(
                opacity: animation,
                child: SlideTransition(
                  position: Tween(
                    begin: Offset(_codeStep ? .06 : -.06, 0),
                    end: Offset.zero,
                  ).animate(animation),
                  child: child,
                ),
              ),
              child: Column(
                key: ValueKey(_codeStep),
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: _codeStep ? _buildCodeStep() : _buildEmailStep(),
              ),
            ),
          ],
        ),
      );

  List<Widget> _buildEmailStep() {
    final tokens = AppThemeTokens.of(context);
    final link = TextStyle(color: tokens.primary);
    return [
      AuthHeading(
        title: widget.reset ? '找回密码' : '先填邮箱',
        subtitle: widget.reset ? '填写已绑定的邮箱，用验证码重设密码' : '用来登录和找回密码，不会公开',
      ),
      const SizedBox(height: 28),
      AuthFieldGroup(
        hasError: _error != null,
        shakes: _shakes,
        children: [
          AuthField(
            label: '邮箱',
            controller: _email,
            focusNode: _emailFocus,
            keyboardType: TextInputType.emailAddress,
            maxLength: 254,
            autofillHints: const [AutofillHints.email],
            textInputAction: TextInputAction.done,
            onChanged: _clearError,
            onSubmitted: _sendCode,
          ),
        ],
      ),
      if (_error != null) ...[
        const SizedBox(height: 12),
        AuthErrorText(_error!),
      ],
      const SizedBox(height: 12),
      if (!widget.reset)
        Row(
          children: [
            Checkbox(
              key: const ValueKey('registration-agreement'),
              value: _agreed,
              onChanged: (value) {
                AppHaptics.tick();
                setState(() {
                  _agreed = value ?? false;
                  _error = null;
                });
              },
              visualDensity: VisualDensity.compact,
              semanticLabel: '同意用户协议和隐私政策',
            ),
            Expanded(
              child: Text.rich(
                TextSpan(children: [
                  const TextSpan(text: '我已阅读并同意'),
                  TextSpan(
                      text: '《用户协议》', style: link, recognizer: _userAgreement),
                  const TextSpan(text: '和'),
                  TextSpan(
                      text: '《隐私政策》', style: link, recognizer: _privacyPolicy),
                ]),
                style: TextStyle(
                    fontSize: 13.5, height: 1.5, color: tokens.textSecondary),
              ),
            ),
          ],
        ),
      const SizedBox(height: 12),
      AuthSubmitButton(label: '发送验证码', loading: _loading, onPressed: _sendCode),
    ];
  }

  List<Widget> _buildCodeStep() {
    final tokens = AppThemeTokens.of(context);
    return [
      AuthHeading(
        title: widget.reset ? '重设密码' : '设置密码',
        subtitle: '验证码已发到 $_sentTo',
      ),
      const SizedBox(height: 28),
      _CodeInput(
        controller: _code,
        focusNode: _codeFocus,
        onChanged: (value) {
          _clearError();
          if (value.length == 6) _passwordFocus.requestFocus();
        },
      ),
      Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text('没收到？看看垃圾邮件',
              style: TextStyle(fontSize: 14, color: tokens.textSecondary)),
          TextButton(
            onPressed: _cooldown > 0 || _loading ? null : _sendCode,
            style: TextButton.styleFrom(
              padding: const EdgeInsets.symmetric(horizontal: 4),
              minimumSize: const Size(44, 44),
            ),
            child: Text(_cooldown > 0 ? '$_cooldown 秒后重发' : '重新发送',
                style: const TextStyle(fontSize: 14)),
          ),
        ],
      ),
      AuthFieldGroup(
        hasError: _error != null,
        shakes: _shakes,
        children: [
          AuthField(
            label: widget.reset ? '新密码' : '密码',
            controller: _password,
            focusNode: _passwordFocus,
            autofillHints: const [AutofillHints.newPassword],
            textInputAction:
                widget.reset ? TextInputAction.done : TextInputAction.next,
            onChanged: _clearError,
            onSubmitted: widget.reset ? _submit : null,
            obscure: _obscure,
            onToggleObscure: () => setState(() => _obscure = !_obscure),
          ),
          if (!widget.reset)
            AuthField(
              label: '昵称（选填）',
              controller: _nickname,
              textInputAction: TextInputAction.done,
              onSubmitted: _submit,
            ),
        ],
      ),
      const SizedBox(height: 14),
      Wrap(
        spacing: 18,
        runSpacing: 6,
        children: [
          _PasswordRule('8 位以上', met: _longEnough),
          _PasswordRule('有数字', met: _hasDigit),
          _PasswordRule('有字母', met: _hasLetter),
        ],
      ),
      if (_error != null) ...[
        const SizedBox(height: 12),
        AuthErrorText(_error!),
      ],
      const SizedBox(height: 22),
      AuthSubmitButton(
        label: _done
            ? (widget.reset ? '已重设' : '注册成功')
            : (widget.reset ? '确认重设' : '完成注册'),
        loading: _loading,
        done: _done,
        onPressed: _submit,
      ),
    ];
  }
}

/// 登录、注册成功后让教务数据跟随新账号。
void syncEduUser(BuildContext context, AuthProvider auth) {
  if (auth.token == null) return;
  auth.dio.options.headers['Authorization'] = 'Bearer ${auth.token}';
  context.read<EduProvider>().setUserId(auth.user!.id.toString());
}

class _StepIndicator extends StatelessWidget {
  const _StepIndicator({required this.second});

  final bool second;

  @override
  Widget build(BuildContext context) {
    final tokens = AppThemeTokens.of(context);
    return Semantics(
      label: second ? '第 2 步，共 2 步' : '第 1 步，共 2 步',
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final on in [true, second])
            AnimatedContainer(
              duration: AppMotion.duration(context, AppMotion.normal),
              width: 20,
              height: 4,
              margin: const EdgeInsets.symmetric(horizontal: 2),
              decoration: BoxDecoration(
                color: on ? tokens.primaryFill : tokens.divider,
                borderRadius: BorderRadius.circular(2),
              ),
            ),
        ],
      ),
    );
  }
}

/// 六个格子只负责显示，真正的输入框透明地盖在上面，支持粘贴和自动填充。
class _CodeInput extends StatelessWidget {
  const _CodeInput({
    required this.controller,
    required this.focusNode,
    required this.onChanged,
  });

  final TextEditingController controller;
  final FocusNode focusNode;
  final ValueChanged<String> onChanged;

  @override
  Widget build(BuildContext context) {
    final tokens = AppThemeTokens.of(context);
    return SizedBox(
      height: 58,
      child: Stack(
        fit: StackFit.expand,
        children: [
          ExcludeSemantics(
            child: ListenableBuilder(
              listenable: Listenable.merge([controller, focusNode]),
              builder: (context, _) {
                final text = controller.text;
                return Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (var i = 0; i < 6; i++) ...[
                      if (i > 0) const SizedBox(width: 10),
                      Expanded(
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            color: tokens.card,
                            borderRadius: BorderRadius.circular(14),
                            border: focusNode.hasFocus && i == text.length
                                ? Border.all(
                                    color: tokens.primaryFill, width: 1.5)
                                : null,
                          ),
                          child: Center(
                            child: Text(
                              i < text.length ? text[i] : '',
                              textScaler: TextScaler.noScaling,
                              style: TextStyle(
                                fontSize: 24,
                                fontWeight: FontWeight.w600,
                                color: tokens.textPrimary,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ],
                );
              },
            ),
          ),
          Semantics(
            label: '6 位验证码',
            child: TextField(
              controller: controller,
              focusNode: focusNode,
              keyboardType: TextInputType.number,
              textInputAction: TextInputAction.next,
              autofillHints: const [AutofillHints.oneTimeCode],
              inputFormatters: [
                FilteringTextInputFormatter.digitsOnly,
                LengthLimitingTextInputFormatter(6),
              ],
              onChanged: onChanged,
              showCursor: false,
              expands: true,
              maxLines: null,
              style: const TextStyle(color: Colors.transparent, fontSize: 24),
              decoration: const InputDecoration(
                filled: false,
                border: InputBorder.none,
                enabledBorder: InputBorder.none,
                focusedBorder: InputBorder.none,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _PasswordRule extends StatelessWidget {
  const _PasswordRule(this.text, {required this.met});

  final String text;
  final bool met;

  @override
  Widget build(BuildContext context) {
    final tokens = AppThemeTokens.of(context);
    final color = met ? tokens.success : tokens.textSecondary;
    return Semantics(
      checked: met,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          AnimatedSwitcher(
            duration: AppMotion.duration(context, AppMotion.fast),
            transitionBuilder: (child, animation) =>
                ScaleTransition(scale: animation, child: child),
            child: Icon(
              met
                  ? AppIcons.okFill
                  : AppIcons.radioOff,
              key: ValueKey(met),
              size: 15,
              color: color,
            ),
          ),
          const SizedBox(width: 4),
          Text(text, style: TextStyle(fontSize: 13, color: color)),
        ],
      ),
    );
  }
}
