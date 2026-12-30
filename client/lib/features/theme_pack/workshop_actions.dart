part of 'theme_workshop_screen.dart';

extension _WorkshopActions on _ThemeWorkshopScreenState {
  Future<void> _showStartPointMenu() async {
    final provider = context.read<ThemeProvider?>();
    final options = await _editor.startPoints(provider);
    if (options == null) return;
    final (installed, drafts) = options;
    if (!mounted || ModalRoute.of(context)?.isCurrent == false) return;

    final chosen = await showAppModalBottomSheet<Object>(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (sheetCtx) {
        return AppCardSurface(
          decoration: BoxDecoration(
            color: Theme.of(sheetCtx).colorScheme.surface,
            borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
          ),
          child: SafeArea(
            child: ListView(
              shrinkWrap: true,
              children: [
                const ListTile(
                  title: Text(
                    '选择编辑起点',
                    style: TextStyle(fontWeight: FontWeight.w700),
                  ),
                ),
                ListTile(
                  leading: const Icon(Icons.palette_outlined),
                  title: const Text('默认主题（经典）'),
                  subtitle: const Text('从主题商城上线前的原始配色与布局开始'),
                  onTap: () => Navigator.of(sheetCtx).pop('original'),
                ),
                ListTile(
                  leading: const Icon(Icons.auto_fix_high_outlined),
                  title: const Text('默认配色起点'),
                  subtitle: const Text('从干净的种子色与满足对比度的全套默认值开始'),
                  onTap: () => Navigator.of(sheetCtx).pop('default'),
                ),
                if (provider != null)
                  ListTile(
                    leading: const Icon(Icons.palette_outlined),
                    title: Text(provider.isInTrial ? '编辑试用前外观' : '当前生效外观'),
                    subtitle: provider.isInTrial
                        ? null
                        : Text(provider.currentAppearanceSummary),
                    onTap: () => Navigator.of(sheetCtx).pop('current'),
                  ),
                if (provider?.trial case final ThemeTrialSession trial)
                  if (trial.reviewer == null)
                    ListTile(
                      leading: const Icon(Icons.visibility_outlined),
                      title: const Text('从试用效果继续编辑'),
                      subtitle: Text(trial.manifest.name),
                      onTap: () => Navigator.of(sheetCtx).pop(trial),
                    ),
                for (final item in installed)
                  ListTile(
                    leading: const Icon(Icons.inventory_2_outlined),
                    title: Text('已安装：${item.manifest.name}'),
                    subtitle: Text(
                        '${item.manifest.author} · v${item.manifest.version}'),
                    onTap: () => Navigator.of(sheetCtx).pop(item),
                  ),
                for (final draft in drafts)
                  ListTile(
                    leading: const Icon(Icons.drafts_outlined),
                    title: Text('草稿：${draft['name'] ?? '未命名'}'),
                    subtitle: Text('${draft['updatedAt'] ?? ''}'),
                    onTap: () => Navigator.of(sheetCtx).pop(draft),
                  ),
              ],
            ),
          ),
        );
      },
    );
    if (!mounted || chosen == null) return;
    if (chosen is ThemeTrialSession) {
      await _editor.editTrial(provider!, chosen);
      if (!mounted) return;
    } else {
      _editor.select(chosen, provider);
    }
    _seedHexController.text = _editor._currentVariant.seedColor;
    _highlightedToken = null;
    _ensureFontLoadedIfAny();
  }

