import 'dart:isolate';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:image/image.dart' as img;

import '../../providers/theme_provider.dart' show ThemePlayback;
import 'theme_appearance.dart';
import 'theme_manifest.dart';
import 'theme_motion.dart';
import 'theme_presentation.dart';
import 'theme_workshop_samples.dart';

/// 公开演示仅采样虚构样例。只保留低清画面，不暴露完整清单和可单独取用的主题素材。
abstract final class ThemeMotionCapture {
  static Future<Map<String, Uint8List>> capture(
    BuildContext context,
    ThemeAppearance appearance,
    ThemeAssetProviderResolver resolve,
    WorkshopSamplePage preferred,
  ) async {
    final overlay = Overlay.of(context);
    final result = <String, Uint8List>{};
    for (final brightness in [Brightness.light, Brightness.dark]) {
      final mode = brightness.name;
      final decorations =
          appearance.group(ThemeGroup.decoration)?[mode] as Map?;
      final ambient =
          appearance.group(ThemeGroup.wallpapers)?[mode]?['ambient'] as Map?;
      final illustration = decorations?['illustrations'] as Map?;
      final pages = <String>{};
      for (final slot in const ['home', 'campus', 'me']) {
        final stickers = decorations?[slot]?['stickers'] as List? ?? const [];
        if (stickers.any((sticker) => sticker['motion'] != null)) {
          pages.add(slot);
        }
      }
      pages.addAll(List<String>.from(ambient?['pages'] as List? ?? const []));
      final frames = ThemeManifest.atlasSlots
          .map((key) => illustration?[key])
          .whereType<String>()
          .firstOrNull;
      if (pages.isEmpty && frames == null) continue;
      final selected =
          pages.contains(preferred.name) ? preferred.name : pages.firstOrNull;
      final page = selected == null || selected == 'secondary'
          ? WorkshopSamplePage.settings
          : WorkshopSamplePage.values.byName(selected);
      final theme = appearance.buildTheme(brightness);
      final sprite = frames == null ? null : resolve(frames);
      if (!overlay.mounted) {
        throw const ThemePackError('theme_image_invalid', '演示');
      }
      result[mode] = await _render(
          overlay,
          (time) => Theme(
                data: theme,
                child: MediaQuery(
                  data: const MediaQueryData(
                      size: Size(360, 780), devicePixelRatio: 1),
                  child: Material(
                    color: theme.scaffoldBackgroundColor,
                    child: selected == null && sprite != null
                        ? Center(
                            child: SizedBox(
                                width: 230,
                                height: 112,
                                child: ThemeAtlas(
                                    image: sprite,
                                    frame: (time * 12 / 1000).round(),
                                    fallback: const SizedBox.shrink())))
                        : FittedBox(
                            fit: BoxFit.cover,
                            alignment: Alignment.topCenter,
                            clipBehavior: Clip.hardEdge,
                            child: SizedBox(
                                width: 360,
                                height: 780,
                                child: ThemeWorkshopSampleStage(
                                  appearance: appearance,
                                  brightness: brightness,
                                  assetResolver: resolve,
                                  page: page,
                                  sampleState: WorkshopSampleState.normal,
                                  playback: ThemePlayback.full,
                                  frameMs: time,
                                )),
                          ),
                  ),
                ),
              ));
    }
    return result;
  }

  static Future<Uint8List> _render(
      OverlayState overlay, Widget Function(int) sample) async {
    final key = GlobalKey();
    final step = ValueNotifier<int>(0);
    final entry = OverlayEntry(
        builder: (_) => Positioned(
              left: -4000,
              top: -4000,
              width: 320,
              height: 180,
              child: RepaintBoundary(
                  key: key,
                  child: ValueListenableBuilder<int>(
                      valueListenable: step,
                      builder: (_, time, __) => sample(time))),
            ));
    overlay.insert(entry);
    final frames = <ui.Image>[];
    try {
      await ThemeWorkshopExportStage.prepareImages([key]);
      final recorder = ui.PictureRecorder();
      final canvas = ui.Canvas(recorder);
      for (var index = 0; index < 12; index++) {
        step.value = (index * 1000 / 6).round();
        await WidgetsBinding.instance.endOfFrame;
        final boundary = key.currentContext?.findRenderObject();
        if (boundary is! RenderRepaintBoundary) {
          throw const ThemePackError('theme_image_invalid', '演示', '预览已关闭');
        }
        final frame = await boundary.toImage(pixelRatio: 1);
        frames.add(frame);
        canvas.drawImage(
            frame, Offset(index % 3 * 320.0, index ~/ 3 * 180.0), Paint());
      }
      final picture = recorder.endRecording();
      try {
        final atlas = await picture.toImage(960, 720);
        try {
          final pixels = await atlas.toByteData(
              format: ui.ImageByteFormat.rawStraightRgba);
          return await _encodeInWorker(pixels!);
        } finally {
          atlas.dispose();
        }
      } finally {
        picture.dispose();
      }
    } finally {
      entry.remove();
      step.dispose();
      for (final frame in frames) {
        frame.dispose();
      }
    }
  }

  // 隔离闭包的捕获范围，避免把预览 Element、时钟和 Overlay 一起发到后台。
  static Future<Uint8List> _encodeInWorker(ByteData pixels) =>
      Isolate.run(() => _encode(pixels));

  static Uint8List _encode(ByteData pixels) {
    final image = img.Image.fromBytes(
        width: 960,
        height: 720,
        bytes: pixels.buffer,
        bytesOffset: pixels.offsetInBytes,
        numChannels: 4);
    return Uint8List.fromList(
        img.encodeJpg(image, quality: 85, chroma: img.JpegChroma.yuv420));
  }
}
