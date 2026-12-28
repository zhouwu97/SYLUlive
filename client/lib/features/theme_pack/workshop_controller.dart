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
  Future<void>? _draftWrite;
  bool get _savingDraft => _draftWrite != null;
  bool get _draftPending => _autosaveTimer != null || _savingDraft;
  bool _draftSaveFailed = false;
  bool _loadingStartPoints = false;
  bool _exporting = false;
  bool _justApplied = false;
  String? _bannerMessage;
  String? _undo;
  bool _grouping = false;
  bool _captured = false;
  void beginGesture() {
    _grouping = true;
    _captured = false;
  }

  void endGesture() => _grouping = false;

  void undo() {
    final before = _undo;
    if (before == null) return;
    _change(() {
      _undo = null;
      _state = ThemeWorkshopStateData.fromDraftJson(
          jsonDecode(before) as Map<String, dynamic>);
    });
    _scheduleAutosave();
  }

  WorkshopVariantDraft get _currentVariant => _state.variant(_brightness);

  static Map<ThemeGroup, String> _groupValues(ThemeAppearance appearance) => {
        for (final group in ThemeGroup.applicable)
          if (group != ThemeGroup.launcherIcon && group != ThemeGroup.widgets)
            group: jsonEncode({...?appearance.group(group)}..remove('source')),
      };

  ThemeWorkshopStateData _currentDraft(ThemeProvider? provider) {
    if (provider == null) {
      return ThemeWorkshopStateData.fromDefault();
    }
    final appearance = provider.persistedAppearance;
    final draft = ThemeWorkshopStateData.fromAppearance(appearance);
    draft.bottomNavStyle ??= provider.bottomNavStyle.storageValue;
    if (provider.isInTrial) return draft;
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
    _justApplied = false;
    if (!_grouping || !_captured) {
      _undo = jsonEncode(_state.toDraftJson());
      _captured = true;
    }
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

  Future<void> _saveDraftNow() {
    final active = _draftWrite;
    if (active != null) return active;
    final write = _writeDraft().whenComplete(() {
      _draftWrite = null;
      if (!_disposed) notifyListeners();
    });
    _draftWrite = write;
    notifyListeners();
    return write;
  }

  Future<void> _writeDraft() async {
    // 手动保存、返回和自动保存共用一个临时文件。写入期间再次编辑时，补写最后的状态。
    do {
      _autosaveTimer?.cancel();
      _autosaveTimer = null;
      try {
        await _draftStore.save(_state.draftId, _state.toDraftJson());
        _draftSaveFailed = false;
      } catch (_) {
        _draftSaveFailed = true;
        return;
      }
    } while (!_disposed && _autosaveTimer != null);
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
      if (_draftPending || _draftSaveFailed) await _saveDraftNow();
      if (_disposed || _draftSaveFailed) return null;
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
        );
      } else if (chosen == 'default') {
        _state = ThemeWorkshopStateData.fromDefault();
      } else if (chosen == 'current' && provider != null) {
        _state = _currentDraft(provider);
        _appliedGroups = _groupValues(_state.buildAppearance());
      } else if (chosen is ThemeWorkshopStateData) {
        _state = chosen;
      } else if (chosen is InstalledTheme) {
        _state = ThemeWorkshopStateData.fromInstalled(
          chosen,
        )..bottomNavStyle = provider?.bottomNavStyle.storageValue;
      } else if (chosen is Map<String, dynamic>) {
        _state = ThemeWorkshopStateData.fromDraftJson(chosen);
      }
    });
    _undo = null;
  }

  Future<void> editTrial(
      ThemeProvider provider, ThemeTrialSession trial) async {
    if (trial.reviewer != null || !identical(trial, provider.trial)) return;
    _change(() => _loadingStartPoints = true);
    try {
      final id = ThemeWorkshopStateData.newUuid();
      var appearance = trial.appearance;
      final staging = trial.stagingDirectory;
      if (staging != null) {
        // 文件导入的试用目录在结束时会删除，草稿只保存自己的副本。
        for (final raw in appearance.paths.toSet()) {
          if (!path.isAbsolute(raw) || !path.isWithin(staging, raw)) continue;
          final file = await _draftStore.copyAssetIntoDraft(id, raw,
              'trial_${ThemeWorkshopStateData.newUuid()}${path.extension(raw)}');
          appearance = appearance.replacePath(raw, file);
        }
      }
      if (_disposed || !identical(trial, provider.trial)) return;
      final draft =
          ThemeWorkshopStateData.fromAppearance(appearance, draftId: id)
            ..name = trial.manifest.name
            ..license = trial.manifest.data['license'] as String;
      select(draft, provider);
    } on FileSystemException {
      if (!_disposed) _bannerMessage = '无法复制试用素材，原草稿已保留';
    } finally {
      if (!_disposed) _change(() => _loadingStartPoints = false);
    }
  }

  (ThemeWorkshopStateData, ThemeAppearance, Set<ThemeGroup>)? beginExport(
      bool applying,
      {bool staticCopy = false}) {
    if (_exporting) return null;
    final draft = ThemeWorkshopStateData.fromDraftJson(
      jsonDecode(jsonEncode(_state.toDraftJson())) as Map<String, dynamic>,
    );
    if (staticCopy) draft.makeStaticCopy();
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

  void applied(ThemeAppearance appearance) {
    _appliedGroups = _groupValues(appearance);
    _justApplied = true;
    _undo = null;
  }

  void finishExport() => _change(() => _exporting = false);
}