  Future<void> _openExportSheet() async {
    if (_editor._exporting) return;

    final nameCtrl = TextEditingController(text: _editor._state.name);
    final authorCtrl = TextEditingController(text: _editor._state.author);
    final descCtrl = TextEditingController(text: _editor._state.description);
    var selectedLicense = _editor._state.license;
    final effects = _editor._state.effects;
    // 点击反馈依赖真实操作，单独配置时没有可录制的循环画面。
    final canCapture =
        effects.any((effect) => effect != 'fab' && effect != 'nav');
    var staticCopy = false;
    var preview = false;
    final selectedTags = Set<String>.of(_editor._state.tags);

    final action = await showAppDialog<String>(
      context: context,
      builder: (dialogCtx) => StatefulBuilder(
        builder: (dialogCtx, setDialogState) => AppAlertDialog(
          title: const Text('导出规范主题包'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (effects.isNotEmpty) ...[
                  CheckboxListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('另存静态兼容副本'),
                    subtitle: const Text('去除装饰动效，保留原始草稿'),
                    value: staticCopy,
                    onChanged: (v) => setDialogState(() => staticCopy = v!),
                  ),
                  if (!staticCopy && canCapture)
                    CheckboxListTile(
                      contentPadding: EdgeInsets.zero,
                      title: const Text('生成动效演示'),
                      subtitle: const Text('使用样例内容生成两秒画面，审核通过后可公开查看'),
                      value: preview,
                      onChanged: (v) => setDialogState(() => preview = v!),
                    ),
                ],
                const Text('包内包含所选图片和字体。分享或投稿前请检查个人照片与素材授权。'),
                TextField(
                  controller: nameCtrl,
                  maxLength: 20,
                  decoration: const InputDecoration(labelText: '主题名称'),
                ),
                TextField(
                  controller: authorCtrl,
                  maxLength: 20,
                  decoration: const InputDecoration(labelText: '作者署名'),
                ),
                TextField(
                  controller: descCtrl,
                  maxLength: 200,
                  maxLines: 2,
                  decoration: const InputDecoration(labelText: '主题简介（可选）'),
                ),
                const SizedBox(height: 8),
                DropdownButtonFormField<String>(
                  initialValue: selectedLicense,
                  isExpanded: true,
                  decoration: const InputDecoration(labelText: '授权协议'),
                  items: const [
                    DropdownMenuItem(value: 'CC0-1.0', child: Text('CC0-1.0')),
                    DropdownMenuItem(
                      value: 'CC-BY-4.0',
                      child: Text('CC-BY-4.0'),
                    ),
                    DropdownMenuItem(
                      value: 'CC-BY-NC-4.0',
                      child: Text('CC-BY-NC-4.0'),
                    ),
                    DropdownMenuItem(
                      value: 'personal-use',
                      child: Text('仅个人使用 (personal-use)'),
                    ),
                  ],
                  onChanged: (v) {
                    if (v != null) setDialogState(() => selectedLicense = v);
                  },
                ),
                const SizedBox(height: 10),
                const Text('标签（最多 5 个）', style: TextStyle(fontSize: 12)),
                const SizedBox(height: 4),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    for (final tag in _ThemeWorkshopScreenState._allowedTags)
                      FilterChip(
                        label: Text(tag),
                        selected: selectedTags.contains(tag),
                        onSelected: (on) {
                          setDialogState(() {
                            if (on && selectedTags.length < 5) {
                              selectedTags.add(tag);
                            } else {
                              selectedTags.remove(tag);
                            }
                          });
                        },
                      ),
                  ],
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogCtx).pop(),
              child: const Text('取消'),
            ),
            OutlinedButton(
              onPressed: () => Navigator.of(dialogCtx).pop('share'),
              child: const Text('系统分享'),
            ),
            OutlinedButton(
              onPressed: () => Navigator.of(dialogCtx).pop('save'),
              child: const Text('保存文件'),
            ),
            OutlinedButton(
              onPressed: () => Navigator.of(dialogCtx).pop('submit'),
              child: const Text('投稿到商城'),
            ),
          ],
        ),
      ),
    );

    final nextName = nameCtrl.text.trim();
    final nextAuthor = authorCtrl.text.trim();
    final nextDesc = descCtrl.text.trim();
    nameCtrl.dispose();
    authorCtrl.dispose();
    descCtrl.dispose();
    if (action == null || !mounted) return;

    _editor._mutate(() {
      if (nextName.isNotEmpty) _editor._state.name = nextName;
      if (nextAuthor.isNotEmpty) _editor._state.author = nextAuthor;
      _editor._state.description = nextDesc;
      _editor._state.license = selectedLicense;
      _editor._state.tags = selectedTags.toList();
    });

    await _runPackAction(action,
        staticCopy: staticCopy, motionPreview: !staticCopy && preview);
  }

  Future<void> _runPackAction(String action,
      {bool staticCopy = false, bool motionPreview = false}) async {
    final applying = action == 'apply';

    final snapshot = _editor.beginExport(applying, staticCopy: staticCopy);
    if (snapshot == null) return;
    final (draft, appearance, groups) = snapshot;
    FocusManager.instance.primaryFocus?.unfocus();
    try {
      final provider = context.read<ThemeProvider>();
      await _editor._saveDraftNow();
      if (!mounted) return;
      if (applying) {
        await provider.applyEditedAppearance(appearance, groups);
        if (!mounted) return;
        _editor.applied(appearance);
        return;
      }
      final appVer = widget.appVersion ?? await _resolveAppVersion();
      if (!mounted) return;
      final (lightPng, darkPng) = await ThemeWorkshopExportStage.capture(
        context,
        appearance,
        _resolveLocalImage,
      );
      if (!mounted) return;
      final demos = motionPreview
          ? await ThemeMotionCapture.capture(
              context, appearance, _resolveLocalImage, _samplePage)
          : const <String, Uint8List>{};
      final (bytes, prepared) = await draft._exportPack(
        motionPreviews: demos,
        appVersion: appVer,
        renderedLightPng: lightPng,
        renderedDarkPng: darkPng,
        requireContrastPass: false,
      );
      if (!mounted) return;

      final name = ThemeAppearanceExporter.sanitizeFileName(draft.name);
      final fileName = staticCopy ? '$name-静态.sltheme' : '$name.sltheme';
      if (action == 'submit') {
        await Navigator.of(context).push<void>(
          MaterialPageRoute<void>(
            builder: (_) => ThemeSubmissionScreen(
              initialPackageBytes: bytes,
              initialManifest: prepared.manifest,
            ),
          ),
        );
      } else if (action == 'share') {
        final box = context.findRenderObject() as RenderBox?;
        final origin =
            box == null ? null : box.localToGlobal(Offset.zero) & box.size;
        if (widget.shareExportFile != null) {
          await widget.shareExportFile!(fileName, bytes, origin);
        } else {
          await Share.shareXFiles(
            [
              XFile.fromData(
                bytes,
                name: fileName,
                mimeType: 'application/vnd.sylulive.theme+zip',
              ),
            ],
            fileNameOverrides: [fileName],
            sharePositionOrigin: origin,
          );
        }
      } else if (action == 'save') {
        final savedPath = widget.saveExportFile != null
            ? await widget.saveExportFile!(fileName, bytes)
            : await FilePicker.platform.saveFile(
                dialogTitle: '保存主题包',
                fileName: fileName,
                bytes: bytes,
              );
        if (savedPath != null && savedPath.isNotEmpty) {
          final file = File(savedPath);
          if (!await file.exists() || await file.length() == 0) {
            await file.parent.create(recursive: true);
            await file.writeAsBytes(bytes, flush: true);
          }
          if (mounted) {
            AppFeedback.success('已保存 $fileName', context: context);
          }
        }
      }
    } on ThemePackError catch (e) {
      if (mounted) _redraw(() => _editor._bannerMessage = e.message);
    } catch (_) {
      if (mounted) {
        _redraw(() => _editor._bannerMessage =
            applying ? '主题应用失败，编辑内容已保留，请重试。' : '导出主题包失败，请检查素材后重试。');
      }
    } finally {
      if (mounted) _editor.finishExport();
    }
  }

  Future<String> _resolveAppVersion() async {
    try {
      return (await PackageInfo.fromPlatform())
          .version
          .split('+')
          .first
          .split('-')
          .first;
    } catch (_) {
      return '1.0.0';
    }
  }
}
