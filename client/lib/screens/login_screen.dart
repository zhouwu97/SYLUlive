import 'package:shenliyuan/widgets/app_dialog.dart';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import '../providers/auth_provider.dart';
import '../config/app_contacts.dart';
import '../theme/app_motion.dart';
import '../theme/app_theme_tokens.dart';
import '../utils/app_feedback.dart';
import 'auth/auth_form.dart';
import 'auth/email_code_screen.dart';

class LoginScreen extends StatefulWidget {
  const LoginScreen({super.key});

  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen> {
  final _account = TextEditingController();
  final _password = TextEditingController();
  final _accountFocus = FocusNode();
  final _passwordFocus = FocusNode();

  bool _loading = false;
  bool _obscure = true;
  String? _error;
  int _shakes = 0;

  @override
  void dispose() {
    _account.dispose();
    _password.dispose();
    _accountFocus.dispose();
    _passwordFocus.dispose();
    super.dispose();
  }

  void _clearError([String? _]) {
    if (_error != null) setState(() => _error = null);
  }

  void _fail(String message, FocusNode focus) {
    setState(() {
      _error = message;
      _shakes++;
    });
    focus.requestFocus();
  }

  Future<void> _showLoginLimitedDialog(String message, String account,
      {bool accountBanned = false}) async {
    FocusManager.instance.primaryFocus?.unfocus();
    final subText = AppThemeTokens.of(context).textSecondary;

    await showAppDialog<void>(
      context: context,
      barrierDismissible: true,
      builder: (dialogContext) => AppAlertDialog(
        title: Text(accountBanned ? '账号已封禁' : '登录受限'),
        content: SingleChildScrollView(child: SelectableText(message)),
        actions: [
          TextButton(
            onPressed: () async {
              Navigator.pop(dialogContext);
              if (mounted) await _showLoginAppealDialog(account);
            },
            child: Text(accountBanned ? '邮箱申诉' : '向开发者申诉'),
          ),
          if (!accountBanned)
            TextButton(
              onPressed: () async {
                Navigator.pop(dialogContext);
                if (mounted) await _openReset();
              },
              style: TextButton.styleFrom(foregroundColor: subText),
              child: const Text('去忘记密码'),
            ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext),
            style: FilledButton.styleFrom(
                textStyle: Theme.of(context).textTheme.labelLarge),
            child: const Text('知道了'),
          ),
        ],
      ),
    );
  }

