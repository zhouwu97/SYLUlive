import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../providers/theme_provider.dart';
import '../theme/app_palette.dart';
import '../theme/app_theme_style.dart';
import '../theme/app_theme_tokens.dart';
import '../theme/app_radius.dart';
import '../theme/app_spacing.dart';
import 'frosted_glass.dart';
import 'app_surface_transition.dart';
import 'liquid_glass/liquid_glass_scene.dart';

/// 标记子树属于功能组件或覆盖层（弹窗、弹层、菜单、输入栏、评论区等），
/// 不跟随「卡片不透明度」与毛玻璃设置，保持 100% 实色底面。
class AppSolidSurfaceScope extends InheritedWidget {
  const AppSolidSurfaceScope({super.key, required super.child});

  static bool isActive(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<AppSolidSurfaceScope>() !=
          null ||
      // 只订阅「是否不透明」；订阅整个路由会让每张卡片在页面返回时重建。
      ModalRoute.opaqueOf(context) == false;

  @override
  bool updateShouldNotify(covariant AppSolidSurfaceScope oldWidget) => false;
}

/// 卡片共用的最终底色，透明度只应用一次。
Color appGlassSurfaceColor(BuildContext context, Color? color, double opacity) {
  final base = AppThemeTokens.of(context).card;
  // 语义色的浅色底（如 warning.withValues(alpha: .08)）仍保持原来的色调，
  // 仅把最终卡片底面的透明度交给全局设置。
  return Color.alphaBlend(color ?? base, base).withValues(alpha: opacity);
}

/// 壁纸上的说明文字使用实色语义前景，简洁模式保留原配色。
Color appContentSecondaryColor(BuildContext context, Color fallback) =>
    !AppSolidSurfaceScope.isActive(context) &&
            context.watch<ThemeProvider?>()?.canCustomizeCardMaterial == true
        ? Theme.of(context).colorScheme.onSurfaceVariant
        : fallback;

/// 文字弹层独立于卡片不透明度，始终保持实色底面。
double appTextSheetSurfaceOpacity(BuildContext context) => 1.0;

Gradient _glassGradient(
    BuildContext context, Gradient gradient, double opacity) {
  // 先合成原本的淡色，再应用组件不透明度；直接 withOpacity 会把
  // 8% 的语义渐变变成 70%／100% 饱和色，深色及简洁模式尤为明显。
  final colors = gradient.colors
      .map((color) => appGlassSurfaceColor(context, color, opacity))
      .toList(growable: false);
  if (gradient is LinearGradient) {
    return LinearGradient(
      begin: gradient.begin,
      end: gradient.end,
      colors: colors,
      stops: gradient.stops,
      tileMode: gradient.tileMode,
      transform: gradient.transform,
    );
  }
  if (gradient is RadialGradient) {
    return RadialGradient(
      center: gradient.center,
      radius: gradient.radius,
      colors: colors,
      stops: gradient.stops,
      tileMode: gradient.tileMode,
      focal: gradient.focal,
      focalRadius: gradient.focalRadius,
      transform: gradient.transform,
    );
  }
  if (gradient is SweepGradient) {
    return SweepGradient(
      center: gradient.center,
      startAngle: gradient.startAngle,
      endAngle: gradient.endAngle,
      colors: colors,
      stops: gradient.stops,
      tileMode: gradient.tileMode,
      transform: gradient.transform,
    );
  }
  return gradient.scale(opacity);
}

/// 玻璃卡片边缘的一圈细亮边，让半透明的卡片从背景里浮出来。
BorderSide glassEdge(BuildContext context) => BorderSide(
      width: .8,
      color: Colors.white
          .withValues(alpha: AppThemeTokens.of(context).isDark ? .10 : .62),
    );

/// 自绘操作栏的装饰线与 AppCardDivider 使用同一材质策略，保留边宽占位。
Color appCardDividerColor(BuildContext context, Color color) =>
    !AppSolidSurfaceScope.isActive(context) &&
            context.watch<ThemeProvider?>()?.frostedGlass == true
        ? Colors.transparent
        : color;

/// 菜单／设置组内部的装饰分隔线，玻璃模式只保留原有行间距。
class AppCardDivider extends Divider {
  const AppCardDivider({
    super.key,
    super.height,
    super.thickness,
    super.indent,
    super.endIndent,
    super.color,
  });

