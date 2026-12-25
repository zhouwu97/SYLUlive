import 'package:shenliyuan/widgets/app_dialog.dart';
import '../storage/academic_credential_store.dart';
import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:jiaowu_dart_poc/jiaowu_dart.dart';

import '../../../theme/app_colors.dart';
import '../../../theme/app_spacing.dart';
import '../../../screens/auth/auth_form.dart';
import '../../../screens/legal_documents_screen.dart';
import '../application/academic_session_controller.dart';
import '../application/academic_login_coordinator.dart';
import '../domain/academic_failure.dart';
import '../domain/academic_provider.dart';
import '../domain/academic_repository.dart';
import '../../../theme/app_theme_tokens.dart';
import 'package:shenliyuan/theme/app_haptics.dart';

/// 教务登录入口，按实际数据源说明凭据保存方式并取得对应授权。
final class AcademicLoginDialog extends StatefulWidget {
  const AcademicLoginDialog({
    required this.controller,
    this.coordinator,
    this.initialStudentId,
    this.initialSaveCredentials,
    this.changeIdentity = false,
    this.addIdentity = false,
    super.key,
  });

  final AcademicSessionController controller;
  final AcademicLoginCoordinator? coordinator;
  final String? initialStudentId;
  final bool? initialSaveCredentials;
  final bool changeIdentity;
  final bool addIdentity;

  static Future<bool?> show(
    BuildContext context, {
    required AcademicSessionController controller,
    AcademicLoginCoordinator? coordinator,
    String? initialStudentId,
    bool? initialSaveCredentials,
    bool changeIdentity = false,
    bool addIdentity = false,
  }) {
    return showAppDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (_) => AcademicLoginDialog(
        controller: controller,
        coordinator: coordinator,
        initialStudentId: initialStudentId,
        initialSaveCredentials: initialSaveCredentials,
        changeIdentity: changeIdentity,
        addIdentity: addIdentity,
      ),
    );
  }

  @override
  State<AcademicLoginDialog> createState() => _AcademicLoginDialogState();
}

/// 会话前置被挡下的原因分类。
///
/// 历史实现只有一个 bool，于是「用户取消了登录」「需要人工输入」和「临时断网」
/// 被混成同一个永久阻塞：失败退避到期后页面仍然不会再次尝试恢复，
/// 用户只能先从别的入口手动恢复会话才能解锁。
enum AcademicSessionReadBarrier {
  /// 没有阻塞：已就绪，或上下文已切换（不应记到新上下文头上）。
  none,

  /// 需要用户人工处理：取消登录、凭据失效、认证入口未开放。
  /// 保留缓存并给非阻塞提示，不反复弹框。
  needsManual,

  /// 临时故障：网络、学校服务暂不可用。退避结束后应允许再次无感恢复。
  transient,
}

/// 一次会话前置的结论：除了能不能读，还要说清被挡下的原因。
final class AcademicSessionReadResult {
  const AcademicSessionReadResult.ready()
      : ready = true,
        barrier = AcademicSessionReadBarrier.none;

  const AcademicSessionReadResult.blocked(this.barrier) : ready = false;

  final bool ready;
  final AcademicSessionReadBarrier barrier;
}

