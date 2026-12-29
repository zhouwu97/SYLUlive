import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../providers/auth_provider.dart';
import '../../services/publish_session_scope.dart';
import '../security_session_guard.dart';

import 'competition_module_theme.dart';
import 'competition_ui_tokens.dart';
import '../app_page_background.dart';
import '../fading_app_bar.dart';

// 子路由和弹窗不在父页面的会话守卫内，必须延续打开时的登录代次。
WidgetBuilder competitionSessionBuilder(
  PublishSessionScope? session,
  WidgetBuilder builder, {
  bool dialog = false,
}) {
  if (session == null) return builder;
  return (context) => SecuritySessionGuard(
        auth: context.read<AuthProvider>(),
        session: session,
        dialog: dialog,
        child: Builder(builder: builder),
      );
}

class CompetitionPageScaffold extends StatelessWidget {
  final String title;
  final Widget body;
  final List<Widget>? actions;
  final Widget? bottomNavigationBar;
  final Widget? floatingActionButton;
  final FloatingActionButtonLocation? floatingActionButtonLocation;
  final bool resizeToAvoidBottomInset;

  const CompetitionPageScaffold({
    super.key,
    required this.title,
    required this.body,
    this.actions,
    this.bottomNavigationBar,
    this.floatingActionButton,
    this.floatingActionButtonLocation,
    this.resizeToAvoidBottomInset = true,
  });

  @override
  Widget build(BuildContext context) => AppPageBackground(builder: _buildPage);

  Widget _buildPage(BuildContext context) {
    return Theme(
      data: CompetitionModuleTheme.of(context),
      child: Builder(
        builder: (context) {
          final isDark = Theme.of(context).brightness == Brightness.dark;
          return Scaffold(
            backgroundColor: AppPageBackground.color(context, CompetitionUiTokens.pageBg(isDark)),
            resizeToAvoidBottomInset: resizeToAvoidBottomInset,
            appBar: FadingAppBar(child: AppBar(
              title: Text(
                title,
              ),
              actions: actions,
            )),
            body: body,
            bottomNavigationBar: bottomNavigationBar,
            floatingActionButton: floatingActionButton,
            floatingActionButtonLocation: floatingActionButtonLocation,
          );
        },
      ),
    );
  }
}