  /// 卡片内部的分区线，两端统一留白；卡片外缘由底面自身分隔。
  const AppCardDivider.inset({super.key, super.height = 1})
      : super(indent: AppSpacing.lg, endIndent: AppSpacing.lg);

  @override
  Widget build(BuildContext context) {
    if (!AppSolidSurfaceScope.isActive(context) &&
        context.select<ThemeProvider?, bool>((theme) =>
            theme != null &&
            theme.frostedGlass &&
            theme.canCustomizeCardMaterial)) {
      return SizedBox(height: height ?? DividerTheme.of(context).space ?? 16);
    }
    return super.build(context);
  }
}

/// 为正文、说明和状态内容提供底面，已有卡片内不重复绘制。
/// 页面和分组标题保持透明；文字是否需要承托按用途判断，不按长短判断。
class AppContentSurface extends StatelessWidget {
  const AppContentSurface({super.key, required this.child})
      : _reading = false,
        _cardRadius = null;

  /// 独立说明使用圆角底面，利用已有周边留白绘制，不改变文字布局。
  const AppContentSurface.reading({super.key, required this.child})
      : _reading = true,
        _cardRadius = null;

  /// 独立内容与状态卡使用统一圆角，保留原有子树和布局留白。
  const AppContentSurface.card({super.key, required this.child})
      : _reading = false,
        _cardRadius = AppRadius.lg;

  final Widget child;
  final bool _reading;
  final double? _cardRadius;

  @override
  Widget build(BuildContext context) {
    final appearance = context.watch<ThemeProvider?>();
    final solid = AppSolidSurfaceScope.isActive(context);
    final insideSurface =
        context.findAncestorWidgetOfExactType<AppContentSurface>() != null ||
            context.findAncestorWidgetOfExactType<AppCardSurface>() != null ||
            context.findAncestorWidgetOfExactType<AppCardMaterial>() != null ||
            context.findAncestorWidgetOfExactType<AppCard>() != null;
    final paint = !solid &&
        appearance?.canCustomizeCardMaterial == true &&
        !insideSurface;
    final color = AppThemeTokens.of(context).card;
    if (_reading) {
      // 背景与前景分开绘制：圆角不会裁切首尾文字，开关也不改变内容宽度。
      return Stack(
        fit: StackFit.passthrough,
        clipBehavior: Clip.none,
        children: [
          Positioned.fill(
            left: -AppSpacing.sm,
            right: -AppSpacing.sm,
            top: -AppSpacing.xs,
            bottom: -AppSpacing.xs,
            child: IgnorePointer(
              child: AppCardSurface(
                blur: paint ? 10 : 0,
                surfaceOpacity: paint ? null : 0,
                applyCardStyle: false,
                decoration: BoxDecoration(
                  color: color,
                  borderRadius: BorderRadius.circular(AppRadius.md),
                ),
                child: const SizedBox.expand(),
              ),
            ),
          ),
          child,
        ],
      );
    }
    // 固定子树；简洁模式和已存在的卡片只关闭本层绘制，不重建内容。
    return AppCardSurface(
      blur: paint ? 10 : 0,
      surfaceOpacity: paint ? null : 0,
      color: _cardRadius == null ? color : null,
      decoration: _cardRadius == null
          ? null
          : BoxDecoration(
              color: color,
              borderRadius: BorderRadius.circular(_cardRadius!),
            ),
      child: child,
    );
  }
}

/// 首张可见卡片的阴影也会进入同组毛玻璃的背景采样。沿原轮廓挖空，
/// 保留外侧的偏移和模糊，避免滚到首位时底面变暗。
class _OuterCardShadow extends ShapeDecoration {
  const _OuterCardShadow({required super.shape, required super.shadows});

  @override
  BoxPainter createBoxPainter([VoidCallback? onChanged]) =>
      _OuterCardShadowPainter(this);
}

class _OuterCardShadowPainter extends BoxPainter {
  _OuterCardShadowPainter(this.decoration);
  final _OuterCardShadow decoration;

