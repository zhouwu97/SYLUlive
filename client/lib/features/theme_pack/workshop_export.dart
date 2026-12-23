part of 'theme_workshop_screen.dart';

extension _WorkshopExport on ThemeWorkshopStateData {
  Future<(Uint8List, PreparedThemePack)> _exportPack({
    required String appVersion,
    Uint8List? renderedLightPng,
    Uint8List? renderedDarkPng,
    required bool requireContrastPass,
    Set<ThemeGroup> applying = const {},
  }) async {
    final issues = checkAllContrast();
    if (requireContrastPass && issues.isNotEmpty) {
      throw ThemeWorkshopContrastException(issues);
    }

    final rawFiles = <String, Uint8List>{};
    final localToArchive = <String, String>{};
    var seq = 0;
    bool includes(ThemeGroup group) =>
        applying.isEmpty || applying.contains(group);

    Future<String> registerAsset(
      String localPath,
      String folder, {
      bool isWallpaper = false,
    }) async {
      final key = '$folder::$localPath';
      if (localToArchive.containsKey(key)) return localToArchive[key]!;
      var bytes =
          isWallpaper && ThemeProvider.isBundledAssetBackground(localPath)
              ? Uint8List.sublistView(await rootBundle
                  .load(ThemeProvider.resolveBundledAssetPath(localPath)))
              : await File(localPath).readAsBytes();
      var ext = path.extension(localPath).toLowerCase().replaceFirst('.', '');
      if (ext == 'jpeg') ext = 'jpg';
      if (ext.isEmpty) ext = folder == 'fonts' ? 'ttf' : 'png';

      if (isWallpaper) {
        final resized = await _resizeWallpaper(bytes);
        if (resized != null) {
          bytes = resized;
          ext = 'jpg';
        }
      }

      final archivePath = '$folder/item_${++seq}.$ext';
      localToArchive[key] = archivePath;
      rawFiles[archivePath] = bytes;
      return archivePath;
    }

    Future<Map<String, dynamic>> buildManifestVariant(Brightness b) async {
      final v = variant(b);
      Map<String, dynamic>? wallsOut;
      if (includes(ThemeGroup.wallpapers) &&
          (applying.contains(ThemeGroup.wallpapers) ||
              v.wallpapers.values.any((w) => w != null))) {
        wallsOut = {};
        for (final slot in const [
          'global',
          'home',
          'schedule',
          'me',
          'secondary'
        ]) {
          final item = v.wallpapers[slot];
          if (item == null || item['portrait'] == null) {
            wallsOut[slot] = null;
            continue;
          }
          wallsOut[slot] = {
            'portrait': await registerAsset(
              item['portrait'] as String,
              'wallpaper',
              isWallpaper: true,
            ),
            if (item['landscape'] != null)
              'landscape': await registerAsset(
                item['landscape'] as String,
                'wallpaper',
                isWallpaper: true,
              ),
            'fit': item['fit'] ?? 'cover',
            'focalX': (item['focalX'] as num? ?? 0.5).toDouble(),
            'focalY': (item['focalY'] as num? ?? 0.5).toDouble(),
            'blur': (item['blur'] as num? ?? 0.0).toDouble().clamp(0.0, 20.0),
            'scrim': (item['scrim'] as num? ?? 0.0).toDouble().clamp(0.0, 0.6),
            if (item['adjustments'] != null)
              'adjustments':
                  Map<String, dynamic>.from(item['adjustments'] as Map),
          };
        }
      }

      final ornaments = v.decorations['ornaments'];
      final serviceIcons = v.decorations['serviceIcons'];
      Map<String, dynamic>? decosOut;
      if (includes(ThemeGroup.decoration) &&
          const ['home', 'campus', 'me']
              .any((slot) => v.decorations[slot] != null)) {
        decosOut = {};
        for (final slot in const ['home', 'campus', 'me']) {
          final item = v.decorations[slot];
          if (item == null) {
            decosOut[slot] = null;
            continue;
          }
          final bg = item['background'] as Map?;
          final stickers = (item['stickers'] as List?) ?? const [];
          decosOut[slot] = {
            if (bg != null && bg['image'] != null)
              'background': {
                ...Map<String, dynamic>.from(bg),
                'image':
                    await registerAsset(bg['image'] as String, 'decorations'),
              },
            'stickers': [
              for (final s in stickers)
                if (s is Map && s['image'] != null)
                  {
                    ...Map<String, dynamic>.from(s),
                    'image': await registerAsset(
                      s['image'] as String,
                      'decorations',
                    ),
                  },
            ],
          };
        }
      }

      return {
        'seedColor': v.seedColor,
        'schemeVariant': v.schemeVariant,
        'tokens': v.effectiveTokens(b),
        'coursePalette': v.coursePalette,
        if (wallsOut != null) 'wallpapers': wallsOut,
        if (includes(ThemeGroup.material) &&
            (applying.contains(ThemeGroup.material) ||
                v.componentOpacity < 1.0 ||
                v.frostedEnabled)) ...{
          'componentOpacity': v.componentOpacity,
          'frostedGlass': {
            'enabled': v.frostedEnabled,
            'strength': v.frostedEnabled ? v.frostedStrength : 0.0,
          },
        },
        if (includes(ThemeGroup.material) &&
            v.cardStyle != null &&
            v.cardStyle!.isNotEmpty)
          'cardStyle': v.cardStyle,
        if (decosOut != null) 'decorations': decosOut,
        if (includes(ThemeGroup.decoration) && ornaments != null)
          'ornaments': {
            for (final entry in ornaments.entries)
              entry.key: {
                ...Map<String, dynamic>.from(entry.value as Map),
                'image': await registerAsset(
                    entry.value['image'] as String, 'decorations'),
              },
          },
        if (includes(ThemeGroup.decoration) && serviceIcons != null)
          'serviceIcons': {
            for (final entry in serviceIcons.entries)
              entry.key: await registerAsset(entry.value as String, 'icons'),
          },
      };
    }

    final lightMap = await buildManifestVariant(Brightness.light);
    final darkMap = await buildManifestVariant(Brightness.dark);

    Map<String, dynamic>? bottomNavOut;
    final hasAnyNavIcon = navIcons.values.any((pair) => pair != null);
    if (includes(ThemeGroup.navigation) &&
        (iconTint != 'template' || hasAnyNavIcon || bottomNavStyle != null)) {
      final iconsOut = <String, dynamic>{};
      for (final slot in const ['home', 'market', 'schedule', 'campus', 'me']) {
        final pair = navIcons[slot];
        if (pair == null) {
          iconsOut[slot] = null;
        } else {
          iconsOut[slot] = {
            'normal': await registerAsset(pair['normal']!, 'icons'),
            'selected': await registerAsset(pair['selected']!, 'icons'),
          };
        }
      }
      bottomNavOut = {
        'iconTint': iconTint,
        'icons': iconsOut,
      };
    }

    Map<String, dynamic>? fontOut;
    if (includes(ThemeGroup.font) && font != null && font!['regular'] != null) {
      fontOut = {
        'name': font!['name'] as String? ?? '自定义字体',
        'regular': await registerAsset(font!['regular'] as String, 'fonts'),
        if (font!['bold'] != null)
          'bold': await registerAsset(font!['bold'] as String, 'fonts'),
        'license': font!['license'] as String? ?? 'OFL-1.1',
      };
    }

    Map<String, dynamic>? launcherOut;
    if (includes(ThemeGroup.launcherIcon) &&
        (builtinLauncherIcon != null || customLauncherIconPath != null)) {
      launcherOut = {
        if (builtinLauncherIcon != null) 'builtin': builtinLauncherIcon,
        if (customLauncherIconPath != null)
          'custom': await registerAsset(customLauncherIconPath!, 'icons'),
      };
    }

    Future<Uint8List> previewBytes(
      Uint8List? rendered,
      Map<String, dynamic> variant,
    ) =>
        rendered == null
            ? _fallbackPreviewJpeg(variant)
            : Isolate.run(() => ThemeAppearanceExporter.encodePreviewJpeg(
                img.decodePng(rendered)!));
    rawFiles['preview/light.jpg'] =
        await previewBytes(renderedLightPng, lightMap);
    rawFiles['preview/dark.jpg'] = await previewBytes(renderedDarkPng, darkMap);

    final safeVersion =
        RegExp(r'^\d+\.\d+\.\d+$').hasMatch(appVersion) ? appVersion : '1.0.0';
    final safeName = name.trim().isEmpty
        ? '未命名主题'
        : String.fromCharCodes(name.trim().runes.take(20));
    final safeAuthor = author.trim().isEmpty
        ? '创作者'
        : String.fromCharCodes(author.trim().runes.take(20));
    final safeDesc = String.fromCharCodes(description.trim().runes.take(200));

    final exportedLayout =
        ThemeAppearanceExporter.headerLayout(layout, lightMap, darkMap);
    final manifestJson = <String, dynamic>{
      'formatVersion': 1,
      'minAppVersion': safeVersion,
      'id': themeId,
      'version': version,
      'name': safeName,
      'author': safeAuthor,
      'description': safeDesc,
      'license': license,
      if (tags.isNotEmpty) 'tags': tags.take(5).toList(),
      'preview': {
        'light': 'preview/light.jpg',
        'dark': 'preview/dark.jpg',
      },
      'shape': shape,
      'light': lightMap,
      'dark': darkMap,
      if (bottomNavOut != null) 'bottomNav': bottomNavOut,
      if (fontOut != null) 'font': fontOut,
      if (launcherOut != null) 'launcherIcon': launcherOut,
      if (includes(ThemeGroup.layout) && exportedLayout.isNotEmpty)
        'layout': exportedLayout,
    };

    final manifest = ThemeManifest.parse(manifestJson, appVersion: safeVersion);
    final encoded = await ThemePackCodec.encode(manifest, rawFiles);
    final prepared =
        await ThemePackCodec.decode(encoded, appVersion: safeVersion);
    return (encoded, prepared);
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

  static Future<Uint8List> _fallbackPreviewJpeg(Map<String, dynamic> variant) =>
      Isolate.run(() {
        final tokens = variant['tokens'] as Map<String, dynamic>;
        img.ColorRgba8 c(String k) {
          final parsed = ThemeContrast.parseColor(tokens[k] as String);
          return img.ColorRgba8(
            (parsed.r * 255).round() & 0xff,
            (parsed.g * 255).round() & 0xff,
            (parsed.b * 255).round() & 0xff,
            (parsed.a * 255).round() & 0xff,
          );
        }

        final canvas = img.Image(width: 1080, height: 2340);
        img.fill(canvas, color: c('background'));
        img.fillRect(
          canvas,
          x1: 0,
          y1: 0,
          x2: 1080,
          y2: 168,
          color: c('appBarBackground'),
        );
        img.fillRect(
          canvas,
          x1: 64,
          y1: 236,
          x2: 1016,
          y2: 880,
          color: c('card'),
          radius: 36,
        );
        img.fillRect(
          canvas,
          x1: 118,
          y1: 300,
          x2: 560,
          y2: 350,
          color: c('textPrimary'),
          radius: 12,
        );
        img.fillRect(
          canvas,
          x1: 118,
          y1: 386,
          x2: 840,
          y2: 422,
          color: c('textSecondary'),
          radius: 10,
        );
        img.fillRect(
          canvas,
          x1: 118,
          y1: 500,
          x2: 420,
          y2: 596,
          color: c('primary'),
          radius: 24,
        );
        img.fillRect(
          canvas,
          x1: 64,
          y1: 2120,
          x2: 1016,
          y2: 2268,
          color: c('navBackground'),
          radius: 48,
        );
        return ThemeAppearanceExporter.encodePreviewJpeg(canvas);
      });
}