  Future<void> _showLoginAppealDialog(String account) async {
    final appeal = '登录限制申诉\n受限账号：$account\n'
        '请补充出现时间、情况说明和登录受限截图。\n'
        '无需提供密码或验证码。\n\n${AppContacts.legalContactText}';
    String? copyFeedback;
    await showAppDialog<void>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setDialogState) => AppAlertDialog(
          title: const Text('向开发者申诉'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SelectableText(appeal),
                if (copyFeedback != null) ...[
                  const SizedBox(height: 12),
                  Text(copyFeedback!),
                ],
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () async {
                try {
                  await Clipboard.setData(ClipboardData(text: appeal));
                  if (dialogContext.mounted) {
                    setDialogState(() => copyFeedback = '申诉信息已复制，请联系开发者人工核查');
                  }
                } catch (_) {
                  if (dialogContext.mounted) {
                    setDialogState(() => copyFeedback = '复制失败，请长按文字手动复制');
                  }
                }
              },
              child: const Text('复制申诉信息'),
            ),
            FilledButton(
                onPressed: () => Navigator.pop(dialogContext),
                style: FilledButton.styleFrom(
                    textStyle: Theme.of(context).textTheme.labelLarge),
                child: const Text('关闭')),
          ],
        ),
      ),
    );
  }

  Future<void> _submit() async {
    if (_loading) return;
    final account = _account.text.trim();
    if (account.isEmpty) return _fail('请填写学号或邮箱', _accountFocus);
    if (_password.text.isEmpty) return _fail('请填写密码', _passwordFocus);
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() {
      _loading = true;
      _error = null;
    });
    final auth = context.read<AuthProvider>();
    final result = await auth.login(account, _password.text);
    if (!mounted) return;
    setState(() => _loading = false);
    if (result.success) {
      syncEduUser(context, auth);
      TextInput.finishAutofillContext();
      Navigator.pop(context);
      return;
    }
    final message = result.errorMessage ?? '登录失败，请稍后再试';
    if (result.errorCode == 'account_banned') {
      return _showLoginLimitedDialog(message, account, accountBanned: true);
    }
    if (result.statusCode == 429) {
      return _showLoginLimitedDialog(message, account);
    }
    if (message.contains('尚未注册')) {
      AppFeedback.showSnackBar(context, message, isError: true);
      return _openRegister();
    }
    _fail(message, _passwordFocus);
  }

  Future<String?> _openEmailCode({required bool reset}) {
    FocusManager.instance.primaryFocus?.unfocus();
    return Navigator.of(context).push<String>(MaterialPageRoute(
      builder: (_) => EmailCodeScreen(
        reset: reset,
        initialEmail: _account.text.trim(),
      ),
    ));
  }

  Future<void> _openRegister() async {
    final email = await _openEmailCode(reset: false);
    if (email != null && mounted) Navigator.pop(context);
  }

  Future<void> _openReset() async {
    final email = await _openEmailCode(reset: true);
    if (email == null || !mounted) return;
    setState(() {
      _account.text = email;
      _password.clear();
      _error = null;
    });
    AppFeedback.showSnackBar(context, '密码已重设，请用新密码登录');
  }

  @override
  Widget build(BuildContext context) {
    final tokens = AppThemeTokens.of(context);
    // 键盘弹出时收起大标题，把输入框和按钮留在键盘上方。
    final compact = MediaQuery.viewInsetsOf(context).bottom > 0;
    final duration = AppMotion.duration(context, AppMotion.normal);
    final iconSize = compact ? 60.0 : 92.0;
    return AuthScaffold(
      leading: const AuthCloseButton(),
      title: AnimatedOpacity(
        opacity: compact ? 1 : 0,
        duration: duration,
        child: ExcludeSemantics(
          excluding: !compact,
          child: Text(
            '登录账号',
            style: TextStyle(
              fontSize: 17,
              fontWeight: FontWeight.w700,
              color: tokens.textPrimary,
            ),
          ),
        ),
      ),
      footer: AuthFooterLink(
        text: '还没有账号？',
        action: '注册',
        onPressed: _openRegister,
      ),
      children: [
        AnimatedContainer(
          duration: duration,
          curve: AppMotion.standard,
          height: compact ? 4 : 56,
        ),
        Center(
          child: AnimatedContainer(
            duration: duration,
            curve: AppMotion.standard,
            width: iconSize,
            height: iconSize,
            clipBehavior: Clip.antiAlias,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(iconSize * .24),
            ),
            child: Image.asset(
              'assets/images/app_icon.png',
              fit: BoxFit.cover,
              excludeFromSemantics: true,
            ),
          ),
        ),
        AnimatedSize(
          duration: duration,
          curve: AppMotion.standard,
          alignment: Alignment.topCenter,
          child: compact
              ? const SizedBox(width: double.infinity, height: 20)
              : const Padding(
                  padding: EdgeInsets.only(top: 20, bottom: 32),
                  child: AuthHeading(
                    title: '登录沈理校园',
                    subtitle: '课表、成绩和校园动态都在这里',
                  ),
                ),
        ),
        AutofillGroup(
          child: AuthFieldGroup(
            hasError: _error != null,
            shakes: _shakes,
            children: [
              AuthField(
                label: '学号或邮箱',
                controller: _account,
                focusNode: _accountFocus,
                keyboardType: TextInputType.emailAddress,
                maxLength: 254,
                autofillHints: const [AutofillHints.username],
                textInputAction: TextInputAction.next,
                onChanged: _clearError,
              ),
              AuthField(
                label: '密码',
                controller: _password,
                focusNode: _passwordFocus,
                autofillHints: const [AutofillHints.password],
                textInputAction: TextInputAction.done,
                onChanged: _clearError,
                onSubmitted: _submit,
                obscure: _obscure,
                onToggleObscure: () => setState(() => _obscure = !_obscure),
              ),
            ],
          ),
        ),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: _error == null
                  ? const SizedBox.shrink()
                  : Padding(
                      padding: const EdgeInsets.only(top: 12, left: 4),
                      child: AuthErrorText(_error!),
                    ),
            ),
            TextButton(
              onPressed: _loading ? null : _openReset,
              style: TextButton.styleFrom(
                padding: const EdgeInsets.symmetric(horizontal: 6),
                minimumSize: const Size(44, 44),
              ),
              child: const Text('忘记密码？', style: TextStyle(fontSize: 14)),
            ),
          ],
        ),
        const SizedBox(height: 10),
        AuthSubmitButton(label: '登录', loading: _loading, onPressed: _submit),
      ],
    );
  }
}
