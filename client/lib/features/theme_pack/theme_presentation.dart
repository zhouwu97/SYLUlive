import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../providers/theme_provider.dart';
import '../../theme/app_palette.dart';
import '../../theme/app_theme_style.dart';
import '../../theme/app_theme_tokens.dart';
import '../../utils/responsive_util.dart';
import '../../widgets/app_card.dart';
import 'theme_appearance.dart';
import 'theme_hero_layer.dart';
import 'theme_manifest.dart';
import 'theme_motion.dart';
import 'themed_wallpaper_layer.dart';

typedef ThemeAssetProviderResolver = ImageProvider? Function(String path);

/// 为主题导入预览、设置编辑与主题工坊提供候选外观覆盖，正式页面不挂载时直接读取 ThemeProvider。
class ThemePresentationOverride extends InheritedWidget {
  const ThemePresentationOverride({
    super.key,
    required this.appearance,
    this.brightnessOverride,
    this.assetResolver,
    this.heroSlot,
    required super.child,
  });

  final ThemeAppearance appearance;
  final Brightness? brightnessOverride;
  final ThemeAssetProviderResolver? assetResolver;
  final String? heroSlot;

  static ThemePresentationOverride? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<ThemePresentationOverride>();

  @override
  bool updateShouldNotify(ThemePresentationOverride oldWidget) =>
      oldWidget.appearance.data != appearance.data ||
      oldWidget.brightnessOverride != brightnessOverride ||
      oldWidget.heroSlot != heroSlot ||
      oldWidget.assetResolver != assetResolver;
}

class ThemeHeaderLayoutSpec {
  const ThemeHeaderLayoutSpec({
    this.preset = 'standard',
    this.alignment = 'start',
    this.imageHeight = 150.0,
  });

  final String preset;
  final String alignment;
  final double imageHeight;

  factory ThemeHeaderLayoutSpec.fromMap(Map<String, dynamic>? raw, {bool decorated = false}) {
    final preset = raw?['preset'] as String?;
    final alignment = raw?['alignment'] as String?;
    final height = (raw?['imageHeight'] as num?)?.toDouble() ?? 150.0;
    final effectivePreset = switch (preset) {
      _ when decorated => 'immersive',
      'compact' => 'compact',
      _ => 'standard',
    };
    return ThemeHeaderLayoutSpec(
      preset: effectivePreset,
      alignment: const {'start', 'center', 'end'}.contains(alignment)
          ? alignment!
          : 'start',
      imageHeight: height.isFinite ? height.clamp(96.0, 280.0) : 150.0,
    );
  }

  CrossAxisAlignment get crossAxisAlignment => switch (alignment) {
        'center' => CrossAxisAlignment.center,
        'end' => CrossAxisAlignment.end,
        _ => CrossAxisAlignment.start,
      };

  MainAxisAlignment get mainAxisAlignment => switch (alignment) {
        'center' => MainAxisAlignment.center,
        'end' => MainAxisAlignment.end,
        _ => MainAxisAlignment.start,
      };

  Alignment get boxAlignment => switch (alignment) {
        'center' => Alignment.center,
        'end' => Alignment.centerRight,
        _ => Alignment.centerLeft,
      };

  TextAlign get textAlign => switch (alignment) {
        'center' => TextAlign.center,
        'end' => TextAlign.right,
        _ => TextAlign.left,
      };

  Map<String, dynamic> toJson() => {
        'preset': preset,
        'alignment': alignment,
        'imageHeight': imageHeight,
      };
}

class ThemeCardStyleSpec {
  const ThemeCardStyleSpec._();

  static AppCardStyle? resolve(BuildContext context) {
    final style = AppCardStyle.of(context);
    return style.hasOverrides ? style : null;
  }
}

/// 解析当前上下文在指定页头槽位（home / campus / me）的布局与装饰配置。
class ThemeHeaderResolved {
  const ThemeHeaderResolved({
    required this.hasCustomLayout,
    required this.layout,
    required this.background,
    required this.stickers,
    required this.assetResolver,
  });

  final bool hasCustomLayout;
  final ThemeHeaderLayoutSpec layout;
  final Map<String, dynamic>? background;
  final List<Map<String, dynamic>> stickers;
  final ThemeAssetProviderResolver assetResolver;

  bool get hasDecoration => background != null || stickers.isNotEmpty;

  /// 用户给没有图的页头手动选了标准或紧凑模板，此时改用信息卡。
  /// 有图时始终保持默认排版，图只画在后面。
  bool get usesInfoCard => !hasDecoration && hasCustomLayout;

