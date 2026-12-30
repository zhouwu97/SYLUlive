import 'package:flutter/material.dart';

import '../../theme/app_palette.dart';
import '../../theme/app_theme_style.dart';
import '../../theme/app_theme.dart';
import '../../models/schedule_color_option.dart';
import 'theme_contrast.dart';
import 'theme_font_registry.dart';
import 'theme_manifest.dart';

/// 保存最终值与来源；来源只用于展示和文件留存，不参与重新拼装外观。
class ThemeAppearance {
  const ThemeAppearance(this.data);
  const ThemeAppearance.empty() : data = const {};

  /// 原始外观显式覆盖壁纸和材质，避免重新启用用户后来保存的手动设置。
  const ThemeAppearance.originalDefault()
      : data = const {
          'courseSettings': {
            'source': _originalDefaultSource,
            'textColor': 'theme',
            'courseColor': 'theme',
          },
          'wallpapers': {
            'source': _originalDefaultSource,
            'light': <String, dynamic>{},
            'dark': <String, dynamic>{},
          },
          'material': {
            'source': _originalDefaultSource,
            'light': {
              'componentOpacity': 1.0,
              'frostedGlass': {'enabled': false, 'strength': 0.0},
            },
            'dark': {
              'componentOpacity': 1.0,
              'frostedGlass': {'enabled': false, 'strength': 0.0},
            },
          },
          'navigation': {
            'source': _originalDefaultSource,
            'style': 'liquid_glass',
            'iconTint': 'template',
            'icons': <String, dynamic>{},
            'motion': _liquidNavigationMotion,
          },
        };

  static const _originalDefaultSource = {
    'themeId': '00000000-0000-4000-8000-000000000000',
    'version': 1,
    'name': '默认主题（经典）',
  };

  static const _liquidNavigationMotion = {
    'performanceMode': 'high_quality',
    'intensity': 1.0,
    'clearMaterial': false,
  };

  static Map<String, dynamic> defaultNavigationMotion(String? style) =>
      style == null || style == 'liquid_glass'
          ? _liquidNavigationMotion
          : const {
              'performanceMode': 'off',
              'intensity': 0.0,
              'clearMaterial': false,
            };

  final Map<String, dynamic> data;

  Map<String, dynamic>? group(ThemeGroup group) =>
      data[group.name] as Map<String, dynamic>?;

  ThemeData buildTheme(Brightness brightness) {
    final mode = brightness == Brightness.dark ? 'dark' : 'light';
    final colors = group(ThemeGroup.colors)?[mode] as Map<String, dynamic>?;
    final preset = group(ThemeGroup.shape)?['value'] as String? ?? 'standard';
    final fontFamily =
        ThemeFontRegistry.resolvedFamilyFor(group(ThemeGroup.font));
    final courseSettings = data['courseSettings'] as Map?;
    final textOverride = ScheduleColorOption.fromStorage(
        courseSettings?['textColor'] as String?).color;
    final courseOverride = ScheduleColorOption.fromStorage(
        courseSettings?['courseColor'] as String?).color;
    final defaultPalette = AppPalette.defaults(brightness);
    final coursePalette = colors == null
        ? defaultPalette.coursePalette
        : [
            for (final hex in colors['coursePalette'] as List)
              ThemeContrast.parseColor(hex as String),
          ];
    final materialGroup = group(ThemeGroup.material);
    Map? rawCardStyle;
    if (materialGroup != null && materialGroup['legacy'] != true) {
      final modeMat = materialGroup[mode];
      if (modeMat is Map && modeMat['cardStyle'] is Map) {
        rawCardStyle = modeMat['cardStyle'] as Map;
      }
    }
    final base = AppTheme.build(
      brightness: brightness,
      fontFamily: fontFamily,
      useSystemFont: true,
      rawCardStyle: rawCardStyle,
      palette: colors == null && textOverride == null && courseOverride == null
          ? null
          : AppPalette.fromJson({
              ...?colors?['tokens'] as Map<String, dynamic>?,
              if (colors == null) ...defaultPalette.toJson(),
              if (textOverride != null)
                'courseCardText': '#${textOverride.toARGB32().toRadixString(16).substring(2).toUpperCase()}',
            }, coursePalette: [
              for (final color in coursePalette) courseOverride ?? color,
            ]),
      seedColor: colors == null
          ? AppTheme.primaryColor
          : ThemeContrast.parseColor(colors['seedColor'] as String),
      variant: colors == null
          ? DynamicSchemeVariant.tonalSpot
          : DynamicSchemeVariant.values
              .byName(colors['schemeVariant'] as String),
      shape: AppShape(preset: AppShapePreset.values.byName(preset)),
    );
    final style = _styleFor(mode, base);
    final titleFamily = style.titleFontFamily;
    TextStyle? withTitle(TextStyle? value) =>
        titleFamily == null ? value : value?.copyWith(fontFamily: titleFamily);
    final text = base.textTheme;
    return base.copyWith(
      extensions: [...base.extensions.values, style],
      textTheme: titleFamily == null
          ? text
          : text.copyWith(
              displayLarge: withTitle(text.displayLarge),
              displayMedium: withTitle(text.displayMedium),
              displaySmall: withTitle(text.displaySmall),
              headlineLarge: withTitle(text.headlineLarge),
              headlineMedium: withTitle(text.headlineMedium),
              headlineSmall: withTitle(text.headlineSmall),
              titleLarge: withTitle(text.titleLarge),
            ),
    );
  }