/// 由登录结果归类阻塞原因。
///
/// 复用 [AcademicFailureKind.isRetryable] 的既有分类，不再新造一套：
/// 网络和学校暂不可用会自己变好，凭据失效和契约错误不会。
AcademicSessionReadBarrier academicSessionReadBarrierFor(
  AcademicLoginOutcomeKind kind, {
  bool failureRetryable = true,
}) {
  return switch (kind) {
    AcademicLoginOutcomeKind.success ||
    AcademicLoginOutcomeKind.contextChanged =>
      AcademicSessionReadBarrier.none,
    // 临时故障：结果未知或上游暂不可用，退避后再试有意义。
    AcademicLoginOutcomeKind.networkFailure ||
    AcademicLoginOutcomeKind.challengeRejected ||
    AcademicLoginOutcomeKind.authRejectedAmbiguous =>
      AcademicSessionReadBarrier.transient,
    // 需要人工输入或人工处理：验证码、密码、身份不一致、认证入口未开放。
    AcademicLoginOutcomeKind.captchaRequired ||
    AcademicLoginOutcomeKind.credentialsRequired ||
    AcademicLoginOutcomeKind.invalidCredentials ||
    AcademicLoginOutcomeKind.accountRejected ||
    AcademicLoginOutcomeKind.accountRestricted ||
    AcademicLoginOutcomeKind.identityMismatch ||
    AcademicLoginOutcomeKind.identityUnverified ||
    AcademicLoginOutcomeKind.profileFailure =>
      AcademicSessionReadBarrier.needsManual,
    AcademicLoginOutcomeKind.failure => failureRetryable
        ? AcademicSessionReadBarrier.transient
        : AcademicSessionReadBarrier.needsManual,
  };
}

/// 课表、成绩等本机读取入口共用的会话前置。
///
/// 先尝试 Artifact 或已保存凭据的无感恢复；只有确实需要用户输入时
/// 才打开登录框，避免已绑定身份在读取数据时被误导成"重新绑定"。
///
/// [allowInteractiveLogin] 是调用方持有的独立权限：自动刷新与前台恢复传
/// false，只做无感恢复，需要人工输入时直接失败并让页面保留旧结果。
/// 返回值带上 [AcademicSessionReadBarrier]，让调用方区分「需要人工」和
/// 「临时故障」——后者在退避结束后必须能再次无感恢复。
Future<AcademicSessionReadResult> resolveAcademicSessionForRead(
  BuildContext context, {
  required AcademicSessionController controller,
  AcademicLoginCoordinator? coordinator,
  bool allowInteractiveLogin = true,
}) async {
  if (!await controller.remoteAccessAllowed()) {
    // 远程访问被用户关掉：只有用户自己能改，不是自动重试能解决的。
    return const AcademicSessionReadResult.blocked(
        AcademicSessionReadBarrier.needsManual);
  }
  if (controller.isAuthenticated) return const AcademicSessionReadResult.ready();

  final generation = controller.contextGeneration;
  final appUserId = controller.appUserId;
  final loginCoordinator =
      coordinator ?? AcademicLoginCoordinator(controller: controller);
  final outcome = await loginCoordinator.ensureAuthenticated();
  if (!controller.isCurrentContext(
    generation: generation,
    appUserId: appUserId,
  )) {
    // 上下文已切换：旧会话的阻塞不能记到新上下文上。
    return const AcademicSessionReadResult.blocked(
        AcademicSessionReadBarrier.none);
  }
  if (controller.isAuthenticated) return const AcademicSessionReadResult.ready();

  final barrier = academicSessionReadBarrierFor(
    outcome.kind,
    failureRetryable: controller.failure?.isRetryable ?? true,
  );
  if (!context.mounted ||
      !allowInteractiveLogin ||
      outcome.kind == AcademicLoginOutcomeKind.contextChanged ||
      outcome.kind == AcademicLoginOutcomeKind.networkFailure ||
      outcome.kind == AcademicLoginOutcomeKind.failure) {
    return AcademicSessionReadResult.blocked(barrier);
  }

  final success = await AcademicLoginDialog.show(
    context,
    controller: controller,
    coordinator: loginCoordinator,
  );
  if (!controller.isCurrentContext(
    generation: generation,
    appUserId: appUserId,
  )) {
    return const AcademicSessionReadResult.blocked(
        AcademicSessionReadBarrier.none);
  }
  if (success == true && controller.isAuthenticated) {
    return const AcademicSessionReadResult.ready();
  }
  // 用户关掉了登录框：这是明确的「需要人工」，不能被下一次自动刷新再次弹框。
  return const AcademicSessionReadResult.blocked(
      AcademicSessionReadBarrier.needsManual);
}

