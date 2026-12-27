import 'package:flutter/services.dart';

import 'penguin_api.dart';
import 'penguin_protocol.dart';

typedef PenguinCaptchaVerifier = Future<String?> Function({required bool dark});

/// 胖乖在登录前要求人机验证时，通过网易易盾原生 SDK 取得 validate 串。
Future<String?> verifyPenguinCaptcha({required bool dark}) async {
  try {
    final validate = await const MethodChannel('shenliyuan/pangguai_captcha')
        .invokeMethod<String>('verify', {
      'captchaId': penguinCaptchaId,
      'dark': dark,
    });
    return validate == null || validate.isEmpty ? null : validate;
  } on MissingPluginException {
    throw const PenguinFailure('当前系统暂未接入人机验证，请稍后再试',
        kind: PenguinFailureKind.captchaUnavailable);
  } on PlatformException catch (error) {
    throw PenguinFailure(
        error.code == 'CAPTCHA_INIT' ? '人机验证没加载出来，请稍后再试' : '人机验证没有完成，请稍后再试',
        kind: PenguinFailureKind.captchaUnavailable);
  }
}