  @override
  void paint(Canvas canvas, Offset offset, ImageConfiguration configuration) {
    final rect = offset & configuration.size!;
    final outline = decoration.getClipPath(rect, configuration.textDirection!);
    canvas.save();
    canvas.clipPath(Path()
      ..fillType = PathFillType.evenOdd
      ..addRect(canvas.getLocalClipBounds())
      ..addPath(outline, Offset.zero));
    for (final shadow in decoration.shadows!) {
      canvas.drawPath(outline.shift(shadow.offset), shadow.toPaint());
    }
    canvas.restore();
  }
}

/// 所有内容卡片共用的材质。模糊开关与底面不透明度分别控制。
///
/// 卡片只模糊背后的内容；文字、图标、封面和点击区域仍按原样绘制。
/// 默认外观靠底色区分卡片，不画灰色细描边；选中、警示这类带颜色的描边保留。
BoxBorder? _withoutHairline(BoxBorder? border) =>
    // copyWith 忽略 null，用空边框覆盖原描边。
    border is Border && border.isUniform && _isHairline(border.top)
        ? const Border()
        : border;

bool _isHairline(BorderSide side) {
  final color = side.color;
  final channels = [color.r, color.g, color.b]..sort();
  return side.width <= 1 && channels.last - channels.first < .06;
}

class AppCardSurface extends Container {
  /// Records only the material and artwork; controls remain outside the source.
  final LiquidGlassSceneSource? glassSource;
  final double blur;

  /// 课表等已有独立透明度设置的表面保留自己的设置。
  final double? surfaceOpacity;

  /// 显式指定是否套用主题 cardStyle；为 null 时仅对内容卡片自动生效。
  final bool? applyCardStyle;

  /// 是否画主题卡片淡底图；输入栏等工具条传 false。
  final bool themeArt;

  /// 是否跟随全局「卡片不透明度」与毛玻璃设置；
  /// 功能组件、评论底板与覆盖层传 false，固定为 100% 实色并隔离其子树。
  final bool followCardOpacity;
  AppCardSurface({
    super.key,
    super.alignment,
    super.padding,
    super.color,
    super.decoration,
    super.foregroundDecoration,
    super.width,
    super.height,
    super.constraints,
    super.margin,
    super.transform,
    super.transformAlignment,
    super.child,
    super.clipBehavior,
    this.blur = 10,
    this.surfaceOpacity,
    this.applyCardStyle,
    this.themeArt = true,
    this.followCardOpacity = true,
    this.glassSource,
  });

  bool _shouldApplyCardStyle(BuildContext context, BoxDecoration? box) {
    if (applyCardStyle != null) return applyCardStyle!;
    if (surfaceOpacity == 0) return false;
    if (box?.shape == BoxShape.circle) return false;
    final br = box?.borderRadius;
    if (br is BorderRadius) {
      final r = br.topLeft.x;
      if (br.topRight.x != r || br.bottomLeft.x != r || br.bottomRight.x != r) {
        return false;
      }
      if (r >= 99) return false;
    }
    if (context.findAncestorWidgetOfExactType<Dialog>() != null) {
      return false;
    }
    return true;
  }

  /// 主题淡底图只画在内容卡片上：圆形、胶囊、透明底和弹窗里的面板不画。
  bool _shouldPaintArt(BuildContext context, BoxDecoration? box) {
    if (!themeArt || applyCardStyle == false || surfaceOpacity == 0) {
      return false;
    }
    if (box?.shape == BoxShape.circle) return false;
    final br = box?.borderRadius;
    if (br is BorderRadius && br.topLeft.x >= 99) return false;
    return context.findAncestorWidgetOfExactType<Dialog>() == null;
  }