/// 兼容旧签名的薄封装：只关心能不能读。
Future<bool> ensureAcademicSessionForRead(
  BuildContext context, {
  required AcademicSessionController controller,
  AcademicLoginCoordinator? coordinator,
  bool allowInteractiveLogin = true,
}) async {
  final result = await resolveAcademicSessionForRead(
    context,
    controller: controller,
    coordinator: coordinator,
    allowInteractiveLogin: allowInteractiveLogin,
  );
  return result.ready;
}

class _AcademicLoginDialogState extends State<AcademicLoginDialog> {
  bool _obscure = true;
  late final TextEditingController _studentIdController;
  late final TextEditingController _passwordController;
  late final TextEditingController _captchaController;
  late final AcademicLoginCoordinator _coordinator;
  final _formKey = GlobalKey<FormState>();
  final _feedbackKey = GlobalKey();
  bool _consentAccepted = false;
  bool _saveCredentials = false;
  bool _saveAcademicData = false;
  bool _usingSavedCredential = false;
  bool _loadingPreferences = true;
  bool _submitting = false;
  late final bool _serverBindingFlow;
  String? _savedCredentialStudentId;
  String? _coordinatorMessage;
  CaptchaChallenge? _appliedCaptchaChallenge;
  late AcademicProviderId _selectedProviderId;

  AcademicSessionController get _controller => widget.controller;

  /// 已配置的本机账号是本次密码恢复的固定目标；本机会话过期时仍然
  /// 复用它，避免把恢复操作误导成一次新的身份绑定。
  AcademicIdentityKey? get _trustedIdentity {
    final identity = _controller.identity;
    return _controller.hasBoundIdentity && identity?.isValid == true
        ? identity
        : null;
  }

  bool get _identityLocked =>
      !widget.changeIdentity && !widget.addIdentity && _trustedIdentity != null;

  @override
  void initState() {
    super.initState();
    final trustedIdentity = widget.addIdentity ? null : _trustedIdentity;
    _studentIdController = TextEditingController(
      text: trustedIdentity?.studentId ?? widget.initialStudentId ?? '',
    );
    _passwordController = TextEditingController();
    _captchaController = TextEditingController();
    // 身份验证成功后仓储会切到本机 Provider；弹窗仍属于同一次绑定操作，
    // 不能在处理中途换成另一套“本机直连”界面。
    _serverBindingFlow = (widget.controller.providerRouter != null) ||
        widget.controller.sourceKind == AcademicSourceKind.legacy ||
        widget.addIdentity ||
        widget.changeIdentity;
    _selectedProviderId = trustedIdentity?.providerId ??
        widget.controller.providerId ??
        AcademicProviderId.syluUndergraduate;
    _coordinator = widget.coordinator ??
        AcademicLoginCoordinator(controller: widget.controller);
    _studentIdController.addListener(_handleStudentIdChanged);
    _loadSavedState();
    // 从别处（如校园助手）带着上次失败打开时，直接把错误滚进视野。
    if (_controller.failure != null || _controller.hasProfileError) {
      _revealFeedback();
    }
  }

  @override
  void dispose() {
    _studentIdController.dispose();
    _passwordController.dispose();
    _captchaController.dispose();
    super.dispose();
  }