  /// V2 附加参数：识别色协调来自配色组，区块记号与插画来自页头装饰组，标题字体来自字体组。
  AppThemeStyle _styleFor(String mode, ThemeData base) {
    final colors = group(ThemeGroup.colors)?[mode] as Map?;
    final decoration = group(ThemeGroup.decoration)?[mode] as Map?;
    final mark = decoration?['sectionMark'] as Map?;
    final illustrations = decoration?['illustrations'] as Map?;
    return AppThemeStyle(
      navFeedback: group(ThemeGroup.navigation)?['feedback'] as String?,
      identityHarmony:
          ((colors?['identityHarmony'] as num?)?.toDouble() ?? 0).clamp(0, 1),
      identityAnchor: base.extension<AppPalette>()?.primary,
      sectionMark: mark?['style'] as String? ?? 'none',
      sectionMarkImage: mark?['image'] as String?,
      emptyIllustration: illustrations?['empty'] as String?,
      errorIllustration: illustrations?['error'] as String?,
      stateFrames: {
        for (final key in ThemeManifest.atlasSlots)
          if (illustrations?[key] != null) key: illustrations![key] as String,
      },
      ornaments: {
        for (final entry
            in ((decoration?['ornaments'] as Map?) ?? const {}).entries)
          entry.key as String:
              ThemeOrnamentSpec.fromJson(entry.value as Map),
      },
      cardArt: decoration?['cardArt'] == null
          ? null
          : ThemeCardArtSpec.fromJson(decoration!['cardArt'] as Map),
      serviceIcons: {
        for (final entry
            in ((decoration?['serviceIcons'] as Map?) ?? const {}).entries)
          entry.key as String: entry.value as String,
      },
      titleFontFamily:
          ThemeFontRegistry.resolvedTitleFamilyFor(group(ThemeGroup.font)),
    );
  }