  static ThemeHeaderResolved of(BuildContext context, String slot) {
    final override = ThemePresentationOverride.maybeOf(context);
    final brightness =
        override?.brightnessOverride ?? Theme.of(context).brightness;
    final mode = brightness == Brightness.dark ? 'dark' : 'light';
    final appearance = override?.appearance ??
        context.watch<ThemeProvider?>()?.appearance ??
        const ThemeAppearance.empty();

    final layoutMap = appearance.group(ThemeGroup.layout)?['value'] as Map?;
    final rawHeader = layoutMap?[slot] as Map<String, dynamic>?;

    final decoGroup = appearance.group(ThemeGroup.decoration);
    final modeDeco = decoGroup?[mode] as Map?;
    final rawDeco = modeDeco?[slot] as Map?;
    final rawBg = rawDeco?['background'] as Map?;
    final rawStickers = (rawDeco?['stickers'] as List?) ?? const [];
    final stickers = <Map<String, dynamic>>[
      for (final item in rawStickers.take(5))
        if (item is Map) Map<String, dynamic>.from(item),
    ];

    ImageProvider? defaultResolver(String rawPath) {
      if (rawPath.isEmpty) return null;
      return FileImage(File(rawPath));
    }

    return ThemeHeaderResolved(
      hasCustomLayout: rawHeader != null && rawHeader['preset'] != 'immersive',
      layout: ThemeHeaderLayoutSpec.fromMap(rawHeader, decorated: hasHeaderDecoration(rawDeco)),
      background: rawBg == null ? null : Map<String, dynamic>.from(rawBg),
      stickers: stickers,
      assetResolver: override?.assetResolver ?? defaultResolver,
    );
  }
}

/// 页头独立装饰区：无背景且无贴纸时不占位；正式页面严格包裹 IgnorePointer + ExcludeSemantics。
class ThemeHeaderDecorationArea extends StatelessWidget {
  const ThemeHeaderDecorationArea({
    super.key,
    required this.slot,
    required this.layout,
    required this.background,
    required this.stickers,
    required this.assetResolver,
    this.interactive = false,
    this.selectedStickerIndex,
    this.onStickerSelected,
    this.onStickerDragChanged,
    this.transparent = false,
    this.boxHeight,
  });

  final String slot;
  final ThemeHeaderLayoutSpec layout;
  final Map<String, dynamic>? background;
  final List<Map<String, dynamic>> stickers;
  final ThemeAssetProviderResolver assetResolver;
  final bool interactive;

  /// 沉浸 hero 叠贴纸时使用：不画占位底色、不裁圆角。
  final bool transparent;

  /// 覆盖装饰区高度；沉浸 hero 按 hero 实际高度换算贴纸坐标。
  final double? boxHeight;
  final int? selectedStickerIndex;
  final ValueChanged<int>? onStickerSelected;
  final void Function(int index, double x, double y)? onStickerDragChanged;