  Future<void> _loadSavedState() async {
    if (_controller.sourceKind == AcademicSourceKind.legacy ||
        widget.changeIdentity ||
        widget.addIdentity) {
      // 绑定授权不代表同意开启本机缓存，沿用当前 App 账号的独立选择。
      final preferences =
          await _coordinator.loadPreferences(providerId: _selectedProviderId);
      if (!mounted) return;
      setState(() {
        _loadingPreferences = false;
        _saveCredentials = !kIsWeb &&
            (widget.initialSaveCredentials ?? preferences.saveCredentials);
        _saveAcademicData = !kIsWeb && preferences.saveAcademicData;
      });
      return;
    }
    final AcademicCredential? saved;
    try { saved = await _coordinator.readEnabledCredential(); } catch (_) {
      if (mounted) {
        setState(() {
        _loadingPreferences = false;
        _coordinatorMessage = '本机安全存储暂不可用，请稍后重试';
      });
      }
      return;
    }
    final preferences =
        await _coordinator.loadPreferences(providerId: _selectedProviderId);
    if (!mounted) return;
    final initial = _studentIdController.text.trim();
    final canUseSaved = preferences.saveCredentials &&
        saved != null &&
        (initial.isEmpty || initial == saved.studentId.trim());
    setState(() {
      _loadingPreferences = false;
      _saveCredentials = !kIsWeb &&
          (widget.initialSaveCredentials ?? preferences.saveCredentials);
      _saveAcademicData = !kIsWeb && preferences.saveAcademicData;
      _savedCredentialStudentId = saved?.studentId.trim();
      _usingSavedCredential = canUseSaved;
      if (canUseSaved) _studentIdController.text = saved!.studentId;
    });
  }

  void _handleStudentIdChanged() {
    final savedId = _savedCredentialStudentId;
    if (!_usingSavedCredential || savedId == null) return;
    if (_studentIdController.text.trim() != savedId) {
      setState(() {
        _usingSavedCredential = false;
        _passwordController.clear();
      });
    }
  }

  Future<void> _submitLogin() async {
    if (_loadingPreferences || _submitting) return;
    if (_serverBindingFlow && !_consentAccepted) {
      return;
    }
    if (!_usingSavedCredential &&
        !(_formKey.currentState?.validate() ?? false)) {
      return;
    }
    final password = _passwordController.text;
    // 验证码和临时故障仍属于本次登录，保留遮蔽输入以支持继续和重试。
    setState(() {
      _submitting = true;
      _coordinatorMessage = null;
    });
    final result = await _coordinator
        .login(
      studentId: _studentIdController.text.trim(),
      password: password,
      saveCredentials: _saveCredentials,
      saveAcademicData: _saveAcademicData,
      useSavedCredential: _usingSavedCredential,
      changeIdentity: widget.changeIdentity,
      addIdentity: widget.addIdentity,
      providerId:
          (_serverBindingFlow) ? _selectedProviderId : _controller.providerId,
    )
        .whenComplete(() {
      if (mounted) setState(() => _submitting = false);
    });
    if (!mounted) return;
    if (result.isSuccess) _passwordController.clear();
    if (result.isSuccess && _controller.isProfileLoaded) {
      Navigator.of(context).pop(true);
    } else if (result.message != null) {
      setState(() => _coordinatorMessage = result.message);
    }
    if (!result.isSuccess || !_controller.isProfileLoaded) _revealFeedback();
  }

  Future<void> _retryProfile() async {
    await _controller.loadProfile();
    if (!mounted) return;
    if (_controller.isProfileLoaded) {
      Navigator.of(context).pop(true);
    } else {
      _revealFeedback();
    }
  }

  Future<void> _submitCaptcha() async {
    if (_submitting || _captchaController.text.trim().isEmpty) return;
    setState(() {
      _submitting = true;
      _coordinatorMessage = null;
    });
    final result = await _coordinator.continueLoginWithCaptcha(
      code: _captchaController.text.trim(),
    ).whenComplete(() { if (mounted) setState(() => _submitting = false); });
    if (!mounted) return;
    if (result.isSuccess && _controller.isProfileLoaded) {
      Navigator.of(context).pop(true);
    } else if (result.message != null) {
      setState(() => _coordinatorMessage = result.message);
    }
    if (!result.isSuccess || !_controller.isProfileLoaded) _revealFeedback();
  }

