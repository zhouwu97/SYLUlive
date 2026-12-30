part of 'theme_workshop_screen.dart';

enum WorkshopTab {
  colors('配色'),
  courses('课表'),
  wallpapers('壁纸'),
  ambient('动态背景'),
  material('材质'),
  layout('布局'),
  decoration('装饰'),
  states('状态插画'),
  icons('图标'),
  serviceIcons('入口图标'),
  ornaments('角饰'),
  font('字体'),
  launcherIcon('桌面图标'),
  widgets('小部件'),
  packages('主题包');

  const WorkshopTab(this.label);
  final String label;
}

enum _WorkshopCategory {
  colors('颜色', '种子色、配色方案与课表色板', Icons.colorize_outlined,
      [WorkshopTab.colors, WorkshopTab.courses]),
  wallpapers('背景', '壁纸、遮罩与动态背景', Icons.wallpaper_outlined,
      [WorkshopTab.wallpapers, WorkshopTab.ambient]),
  material(
      '卡片材质', '透明度、毛玻璃与描边阴影', Icons.layers_outlined, [WorkshopTab.material]),
  cards('页头装饰', '页头布局、贴纸动效与状态插画', Icons.dashboard_customize_outlined,
      [WorkshopTab.layout, WorkshopTab.decoration, WorkshopTab.states]),
  navigation('导航图标', '底栏、服务入口与角饰', Icons.space_bar_rounded,
      [WorkshopTab.icons, WorkshopTab.serviceIcons, WorkshopTab.ornaments]),
  typography('字体', '标题与正文字体', Icons.text_fields_rounded, [WorkshopTab.font]),
  desktop('桌面组件', '桌面图标与小部件', Icons.widgets_outlined,
      [WorkshopTab.launcherIcon, WorkshopTab.widgets]),
  packages(
      '主题包', '导入、导出与管理主题包', Icons.inventory_2_outlined, [WorkshopTab.packages]);

  const _WorkshopCategory(this.label, this.description, this.icon, this.tabs);
  final String label;
  final String description;
  final IconData icon;
  final List<WorkshopTab> tabs;
}

class ThemeWorkshopContrastException implements Exception {
  const ThemeWorkshopContrastException(this.issues);
  final List<ThemeContrastIssue> issues;
}

class WorkshopVariantDraft {
  WorkshopVariantDraft({
    required this.seedColor,
    this.schemeVariant = 'tonalSpot',
    this.identityHarmony,
    Map<String, String>? overrides,
    required List<String> coursePalette,
    Map<String, Map<String, dynamic>?>? wallpapers,
    this.componentOpacity = 1.0,
    this.frostedEnabled = false,
    this.frostedStrength = 0.0,
    this.cardStyle,
    Map<String, Map<String, dynamic>?>? decorations,
  })  : overrides = Map<String, String>.from(overrides ?? const {}),
        coursePalette = List<String>.from(coursePalette),
        wallpapers = Map<String, Map<String, dynamic>?>.from(
          wallpapers ?? const {},
        ),
        decorations = Map<String, Map<String, dynamic>?>.from(
          decorations ?? const {},
        );

  String seedColor;
  String schemeVariant;
  double? identityHarmony;
  Map<String, String> overrides;
  List<String> coursePalette;
  Map<String, Map<String, dynamic>?> wallpapers;
  double componentOpacity;
  bool frostedEnabled;
  double frostedStrength;
  Map<String, dynamic>? cardStyle;
  Map<String, Map<String, dynamic>?> decorations;

  WorkshopVariantDraft copy() => WorkshopVariantDraft.fromJson(
      jsonDecode(jsonEncode(toJson())) as Map<String, dynamic>);

  Map<String, String> effectiveTokens(Brightness brightness) =>
      ThemeResolver.deriveTokens(
        seedColor: ThemeContrast.parseColor(seedColor),
        brightness: brightness,
        schemeVariant: ThemeResolver.parseSchemeVariant(schemeVariant),
        overrides: overrides,
      );

  Map<String, dynamic> toJson() => {
        'seedColor': seedColor,
        'schemeVariant': schemeVariant,
        if (identityHarmony != null) 'identityHarmony': identityHarmony,
        'overrides': overrides,
        'coursePalette': coursePalette,
        'wallpapers': wallpapers,
        'componentOpacity': componentOpacity,
        'frostedEnabled': frostedEnabled,
        'frostedStrength': frostedStrength,
        'cardStyle': cardStyle,
        'decorations': decorations,
      };