  ThemeAppearance apply(
      ThemeManifest manifest, Set<ThemeGroup> selected, String directory) {
    final source = {
      'themeId': manifest.id,
      'version': manifest.version,
      'name': manifest.name,
    };
    final assetPaths = manifest.assets.map((asset) => asset.path).toSet();
    dynamic resolve(dynamic value) {
      if (value is String && assetPaths.contains(value)) {
        return '$directory/$value';
      }
      if (value is Map) {
        return value
            .map((key, child) => MapEntry(key as String, resolve(child)));
      }
      if (value is List) return value.map(resolve).toList();
      return value;
    }

    final next = <String, dynamic>{...data};
    final light = manifest.data['light'] as Map<String, dynamic>;
    final dark = manifest.data['dark'] as Map<String, dynamic>;
    for (final group in selected) {
      switch (group) {
        case ThemeGroup.colors:
          next['courseSettings'] = {
            'source': source,
            'textColor': 'theme',
            'courseColor': 'theme',
          };
          next['colors'] = {
            'source': source,
            for (final mode in ['light', 'dark'])
              mode: <String, dynamic>{
                for (final field in [
                  'seedColor',
                  'schemeVariant',
                  'tokens',
                  'coursePalette',
                  'identityHarmony',
                ])
                  if ((manifest.data[mode] as Map)[field] != null)
                    field: (manifest.data[mode] as Map)[field],
              }
          };
        case ThemeGroup.shape:
          next['shape'] = {
            'source': source,
            'value': manifest.data['shape'] ?? 'standard'
          };
        case ThemeGroup.wallpapers:
          Map<String, dynamic> walls(Map<String, dynamic> variant) => {
                ...resolve(variant['wallpapers'] ?? {}) as Map<String, dynamic>,
                if (variant['backdrop'] != null)
                  'backdrop': resolve(variant['backdrop']),
                if (variant['ambient'] != null) 'ambient': variant['ambient'],
              };
          next['wallpapers'] = {
            'source': source,
            'light': walls(light),
            'dark': walls(dark),
          };
        case ThemeGroup.material:
          next['material'] = {
            'source': source,
            for (final mode in ['light', 'dark'])
              mode: <String, dynamic>{
                'componentOpacity':
                    manifest.data[mode]['componentOpacity'] ?? 1.0,
                'frostedGlass': manifest.data[mode]['frostedGlass'] ??
                    {'enabled': false, 'strength': 0.0},
                if (manifest.data[mode]['cardStyle'] != null)
                  'cardStyle': manifest.data[mode]['cardStyle'],
              }
          };
        case ThemeGroup.navigation:
          final navigation = resolve(manifest.data['bottomNav'] ?? const {})
              as Map<String, dynamic>;
          final current = this.group(ThemeGroup.navigation);
          next['navigation'] = {
            'source': source,
            'iconTint': navigation['iconTint'] ?? 'template',
            if (navigation['feedback'] != null)
              'feedback': navigation['feedback'],
            'icons': navigation['icons'] ?? <String, dynamic>{},
            if (current?['style'] != null) 'style': current!['style'],
            if (current?['motion'] != null) 'motion': current!['motion'],
          };
        case ThemeGroup.font:
          final fontData = manifest.data['font'];
          if (fontData != null) {
            next['font'] = {
              'source': source,
              ...resolve(fontData) as Map<String, dynamic>,
            };
          } else {
            next.remove('font');
          }
        case ThemeGroup.widgets:
          next['widgets'] = {
            'source': source,
          };
        case ThemeGroup.launcherIcon:
          final launcherData = manifest.data['launcherIcon'];
          if (launcherData != null) {
            next['launcherIcon'] = {
              'source': source,
              ...resolve(launcherData) as Map<String, dynamic>,
            };
          } else {
            next.remove('launcherIcon');
          }
        case ThemeGroup.layout:
          final layoutData = manifest.data['layout'] as Map?;
          if (layoutData != null && layoutData.isNotEmpty) {
            next['layout'] = {
              'source': source,
              'value': {
                for (final entry in layoutData.entries)
                  if (entry.value is Map)
                    entry.key as String:
                        Map<String, dynamic>.from(entry.value as Map),
              },
            };
          } else {
            next.remove('layout');
          }
        case ThemeGroup.decoration:
          Map<String, dynamic> decorations(Map<String, dynamic> variant) => {
                ...resolve(variant['decorations'] ?? {}) as Map<String, dynamic>,
                if (variant['sectionMark'] != null)
                  'sectionMark': resolve(variant['sectionMark']),
                if (variant['illustrations'] != null)
                  'illustrations': resolve(variant['illustrations']),
                if (variant['ornaments'] != null)
                  'ornaments': resolve(variant['ornaments']),
                if (variant['serviceIcons'] != null)
                  'serviceIcons': resolve(variant['serviceIcons']),
                if (variant['cardArt'] != null)
                  'cardArt': resolve(variant['cardArt']),
              };
          next['decoration'] = {
            'source': source,
            'light': decorations(light),
            'dark': decorations(dark),
          };
      }
    }
    return ThemeAppearance(next);
  }

