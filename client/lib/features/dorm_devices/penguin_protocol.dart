import 'dart:convert';

import 'package:crypto/crypto.dart';

/// 胖乖生活客户端请求协议。
///
/// 签名、版本、渠道与客户端常量来自 SuperXD 提交
/// 5e981e3e058c2136e9619e58b7262b4e25ea8a40 的 pangguai_protocol.dart。
/// appSecret 是官方安装包内共用的客户端常量，不是账号令牌或商户私钥。
const penguinApiBase = 'https://userapi.qiekj.com';
const penguinVersion = '1.148.0';
const penguinChannel = 'android_app';
const penguinUserAgent =
    'QEUser/1.148.0 (com.qiekj.user; build:303; Android 13; '
    'userChannel:android_app; version:1.148.0) OkHttp/4.12.0';
const penguinBrand = 'SyluLive';
const penguinCaptchaId = 'b4c768e8f7124211ac78783d2034e33f';
const _appSecret = 'nFU9pbG8YQoAe1kFh+E7eyrdlSLglwEJeA0wwHB1j5o=';

typedef PenguinPosition = ({double latitude, double longitude});
typedef PenguinRisk = ({
  String category,
  String imei,
  String latitude,
  String longitude,
});

String penguinSign(String path,
        {required String token, required String timestamp}) =>
    _sha256('appSecret=$_appSecret&channel=$penguinChannel'
        '&timestamp=$timestamp&token=$token&version=$penguinVersion&$path');

String penguinRiskSign(
  String path, {
  required String token,
  required String timestamp,
  required String category,
  required String imei,
  required String latitude,
  required String longitude,
}) =>
    _sha256('appSecret=$_appSecret&categoryCode=$category'
        '&channel=$penguinChannel&imei=$imei&lat=$latitude&lng=$longitude'
        '&timestamp=$timestamp&token=$token&version=$penguinVersion&$path');

String _sha256(String text) => sha256.convert(utf8.encode(text)).toString();