  factory WorkshopVariantDraft.fromJson(Map<String, dynamic> json) {
    final rawWalls = (json['wallpapers'] as Map?) ?? const {};
    final rawDecos = (json['decorations'] as Map?) ?? const {};
    return WorkshopVariantDraft(
      seedColor: (json['seedColor'] as String? ?? '#147C72').toUpperCase(),
      schemeVariant: json['schemeVariant'] as String? ?? 'tonalSpot',
      identityHarmony: (json['identityHarmony'] as num?)?.toDouble(),
      overrides: {
        for (final entry in ((json['overrides'] as Map?) ?? const {}).entries)
          entry.key as String: (entry.value as String).toUpperCase(),
      },
      coursePalette: [
        for (final item in (json['coursePalette'] as List?) ?? const [])
          (item as String).toUpperCase(),
      ],
      wallpapers: {
        for (final entry in rawWalls.entries)
          entry.key as String: entry.value == null
              ? null
              : Map<String, dynamic>.from(entry.value as Map),
      },
      componentOpacity: ((json['componentOpacity'] as num?)?.toDouble() ?? 1.0)
          .clamp(0.0, 1.0),
      frostedEnabled: json['frostedEnabled'] == true,
      frostedStrength: ((json['frostedStrength'] as num?)?.toDouble() ?? 0.0)
          .clamp(0.0, 1.0),
      cardStyle: json['cardStyle'] == null
          ? null
          : Map<String, dynamic>.from(json['cardStyle'] as Map),
      decorations: {
        for (final entry in rawDecos.entries)
          entry.key as String: entry.value == null
              ? null
              : Map<String, dynamic>.from(entry.value as Map),
      },
    );
  }
}

/// 主题工坊完整可序列化编辑状态与打包器。
class ThemeWorkshopStateData {
  ThemeWorkshopStateData({
    required this.draftId,
    required this.themeId,
    this.version = 1,
    this.name = '我的主题',
    this.author = '创作者',
    this.description = '',
    this.license = 'CC-BY-4.0',
    List<String>? tags,
    this.shape = 'standard',
    required this.light,
    required this.dark,
    this.bottomNavStyle,
    this.navFeedback,
    this.iconTint = 'template',
    Map<String, Map<String, String>?>? navIcons,
    this.font,
    this.builtinLauncherIcon,
    this.customLauncherIconPath,
    Map<String, Map<String, dynamic>>? layout,
  })  : tags = List<String>.from(tags ?? const ['清新']),
        navIcons = Map<String, Map<String, String>?>.from(
          navIcons ?? const {},
        ),
        layout = Map<String, Map<String, dynamic>>.from(layout ?? const {});

  String draftId;
  String themeId;
  int version;
  String name;
  String author;
  String description;
  String license;
  List<String> tags;
  String shape;
  WorkshopVariantDraft light;
  WorkshopVariantDraft dark;
  String? bottomNavStyle;
  String? navFeedback;
  String iconTint;
  Map<String, Map<String, String>?> navIcons;
  Map<String, dynamic>? font;
  String? builtinLauncherIcon;
  String? customLauncherIconPath;
  Map<String, Map<String, dynamic>> layout;

  static String newUuid() {
    final rng = math.Random.secure();
    final b = List<int>.generate(16, (_) => rng.nextInt(256));
    b[6] = (b[6] & 0x0f) | 0x40;
    b[8] = (b[8] & 0x3f) | 0x80;
    String h(int s, int e) =>
        b.sublist(s, e).map((v) => v.toRadixString(16).padLeft(2, '0')).join();
    return '${h(0, 4)}-${h(4, 6)}-${h(6, 8)}-${h(8, 10)}-${h(10, 16)}';
  }

  factory ThemeWorkshopStateData.fromDefault({
    String seedHex = '#147C72',
    String? draftId,
  }) {
    WorkshopVariantDraft makeVariant(Brightness brightness) {
      final seed = ThemeContrast.parseColor(seedHex);
      final tokens = ThemeResolver.deriveTokens(
        seedColor: seed,
        brightness: brightness,
      );
      final courses = ThemeResolver.generateCoursePalette(
          seedColor: seed, brightness: brightness);
      final fixed = ThemeResolver.autoFixVariant(
        brightness: brightness,
        tokens: tokens,
        coursePalette: courses,
      );
      return WorkshopVariantDraft(
        seedColor: seedHex.toUpperCase(),
        schemeVariant: 'tonalSpot',
        overrides: fixed.changedOverrides,
        coursePalette: fixed.coursePalette,
      );
    }

    return ThemeWorkshopStateData(
      draftId: draftId ?? newUuid(),
      themeId: newUuid(),
      light: makeVariant(Brightness.light),
      dark: makeVariant(Brightness.dark),
      bottomNavStyle: 'liquid_glass',
    );
  }