  @override
  Widget build(BuildContext context) {
    if (background == null && stickers.isEmpty) {
      return const SizedBox.shrink();
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        final boxWidth = constraints.maxWidth.isFinite
            ? constraints.maxWidth
            : MediaQuery.sizeOf(context).width;
        final tablet = ResponsiveUtil.useSideNavigation(context) && !transparent;
        final boxHeight = this.boxHeight ??
            (tablet
                ? (boxWidth * 2 / 3).clamp(160.0, 300.0)
                : layout.imageHeight.clamp(96.0, 280.0));
        final dpr = MediaQuery.devicePixelRatioOf(context);
        final radius = transparent
            ? BorderRadius.zero
            : BorderRadius.circular(AppShape.of(context).lg);

        final bgImagePath = background?['image'] as String?;
        final bgSettings = background == null
            ? null
            : <String, dynamic>{
                ...background!,
                'portrait': bgImagePath ?? '',
                if (tablet) 'fit': 'contain',
              };

        if (tablet && bgSettings != null && bgImagePath != null) {
          Widget art = ConstrainedBox(
            constraints: BoxConstraints(maxWidth: boxWidth, maxHeight: 300),
            child: ClipRRect(
              key: ValueKey('theme-header-decoration-$slot'),
              borderRadius: radius,
              child: Stack(children: [
                ThemedWallpaperLayer(
                  settings: bgSettings,
                  imageProvider: assetResolver(bgImagePath),
                  intrinsicSize: true,
                ),
                if (stickers.isNotEmpty)
                  Positioned.fill(child: LayoutBuilder(
                    builder: (context, bounds) => Stack(children: [
                      for (var i = 0; i < math.min(5, stickers.length); i++)
                        _buildSticker(
                          context: context,
                          index: i,
                          sticker: stickers[i],
                          boxWidth: bounds.maxWidth,
                          boxHeight: bounds.maxHeight,
                          dpr: dpr,
                        ),
                    ]),
                  )),
              ]),
            ),
          );
          if (!interactive) {
            art = ExcludeSemantics(child: IgnorePointer(child: art));
          }
          return Align(alignment: layout.boxAlignment, child: art);
        }

        Widget box = SizedBox(
          key: ValueKey('theme-header-decoration-$slot'),
          width: boxWidth,
          height: boxHeight,
          child: ClipRRect(
            borderRadius: radius,
            child: Stack(
              clipBehavior: Clip.hardEdge,
              children: [
                if (!transparent)
                  Positioned.fill(
                    child: ColoredBox(
                      color: AppThemeTokens.of(context).surfaceMuted,
                    ),
                  ),
                if (bgSettings != null && bgImagePath != null)
                  Positioned.fill(
                    child: ThemedWallpaperLayer(
                      settings: bgSettings,
                      imageProvider: assetResolver(bgImagePath),
                    ),
                  ),
                for (var i = 0; i < math.min(5, stickers.length); i++)
                  _buildSticker(
                    context: context,
                    index: i,
                    sticker: stickers[i],
                    boxWidth: boxWidth,
                    boxHeight: boxHeight,
                    dpr: dpr,
                  ),
              ],
            ),
          ),
        );

        if (!interactive) {
          box = ExcludeSemantics(
            child: IgnorePointer(
              child: box,
            ),
          );
        }

        return Align(
          alignment: layout.boxAlignment,
          child: box,
        );
      },
    );
  }

  Widget _buildSticker({
    required BuildContext context,
    required int index,
    required Map<String, dynamic> sticker,
    required double boxWidth,
    required double boxHeight,
    required double dpr,
  }) {
    final imagePath = sticker['image'] as String? ?? '';
    final rawProvider = assetResolver(imagePath);
    if (rawProvider == null) return const SizedBox.shrink();

    final x = ((sticker['x'] as num?)?.toDouble() ?? 0.5).clamp(0.0, 1.0);
    final y = ((sticker['y'] as num?)?.toDouble() ?? 0.5).clamp(0.0, 1.0);
    final widthRatio =
        ((sticker['width'] as num?)?.toDouble() ?? 0.2).clamp(0.08, 0.40);
    final rotationDeg =
        ((sticker['rotation'] as num?)?.toDouble() ?? 0.0).clamp(-180.0, 180.0);

    final stickerWidth = math.min(boxWidth, math.max(12.0, boxWidth * widthRatio));
    final decodeWidth = (stickerWidth * dpr).round().clamp(32, 1024);
    final provider = ResizeImage(
      rawProvider,
      width: decodeWidth,
      policy: ResizeImagePolicy.fit,
    );

    Widget visual = Transform.rotate(
      angle: rotationDeg * math.pi / 180.0,
      alignment: Alignment.center,
      child: Image(
        image: provider,
        width: stickerWidth,
        fit: BoxFit.contain,
        filterQuality: FilterQuality.medium,
        errorBuilder: (_, __, ___) => const SizedBox.shrink(),
      ),
    );

    // 贴纸定位始终在静止基准上进行，手势不追随动画坐标。
    final motion = sticker['motion'] as Map?;
    if (motion != null && !interactive) {
      visual = ThemeStickerMotion(motion: motion, child: visual);
    }
    if (interactive) {
      final isSelected = selectedStickerIndex == index;
      visual = GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => onStickerSelected?.call(index),
        onPanUpdate: (details) {
          if (onStickerDragChanged == null) return;
          final nextX = (x + details.delta.dx / boxWidth).clamp(0.0, 1.0);
          final nextY = (y + details.delta.dy / boxHeight).clamp(0.0, 1.0);
          onStickerDragChanged!(index, nextX, nextY);
        },
        child: DecoratedBox(
          decoration: isSelected
              ? BoxDecoration(
                  border: Border.all(
                    color: AppThemeTokens.of(context).primary,
                    width: 1.5,
                  ),
                  borderRadius: BorderRadius.circular(6),
                )
              : const BoxDecoration(),
          child: visual,
        ),
      );
    }

    return Positioned(
      key: ValueKey('theme-sticker-$slot-$index'),
      left: x * boxWidth,
      top: y * boxHeight,
      width: stickerWidth,
      child: FractionalTranslation(
        translation: const Offset(-0.5, -0.5),
        child: visual,
      ),
    );
  }
}

