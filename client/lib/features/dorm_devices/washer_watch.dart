import 'package:flutter/services.dart';

import '../../platform/app_platform.dart';

/// 预约空闲的后台查询，只有 Android 能在退到后台后继续。
abstract final class WasherWatch {
  static const _channel = MethodChannel('shenliyuan/washer_watch');
  static bool get supported => AppPlatforms.current.isAndroid;

  static Future<void> start(String token, String code, String label) =>
      _channel.invokeMethod<void>(
          'start', {'token': token, 'code': code, 'label': label});

  static Future<void> stop() => _ask('stop');

  /// 正在等的机身码。
  static Future<String?> current() => _ask('current');

  // 退出登录可能发生在没有主界面的引擎里，那里没有这个通道，也就没有预约。
  static Future<String?> _ask(String method) async {
    if (!supported) return null;
    try {
      return await _channel.invokeMethod<String>(method);
    } on MissingPluginException {
      return null;
    }
  }
}