  factory ThemeWorkshopStateData.fromAppearance(
    ThemeAppearance appearance, {
    String? draftId,
  }) {
    final base = ThemeWorkshopStateData.fromDefault(draftId: draftId);
    final colorsGroup = appearance.group(ThemeGroup.colors);
    final wallsGroup = appearance.group(ThemeGroup.wallpapers);
    final matGroup = appearance.group(ThemeGroup.material);
    final decoGroup = appearance.group(ThemeGroup.decoration);

    WorkshopVariantDraft loadMode(Brightness brightness) {
      final mode = brightness == Brightness.dark ? 'dark' : 'light';
      final storedColor = colorsGroup?[mode] as Map?;
      final seed =
          (storedColor?['seedColor'] as String? ?? '#147C72').toUpperCase();
      final scheme = storedColor?['schemeVariant'] as String? ?? 'tonalSpot';
      final derived = ThemeResolver.deriveTokens(
        seedColor: ThemeContrast.parseColor(seed),
        brightness: brightness,
        schemeVariant: ThemeResolver.parseSchemeVariant(scheme),
      );
      final effectivePalette =
          appearance.buildTheme(brightness).extension<AppPalette>()!;
      final targetTokens = effectivePalette.toJson();
      final overrides = <String, String>{
        for (final entry in targetTokens.entries)
          if (derived[entry.key] != entry.value.toUpperCase())
            entry.key: entry.value.toUpperCase(),
      };
      final palette = [
        for (final color in effectivePalette.coursePalette)
          '#${color.toARGB32().toRadixString(16).substring(2).toUpperCase()}',
      ];

      final walls = <String, Map<String, dynamic>?>{};
      if (wallsGroup != null && wallsGroup['legacy'] == null) {
        final modeWalls = wallsGroup[mode] as Map? ?? const {};
        for (final slot in const [
          'global',
          'home',
          'schedule',
          'me',
          'secondary',
          'backdrop',
          'ambient',
        ]) {
          final item = modeWalls[slot] as Map?;
          if (item != null) walls[slot] = Map<String, dynamic>.from(item);
        }
      }

      var opacity = 1.0;
      var frostEnabled = false;
      var frostStrength = 0.0;
      Map<String, dynamic>? cardStyle;
      if (matGroup != null && matGroup['legacy'] != true) {
        final modeMat = matGroup[mode] as Map?;
        opacity = ((modeMat?['componentOpacity'] as num?)?.toDouble() ?? 1.0)
            .clamp(0.0, 1.0);
        final frost = modeMat?['frostedGlass'] as Map?;
        frostEnabled = frost?['enabled'] == true;
        frostStrength =
            ((frost?['strength'] as num?)?.toDouble() ?? 0.0).clamp(0.0, 1.0);
        if (modeMat?['cardStyle'] is Map) {
          cardStyle = Map<String, dynamic>.from(modeMat!['cardStyle'] as Map);
        }
      }

      final decos = <String, Map<String, dynamic>?>{};
      if (decoGroup != null) {
        final modeDeco = decoGroup[mode] as Map? ?? const {};
        for (final slot in const [
          'home',
          'campus',
          'me',
          'ornaments',
          'serviceIcons',
          'sectionMark',
          'illustrations',
          'cardArt',
        ]) {
          final item = modeDeco[slot] as Map?;
          if (item != null) decos[slot] = Map<String, dynamic>.from(item);
        }
      }

      return WorkshopVariantDraft(
        seedColor: seed,
        schemeVariant: scheme,
        identityHarmony: (storedColor?['identityHarmony'] as num?)?.toDouble(),
        overrides: overrides,
        coursePalette: palette,
        wallpapers: walls,
        componentOpacity: opacity,
        frostedEnabled: frostEnabled,
        frostedStrength: frostStrength,
        cardStyle: cardStyle,
        decorations: decos,
      );
    }

    // 贴纸等嵌套集合需与生效中的外观分离，编辑或撤销不能原地修改原主题。
    base.light = loadMode(Brightness.light).copy();
    base.dark = loadMode(Brightness.dark).copy();
    base.shape =
        appearance.group(ThemeGroup.shape)?['value'] as String? ?? 'standard';
    final nav = appearance.group(ThemeGroup.navigation);
    // 编辑现有外观时，未指定的样式继续由设备偏好决定。
    base.bottomNavStyle = nav?['style'] as String?;
    base.navFeedback = nav?['feedback'] as String?;
    if (nav != null) {
      base.iconTint = nav['iconTint'] as String? ?? 'template';
      final rawIcons = nav['icons'] as Map? ?? const {};
      for (final slot in const ['home', 'market', 'schedule', 'campus', 'me']) {
        final pair = rawIcons[slot] as Map?;
        if (pair != null &&
            pair['normal'] is String &&
            pair['selected'] is String) {
          base.navIcons[slot] = {
            'normal': pair['normal'] as String,
            'selected': pair['selected'] as String,
          };
        }
      }
    }
    final fontGroup = appearance.group(ThemeGroup.font);
    if (fontGroup != null) {
      base.font = {...fontGroup}..remove('source');
    }
    final launcherGroup = appearance.group(ThemeGroup.launcherIcon);
    if (launcherGroup != null) {
      base.builtinLauncherIcon = launcherGroup['builtin'] as String?;
      base.customLauncherIconPath = launcherGroup['custom'] as String?;
    }
    final layoutMap = appearance.group(ThemeGroup.layout)?['value'] as Map?;
    if (layoutMap != null) {
      for (final slot in const ['home', 'campus', 'me']) {
        if (layoutMap[slot] is Map) {
          base.layout[slot] = Map<String, dynamic>.from(layoutMap[slot] as Map);
        }
      }
    }
    return base;
  }