/// 组装页头。默认排版与是否套主题无关：有页头图时只在信息下方登记锚点，
/// 图由背景层的 ThemeHeroLayer 画在后面，不占用高度。
class ThemeHeaderFrame extends StatelessWidget {
  const ThemeHeaderFrame({
    super.key,
    required this.slot,
    required this.defaultBuilder,
    required this.standardInfoBuilder,
    required this.compactInfoBuilder,
    this.ornamentSlot,
  });

  final String slot;
  final WidgetBuilder defaultBuilder;
  final Widget Function(BuildContext context, ThemeHeaderLayoutSpec layout)
      standardInfoBuilder;
  final Widget Function(BuildContext context, ThemeHeaderLayoutSpec layout)
      compactInfoBuilder;

  /// 信息卡上挂的主题角饰位置（见 [ThemeOrnamented]）；有页头图时不挂，免得压住按钮。
  final String? ornamentSlot;

  Widget _ornament(Widget card) => ornamentSlot == null
      ? card
      : ThemeOrnamented(slot: ornamentSlot!, child: card);

  @override
  Widget build(BuildContext context) {
    final resolved = ThemeHeaderResolved.of(context, slot);
    if (resolved.hasDecoration) {
      return Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          defaultBuilder(context),
          if (immersiveEnabled(context)) ThemeHeroAnchor(slot: slot),
        ],
      );
    }
    if (!resolved.usesInfoCard) return _ornament(defaultBuilder(context));
    final layout = resolved.layout;
    return _ornament(layout.preset == 'compact'
        ? compactInfoBuilder(context, layout)
        : standardInfoBuilder(context, layout));
  }

  /// 主壳使用背景层 hero，平板须位于承载 hero 的内容栏内。
  static bool immersiveEnabled(BuildContext context, {bool inHeroPane = false}) =>
      (!ResponsiveUtil.useSideNavigation(context) ||
          inHeroPane ||
          context.findAncestorWidgetOfExactType<ThemeHeroPane>() != null) &&
      ThemePresentationOverride.maybeOf(context) == null &&
      ModalRoute.isFirstOf(context) != false;
}

/// 首页（home）信息流顶部的信息卡：只在没有页头图、又手动选了页头模板时出现。
class HomeThemedHeaderBanner extends StatelessWidget {
  const HomeThemedHeaderBanner({super.key, required this.feedModeLabel});

  final String feedModeLabel;

  @override
  Widget build(BuildContext context) {
    final resolved = ThemeHeaderResolved.of(context, 'home');
    if (!resolved.usesInfoCard) return const SizedBox.shrink();

    final tokens = AppThemeTokens.of(context);
    final shape = AppShape.of(context);

    Widget buildInfoCard(ThemeHeaderLayoutSpec layout, {required bool compact}) {
      return AppCardSurface(
        blur: 0,
        surfaceOpacity: 1,
        themeArt: false,
        key: const ValueKey('home-themed-header-info'),
        padding: EdgeInsets.symmetric(
          horizontal: 14,
          vertical: compact ? 8 : 12,
        ),
        decoration: BoxDecoration(
          // 页头信息区使用不透明 card 底面，保证文字可读性不受装饰图片影响。
          color: tokens.card,
          borderRadius: BorderRadius.circular(shape.lg),
          border: Border.all(color: tokens.cardBorder),
        ),
        child: compact
            ? Align(
                alignment: layout.boxAlignment,
                child: Wrap(
                  spacing: 8,
                  runSpacing: 4,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  alignment: switch (layout.alignment) {
                    'center' => WrapAlignment.center,
                    'end' => WrapAlignment.end,
                    _ => WrapAlignment.start,
                  },
                  children: [
                    Text(
                      '沈理社区',
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w700,
                        color: tokens.textPrimary,
                      ),
                    ),
                    Text(
                      '当前浏览 · $feedModeLabel',
                      style: TextStyle(
                        fontSize: 12,
                        color: tokens.textSecondary,
                      ),
                    ),
                  ],
                ),
              )
            : Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: layout.crossAxisAlignment,
                children: [
                  Text(
                    '沈理社区',
                    textAlign: layout.textAlign,
                    style: TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.w700,
                      color: tokens.textPrimary,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    '校园动态 · $feedModeLabel',
                    textAlign: layout.textAlign,
                    style: TextStyle(
                      fontSize: 12.5,
                      color: tokens.textSecondary,
                    ),
                  ),
                ],
              ),
      );
    }

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 6),
      child: ThemeHeaderFrame(
        slot: 'home',
        defaultBuilder: (_) => const SizedBox.shrink(),
        standardInfoBuilder: (_, layout) => buildInfoCard(layout, compact: false),
        compactInfoBuilder: (_, layout) => buildInfoCard(layout, compact: true),
      ),
    );
  }
}
