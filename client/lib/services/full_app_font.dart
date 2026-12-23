import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as path;
import 'package:path_provider/path_provider.dart';

import '../config/api_constants.dart';
import '../features/theme_pack/theme_font_registry.dart';

/// 只扩充应用默认字体，不修改用户的主题包或系统设置。
abstract final class FullAppFont {
  static const _filename = 'NotoSansCJKsc-Regular.otf';
  static const _size = 16437364;
  static const _digest =
      '2c76254f6fc379fddfce0a7e84fb5385bb135d3e399294f6eeb6680d0365b74b';

  static Future<File> _file() async {
    final dir = await getApplicationSupportDirectory();
    return File(path.join(dir.path, 'v1-$_filename'));
  }

  static Future<String?> restore() async {
    final file = await _file();
    if (!await file.exists() || await file.length() != _size) return null;
    return ThemeFontRegistry.ensureLoaded({
      'regular': file.path,
      'familyKey': 'NotoSansCJKscFullV1',
    });
  }

  static Future<bool> _verify(String path) async =>
      (await sha256.bind(File(path).openRead()).single).toString() == _digest;

  static Future<String> download(Dio dio) async {
    final file = await _file();
    final temp = File('${file.path}.part');
    final cancel = CancelToken();
    try {
      await dio.download(
        '${ApiConstants.appAssets}/$_filename',
        temp.path,
        cancelToken: cancel,
        options: Options(
          followRedirects: false,
          receiveTimeout: const Duration(seconds: 30),
        ),
        onReceiveProgress: (received, total) {
          if (total > _size || received > _size) cancel.cancel();
        },
      );
      if (await temp.length() != _size || !await compute(_verify, temp.path)) {
        throw const FormatException('字体文件校验失败');
      }
      await temp.rename(file.path);
      final family = await restore();
      if (family == null) throw const FormatException('字体无法加载');
      return family;
    } finally {
      if (await temp.exists()) await temp.delete();
    }
  }
}