  factory ThemeWorkshopStateData.fromInstalled(
    InstalledTheme installed, {
    String? draftId,
  }) {
    final fullAppearance = const ThemeAppearance.empty().apply(
      installed.manifest,
      ThemeGroup.applicable,
      installed.directory,
    );
    final state = ThemeWorkshopStateData.fromAppearance(
      fullAppearance,
      draftId: draftId,
    );
    state.name = '${installed.manifest.name} 改版'.runes.length <= 20
        ? '${installed.manifest.name} 改版'
        : installed.manifest.name;
    state.author = installed.manifest.author;
    state.description = installed.manifest.description;
    state.license =
        installed.manifest.data['license'] as String? ?? 'CC-BY-4.0';
    final rawTags = installed.manifest.data['tags'] as List?;
    if (rawTags != null) {
      state.tags = [for (final t in rawTags) t as String];
    }
    return state;
  }

  WorkshopVariantDraft variant(Brightness brightness) =>
      brightness == Brightness.dark ? dark : light;

  Set<String> get effects => {
        if (navFeedback != null) 'nav',
        for (final variant in [light, dark])
          ...ThemeManifest.variantEffects({
            'decorations': {
              for (final slot in ['home', 'campus', 'me'])
                slot: variant.decorations[slot],
            },
            'illustrations': variant.decorations['illustrations'],
            'ornaments': variant.decorations['ornaments'],
            'ambient': variant.wallpapers['ambient'],
          }),
      };

  /// 仅在独立的导出快照上剥离动效，不能更改作者的原始草稿。
  void makeStaticCopy() {
    themeId = newUuid();
    version = 1;
    navFeedback = null;
    for (final variant in [light, dark]) {
      variant.wallpapers.remove('ambient');
      final decorations = variant.decorations;
      decorations['ornaments']?['fab']?.remove('feedback');
      final art = decorations['illustrations'];
      art?.removeWhere((key, _) => ThemeManifest.atlasSlots.contains(key));
      if (art?.isEmpty == true) decorations.remove('illustrations');
      for (final slot in const ['home', 'campus', 'me']) {
        for (final sticker in decorations[slot]?['stickers'] ?? const []) {
          sticker.remove('motion');
        }
      }
    }
  }

  ThemeAppearance buildAppearance() {
    Map<String, dynamic> colorEntry(Brightness b) {
      final v = variant(b);
      return {
        'seedColor': v.seedColor,
        'schemeVariant': v.schemeVariant,
        if (v.identityHarmony != null) 'identityHarmony': v.identityHarmony,
        'tokens': v.effectiveTokens(b),
        'coursePalette': v.coursePalette,
      };
    }

    Map<String, dynamic> matEntry(Brightness b) {
      final v = variant(b);
      return {
        'componentOpacity': v.componentOpacity,
        'frostedGlass': {
          'enabled': v.frostedEnabled,
          'strength': v.frostedStrength,
        },
        if (v.cardStyle != null && v.cardStyle!.isNotEmpty)
          'cardStyle': v.cardStyle,
      };
    }

    return ThemeAppearance({
      'colors': {
        'source': null,
        'light': colorEntry(Brightness.light),
        'dark': colorEntry(Brightness.dark),
      },
      'shape': {'source': null, 'value': shape},
      'wallpapers': {
        'source': null,
        'light': light.wallpapers,
        'dark': dark.wallpapers,
      },
      'material': {
        'source': null,
        'light': matEntry(Brightness.light),
        'dark': matEntry(Brightness.dark),
      },
      'navigation': {
        'source': null,
        'style': bottomNavStyle ?? 'liquid_glass',
        if (navFeedback != null) 'feedback': navFeedback,
        'iconTint': iconTint,
        'icons': navIcons,
      },
      if (font != null) 'font': font!,
      if (builtinLauncherIcon != null || customLauncherIconPath != null)
        'launcherIcon': {
          'source': null,
          if (builtinLauncherIcon != null) 'builtin': builtinLauncherIcon,
          if (customLauncherIconPath != null) 'custom': customLauncherIconPath,
        },
      if (layout.isNotEmpty) 'layout': {'source': null, 'value': layout},
      'decoration': {
        'source': null,
        'light': light.decorations,
        'dark': dark.decorations,
      },
    });
  }

