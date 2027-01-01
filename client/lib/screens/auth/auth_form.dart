import 'package:flutter/material.dart';

import '../../theme/app_haptics.dart';
import '../../theme/app_motion.dart';
import '../../theme/app_theme_tokens.dart';
import '../../widgets/app_page_background.dart';
import '../../widgets/glass_capsule.dart';
import '../../widgets/responsive_content.dart';
import '../../widgets/motion/busy_label.dart';
import '../../widgets/motion/pressable_scale.dart';
import 'package:shenliyuan/theme/app_icons.dart';

/// 登录、注册、找回密码共用的页面骨架：左上角按钮、居中内容、贴底的说明。
class AuthScaffold extends StatelessWidget {
  const AuthScaffold({
    super.key,
    required this.leading,
    required this.children,
    this.title,
    this.footer,
  });

  final Widget leading;

  /// 顶栏中间的内容。
  final Widget? title;
  final List<Widget> children;
  final Widget? footer;

  @override
  Widget build(BuildContext context) => AppPageBackground(
        builder: (context) {
          final keyboard = MediaQuery.viewInsetsOf(context).bottom > 0;
          return Scaffold(
            backgroundColor: AppPageBackground.color(
                context, AppThemeTokens.of(context).background),
            body: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () => FocusManager.instance.primaryFocus?.unfocus(),
              child: SafeArea(
                child: ResponsiveContent.form(
                  child: Column(
                    children: [
                      SizedBox(
                        width: double.infinity,
                        height: 60,
                        child: Stack(
                          alignment: Alignment.center,
                          children: [
                            if (title != null) title!,
                            Positioned(left: 16, child: leading),
                          ],
                        ),
                      ),
                      Expanded(
                        child: CustomScrollView(
                          slivers: [
                            SliverFillRemaining(
                              hasScrollBody: false,
                              child: Padding(
                                padding:
                                    const EdgeInsets.fromLTRB(24, 0, 24, 20),
                                child: Column(
                                  crossAxisAlignment:
                                      CrossAxisAlignment.stretch,
                                  children: [
                                    ...children,
                                    const Spacer(),
                                    if (footer != null && !keyboard)
                                      Padding(
                                        padding: const EdgeInsets.only(top: 24),
                                        child: Center(child: footer),
                                      ),
                                  ],
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          );
        },
      );
}

class AuthCloseButton extends StatelessWidget {
  const AuthCloseButton({super.key});

  @override
  Widget build(BuildContext context) => GlassCapsule(
        child: GlassCapsuleButton(
          tooltip: MaterialLocalizations.of(context).closeButtonTooltip,
          icon: const Icon(AppIcons.close, size: 22),
          onPressed: () => Navigator.maybePop(context),
        ),
      );
}

class AuthHeading extends StatelessWidget {
  const AuthHeading({super.key, required this.title, required this.subtitle});

  final String title;
  final String subtitle;

  @override
  Widget build(BuildContext context) {
    final tokens = AppThemeTokens.of(context);
    return Column(
      children: [
        Text(
          title,
          textAlign: TextAlign.center,
          style: TextStyle(
            fontSize: 28,
            height: 1.3,
            fontWeight: FontWeight.w700,
            color: tokens.textPrimary,
          ),
        ),
        const SizedBox(height: 6),
        Text(
          subtitle,
          textAlign: TextAlign.center,
          style:
              TextStyle(fontSize: 15, height: 1.4, color: tokens.textSecondary),
        ),
      ],
    );
  }
}

/// 一张卡里的几行输入框；[error] 不为空时整张卡描红，[shakes] 每加一次抖一下。
class AuthFieldGroup extends StatelessWidget {
  const AuthFieldGroup({
    super.key,
    required this.children,
    this.hasError = false,
    this.shakes = 0,
  });

  final List<Widget> children;
  final bool hasError;
  final int shakes;

  @override
  Widget build(BuildContext context) {
    final tokens = AppThemeTokens.of(context);
    return AuthShake(
      count: shakes,
      child: Container(
        decoration: BoxDecoration(
          color: tokens.card,
          borderRadius: BorderRadius.circular(18),
        ),
        foregroundDecoration: BoxDecoration(
          borderRadius: BorderRadius.circular(18),
          border: hasError ? Border.all(color: tokens.error, width: 1.5) : null,
        ),
        child: Column(
          children: [
            for (final (index, child) in children.indexed) ...[
              if (index > 0)
                Divider(
                    height: 1, indent: 18, endIndent: 18, color: tokens.divider),
              child,
            ],
          ],
        ),
      ),
    );
  }
}

class AuthField extends StatelessWidget {
  const AuthField({
    super.key,
    required this.label,
    required this.controller,
    this.focusNode,
    this.keyboardType,
    this.maxLength,
    this.autofillHints,
    this.textInputAction,
    this.onChanged,
    this.onSubmitted,
    this.obscure = false,
    this.onToggleObscure,
  });

  final String label;
  final TextEditingController controller;
  final FocusNode? focusNode;
  final TextInputType? keyboardType;
  final int? maxLength;
  final Iterable<String>? autofillHints;
  final TextInputAction? textInputAction;
  final ValueChanged<String>? onChanged;
  final VoidCallback? onSubmitted;
  final bool obscure;

  /// 不为空时右侧显示查看密码的眼睛。
  final VoidCallback? onToggleObscure;

  @override
  Widget build(BuildContext context) {
    final tokens = AppThemeTokens.of(context);
    return TextField(
      controller: controller,
      focusNode: focusNode,
      keyboardType: keyboardType,
      maxLength: maxLength,
      autofillHints: autofillHints,
      textInputAction: textInputAction,
      onChanged: onChanged,
      onSubmitted: onSubmitted == null ? null : (_) => onSubmitted!(),
      obscureText: obscure,
      autocorrect: false,
      enableSuggestions: onToggleObscure == null,
      style: TextStyle(fontSize: 17, height: 1.3, color: tokens.textPrimary),
      decoration: InputDecoration(
        labelText: label,
        labelStyle: TextStyle(fontSize: 17, color: tokens.textTertiary),
        floatingLabelStyle: WidgetStateTextStyle.resolveWith((states) =>
            TextStyle(
                fontSize: 16,
                color: states.contains(WidgetState.focused)
                    ? tokens.primary
                    : tokens.textTertiary)),
        counterText: '',
        filled: false,
        border: InputBorder.none,
        enabledBorder: InputBorder.none,
        focusedBorder: InputBorder.none,
        contentPadding: const EdgeInsets.fromLTRB(18, 9, 18, 9),
        suffixIcon: onToggleObscure == null
            ? null
            : IconButton(
                tooltip: obscure ? '显示密码' : '隐藏密码',
                onPressed: onToggleObscure,
                icon: Icon(
                  obscure
                      ? AppIcons.eyeOff
                      : AppIcons.eye,
                  size: 22,
                  color: tokens.textTertiary,
                ),
              ),
      ),
    );
  }
}

class AuthErrorText extends StatelessWidget {
  const AuthErrorText(this.message, {super.key});

  final String message;

  @override
  Widget build(BuildContext context) {
    final color = AppThemeTokens.of(context).error;
    return Semantics(
      liveRegion: true,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 2),
            child: Icon(AppIcons.warn, size: 16, color: color),
          ),
          const SizedBox(width: 5),
          Expanded(
            child: Text(message,
                style: TextStyle(fontSize: 14, height: 1.4, color: color)),
          ),
        ],
      ),
    );
  }
}

/// 主按钮始终是蓝色；没填完时点它会跳到缺的那一栏。
class AuthSubmitButton extends StatelessWidget {
  const AuthSubmitButton({
    super.key,
    required this.label,
    required this.loading,
    required this.onPressed,
    this.done = false,
  });

  final String label;
  final bool loading;

  /// 成功后短暂显示对勾，随后页面返回。
  final bool done;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final tokens = AppThemeTokens.of(context);
    return PressableScale(
      enabled: !loading,
      child: SizedBox(
      height: 52,
      child: FilledButton(
        style: FilledButton.styleFrom(
          backgroundColor: tokens.primaryFill,
          foregroundColor: tokens.onPrimaryFill,
          shape: const StadiumBorder(),
        ),
        onPressed: loading ? () {} : onPressed,
        child: BusyLabel(
          label: label,
          busy: loading && !done,
          done: done,
          style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w600),
        ),
      ),
      ),
    );
  }
}

/// 底部「还没有账号？注册」这类一行切换。
class AuthFooterLink extends StatelessWidget {
  const AuthFooterLink({
    super.key,
    required this.text,
    required this.action,
    required this.onPressed,
  });

  final String text;
  final String action;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) => Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(text,
              style: TextStyle(
                  fontSize: 15,
                  color: AppThemeTokens.of(context).textSecondary)),
          TextButton(
            onPressed: onPressed,
            style: TextButton.styleFrom(
              padding: const EdgeInsets.symmetric(horizontal: 6),
              minimumSize: const Size(44, 44),
            ),
            child: Text(action,
                style:
                    const TextStyle(fontSize: 15, fontWeight: FontWeight.w600)),
          ),
        ],
      );
}

/// [count] 变大时左右抖一下并震动，用于提示没通过。
class AuthShake extends StatefulWidget {
  const AuthShake({super.key, required this.count, required this.child});

  final int count;
  final Widget child;

  @override
  State<AuthShake> createState() => _AuthShakeState();
}

class _AuthShakeState extends State<AuthShake>
    with SingleTickerProviderStateMixin {
  static final _offset = TweenSequence<Offset>([
    for (final (from, to) in const [
      (0.0, -8.0),
      (-8.0, 7.0),
      (7.0, -4.0),
      (-4.0, 0.0)
    ])
      TweenSequenceItem(
          tween: Tween(begin: Offset(from, 0), end: Offset(to, 0))
              .chain(CurveTween(curve: Curves.easeInOut)),
          weight: 1),
  ]);

  late final _controller = AnimationController(
      vsync: this, duration: const Duration(milliseconds: 320));

  @override
  void didUpdateWidget(AuthShake oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.count == oldWidget.count) return;
    AppHaptics.error();
    if (!AppMotion.reducedMotion(context)) _controller.forward(from: 0);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
        animation: _controller,
        child: widget.child,
        builder: (context, child) => Transform.translate(
            offset: _offset.evaluate(_controller), child: child),
      );
}