  void _revealFeedback() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final feedbackContext = _feedbackKey.currentContext;
      if (!mounted || feedbackContext == null) return;
      Scrollable.ensureVisible(feedbackContext, alignment: 0);
    });
  }

  static TextStyle _fieldStyle(AppThemeTokens tokens) =>
      TextStyle(fontSize: 17, height: 1.3, color: tokens.textPrimary);
  static TextStyle _rowStyle(AppThemeTokens tokens) =>
      TextStyle(fontSize: 16, height: 1.35, color: tokens.textPrimary);
  static TextStyle _hintStyle(AppThemeTokens tokens) =>
      TextStyle(fontSize: 13, height: 1.4, color: tokens.textSecondary);

  /// 与登录页同一种输入行：一张卡里几行，标签在上、内容在下。
  static InputDecoration _field(AppThemeTokens tokens, String label,
          {String? hint, Widget? suffix}) =>
      InputDecoration(
        labelText: label,
        hintText: hint,
        suffixIcon: suffix,
        labelStyle: TextStyle(fontSize: 17, color: tokens.textTertiary),
        floatingLabelStyle:
            TextStyle(fontSize: 16, color: tokens.textTertiary),
        filled: false,
        border: InputBorder.none,
        enabledBorder: InputBorder.none,
        focusedBorder: InputBorder.none,
        errorBorder: InputBorder.none,
        focusedErrorBorder: InputBorder.none,
        disabledBorder: InputBorder.none,
        contentPadding: const EdgeInsets.fromLTRB(18, 12, 12, 10),
      );

  Future<void> _cancel() async {
    if (_submitting) return;
    setState(() => _submitting = true);
    final result = await _coordinator.cancelLogin();
    if (!mounted) return;
    if (result.isSuccess) {
      Navigator.of(context).pop(false);
      return;
    }
    setState(() {
      _submitting = false;
      _coordinatorMessage = result.message;
    });
    _revealFeedback();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _controller,
      builder: (context, _) {
        final isBusy = _controller.isBusy || _submitting;
        final awaitingCaptcha = _controller.isAwaitingCaptcha;
        final challenge = _controller.captchaChallenge;
        _applyCaptchaSuggestion(challenge);
        final profileError = _controller.hasProfileError;
        final failure = _controller.failure ??
            (profileError
                ? const AcademicFailure(
                    kind: AcademicFailureKind.unexpected,
                    message: '教务资料加载失败，请重试',
                    code: 'ACADEMIC_PROFILE_FAILED',
                  )
                : null);
        final serverBinding = _serverBindingFlow;
        final tokens = AppThemeTokens.of(context);
        final selectingProvider =
            serverBinding && !_identityLocked && !widget.changeIdentity;

        return PopScope(
          canPop: false,
          child: AppAlertDialog(
            title: Text(widget.changeIdentity
                ? '更换教务学号'
                : (serverBinding ? '绑定教务账号' : '本机直连教务')),
            contentPadding: const EdgeInsets.fromLTRB(18, 12, 18, 0),
            content: ConstrainedBox(
              constraints: BoxConstraints(
                maxHeight: MediaQuery.sizeOf(context).height * 0.68,
              ),
              child: SingleChildScrollView(
                child: Form(
                  key: _formKey,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        widget.changeIdentity
                            ? '在本机登录新学号成功后更换，并清除旧学号的本机资料。登录失败保留原账号。'
                            : serverBinding
                                ? '本设备直接登录所选教务系统。登录成功后自动同步绑定，服务器仅临时使用学校会话核对本人学号，不保存密码或学校会话；同步失败不影响本机使用。'
                                : '密码用于学校登录；登录状态加密保存在本机，可随时断开或清除。',
                        style: TextStyle(
                            fontSize: 13.5,
                            height: 1.5,
                            color: tokens.textSecondary),
                      ),
                      const SizedBox(height: 16),
                      AuthFieldGroup(
                        hasError: failure != null,
                        children: [
                          if (selectingProvider)
                            DropdownButtonFormField<AcademicProviderId>(
                              initialValue: _selectedProviderId,
                              style: _fieldStyle(tokens),
                              dropdownColor: tokens.isDark
                                  ? AppColors.surfaceMutedDark
                                  : Colors.white,
                              borderRadius: BorderRadius.circular(14),
                              decoration: _field(tokens, '教务类型'),
                          items: AcademicProviderId.values
                              .map(
                                (provider) => DropdownMenuItem(
                                  value: provider,
                                  child: Text(provider.displayName),
                                ),
                              )
                              .toList(growable: false),
                          onChanged: isBusy || awaitingCaptcha
                              ? null
                              : (value) {
                                  if (value != null) {
                                    setState(() {
                                      _selectedProviderId = value;
                                      _loadingPreferences = true;
                                    });
                                    _coordinator
                                        .loadPreferences(providerId: value)
                                        .then((preferences) {
                                      if (mounted &&
                                          _selectedProviderId == value) {
                                        setState(() {
                                          _saveCredentials = !kIsWeb &&
                                              preferences.saveCredentials;
                                          _loadingPreferences = false;
                                        });
                                      }
                                    });
                                  }
                                },
                        ),
                          if (_identityLocked)
                            InputDecorator(
                              decoration: _field(tokens, '教务类型'),
                              child: Text(
                                _trustedIdentity!.providerId.displayName,
                                style: _fieldStyle(tokens),
                              ),
                            ),
                          TextFormField(
                            controller: _studentIdController,
                            style: _fieldStyle(tokens),
                            keyboardType: TextInputType.text,
                            textInputAction: TextInputAction.next,
                            autofillHints: const [AutofillHints.username],
                            enabled: !isBusy && !awaitingCaptcha,
                            readOnly: _identityLocked,
                            decoration: _field(tokens, '教务学号'),
                            validator: (value) =>
                                value == null || value.trim().isEmpty
                                    ? '请输入教务学号'
                                    : null,
                          ),
                          TextFormField(
                            controller: _passwordController,
                            style: _fieldStyle(tokens),
                            obscureText: _obscure,
                            textInputAction: TextInputAction.done,
                            autofillHints: const [AutofillHints.password],
                            enabled: !isBusy && !awaitingCaptcha,
                            decoration: _field(
                              tokens,
                              '教务密码',
                              hint: _usingSavedCredential ? '已安全保存' : null,
                              suffix: IconButton(
                                tooltip: _obscure ? '显示密码' : '隐藏密码',
                                onPressed: () =>
                                    setState(() => _obscure = !_obscure),
                                icon: Icon(
                                  _obscure
                                      ? Icons.visibility_off_rounded
                                      : Icons.visibility_rounded,
                                  size: 22,
                                  color: tokens.textTertiary,
                                ),
                              ),
                            ),
                            validator: (value) =>
                                value == null || value.isEmpty
                                    ? '请输入教务密码'
                                    : null,
                            onFieldSubmitted: (_) {
                              if (!isBusy && !awaitingCaptcha) _submitLogin();
                            },
                          ),
                        ],
                      ),
                      if (_identityLocked || awaitingCaptcha)
                        Padding(
                          padding: const EdgeInsets.fromLTRB(18, 7, 18, 0),
                          child: Text(
                            awaitingCaptcha
                                ? '密码已在本次登录中保留，无需重新输入'
                                : '恢复当前账号时学号固定，更换学号请到教务设置',
                            style: TextStyle(
                                fontSize: 13,
                                height: 1.4,
                                color: tokens.textSecondary),
                          ),
                        ),
                      const SizedBox(height: 14),
                      if (!kIsWeb)
                        AuthFieldGroup(children: [
                          SwitchListTile(
                            value: _saveCredentials,
                            contentPadding:
                                const EdgeInsets.fromLTRB(18, 2, 12, 2),
                            title: Text('在本机保存密码', style: _rowStyle(tokens)),
                            subtitle: Text('只存在本机，登录过期后自动重连',
                                style: _hintStyle(tokens)),
                            onChanged: AppHaptics.ticked(
                                isBusy || awaitingCaptcha || _loadingPreferences
                                    ? null
                                    : (value) => setState(
                                        () => _saveCredentials = value)),
                          ),
                          SwitchListTile(
                            value: _saveAcademicData,
                            contentPadding:
                                const EdgeInsets.fromLTRB(18, 2, 12, 2),
                            title: Text('在本机保存教务资料', style: _rowStyle(tokens)),
                            subtitle: Text('加密保存，各账号互相隔离',
                                style: _hintStyle(tokens)),
                            onChanged: AppHaptics.ticked(
                                isBusy || awaitingCaptcha || _loadingPreferences
                                    ? null
                                    : (value) => setState(
                                        () => _saveAcademicData = value)),
                          ),
                        ]),
                      if (serverBinding) ...[
                        const SizedBox(height: 6),
                        CheckboxListTile(
                          value: _consentAccepted,
                          contentPadding: const EdgeInsets.only(left: 6),
                          controlAffinity: ListTileControlAffinity.leading,
                          title: Text('我已阅读并同意教务数据专项授权',
                              style: _rowStyle(tokens).copyWith(fontSize: 15)),
                          subtitle: Text(
                              '手机登录教务成功后自动登记绑定；缺少服务器记录时自动补交。学校会话仅用于本次核验，服务器只保存学号、教务类型和核验结果。',
                              style: _hintStyle(tokens)),
                          onChanged: isBusy || awaitingCaptcha
                              ? null
                              : (value) => setState(
                                  () => _consentAccepted = value ?? false),
                        ),
                        TextButton(
                          onPressed: isBusy
                              ? null
                              : () => LegalDocumentsScreen.open(
                                    context,
                                    documentId: 'edu_data_consent',
                                  ),
                          child: const Text('查看教务数据专项授权'),
                        ),
                      ],
                      Column(
                        key: _feedbackKey,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          if (awaitingCaptcha && !_submitting) ...[
                            const SizedBox(height: AppSpacing.sm),
                            _CaptchaPanel(
                              challenge: challenge,
                              controller: _captchaController,
                              enabled: !isBusy,
                              onRefresh: _coordinator.refreshCaptcha,
                            ),
                          ],
                          if (failure != null) ...[
                            const SizedBox(height: AppSpacing.md),
                            Semantics(
                              liveRegion: true,
                              child: _FailureMessage(failure: failure),
                            ),
                          ],
                          if (_controller.hasBoundIdentity &&
                              !_controller.isAuthenticated) ...[
                            const SizedBox(height: AppSpacing.sm),
                            const Text('本机教务尚未连接，可继续登录或稍后设置。'),
                          ],
                          if (_coordinatorMessage != null &&
                              _coordinatorMessage != failure?.message) ...[
                            const SizedBox(height: AppSpacing.sm),
                            Semantics(
                              liveRegion: true,
                              child: Text(_coordinatorMessage!),
                            ),
                          ],
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            ),
            actions: [
              TextButton(
                onPressed: isBusy ? null : _cancel,
                child: const Text('取消'),
              ),
              if (profileError)
                TextButton(
                  onPressed: isBusy ? null : _retryProfile,
                  child: const Text('重试资料'),
                ),
              if (awaitingCaptcha)
                FilledButton(
                  style: FilledButton.styleFrom(
                    textStyle: Theme.of(context).textTheme.labelLarge,
                    minimumSize: const Size(64, 44),
                  ),
                  onPressed: isBusy ? null : _submitCaptcha,
                  child: isBusy
                      ? const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Text('继续登录'),
                )
              else
                FilledButton(
                  style: FilledButton.styleFrom(
                    textStyle: Theme.of(context).textTheme.labelLarge,
                    minimumSize: const Size(64, 44),
                  ),
                  onPressed: isBusy ||
                          _loadingPreferences ||
                          (serverBinding && !_consentAccepted)
                      ? null
                      : _submitLogin,
                  child: isBusy
                      ? const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : Text(widget.changeIdentity
                          ? '确认更换并验证'
                          : (serverBinding ? '同意并绑定' : '登录教务')),
                ),
            ],
          ),
        );
      },
    );
  }

  /// 每张新图片填入对应候选，同一图片内保留用户修改；模型概率不作为自动登录条件。
  void _applyCaptchaSuggestion(CaptchaChallenge? challenge) {
    if (challenge == null || identical(challenge, _appliedCaptchaChallenge)) {
      return;
    }
    final previous = _appliedCaptchaChallenge;
    final oldText = _captchaController.text;
    final suggestion = challenge.suggestedCode?.trim() ?? '';
    _appliedCaptchaChallenge = challenge;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !identical(_controller.captchaChallenge, challenge)) {
        return;
      }
      if (_captchaController.text != oldText) return;
      if (previous == null && oldText.trim().isNotEmpty) return;
      // 新图片必须替换旧验证码；同一图片内用户的手动修改不覆盖。
      _captchaController.value = TextEditingValue(
        text: suggestion,
        selection: TextSelection.collapsed(offset: suggestion.length),
      );
    });
  }
}

