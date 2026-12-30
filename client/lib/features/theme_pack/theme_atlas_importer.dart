import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'theme_manifest.dart';

/// 原动图只在本机选取时读取，主题内始终使用同一规格的静态分镜。
abstract final class ThemeAtlasImporter {
  static Future<Uint8List> convert(File file) async {
    const invalid = ThemePackError('theme_image_invalid', '状态动画',
        '请选择 15 MiB 内、每边不超过 2048、2–240 帧的 GIF 或动态 WebP。');
    if (await file.length() > 15 * 1024 * 1024) throw invalid;
    final data = await file.readAsBytes();
    if (data.length < 12 ||
        (String.fromCharCodes(data, 0, 3) != 'GIF' &&
            String.fromCharCodes(data, 8, 12) != 'WEBP')) {
      throw invalid;
    }
    final buffer = await ui.ImmutableBuffer.fromUint8List(data);
    ui.ImageDescriptor? descriptor;
    ui.Codec? codec;
    ui.Picture? picture;
    ui.Image? atlas;
    final frames = <ui.Image>[];
    try {
      descriptor = await ui.ImageDescriptor.encoded(buffer);
      final w = descriptor.width, h = descriptor.height;
      if (w > 2048 || h > 2048) throw invalid;
      final scale = math.min(256 / w, 124 / h);
      final width = math.max(1, (w * scale).round());
      final height = math.max(1, (h * scale).round());
      codec = await descriptor.instantiateCodec(
          targetWidth: width, targetHeight: height);
      final count = codec.frameCount;
      if (count < 2 || count > 240 || w * h * count > 100 * 1024 * 1024) {
        throw invalid;
      }
      // 先缩小每帧再按持续时间采样，避免非均匀帧间隔的表情节奏失真。
      var duration = 0;
      final ends = <int>[];
      for (var i = 0; i < count; i++) {
        final frame = await codec.getNextFrame();
        final image = frame.image;
        if (image.width == width && image.height == height) {
          frames.add(image);
        } else {
          // 部分平台的多帧解码器始终交付原尺寸，先缩放才能按格定位和及时释放原图。
          final recorder = ui.PictureRecorder();
          ui.Canvas(recorder).drawImageRect(
              image,
              ui.Rect.fromLTWH(
                  0, 0, image.width.toDouble(), image.height.toDouble()),
              ui.Rect.fromLTWH(0, 0, width.toDouble(), height.toDouble()),
              ui.Paint()..filterQuality = ui.FilterQuality.medium);
          final scaled = recorder.endRecording();
          try {
            frames.add(await scaled.toImage(width, height));
          } finally {
            scaled.dispose();
            image.dispose();
          }
        }
        duration += math.max(1, frame.duration.inMilliseconds);
        ends.add(duration);
      }
      final recorder = ui.PictureRecorder();
      final canvas = ui.Canvas(recorder);
      var source = 0;
      for (var i = 0; i < 24; i++) {
        while (ends[source] * 24 <= i * duration) {
          source++;
        }
        canvas.drawImage(
            frames[source],
            ui.Offset(i % 4 * 256 + (256 - width) / 2,
                i ~/ 4 * 124 + (124 - height) / 2),
            ui.Paint());
      }
      picture = recorder.endRecording();
      atlas = await picture.toImage(1024, 744);
      final bytes = await atlas.toByteData(format: ui.ImageByteFormat.png);
      if (bytes == null) throw invalid;
      if (bytes.lengthInBytes > 1024 * 1024) {
        throw const ThemePackError(
            'theme_image_invalid', '状态动画', '转出的分镜超过 1 MiB，请选择背景更简洁的动图。');
      }
      return Uint8List.sublistView(bytes);
    } on ThemePackError {
      rethrow;
    } catch (_) {
      throw invalid;
    } finally {
      for (final frame in frames) {
        frame.dispose();
      }
      atlas?.dispose();
      picture?.dispose();
      codec?.dispose();
      descriptor?.dispose();
      buffer.dispose();
    }
  }
}
