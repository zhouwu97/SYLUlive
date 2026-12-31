import 'dart:convert';
import 'dart:ui' as ui;
import 'package:flutter/services.dart';

import 'gift_controller.dart';
import 'gift_models.dart';

/// 场景持有解码后的帧，退出时同时放掉。不可把动画大图交给全局 ImageCache。
class GiftImages {
  GiftImages(this.controller);
  final GiftController controller;
  final images = <String, ui.Image>{};
  bool springFestival = false;
  Uint8List? own;
  bool _disposed = false;
  final frames = <String, List<List<(ui.Rect, ui.Rect)>>>{};

  Future<ui.Image> _decode(Uint8List bytes, [int? width]) async {
    final codec = await ui.instantiateImageCodec(bytes,
        targetWidth: width, allowUpscaling: false);
    try {
      return (await codec.getNextFrame()).image;
    } finally {
      codec.dispose();
    }
  }

  Future<void> _load(String key, Uint8List bytes, [int? width]) async {
    if (_disposed || images.containsKey(key)) return;
    final image = await _decode(bytes, width);
    if (_disposed) {
      image.dispose();
      return;
    }
    images[key] = image;
  }

  Future<void> _skin(String key, [int? width]) =>
      _load(key, controller.skin['$key.webp']!, width);
  Future<void> _bundle(String key, {String suffix = 'png', int? width}) async {
    final data = await rootBundle.load('assets/gift/$key.$suffix');
    await _load(key, Uint8List.sublistView(data), width);
  }

  Future<void> prepare(bool revisit, bool reduced) async {
    if (!revisit && !reduced) {
      final data =
          jsonDecode(utf8.decode(controller.skin['frames.json']!)) as Map;
      for (final key in ['r', 'l']) {
        const scale = .75;
        frames[key] = [
          for (final frame in data[key] as List)
            [
              for (final part in frame as List)
                (
                  ui.Rect.fromLTWH(part[0] * scale, part[1] * scale,
                      part[2] * scale, part[3] * scale),
                  ui.Rect.fromLTWH(part[4].toDouble(), part[5].toDouble(),
                      part[2].toDouble(), part[3].toDouble())
                )
            ]
        ];
      }
    }
    await Future.wait([
      _skin('day'),
      if (!revisit) _skin('closed'),
      if (!revisit && !reduced) _skin('bare'),
      if (!revisit && !reduced) _skin('r', 3072),
      _skin('back', 800),
      _skin('gift-mask', 768),
    ]);
    // 接口不区分节日。取盒身主色决定票面和纸屑配色。
    final swatch = await _decode(controller.skin['back.webp']!, 8);
    final pixels = await swatch.toByteData();
    swatch.dispose();
    int red = 0;
    for (int i = 0; i < pixels!.lengthInBytes; i += 4) {
      red += pixels.getUint8(i) - pixels.getUint8(i + 2);
    }
    springFestival = red > 0;
  }

  Future<void> lid() async {
    release(['closed', 'r']);
    await _skin('l', 2880);
  }

  Future<void> letter() async {
    await Future.wait([_skin('env', 1350), _bundle('sign'), _bundle('grain')]);
  }

  Future<void> night() async {
    await Future.wait([
      for (final k in ['night', 'dusk']) _skin(k),
      for (final k in ['grain', 'tower', 'snow', 'shadow']) _bundle(k),
    ]);
  }

  Future<void> _remote(GiftResult r, bool skip) async {
    try {
      if (r.imageUrl.isNotEmpty) {
        await _load('custom', await controller.media(r.imageUrl), 720);
      }
      if (!skip && r.animation == 'own' && r.animationUrl.isNotEmpty) {
        own = await controller.media(r.animationUrl);
      }
    } on Exception {
      // 上传媒体单独失败时仍须可领取，保留该奖本地分层图。
    }
  }

  Future<void> prize(GiftResult r, bool skip) async {
    const layers = {
      'bili': ['base', 'face', 'glasses', 'silk', 'tag'],
      'card': ['base', 'dots', 'patch', 'tag'],
      'exp': ['track', 'fill', 'glyphs', 'level'],
      'secret': ['base', 'ink', 'smoke'],
    };
    await Future.wait([
      _remote(r, skip),
      if (!skip && r.animation == 'fire') _skin('lit'),
      for (final key in layers[r.kind]!)
        _bundle('${r.kind}-$key', suffix: 'webp'),
      if (r.kind == 'secret' && r.animation == 'log') ...[
        _bundle('mud'),
        if (!skip) _bundle('slope'),
        if (!skip) _bundle('log', suffix: 'webp'),
      ],
    ]);
  }

  void release(List<String> keys) {
    for (final name in keys) {
      images.remove(name)?.dispose();
    }
  }

  void releaseForeground() {
    const scenery = {'day', 'dusk', 'night', 'lit'};
    release(images.keys.where((k) => !scenery.contains(k)).toList());
    own = null;
  }

  void dispose() {
    _disposed = true;
    release(images.keys.toList());
    own = null;
  }
}