final class _CaptchaPanel extends StatelessWidget {
  const _CaptchaPanel({
    required this.challenge,
    required this.controller,
    required this.enabled,
    required this.onRefresh,
  });

  final CaptchaChallenge? challenge;
  final TextEditingController controller;
  final bool enabled;
  final Future<void> Function() onRefresh;

  @override
  Widget build(BuildContext context) {
    final borderColor = Theme.of(context).colorScheme.outlineVariant;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          '请输入验证码',
          style: Theme.of(context).textTheme.titleSmall,
        ),
        const SizedBox(height: AppSpacing.sm),
        Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            Container(
              width: 160,
              height: 64,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: Theme.of(context).brightness == Brightness.dark
                    ? AppColors.surfaceMutedDark
                    : AppColors.surfaceMutedLight,
                border: Border.all(color: borderColor),
                borderRadius: BorderRadius.circular(8),
              ),
              child: challenge == null
                  ? const SizedBox(
                      width: 20,
                      height: 20,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : Image.memory(
                      challenge!.imageBytes,
                      gaplessPlayback: true,
                      semanticLabel: '教务验证码图片',
                      errorBuilder: (_, __, ___) => const Icon(
                        Icons.broken_image_outlined,
                        semanticLabel: '验证码图片加载失败',
                      ),
                    ),
            ),
            const SizedBox(width: AppSpacing.sm),
            IconButton(
              tooltip: '换一张验证码',
              onPressed: enabled ? onRefresh : null,
              icon: const Icon(Icons.refresh_rounded),
            ),
          ],
        ),
        const SizedBox(height: AppSpacing.sm),
        TextField(
          controller: controller,
          enabled: enabled,
          textInputAction: TextInputAction.done,
          decoration: InputDecoration(
            labelText: '验证码',
            helperText: challenge?.suggestedCode == null
                ? null
                : '本机已填入候选：${challenge!.suggestedCode}，请核对图片后提交',
          ),
        ),
      ],
    );
  }
}

final class _FailureMessage extends StatelessWidget {
  const _FailureMessage({required this.failure});

  final AcademicFailure failure;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(AppSpacing.md),
      decoration: BoxDecoration(
        color:
            isDark ? AppColors.dangerSurfaceDark : AppColors.dangerSurfaceLight,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(
            Icons.error_outline,
            size: 20,
            color: AppThemeTokens.of(context).error,
          ),
          const SizedBox(width: AppSpacing.sm),
          Expanded(
            child: Text(
              failure.message,
              style: TextStyle(
                color: isDark
                    ? AppColors.textPrimaryDark
                    : AppColors.textPrimaryLight,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