  List<ThemeContrastIssue> checkAllContrast() => [
        ...ThemeResolver.checkVariant(
          brightness: Brightness.light,
          tokens: light.effectiveTokens(Brightness.light),
          coursePalette: light.coursePalette,
        ),
        ...ThemeResolver.checkVariant(
          brightness: Brightness.dark,
          tokens: dark.effectiveTokens(Brightness.dark),
          coursePalette: dark.coursePalette,
        ),
      ];

  Map<String, dynamic> toDraftJson() => {
        'draftId': draftId,
        'themeId': themeId,
        'version': version,
        'name': name,
        'author': author,
        'description': description,
        'license': license,
        'tags': tags,
        'shape': shape,
        'light': light.toJson(),
        'dark': dark.toJson(),
        'bottomNavStyle': bottomNavStyle,
        if (navFeedback != null) 'navFeedback': navFeedback,
        'iconTint': iconTint,
        'navIcons': navIcons,
        'font': font,
        'builtinLauncherIcon': builtinLauncherIcon,
        'customLauncherIconPath': customLauncherIconPath,
        'layout': layout,
      };

  factory ThemeWorkshopStateData.fromDraftJson(Map<String, dynamic> json) {
    final rawNavIcons = (json['navIcons'] as Map?) ?? const {};
    final rawLayout = (json['layout'] as Map?) ?? const {};
    return ThemeWorkshopStateData(
      draftId: json['draftId'] as String? ?? newUuid(),
      themeId: json['themeId'] as String? ?? newUuid(),
      version: json['version'] as int? ?? 1,
      name: json['name'] as String? ?? '我的主题',
      author: json['author'] as String? ?? '创作者',
      description: json['description'] as String? ?? '',
      license: json['license'] as String? ?? 'CC-BY-4.0',
      tags: [
        for (final t in (json['tags'] as List?) ?? const ['清新']) t as String,
      ],
      shape: json['shape'] as String? ?? 'standard',
      light: WorkshopVariantDraft.fromJson(
        Map<String, dynamic>.from(json['light'] as Map),
      ),
      dark: WorkshopVariantDraft.fromJson(
        Map<String, dynamic>.from(json['dark'] as Map),
      ),
      bottomNavStyle: json['bottomNavStyle'] as String?,
      navFeedback: json['navFeedback'] as String?,
      iconTint: json['iconTint'] as String? ?? 'template',
      navIcons: {
        for (final entry in rawNavIcons.entries)
          entry.key as String: entry.value == null
              ? null
              : {
                  'normal': (entry.value as Map)['normal'] as String,
                  'selected': (entry.value as Map)['selected'] as String,
                },
      },
      font: json['font'] == null
          ? null
          : Map<String, dynamic>.from(json['font'] as Map),
      builtinLauncherIcon: json['builtinLauncherIcon'] as String?,
      customLauncherIconPath: json['customLauncherIconPath'] as String?,
      layout: {
        for (final entry in rawLayout.entries)
          if (entry.value is Map)
            entry.key as String: Map<String, dynamic>.from(entry.value as Map),
      },
    );
  }

  /// 导出规范 `.sltheme` 字节（长边 >2560 的壁纸缩小为 JPEG q88，原图不烘焙 adjustments，最后经 codec 复核）。
  Future<Uint8List> exportPack({
    required String appVersion,
    Uint8List? renderedLightPng,
    Uint8List? renderedDarkPng,
    bool requireContrastPass = false,
  }) async =>
      (await _exportPack(
        appVersion: appVersion,
        renderedLightPng: renderedLightPng,
        renderedDarkPng: renderedDarkPng,
        requireContrastPass: requireContrastPass,
      ))
          .$1;
}