  ThemeAppearance without(ThemeGroup group) =>
      ThemeAppearance({...data}..remove(group.name));

  ThemeAppearance patchCardStyle(
    Brightness brightness,
    Map<String, dynamic>? cardStyle, {
    required double fallbackOpacity,
    required bool fallbackFrosted,
    required double fallbackStrength,
  }) {
    final mode = brightness == Brightness.dark ? 'dark' : 'light';
    final existing = group(ThemeGroup.material);
    final base = (existing != null && existing['legacy'] != true)
        ? existing
        : <String, dynamic>{
            'source': null,
            for (final m in const ['light', 'dark'])
              m: <String, dynamic>{
                'componentOpacity': fallbackOpacity,
                'frostedGlass': {
                  'enabled': fallbackFrosted,
                  'strength': fallbackStrength,
                },
              },
          };
    final nextMode = Map<String, dynamic>.from(base[mode] as Map);
    if (cardStyle == null || cardStyle.isEmpty) {
      nextMode.remove('cardStyle');
    } else {
      nextMode['cardStyle'] = Map<String, dynamic>.from(cardStyle);
    }
    return ThemeAppearance({
      ...data,
      'material': {
        ...base,
        'source': null,
        mode: nextMode,
      },
    });
  }

  ThemeAppearance patchHeaderLayout(
    String slot,
    Map<String, dynamic>? headerLayout,
  ) {
    final currentValue = Map<String, dynamic>.from(
      (group(ThemeGroup.layout)?['value'] as Map?) ?? const {},
    );
    if (headerLayout == null || headerLayout.isEmpty) {
      currentValue.remove(slot);
    } else {
      currentValue[slot] = Map<String, dynamic>.from(headerLayout);
    }
    if (currentValue.isEmpty) {
      return without(ThemeGroup.layout);
    }
    return ThemeAppearance({
      ...data,
      'layout': {
        'source': null,
        'value': currentValue,
      },
    });
  }

  ThemeAppearance patchHeaderDecoration(
    Brightness brightness,
    String slot,
    Map<String, dynamic>? slotDecoration,
  ) {
    final mode = brightness == Brightness.dark ? 'dark' : 'light';
    final existing = group(ThemeGroup.decoration);
    final lightMap = Map<String, dynamic>.from(
      (existing?['light'] as Map?) ?? const {},
    );
    final darkMap = Map<String, dynamic>.from(
      (existing?['dark'] as Map?) ?? const {},
    );
    final target = mode == 'dark' ? darkMap : lightMap;
    final hasContent = slotDecoration != null &&
        (slotDecoration['background'] != null ||
            ((slotDecoration['stickers'] as List?)?.isNotEmpty ?? false));
    if (!hasContent) {
      target.remove(slot);
    } else {
      target[slot] = Map<String, dynamic>.from(slotDecoration);
    }
    final anyLight = lightMap.values.any((v) => v != null);
    final anyDark = darkMap.values.any((v) => v != null);
    if (!anyLight && !anyDark) {
      return without(ThemeGroup.decoration);
    }
    return ThemeAppearance({
      ...data,
      'decoration': {
        'source': null,
        'light': lightMap,
        'dark': darkMap,
      },
    });
  }

  ThemeAppearance patchMaterial(
      Brightness brightness, Map<String, dynamic> patch) {
    final material = group(ThemeGroup.material);
    if (material == null) return this;
    final mode = brightness == Brightness.dark ? 'dark' : 'light';
    return ThemeAppearance({
      ...data,
      'material': {
        ...material,
        'source': null,
        mode: <String, dynamic>{...material[mode] as Map, ...patch},
      }
    });
  }

