import 'package:flutter/material.dart';

/// 包内的Noto Sans CJK SC只有 Regular。中西文统一用这一个字面，同色无模糊的
/// 偏移印迹略增笔画宽度，避免平台只对拉丁字母和数字选用粗体。
TextStyle giftPrint(Color ink, double size, {bool headline = false}) {
  final radius = size * (headline ? .021 : .016);
  return TextStyle(
    fontFamily: 'NotoSansCJKsc',
    fontWeight: FontWeight.w400,
    fontSize: size,
    color: ink,
    shadows: [
      Shadow(color: ink, offset: Offset(radius, 0)),
      Shadow(color: ink, offset: Offset(-radius, 0)),
      Shadow(color: ink, offset: Offset(0, radius)),
      Shadow(color: ink, offset: Offset(0, -radius)),
    ],
  );
}
