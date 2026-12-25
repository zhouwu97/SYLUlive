import 'package:flutter/material.dart';

/// 纯色背景经过毛玻璃滤镜后的颜色，与 `glassBlurFilter` 的色调一致。
Color glassTone(Color color, {required bool dark}) {
  const gain = .7, saturation = 1.9;
  final luma = .2126 * color.r + .7152 * color.g + .0722 * color.b;
  double tone(double channel) =>
      ((luma + (channel - luma) * saturation) * gain + (dark ? 0 : .3))
          .clamp(0.0, 1.0);
  return Color.from(
      alpha: color.a,
      red: tone(color.r),
      green: tone(color.g),
      blue: tone(color.b));
}
