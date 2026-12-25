import 'dart:ui';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../providers/theme_provider.dart';
import 'app_surface_transition.dart';
import 'global_background_wrapper.dart';
import 'opacity_safe_backdrop_filter.dart';

/// 毛玻璃滤镜：糊开背景并提高饱和度，再向卡片底色靠拢三成。
/// 浅色下暗壁纸被提亮、深色下亮壁纸被压暗，文字在任何壁纸上都有足够对比。
ImageFilter glassBlurFilter(double sigma,
        {required bool dark, TileMode? tileMode}) =>
    ImageFilter.compose(
      outer: ColorFilter.matrix(dark ? _darkGlassTone : _lightGlassTone),
      inner: ImageFilter.blur(sigmaX: sigma, sigmaY: sigma, tileMode: tileMode),
    );

final _lightGlassTone = _glassTone(255 * .3);
final _darkGlassTone = _glassTone(0);

List<double> _glassTone(double offset) {
  const gain = .7, saturation = 1.9;
  const r = .2126 * (1 - saturation) * gain;
  const g = .7152 * (1 - saturation) * gain;
  const b = .0722 * (1 - saturation) * gain;
  const own = saturation * gain;
  return [
    r + own, g, b, 0, offset, //
    r, g + own, b, 0, offset, //
    r, g, b + own, 0, offset, //
    0, 0, 0, 1, 0,
  ];
}

/// 卡片和弹层的毛玻璃门控，与壁纸模糊和液态底栏设置相互独立。
class FrostedGlass extends StatelessWidget {
  final Widget child;

  /// 100% 强度时的基准半径，实际按卡片尺度放大。
  final double sigma;
  final bool? enabled;

  /// 浮在内容上方的面板必须模糊下面的内容，不能只叠一层底色。
  final bool overContent;

  const FrostedGlass({
    super.key,
    required this.child,
    this.sigma = 10,
    this.enabled,
    this.overContent = false,
  });

  /// 二级页列表里的卡片只压着柔化过的壁纸，再模糊一遍看不出差别，却要每帧重算。
  /// 固定在列表外的操作栏、吸顶条下面会滚过内容，仍然实时模糊。
  static bool _onSoftBackdrop(BuildContext context) =>
      Scrollable.maybeOf(context) != null &&
      context.findAncestorWidgetOfExactType<SliverPersistentHeader>() == null &&
      CustomBackgroundLayer.isSoft(context);

  /// 滤镜里“向卡片底色靠拢三成”那一步，直接用底色叠出来。
  static Color softTint(bool dark, [double progress = 1]) =>
      (dark ? Colors.black : Colors.white).withValues(alpha: .3 * progress);

  @override
  Widget build(BuildContext context) {
    final appearance = context.select<ThemeProvider?, (bool, double)>(
      (theme) {
        final active = (enabled ?? theme?.frostedGlass ?? false) &&
            (theme == null || theme.canCustomizeCardMaterial) &&
            sigma > 0;
        return (active, active ? theme?.frostedGlassStrength ?? 1 : 0);
      },
    );
    final useFrostedGlass = appearance.$1;
    final strength = appearance.$2;
    final dark = Theme.of(context).brightness == Brightness.dark;
    final active = useFrostedGlass && strength > 0;
    final soft = active && !overContent && _onSoftBackdrop(context);
    return OpacitySafeBackdropFilter(
      // 开关与 0% 都只禁用渲染层，不重建页面、滚动、焦点或异步内容。
      enabled: active && !soft,
      filter: glassBlurFilter(sigma * 2.4 * strength, dark: dark),
      // 弹层淡入和滚动合成可能创建 saveLayer；srcOver 会再叠一次
      // 已过滤的底面，留下重影。只替换滤镜底面，不改变前景文字透明度。
      blendMode: BlendMode.src,
      grouped: true,
      child: ColoredBox(
        color: soft
            ? softTint(dark, AppSurfaceTransition.progressOf(context))
            : Colors.transparent,
        child: child,
      ),
    );
  }
}