  /// 内容在上、主题淡底图在下；passthrough 保持原 Container 拿到的约束不变。
  Widget _withArt(BuildContext context, BoxDecoration? box, Widget content) {
    final art = AppThemeStyle.of(context).cardArt;
    if (art == null || !_shouldPaintArt(context, box)) return content;
    return Stack(
      fit: StackFit.passthrough,
      children: [
        Positioned.fill(child: ThemeCardArt(spec: art)),
        content,
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final settings = context.watch<ThemeProvider?>();
    final inheritedSolid = AppSolidSurfaceScope.isActive(context);
    final solid = !followCardOpacity || inheritedSolid;
    final glass = !solid && settings?.frostedGlass == true && blur > 0;
    final progress = glass ? AppSurfaceTransition.progressOf(context) : 1.0;
    final custom = !solid && settings?.canCustomizeCardMaterial == true;
    final box =
        decoration is BoxDecoration ? decoration! as BoxDecoration : null;
    final extCardStyle = AppCardStyle.of(context);
    // 评论底面和成绩面板需要实色隔离，显式开启时仍使用主题描边与插画。
    final cardStyle = (!solid || applyCardStyle == true) &&
            _shouldApplyCardStyle(context, box) &&
            extCardStyle.hasOverrides
        ? extCardStyle
        : null;
    final tokens = AppThemeTokens.of(context);
    final resolvedBorder = cardStyle?.resolveBoxBorder(tokens.cardBorder);
    final baseSurface = color ?? box?.color ?? tokens.card;
    // 主题卡片填充为 tint 时，只给默认卡片底色混入 primaryContainer，显式指定底色的卡片保持原样。
    final surface = cardStyle?.tinted == true && baseSurface == tokens.card
        ? Color.lerp(tokens.card, tokens.primaryContainer, 0.32)!
        : baseSurface;
    final alpha = solid
        ? (surfaceOpacity ?? 1.0)
        : (surfaceOpacity ?? settings?.effectiveComponentOpacity ?? 1.0) *
            progress;
    final outerShadows = cardStyle?.resolveBoxShadows(tokens.isDark);
    final scopedChild = child != null && !followCardOpacity && !inheritedSolid
        ? AppSolidSurfaceScope(child: child!)
        : child;
    final radius = box?.borderRadius ?? BorderRadius.zero;
    final plain = box == null
        ? BoxDecoration(color: surface)
        : box.gradient == null
            ? box.copyWith(color: surface)
            : box;
    final shape = box?.shape == BoxShape.circle
        ? const CircleBorder()
        : RoundedRectangleBorder(borderRadius: radius);
    final material = glass
        ? BoxDecoration(
            color: box?.gradient == null
                ? appGlassSurfaceColor(context, surface, alpha)
                : null,
            gradient: box?.gradient == null
                ? null
                : _glassGradient(context, box!.gradient!, alpha),
            image: box?.image,
            borderRadius: box?.shape == BoxShape.circle ? null : radius,
            shape: box?.shape ?? BoxShape.rectangle,
            border: cardStyle?.borderWidth != null
                ? (cardStyle!.borderWidth! > 0 ? resolvedBorder : null)
                : box?.shape == BoxShape.circle || radius != BorderRadius.zero
                    ? Border.fromBorderSide(glassEdge(context))
                    : null,
          )
        : plain.copyWith(
            color: plain.gradient != null
                ? plain.color
                : custom && plain.color?.a != 0
                    ? appGlassSurfaceColor(context, plain.color, alpha)
                    : alpha == 1
                        ? plain.color
                        : plain.color
                            ?.withValues(alpha: plain.color!.a * alpha),
            gradient: plain.gradient == null
                ? null
                : custom
                    ? _glassGradient(context, plain.gradient!, alpha)
                    : alpha == 1
                        ? plain.gradient
                        : plain.gradient?.scale(alpha),
            border: resolvedBorder ??
                (settings?.canCustomizeCardMaterial == true
                    ? plain.border
                    : _withoutHairline(plain.border)),
            boxShadow:
                outerShadows != null ? const <BoxShadow>[] : plain.boxShadow,
          );
    return Container(
      margin: margin,
      constraints: constraints,
      transform: transform,
      transformAlignment: transformAlignment,
      decoration: outerShadows == null || outerShadows.isEmpty
          ? null
          : alpha < 1
              ? _OuterCardShadow(shape: shape, shadows: outerShadows)
              : BoxDecoration(
                  borderRadius: box?.shape == BoxShape.circle ? null : radius,
                  shape: box?.shape ?? BoxShape.rectangle,
                  boxShadow: outerShadows,
                ),
      child: ClipPath(
        clipper: ShapeBorderClipper(shape: shape),
        child: FrostedGlass(
          enabled: glass,
          sigma: blur * progress,
          // 材质只替换绘制，保留原 Container 的边框占位和显式内容间距。
          child: glassSource == null
              ? DecoratedBox(
                  decoration: material,
                  child: solid && applyCardStyle != true
                      ? Container(
                          alignment: alignment,
                          padding: decoration?.padding == null
                              ? padding
                              : decoration!.padding
                                  .add(padding ?? EdgeInsets.zero),
                          foregroundDecoration: foregroundDecoration,
                          child: scopedChild,
                        )
                      : _withArt(
                          context,
                          box,
                          Container(
                            alignment: alignment,
                            padding: decoration?.padding == null
                                ? padding
                                : decoration!.padding
                                    .add(padding ?? EdgeInsets.zero),
                            foregroundDecoration: foregroundDecoration,
                            child: AppSurfaceTransition.foreground(
                              context,
                              progress: progress,
                              child: scopedChild,
                            ),
                          ),
                        ),
                )
              : Stack(
                  fit: StackFit.passthrough,
                  children: [
                    Positioned.fill(
                        child: LiquidGlassBackground(
                      source: glassSource,
                      child: DecoratedBox(
                          decoration: material,
                          child: solid
                              ? const SizedBox.expand()
                              : _withArt(
                                  context, box, const SizedBox.expand())),
                    )),
                    Container(
                      alignment: alignment,
                      padding: decoration?.padding == null
                          ? padding
                          : decoration!.padding.add(padding ?? EdgeInsets.zero),
                      foregroundDecoration: foregroundDecoration,
                      child: AppSurfaceTransition.foreground(context,
                          progress: progress, child: scopedChild),
                    ),
                  ],
                ),
        ),
      ),
    );
  }
}

/// Material Card 的统一入口，保留原有语义、形状、边距和 Ink 响应。
class AppCard extends Card {
  /// 仅保留表示选中、警告等状态的边框，普通装饰描边统一隐藏。
  final bool preserveBorder;
  final bool? applyCardStyle;
  const AppCard({
    super.key,
    super.color,
    super.shadowColor,
    super.surfaceTintColor,
    super.elevation,
    super.shape,
    super.borderOnForeground,
    super.margin,
    super.clipBehavior,
    super.child,
    super.semanticContainer,
    this.preserveBorder = false,
    this.applyCardStyle,
  });

  @override
  Widget build(BuildContext context) {
    final settings = context.watch<ThemeProvider?>();
    final solid = AppSolidSurfaceScope.isActive(context);
    final glass = !solid && settings?.frostedGlass == true;
    final progress = glass ? AppSurfaceTransition.progressOf(context) : 1.0;
    final theme = Theme.of(context);
    final cardTheme = CardTheme.of(context);
    final alpha = solid ? 1.0 : (settings?.effectiveComponentOpacity ?? 1.0);
    final fill = color ??
        cardTheme.color ??
        (theme.useMaterial3
            ? theme.colorScheme.surfaceContainerLow
            : theme.cardColor);
    final originalShape = shape ??
        cardTheme.shape ??
        RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(
                Theme.of(context).useMaterial3 ? AppRadius.md : 4));
    final extCardStyle =
        theme.extension<AppCardStyle>() ?? const AppCardStyle();
    final useCardStyle = applyCardStyle ??
        (!solid && context.findAncestorWidgetOfExactType<Dialog>() == null);
    final cardStyle =
        useCardStyle && extCardStyle.hasOverrides ? extCardStyle : null;
    final tokens = AppThemeTokens.of(context);
    var effectiveShape =
        glass && !preserveBorder && originalShape is OutlinedBorder
            ? originalShape.copyWith(side: glassEdge(context))
            : originalShape;
    if (!preserveBorder &&
        cardStyle?.borderWidth != null &&
        effectiveShape is OutlinedBorder) {
      effectiveShape = effectiveShape.copyWith(
        side: cardStyle!.resolveBorderSide(tokens.cardBorder)!,
      );
    }
    final outerShadows = cardStyle?.resolveBoxShadows(tokens.isDark);
    final baseSurface = color ?? cardTheme.color ?? tokens.card;
    final surface = cardStyle?.tinted == true && baseSurface == tokens.card
        ? Color.lerp(tokens.card, tokens.primaryContainer, 0.32)!
        : baseSurface;
    Widget clipped = ClipPath(
      clipper: ShapeBorderClipper(shape: effectiveShape),
      child: FrostedGlass(
        enabled: glass,
        sigma: 10 * progress,
        child: Card(
          margin: EdgeInsets.zero,
          color: glass
              ? appGlassSurfaceColor(context, surface, alpha * progress)
              : !solid && settings?.canCustomizeCardMaterial == true
                  ? appGlassSurfaceColor(context, surface, alpha)
                  : alpha == 1
                      ? surface != baseSurface
                          ? surface
                          : color
                      : (surface != baseSurface ? surface : fill)
                          .withValues(alpha: fill.a * alpha),
          shape: effectiveShape,
          shadowColor: (glass || outerShadows != null)
              ? Colors.transparent
              : shadowColor,
          surfaceTintColor: glass ? Colors.transparent : surfaceTintColor,
          elevation: (glass || outerShadows != null) ? 0 : elevation,
          borderOnForeground: borderOnForeground,
          clipBehavior: clipBehavior ?? Clip.antiAlias,
          semanticContainer: semanticContainer,
          child: AppSurfaceTransition.foreground(
            context,
            progress: progress,
            child: child,
          ),
        ),
      ),
    );
    if (outerShadows != null && outerShadows.isNotEmpty) {
      clipped = DecoratedBox(
        decoration: alpha * progress < 1
            ? _OuterCardShadow(shape: effectiveShape, shadows: outerShadows)
            : ShapeDecoration(shape: effectiveShape, shadows: outerShadows),
        child: clipped,
      );
    }
    return Padding(
      padding: margin ?? cardTheme.margin ?? const EdgeInsets.all(4),
      child: clipped,
    );
  }
}

/// 自绘卡片使用 Material 作为根节点时也接入同一材质。
class AppCardMaterial extends Material {
  /// 弹窗转场分别控制底面和模糊，不把背景滤镜放进透明度离屏层。
  final double? surfaceOpacity;
  final double blur;

