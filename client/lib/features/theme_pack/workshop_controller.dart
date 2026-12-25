part of 'theme_workshop_screen.dart';

class _WorkshopController extends ChangeNotifier {
  _WorkshopController(ThemeProvider? provider, ThemeWorkshopStateData? initial,
      ThemeWorkshopDraftStore? store) {
    _draftStore = store ?? ThemeWorkshopDraftStore(themesDirectory: null);
    _state = initial ?? _currentDraft(provider);
    _appliedGroups = _groupValues(_state.buildAppearance());
    _brightness = provider?.effectiveBrightness ?? Brightness.light;
  }
  bool _disposed = false;
  void _change(VoidCallback update) {
    update();
    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _autosaveTimer?.cancel();
    super.dispose();
  }

  late ThemeWorkshopDraftStore _draftStore;
  late ThemeWorkshopStateData _state;
  late Map<ThemeGroup, String> _appliedGroups;
  Brightness _brightness = Brightness.light;
  Timer? _autosaveTimer;
  bool _savingDraft = false;
  bool _draftSaveFailed = false;
  bool _loadingStartPoints = false;
  bool _exporting = false;
  String? _bannerMessage;
  WorkshopVariantDraft get _currentVariant => _state.variant(_brightness);

  static Map<ThemeGroup, String> _groupValues(ThemeAppearance appearance) => {
        for (final group in ThemeGroup.applicable)
          if (group != ThemeGroup.launcherIcon && group != ThemeGroup.widgets)
            group: jsonEncode({...?appearance.group(group)}..remove('source')),
      };

  ThemeWorkshopStateData _currentDraft(ThemeProvider? provider,
      {String? draftId}) {
    if (provider == null) {
      return ThemeWorkshopStateData.fromDefault(draftId: draftId);
    }
    final appearance = provider.persistedAppearance;
    final draft =
        ThemeWorkshopStateData.fromAppearance(appearance, draftId: draftId);
    draft.bottomNavStyle ??= provider.bottomNavStyle.storageValue;
    String? usablePath(String? raw) {
      if (raw == null) return null;
      if (ThemeProvider.isBundledAssetBackground(raw)) return raw;
      if (!ThemeProvider.isLocalFileBackground(raw)) return null;
      return raw.startsWith('file://')
          ? File.fromUri(Uri.parse(raw)).path
          : raw;
    }

    if (!provider.usesThemeWallpapers && provider.shouldShowCustomBackground) {
      final portrait = usablePath(provider.backgroundImage);
      final landscape = usablePath(provider.landscapeBackgroundImage);
      if (portrait != null || landscape != null) {
        for (final variant in [draft.light, draft.dark]) {
          variant.wallpapers['global'] = {
            'portrait': portrait ?? landscape,
            if (landscape != null && portrait != null) 'landscape': landscape,
            'fit': 'cover',
            'blur': provider.backgroundBlur.clamp(0.0, 20.0),
            'scrim': variant == draft.dark ? 0.35 : 0.25,
          };
        }
      }
    }
    final material = appearance.group(ThemeGroup.material);
    if (material == null || material['legacy'] == true) {
      for (final variant in [draft.light, draft.dark]) {
        variant.componentOpacity = provider.canCustomizeCardMaterial
            ? provider.componentOpacityLevel
            : 1.0;
        variant.frostedEnabled = provider.frostedGlass;
        variant.frostedStrength = provider.frostedGlassStrength;
      }
    }
    return draft;
  }

  void _mutate(VoidCallback fn) {
    _change(() {
      fn();
      _bannerMessage = null;
    });
    _scheduleAutosave();
  }

  void _scheduleAutosave() {
    _autosaveTimer?.cancel();
    _autosaveTimer = Timer(const Duration(milliseconds: 800), _saveDraftNow);
  }

  Future<void> _saveDraftNow() async {
    _autosaveTimer?.cancel();
    if (_disposed) return;
    _change(() => _savingDraft = true);
    try {
      await _draftStore.save(_state.draftId, _state.toDraftJson());
      if (!_disposed) {
        _change(() {
          _savingDraft = false;
          _draftSaveFailed = false;
        });
      }
    } catch (_) {
      if (!_disposed) {
        _change(() {
          _savingDraft = false;
          _draftSaveFailed = true;
        });
      }
    }
  }

  Set<ThemeGroup> _editedGroups(ThemeAppearance appearance) => {
        for (final entry in _groupValues(appearance).entries)
          if (_appliedGroups[entry.key] != entry.value) entry.key,
      };

  void _changePalette(VoidCallback change) {
    final variant = _currentVariant;
    final defaults = AppPalette.defaults(_brightness).toJson();
    final before = variant.effectiveTokens(_brightness);
    _mutate(() {
      // 默认外观以完整色板进入预览。第一次换色时交给种子色重新推导。
      if (defaults.entries.every((entry) => before[entry.key] == entry.value)) {
        variant.overrides.clear();
      }
      change();
    });
  }

  Future<(List<InstalledTheme>, List<Map<String, dynamic>>)?> startPoints(
      ThemeProvider? provider) async {
    if (_loadingStartPoints) return null;
    _change(() => _loadingStartPoints = true);
    late final List<InstalledTheme> installed;
    late final List<Map<String, dynamic>> drafts;
    try {
      installed =
          provider == null ? const [] : await provider.installedThemes();
      drafts = await _draftStore.list();
      return (installed, drafts);
    } catch (_) {
      if (!_disposed) {
        _change(() => _bannerMessage = '无法读取本机主题和草稿，请重试。');
      }
      return null;
    } finally {
      if (!_disposed) _change(() => _loadingStartPoints = false);
    }
  }

  void select(Object chosen, ThemeProvider? provider) {
    _mutate(() {
      if (chosen == 'original') {
        _state = ThemeWorkshopStateData.fromAppearance(
          const ThemeAppearance.originalDefault(),
          draftId: _state.draftId,
        );
      } else if (chosen == 'default') {
        _state = ThemeWorkshopStateData.fromDefault(draftId: _state.draftId);
      } else if (chosen == 'current' && provider != null) {
        _state = _currentDraft(provider, draftId: _state.draftId);
        _appliedGroups = _groupValues(_state.buildAppearance());
      } else if (chosen is InstalledTheme) {
        _state = ThemeWorkshopStateData.fromInstalled(
          chosen,
          draftId: _state.draftId,
        )..bottomNavStyle = provider?.bottomNavStyle.storageValue;
      } else if (chosen is Map<String, dynamic>) {
        _state = ThemeWorkshopStateData.fromDraftJson(chosen);
      }
    });
  }

  (ThemeWorkshopStateData, ThemeAppearance, Set<ThemeGroup>)? beginExport(
      bool applying) {
    if (_exporting) return null;
    final draft = ThemeWorkshopStateData.fromDraftJson(
      jsonDecode(jsonEncode(_state.toDraftJson())) as Map<String, dynamic>,
    );
    final appearance = draft.buildAppearance();
    final groups = applying ? _editedGroups(appearance) : <ThemeGroup>{};
    if (applying && groups.isEmpty) return null;

    _autosaveTimer?.cancel();
    _change(() {
      _exporting = true;
      _bannerMessage = null;
    });

    return (draft, appearance, groups);
  }

  void applied(ThemeAppearance appearance) =>
      _appliedGroups = _groupValues(appearance);
  void finishExport() => _change(() => _exporting = false);
}
