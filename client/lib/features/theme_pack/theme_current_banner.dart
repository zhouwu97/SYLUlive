import 'dart:io';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../providers/theme_provider.dart';
import '../../theme/app_theme_tokens.dart';
import '../../widgets/global_background_wrapper.dart';
import 'theme_presentation.dart';
import 'theme_motion.dart';
import 'theme_workshop_samples.dart';
import 'package:shenliyuan/theme/app_icons.dart';

/// 设置和仓库以同一份生效外观展示预览。纯色主题用首页样例，避免出现空白手机框。
class ThemeCurrentBanner extends StatelessWidget {
  const ThemeCurrentBanner(
      {super.key,
      this.onEdit,
      this.library = false,
      this.onDetails,
      this.subtitle});
  final VoidCallback? onEdit;
  final bool library;
  final VoidCallback? onDetails;
  final String? subtitle;

  @override
  Widget build(BuildContext context) {
    final provider = context.watch<ThemeProvider>();
    final t = AppThemeTokens.of(context);
    final appearance = provider.appearance;
    final header = ThemeHeaderResolved.of(context, 'home');
    final wallpaper = provider.themeWallpaperFor(slotOverride: 'home');
    final hasImage = header.hasDecoration ||
        wallpaper != null ||
        provider.shouldShowCustomBackground;
    final base = Color.alphaBlend(t.primary.withValues(alpha: .11), t.card);
    final name = provider.trial?.manifest.name ??
        appearance.singleThemeName ??
        (appearance.activeGroupSources.isNotEmpty
            ? '混搭外观'
            : provider.isCleanBackgroundMode
                ? '默认主题（经典）'
                : '自定义背景');
    final scale = MediaQuery.textScalerOf(context).scale(14) / 14;
    final height = (library ? 151.0 : 161.0) + (scale - 1).clamp(0, 2) * 94;
    Widget sample({bool live = false}) => IgnorePointer(
            child: ExcludeSemantics(
          child: FittedBox(
            fit: BoxFit.contain,
            child: live
                ? SizedBox(
                    width: 360,
                    height: 780,
                    child: ThemeWorkshopSampleStage(
                      appearance: appearance,
                      brightness: Theme.of(context).brightness,
                      page: WorkshopSamplePage.home,
                      sampleState: WorkshopSampleState.normal,
                      assetResolver: (file) => FileImage(File(file)),
                    ))
                : ThemeWorkshopExportStage(
                    appearance: appearance,
                    brightness: Theme.of(context).brightness,
                    assetResolver: (file) => FileImage(File(file)),
                  ),
          ),
        ));
    void expand() {
      Navigator.of(context).push(MaterialPageRoute<void>(
        builder: (ctx) => Scaffold(
          appBar: AppBar(title: const Text('实时预览'), centerTitle: true),
          body: SafeArea(
              child: Column(children: [
            Expanded(child: Center(child: ClipRect(child: sample(live: true)))),
            Padding(
                padding: const EdgeInsets.all(16),
                child: Text(provider.currentAppearanceSummary,
                    maxLines: 4, overflow: TextOverflow.ellipsis)),
          ])),
        ),
      ));
    }

    final details = onDetails ?? expand;
    return AnimatedContainer(
      key: const ValueKey('theme-current-banner'),
      duration: MediaQuery.disableAnimationsOf(context)
          ? Duration.zero
          : const Duration(milliseconds: 200),
      height: height,
      clipBehavior: Clip.antiAlias,
      decoration:
          BoxDecoration(borderRadius: BorderRadius.circular(22), color: base),
      child: Stack(fit: StackFit.expand, children: [
        if (header.background == null && hasImage)
          const CustomBackgroundLayer(wallpaperSlot: 'home'),
        if (header.background != null || header.stickers.isNotEmpty)
          ThemeHeaderDecorationArea(
              slot: 'home',
              layout: header.layout,
              background: header.background,
              stickers: header.stickers,
              assetResolver: header.assetResolver,
              boxHeight: height,
              transparent: true)
        else if (!hasImage) ...[
          Positioned(
              right: -45,
              top: -15,
              child: CircleAvatar(
                  radius: 112,
                  backgroundColor: t.primary.withValues(alpha: .08))),
          Positioned(
            right: 31,
            top: 17,
            width: 120,
            height: 260,
            child: Transform.rotate(
                angle: .095,
                child: Container(
                  clipBehavior: Clip.antiAlias,
                  decoration: BoxDecoration(
                      color: t.card,
                      border: Border.all(color: t.card, width: 3),
                      borderRadius: BorderRadius.circular(17),
                      boxShadow: [
                        BoxShadow(
                            color: t.textPrimary.withValues(alpha: .12),
                            blurRadius: 12,
                            offset: const Offset(0, 5))
                      ]),
                  child: sample(),
                )),
          ),
        ],
        if (header.background != null)
          ThemeAmbientLayer(effect: provider.themeAmbient, page: 'home'),
        DecoratedBox(
            decoration: BoxDecoration(
                gradient: LinearGradient(
          colors: [
            base,
            base.withValues(alpha: .94),
            base.withValues(alpha: 0)
          ],
          stops: [0, .36, hasImage ? .78 : .64],
        ))),
        Material(
            type: MaterialType.transparency,
            child: InkWell(
              onTap: details,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(20, 13, 12, 10),
                child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(children: [
                        if (library) ...[
                          Icon(AppIcons.check, color: t.primary, size: 17),
                          const SizedBox(width: 4)
                        ],
                        Expanded(
                            child: Text(
                                provider.isInTrial
                                    ? '试用中'
                                    : library
                                        ? '使用中'
                                        : '实时预览',
                                style: TextStyle(
                                    color: t.onPrimaryContainer,
                                    fontSize: 13,
                                    fontWeight: FontWeight.w600))),
                      ]),
                      const Spacer(),
                      FractionallySizedBox(
                          widthFactor: .66,
                          // 标题本来就大，放大字号时少放一点，名字才不会被截断。
                          child: MediaQuery.withClampedTextScaling(
                              maxScaleFactor: 1.3,
                              child: Text(name,
                                  style: TextStyle(
                                      fontSize: name.length > 6 ? 19 : 22,
                                      fontWeight: FontWeight.w600,
                                      color: t.textPrimary),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis))),
                      const SizedBox(height: 6),
                      if (library && subtitle != null)
                        Text(subtitle!,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style:
                                TextStyle(color: t.textPrimary, fontSize: 13))
                      else
                        Row(children: [
                          for (final color in [
                            t.primary,
                            Theme.of(context).colorScheme.secondary,
                            Theme.of(context).colorScheme.tertiary,
                            t.background
                          ])
                            Container(
                                width: 17,
                                height: 17,
                                margin: const EdgeInsets.only(right: 3),
                                decoration: BoxDecoration(
                                    shape: BoxShape.circle,
                                    color: color,
                                    border:
                                        Border.all(color: t.card, width: 1.3)))
                        ]),
                      const Spacer(),
                      if (onEdit != null)
                        FilledButton.tonalIcon(
                            style: FilledButton.styleFrom(
                                backgroundColor: t.card,
                                foregroundColor: t.primary,
                                minimumSize: const Size(108, 36),
                                padding:
                                    const EdgeInsets.symmetric(horizontal: 14)),
                            onPressed: onEdit,
                            icon: const Icon(AppIcons.edit, size: 16),
                            label: const Text('编辑主题'))
                      else
                        TextButton(
                            onPressed: details,
                            style:
                                TextButton.styleFrom(padding: EdgeInsets.zero),
                            child: const Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Text('查看详情'),
                                  Icon(AppIcons.right, size: 17)
                                ])),
                    ]),
              ),
            )),
        if (!library)
          Positioned(
              right: 8,
              top: 7,
              child: IconButton.filledTonal(
                onPressed: expand,
                tooltip: '实时预览',
                style: IconButton.styleFrom(
                    backgroundColor: t.card.withValues(alpha: .9),
                    foregroundColor: t.primary),
                icon: const Icon(AppIcons.expand, size: 21),
              )),
      ]),
    );
  }
}