  /// 是否跟随全局「卡片不透明度」与毛玻璃设置；
  /// 表情面板、弹窗、弹层、菜单等功能表面传 false。
  final bool followCardOpacity;

  const AppCardMaterial({
    super.key,
    super.type,
    super.elevation,
    super.color,
    super.shadowColor,
    super.surfaceTintColor,
    super.textStyle,
    super.borderRadius,
    super.shape,
    super.borderOnForeground,
    super.clipBehavior,
    super.animationDuration,
    super.child,
    this.surfaceOpacity,
    this.blur = 10,
    this.followCardOpacity = true,
  });

  @override
  State<Material> createState() => _AppCardMaterialState();
}

class _AppCardMaterialState extends State<Material> {
  @override
  Widget build(BuildContext context) {
    final material = widget as AppCardMaterial;
    final settings = context.watch<ThemeProvider?>();
    final inheritedSolid = AppSolidSurfaceScope.isActive(context);
    final solid = !material.followCardOpacity || inheritedSolid;
    final glass = !solid && settings?.frostedGlass == true && material.blur > 0;
    final progress = glass ? AppSurfaceTransition.progressOf(context) : 1.0;
    final custom = !solid && settings?.canCustomizeCardMaterial == true;
    final originalShape = widget.shape ??
        (widget.type == MaterialType.circle
            ? const CircleBorder()
            : RoundedRectangleBorder(
                borderRadius: widget.borderRadius ?? BorderRadius.zero,
              ));
    final hairline = originalShape is OutlinedBorder &&
        settings?.canCustomizeCardMaterial != true &&
        _isHairline(originalShape.side);
    final shape = (glass || hairline) && originalShape is OutlinedBorder
        ? originalShape.copyWith(side: BorderSide.none)
        : originalShape;
    final surface = widget.color ?? AppThemeTokens.of(context).card;
    final alpha = solid
        ? (material.surfaceOpacity ?? 1.0)
        : (material.surfaceOpacity ??
            settings?.effectiveComponentOpacity ??
            1.0);
    final plainColor = widget.color ??
        switch (widget.type) {
          MaterialType.canvas => Theme.of(context).canvasColor,
          MaterialType.card => Theme.of(context).cardColor,
          _ => null,
        };
    final scopedChild =
        widget.child != null && !material.followCardOpacity && !inheritedSolid
            ? AppSolidSurfaceScope(child: widget.child!)
            : widget.child;
    final content = Material(
      type: widget.type,
      elevation: glass ? 0 : widget.elevation,
      color: glass
          ? appGlassSurfaceColor(context, surface, progress * alpha)
          : alpha == 1 || widget.type == MaterialType.transparency
              ? custom && widget.type != MaterialType.transparency
                  ? appGlassSurfaceColor(context, surface, alpha)
                  : widget.color
              : custom
                  ? appGlassSurfaceColor(context, surface, alpha)
                  : plainColor?.withValues(alpha: plainColor.a * alpha),
      shadowColor: widget.shadowColor,
      surfaceTintColor: glass ? Colors.transparent : widget.surfaceTintColor,
      textStyle: widget.textStyle,
      shape: shape,
      borderOnForeground: widget.borderOnForeground,
      clipBehavior: widget.clipBehavior,
      animationDuration:
          progress == 1 ? widget.animationDuration : Duration.zero,
      child: AppSurfaceTransition.foreground(
        context,
        progress: progress,
        child: scopedChild,
      ),
    );
    return ClipPath(
      clipper: ShapeBorderClipper(shape: shape),
      child: FrostedGlass(
        enabled: glass,
        sigma: material.blur * progress,
        child: content,
      ),
    );
  }
}
