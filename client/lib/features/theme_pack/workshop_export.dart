part of 'theme_workshop_screen.dart';

extension _WorkshopExport on ThemeWorkshopStateData {
  Future<(Uint8List, PreparedThemePack)> _exportPack({
    required String appVersion,
    Uint8List? renderedLightPng,
    Uint8List? renderedDarkPng,
    required bool requireContrastPass,
    Map<String, Uint8List> motionPreviews = const {},
  }) async {
    if (requireContrastPass) {
      final issues = checkAllContrast();
      if (issues.isNotEmpty) throw ThemeWorkshopContrastException(issues);
    }

    // 工坊先把大图缩到约定尺寸，再交给与“当前外观”一致的资源登记流程。
    final prepared = <String, ({Uint8List bytes, String extension})>{};
    for (final v in [light, dark]) {
      for (final item in v.wallpapers.values) {
        for (final key in ['portrait', 'landscape']) {
          final file = item?[key] as String?;
          if (file == null || prepared.containsKey(file)) continue;
          final bytes = ThemeProvider.isBundledAssetBackground(file)
              ? Uint8List.sublistView(await rootBundle
                  .load(ThemeProvider.resolveBundledAssetPath(file)))
              : await File(file).readAsBytes();
          final resized = await _resizeWallpaper(bytes);
          prepared[file] = (
            bytes: resized ?? bytes,
            extension: resized == null ? path.extension(file) : 'jpg',
          );
        }
      }
    }
    final bytes = await ThemeAppearanceExporter.export(
      appearance: buildAppearance(),
      appVersion: appVersion,
      name: name.trim().isEmpty ? '未命名主题' : name,
      author: author.trim().isEmpty ? '创作者' : author,
      project: (
        id: themeId,
        version: version,
        description: String.fromCharCodes(description.trim().runes.take(200)),
        license: license,
        tags: tags,
      ),
      preparedWallpapers: prepared,
      motionPreviews: motionPreviews,
      capturePreview: renderedLightPng != null && renderedDarkPng != null
          ? (_, __) async => (renderedLightPng, renderedDarkPng)
          : null,
    );
    return (bytes, await ThemePackCodec.decode(bytes, appVersion: appVersion));
  }

  static Future<Uint8List?> _resizeWallpaper(Uint8List bytes) async {
    final buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
    ui.ImageDescriptor? descriptor;
    ui.Codec? codec;
    ui.Image? image;
    try {
      descriptor = await ui.ImageDescriptor.encoded(buffer);
      final longest = math.max(descriptor.width, descriptor.height);
      if (longest <= 2560) return null;
      final scale = 2560 / longest;
      codec = await descriptor.instantiateCodec(
        targetWidth: math.max(1, (descriptor.width * scale).round()),
        targetHeight: math.max(1, (descriptor.height * scale).round()),
      );
      image = (await codec.getNextFrame()).image;
      final pixels =
          (await image.toByteData(format: ui.ImageByteFormat.rawStraightRgba))!;
      final width = image.width;
      final height = image.height;
      return Isolate.run(() => Uint8List.fromList(img.encodeJpg(
            img.Image.fromBytes(
                width: width,
                height: height,
                bytes: pixels.buffer,
                bytesOffset: pixels.offsetInBytes,
                numChannels: 4),
            quality: 88,
          )));
    } finally {
      image?.dispose();
      codec?.dispose();
      descriptor?.dispose();
      buffer.dispose();
    }
  }
}