  ThemeAppearance resetNavigationStyle() {
    final navigation = group(ThemeGroup.navigation);
    if (navigation == null) return this;
    return ThemeAppearance({
      ...data,
      'navigation': {
        ...navigation,
        'source': null,
        'style': null,
        'motion': null,
      }
    });
  }

  ThemeAppearance patchWallpaperBlur(
      Brightness brightness, int tab, double blur) {
    final wallpapers = group(ThemeGroup.wallpapers);
    if (wallpapers == null) return this;
    final legacy = wallpapers['legacy'] as Map?;
    if (legacy != null) {
      return ThemeAppearance({
        ...data,
        'wallpapers': {
          ...wallpapers,
          'source': null,
          'legacy': <String, dynamic>{...legacy, 'blur': blur},
        }
      });
    }
    final mode = brightness == Brightness.dark ? 'dark' : 'light';
    final slots = wallpapers[mode] as Map;
    final selected =
        switch (tab) { 0 => 'home', 2 => 'schedule', 4 => 'me', _ => 'global' };
    final slot = slots[selected] == null ? 'global' : selected;
    if (slots[slot] == null) return this;
    return ThemeAppearance({
      ...data,
      'wallpapers': {
        ...wallpapers,
        'source': null,
        mode: <String, dynamic>{
          ...slots,
          slot: <String, dynamic>{...slots[slot] as Map, 'blur': blur}
        },
      }
    });
  }

  ThemeAppearance replacePath(String old, String replacement) {
    dynamic visit(dynamic value) {
      if (value == old) return replacement;
      if (value is Map) {
        return value.map((key, child) => MapEntry(key as String, visit(child)));
      }
      if (value is List) return value.map(visit).toList();
      return value;
    }

    return ThemeAppearance(visit(data) as Map<String, dynamic>);
  }

  Iterable<String> get paths sync* {
    Iterable<String> visit(dynamic value) sync* {
      if (value is String) yield value;
      if (value is Map) {
        for (final child in value.values) {
          yield* visit(child);
        }
      }
      if (value is List) {
        for (final child in value) {
          yield* visit(child);
        }
      }
    }

    yield* visit(data);
  }

  Iterable<(String, int)> get versions sync* {
    for (final value in data.values) {
      if (value is Map && value['source'] != null) {
        final source = value['source'] as Map;
        yield (source['themeId'] as String, source['version'] as int);
      }
    }
  }

  List<(ThemeGroup, String)> get activeGroupSources {
    final items = <(ThemeGroup, String)>[];
    for (final item in ThemeGroup.values) {
      final entry = group(item);
      if (entry == null) continue;
      if (entry['legacy'] != null) continue;
      final source = entry['source'] as Map?;
      if (source != null) {
        final title = (source['name'] as String?)?.trim();
        final label = (title != null && title.isNotEmpty)
            ? '$title v${source['version']}'
            : '${source['themeId']} v${source['version']}';
        items.add((item, label));
      } else {
        items.add((item, '手动调整'));
      }
    }
    return items;
  }

  String? get singleThemeName {
    final sources = <String>{};
    for (final entry in data.values) {
      if (entry is! Map || entry['legacy'] != null) continue;
      final source = entry['source'] as Map?;
      if (source == null) return null;
      final name = (source['name'] as String?)?.trim();
      if (name == null || name.isEmpty) return null;
      sources.add(name);
    }
    return sources.length == 1 ? sources.single : null;
  }

  String summaryLabel({String? manualSummary}) {
    final items = activeGroupSources;
    if (items.isEmpty) return manualSummary ?? '默认外观';
    final uniqueSources = items.map((e) => e.$2).toSet();
    if (uniqueSources.length == 1 && uniqueSources.single != '手动调整') {
      final labels = items.map((e) => e.$1.label).join('、');
      return '${uniqueSources.single} · $labels';
    }
    final detail = items.map((e) => '${e.$1.label}（${e.$2}）').join(' · ');
    return '混搭外观 · $detail';
  }
}
