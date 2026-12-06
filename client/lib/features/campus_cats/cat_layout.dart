import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import '../../providers/auth_provider.dart';
import '../../theme/app_theme_tokens.dart';
import '../../widgets/app_dialog.dart';
import '../../widgets/app_card.dart';
import '../../widgets/app_page_background.dart';
import 'cat_api.dart';

const catPadding = EdgeInsets.fromLTRB(22, 12, 22, 22);

String catTime(DateTime time, {bool clock = false}) {
  final local = time.toLocal();
  final pattern = local.year == DateTime.now().year ? 'M 月 d 日' : 'y 年 M 月 d 日';
  return DateFormat(clock ? '$pattern HH:mm' : pattern, 'zh_CN').format(local);
}

Future<CatAccount?> requireCatAccount(BuildContext context, CatApi api) async {
  final auth = context.read<AuthProvider>();
  if (!auth.isLoggedIn) {
    await Navigator.of(context).pushNamed('/login');
  }
  return context.mounted && auth.isLoggedIn && auth.user != null
      ? CatAccount(api, auth)
      : null;
}

Future<T?> showCatPage<T>(BuildContext context, Widget page) =>
    Navigator.of(context).push<T>(MaterialPageRoute(builder: (_) => page));

void catMessage(BuildContext context, String message) =>
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));

class CatScaffold extends StatelessWidget {
  const CatScaffold({
    super.key,
    required this.title,
    required this.body,
    this.actions,
    this.footer,
  });

  final String title;
  final Widget body;
  final List<Widget>? actions;
  final Widget? footer;

  @override
  Widget build(BuildContext context) => AppPageBackground(
        builder: (context) {
          final tokens = AppThemeTokens.of(context);
          return Scaffold(
            backgroundColor:
                AppPageBackground.color(context, tokens.background),
            appBar: AppBar(
              title: Text(title, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w600)),
              centerTitle: false,
              backgroundColor:
                  AppPageBackground.color(context, tokens.background),
              surfaceTintColor: Colors.transparent,
              actions: actions,
            ),
            body: SafeArea(
              bottom: footer == null,
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 880),
                  child: body,
                ),
              ),
            ),
            bottomNavigationBar: footer == null
                ? null
                : DecoratedBox(
                    decoration: BoxDecoration(
                      color: tokens.background,
                      border: Border(top: BorderSide(color: tokens.divider)),
                    ),
                    child: SafeArea(
                      top: false,
                      minimum: const EdgeInsets.fromLTRB(22, 11, 22, 10),
                      child: Center(
                        heightFactor: 1,
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 640),
                          child: ConstrainedBox(
                            constraints: const BoxConstraints(minHeight: 50),
                            child:
                                SizedBox(width: double.infinity, child: footer),
                          ),
                        ),
                      ),
                    ),
                  ),
          );
        },
      );
}

class CatCard extends StatelessWidget {
  const CatCard({
    super.key,
    required this.child,
    this.padding,
    this.selected = false,
    this.onTap,
  });

  final Widget child;
  final EdgeInsetsGeometry? padding;
  final bool selected;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final tokens = AppThemeTokens.of(context);
    return AppCardSurface(
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: selected ? tokens.primaryContainer : tokens.card,
        borderRadius: BorderRadius.circular(16),
        border:
            Border.all(color: selected ? tokens.primary : tokens.cardBorder),
      ),
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          onTap: onTap,
          child: Padding(padding: padding ?? EdgeInsets.zero, child: child),
        ),
      ),
    );
  }
}

class CatStateView extends StatelessWidget {
  const CatStateView({
    super.key,
    required this.title,
    required this.icon,
    this.description,
    this.action,
    this.onAction,
  });

  final String title;
  final IconData icon;
  final String? description, action;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) {
    final tokens = AppThemeTokens.of(context);
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            CircleAvatar(
              radius: 26,
              foregroundColor: tokens.primary,
              backgroundColor: tokens.primaryContainer,
              child: Icon(icon),
            ),
            const SizedBox(height: 16),
            Text(title,
                style: Theme.of(context).textTheme.titleMedium,
                textAlign: TextAlign.center),
            if (description != null) ...[
              const SizedBox(height: 8),
              Text(description!,
                  textAlign: TextAlign.center,
                  style: TextStyle(color: tokens.textSecondary)),
            ],
            if (action != null) ...[
              const SizedBox(height: 12),
              OutlinedButton(onPressed: onAction, child: Text(action!)),
            ],
          ],
        ),
      ),
    );
  }
}

class CatPhoto extends StatelessWidget {
  const CatPhoto({
    super.key,
    this.url,
    this.bytes,
    this.fit = BoxFit.cover,
    this.label = '猫咪照片',
    this.radius = 16,
    this.onTap,
  });

  final String? url;
  final Uint8List? bytes;
  final BoxFit fit;
  final String label;
  final double radius;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final tokens = AppThemeTokens.of(context);
    Widget fallback(BuildContext context) => Center(
          child: Icon(
            url == null && bytes == null
                ? Icons.pets_rounded
                : Icons.broken_image_outlined,
            color: tokens.textSecondary,
            semanticLabel: url == null && bytes == null ? '没有参考照片' : '照片加载失败',
          ),
        );
    final image = switch ((url, bytes)) {
      (_, final data?) => Image.memory(data,
          fit: fit,
          semanticLabel: label,
          errorBuilder: (context, error, stack) => fallback(context)),
      (final source?, _) => Image.network(source,
          fit: fit,
          semanticLabel: label,
          errorBuilder: (context, error, stack) => fallback(context)),
      _ => fallback(context),
    };
    return ClipRRect(
      borderRadius: BorderRadius.circular(radius),
      child: ColoredBox(
        color: tokens.surfaceMuted,
        child: InkWell(
          onTap: onTap,
          child: SizedBox.expand(child: image),
        ),
      ),
    );
  }
}

Future<void> viewCatPhoto(
  BuildContext context, {
  String? url,
  Uint8List? bytes,
  CatAccount? account,
}) =>
    showAppDialog<void>(
      context: context,
      builder: (context) {
        Widget content() => Dialog.fullscreen(
              backgroundColor: Colors.black,
              child: SafeArea(
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    InteractiveViewer(
                      maxScale: 5,
                      child: CatPhoto(
                          url: url,
                          bytes: bytes,
                          fit: BoxFit.contain,
                          radius: 0),
                    ),
                    Positioned(
                      top: 8,
                      right: 8,
                      child: IconButton.filled(
                        tooltip: '关闭照片',
                        icon: const Icon(Icons.close_rounded),
                        onPressed: () => Navigator.pop(context),
                      ),
                    ),
                  ],
                ),
              ),
            );
        if (account == null) return content();
        return ListenableBuilder(
          listenable: account.auth,
          builder: (context, _) =>
              account.active ? content() : const SizedBox.shrink(),
        );
      },
    );
