import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// 全 App 的震动只用这五种，跟随系统的触感开关。
/// 打开页面、返回、滚动、加载完成和普通提示不震；取消点赞、取消关注也不震。
abstract final class AppHaptics {
  /// 刻度感：切换分段和筛选、开关、选日期、选投票项。
  static void tick() => HapticFeedback.selectionClick();

  /// 包住开关的回调，切换时带刻度感。
  static ValueChanged<bool>? ticked(ValueChanged<bool>? onChanged) =>
      onChanged == null
          ? null
          : (value) {
              tick();
              onChanged(value);
            };

  /// 轻点：切换底栏、点赞、收藏、关注。
  static void light() => HapticFeedback.lightImpact();

  /// 长按：弹出菜单、下拉刷新拉到位、拖动排序拿起。
  static void press() => defaultTargetPlatform == TargetPlatform.android
      ? HapticFeedback.vibrate()
      : HapticFeedback.mediumImpact();

  /// 签到、发布、投票、提交成功。
  static void success() => HapticFeedback.successNotification();

  /// 自己提交的内容没成功。
  static void error() => HapticFeedback.errorNotification();
}
