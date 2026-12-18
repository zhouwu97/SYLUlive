import 'dart:math' as math;
import 'package:flutter/material.dart';
import '../../theme/app_theme_tokens.dart';
import '../../widgets/app_card.dart';

class AgentGlass extends StatelessWidget {
  const AgentGlass({super.key, required this.child, this.radius = 22});
  final Widget child;
  final double radius;
  @override
  Widget build(BuildContext context) {
    final t = AppThemeTokens.of(context);
    return AppCard(
        margin: EdgeInsets.zero,
        color: t.surface.withValues(alpha: .94),
        shadowColor: t.primary.withValues(alpha: .07),
        surfaceTintColor: Colors.transparent,
        elevation: 2,
        preserveBorder: true,
        shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(radius),
            side: BorderSide(
                color: Colors.white.withValues(alpha: t.isDark ? .24 : 1))),
        child: child);
  }
}

class AgentLayout extends StatelessWidget {
  const AgentLayout(
      {super.key,
      required this.quota,
      required this.onClear,
      required this.content,
      required this.composer,
      this.menu,
      this.dismiss});
  final String quota;
  final VoidCallback? onClear, dismiss;
  final Widget content, composer;
  final Widget? menu;
  @override
  Widget build(BuildContext context) {
    final t = AppThemeTokens.of(context);
    final inset = MediaQuery.paddingOf(context);
    Widget action(String title, IconData icon, VoidCallback? tap) => AgentGlass(
        child: SizedBox.square(
            dimension: 44,
            child: IconButton(
                tooltip: title, onPressed: tap, icon: Icon(icon, size: 22))));
    return PopScope(
        canPop: menu == null,
        onPopInvokedWithResult: (didPop, _) {
          if (!didPop) dismiss?.call();
        },
        child: AppSolidSurfaceScope(
            child: SafeArea(
                top: false,
                bottom: false,
                child: Column(children: [
                  Expanded(
                      child: Stack(children: [
                    Column(children: [
                      Padding(
                          padding: EdgeInsets.fromLTRB(
                              16, math.max(44, inset.top + 8), 16, 0),
                          child: Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: [
                                action('返回', Icons.arrow_back_rounded,
                                    () => Navigator.maybePop(context)),
                                Flexible(
                                    child: AgentGlass(
                                        child: Container(
                                            constraints: const BoxConstraints(
                                                minHeight: 44, minWidth: 128),
                                            padding: const EdgeInsets.symmetric(
                                                horizontal: 10),
                                            child: Column(
                                                mainAxisSize: MainAxisSize.min,
                                                mainAxisAlignment:
                                                    MainAxisAlignment.center,
                                                children: [
                                                  Text('校园助手',
                                                      style: TextStyle(
                                                          fontSize: 15,
                                                          height: 1.32,
                                                          fontWeight:
                                                              FontWeight.w600,
                                                          color:
                                                              t.textPrimary)),
                                                  Text(quota,
                                                      style: TextStyle(
                                                          fontSize: 10.5,
                                                          height: 1.35,
                                                          color:
                                                              t.textSecondary)),
                                                ])))),
                                action('新对话', Icons.edit_square, onClear)
                              ])),
                      Expanded(child: content)
                    ]),
                    if (menu != null) ...[
                      Positioned.fill(
                          child: GestureDetector(
                              onTap: dismiss,
                              child: ColoredBox(
                                  color: Colors.black.withValues(alpha: .16)))),
                      Positioned.fill(
                          left: 12,
                          bottom: 56,
                          right: 12,
                          child: Align(
                              alignment: Alignment.bottomLeft,
                              child: SingleChildScrollView(child: menu!)))
                    ]
                  ])),
                  Padding(
                      padding: EdgeInsets.fromLTRB(
                          12,
                          0,
                          12,
                          MediaQuery.viewInsetsOf(context).bottom > 0
                              ? 6
                              : math.max(21, inset.bottom + 4)),
                      child: composer)
                ]))));
  }
}
