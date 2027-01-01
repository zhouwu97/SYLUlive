import 'package:shenliyuan/theme/app_theme_tokens.dart';
import 'package:shenliyuan/widgets/app_card.dart';
import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';

import '../../../config/api_constants.dart';
import '../../../theme/app_spacing.dart';
import '../../../theme/app_palette.dart';
import '../../../widgets/pack_store_controls.dart';
import '../../../widgets/emoji/sticker_catalog.dart';
import '../application/emoji_pack_download_manager.dart';
import '../application/emoji_recent_manager.dart';
import '../data/emoji_pack_catalog_repository.dart';
import '../data/emoji_pack_local_store.dart';
import '../domain/emoji_pack_installation.dart';
import '../domain/emoji_pack_manifest.dart';
import 'emoji_ui.dart';
import 'official_emoji_previews.dart';
import 'package:shenliyuan/widgets/motion/app_refresh_indicator.dart';
import 'package:shenliyuan/theme/app_icons.dart';

ImageProvider _catalogThumbnail(EmojiPackCatalogRepository catalog,
    EmojiCatalogEntry entry, EmojiManifestAsset asset) {
  final preview = entry.source == 'official'
      ? officialEmojiPreviewForAsset(entry.id, asset)
      : null;
  if (preview != null) return AssetImage(preview);
  return NetworkImage(
      _catalogAssetUrl(catalog, entry, asset.id, thumbnail: true));
}

EmojiPreviewItem _previewItem(EmojiPackCatalogRepository catalog,
        EmojiCatalogEntry entry, EmojiManifestAsset asset) =>
    EmojiPreviewItem(
      id: asset.id,
      name: asset.name,
      animated: asset.animated,
      image: _catalogThumbnail(catalog, entry, asset),
      previewImage: NetworkImage(_catalogAssetUrl(catalog, entry, asset.id)),
    );

String _catalogAssetUrl(
    EmojiPackCatalogRepository catalog, EmojiCatalogEntry entry, String id,
    {bool thumbnail = false}) {
  final base = catalog.dio.options.baseUrl;
  return Uri.parse(base.endsWith('/') ? base : '$base/')
      .resolve(
          'emoji/packs/${Uri.encodeComponent(entry.id)}/assets/${Uri.encodeComponent(id)}')
      .replace(queryParameters: {
    'version': '${entry.version}',
    if (thumbnail && entry.mediaVersion > 0) 'variant': 'thumbnail'
  }).toString();
}

String _coverUrl(EmojiPackCatalogRepository catalog, EmojiCatalogEntry entry) {
  final base = catalog.dio.options.baseUrl;
  return Uri.parse(base.endsWith('/') ? base : '$base/')
      .resolve('emoji/packs/${Uri.encodeComponent(entry.id)}/cover')
      .replace(queryParameters: {'version': '${entry.version}'}).toString();
}

ImageProvider? _legacyCover(EmojiPackCatalogRepository catalog,
    EmojiCatalogEntry entry, List<EmojiManifestAsset>? assets) {
  final first = assets?.firstOrNull;
  if (first == null) return null;
  if (first.animated) {
    final known = entry.source == 'official'
        ? officialEmojiPreviewForAsset(entry.id, first)
        : null;
    return known == null ? null : AssetImage(known);
  }
  return _catalogThumbnail(catalog, entry, first);
}

class EmojiDownloadScreen extends StatefulWidget {
  const EmojiDownloadScreen(
      {super.key,
      required this.store,
      this.repository,
      this.returnToPicker = true,
      this.initialPackId,
      this.recentManager});
  final EmojiPackLocalStore store;
  final EmojiPackCatalogRepository? repository;
  final String? initialPackId;
  final bool returnToPicker;
  final EmojiRecentManager? recentManager;

  @override
  State<EmojiDownloadScreen> createState() => _EmojiDownloadScreenState();
}

class _EmojiDownloadScreenState extends State<EmojiDownloadScreen> {
  late final EmojiPackCatalogRepository _catalog;
  late final EmojiPackDownloadManager _manager;
  late final EmojiRecentManager _recentManager;
  late final String? _account;
  final _search = TextEditingController();
  String _query = '';
  String _filter = 'all';
  CancelToken? _previewToken;
  (String, String)? _viewing;
  bool _installationError = false;
  List<EmojiCatalogEntry>? _entries;
  Map<String, EmojiPackInstallation> _installed = {};
  final Set<EmojiDownloadTask> _completed = {};
  Object? _error;
  int _generation = 0;
  int _installedGeneration = 0;
  bool _initialPreviewOpened = false;
  bool _sessionInvalid = false;
  bool _catalogUnavailable = false;
  bool get _current =>
      mounted && !_sessionInvalid && _account == _recentManager.userId;

  @override
  void initState() {
    super.initState();
    _recentManager = widget.recentManager ?? EmojiRecentManager.instance;
    _account = _recentManager.userId;
    try {
      _catalog = widget.repository ??
          EmojiPackCatalogRepository(Dio(BaseOptions(
              baseUrl: ApiConstants.baseUrl,
              connectTimeout: const Duration(seconds: 20),
              receiveTimeout: const Duration(seconds: 30))));
    } on ArgumentError {
      // 本地联调可使用 HTTP，商城资源始终要求 HTTPS。
      _catalogUnavailable = true;
      return;
    }
    _manager = EmojiPackDownloadManager.shared(widget.store, _catalog)
      ..addListener(_changed);
    _recentManager.addListener(_sessionChanged);
    unawaited(_load());
  }

  void _sessionChanged() {
    if (_account == _recentManager.userId) return;
    _sessionInvalid = true;
    _previewToken?.cancel('账号切换');
    _search.clear();
    _generation++;
    _installedGeneration++;
    for (final id in _manager.tasks.keys) {
      _manager.pause(id);
    }
    if (!mounted) return;
    setState(() {
      _entries = null;
      _installed = {};
    });
    if (ModalRoute.of(context)?.isCurrent == true) Navigator.of(context).pop();
  }

  void _changed() {
    if (!_current) return;
    for (final task in _manager.tasks.values) {
      if (task.status == EmojiDownloadStatus.installed &&
          _completed.add(task)) {
        unawaited(_reloadInstalled());
      }
    }
  }

  Future<void> _reloadInstalled() async {
    final generation = ++_installedGeneration;
    try {
      final installed = await widget.store.load();
      if (!_current || generation != _installedGeneration) return;
      setState(() {
        _installationError = false;
        _installed = {for (final item in installed) item.packId: item};
      });
    } catch (_) {
      if (_current && generation == _installedGeneration) {
        setState(() => _installationError = true);
      }
    }
  }

  Future<void> _load() async {
    if (!_current) return;
    _previewToken?.cancel('刷新目录');
    final generation = ++_generation;
    try {
      await _manager.restore();
      if (!_current || generation != _generation) return;
      await _reloadInstalled();
      if (!_current || generation != _generation) return;
      final entries = (await _catalog.list())
          .where((entry) => entry.id != appStickerGroups.first.id)
          .toList(growable: false);
      if (!_current || generation != _generation) return;
      setState(() {
        _entries = entries;
        _error = null;
      });
      if (!_initialPreviewOpened && widget.initialPackId != null) {
        _initialPreviewOpened = true;
        final matches =
            entries.where((entry) => entry.id == widget.initialPackId);
        if (matches.isNotEmpty) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (_current) unawaited(_openPreview(matches.first));
          });
        }
      }
    } catch (error) {
      if (_current && generation == _generation) setState(() => _error = error);
    }
  }

  Future<void> _openPreview(EmojiCatalogEntry entry) async {
    if (!_current) return;
    final result = await Navigator.of(context).push<String>(MaterialPageRoute(
        builder: (_) => EmojiPackPreviewScreen(
            entry: entry,
            catalog: _catalog,
            manager: _manager,
            installation: _installed[entry.id],
            returnToPicker: widget.returnToPicker,
            recentManager: _recentManager)));
    if (!_current) return;
    await _reloadInstalled();
    if (!mounted || !_current) return;
    if (result != null) Navigator.of(context).pop(result);
  }

  @override
  void dispose() {
    _search.dispose();
    _previewToken?.cancel('关闭商城');
    if (!_catalogUnavailable) {
      _recentManager.removeListener(_sessionChanged);
      _manager.removeListener(_changed);
      for (final id in _manager.tasks.keys) {
        _manager.pause(id);
      }
    }
    super.dispose();
  }

  Future<void> _viewImage(EmojiCatalogEntry entry, String id) async {
    _previewToken?.cancel('切换表情');
    final token = _previewToken = CancelToken();
    final generation = _generation;
    setState(() => _viewing = (entry.id, id));
    try {
      final manifest = await _catalog.manifest(entry, token);
      if (!mounted ||
          !_current ||
          token.isCancelled ||
          generation != _generation ||
          ModalRoute.isCurrentOf(context) == false) {
        return;
      }
      final asset = manifest.assets.firstWhere((asset) => asset.id == id);
      setState(() => _viewing = null);
      await showEmojiPreview(context, _previewItem(_catalog, entry, asset),
          session: _recentManager, isCurrent: () => _current);
    } catch (_) {
      if (!mounted || !_current || token.isCancelled) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: const Text('预览加载失败'),
        action: SnackBarAction(
            label: '重试',
            onPressed: () {
              if (_current && generation == _generation) _viewImage(entry, id);
            }),
      ));
    } finally {
      if (_current && _previewToken == token && _viewing != null) {
        setState(() => _viewing = null);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_catalogUnavailable) {
      return const EmojiPageScaffold(
        title: '表情商城',
        body: Center(
            child: EmojiStateView(
          title: '当前连接不支持表情商城',
          detail: '下载需要 HTTPS 连接，返回表情管理仍可使用已有表情或导入本机图片。',
          icon: AppIcons.offline,
        )),
      );
    }
    final t = AppThemeTokens.of(context);
    final entries = (_entries ?? const <EmojiCatalogEntry>[])
        .where((entry) =>
            (_filter == 'all' || _filter == entry.source) &&
            (_query.isEmpty ||
                [entry.name, entry.authorName, ...entry.tags]
                    .any((value) => value.toLowerCase().contains(_query))))
        .toList();
    return EmojiPageScaffold(
      title: '表情商城',
      actions: [
        Padding(
            padding: const EdgeInsets.only(right: 15),
            child: DecoratedBox(
                decoration: BoxDecoration(
                    color: t.primaryContainer,
                    borderRadius: BorderRadius.circular(18)),
                child: Padding(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
                    child: Text('全部免费',
                        style: TextStyle(
                            color: t.onPrimaryContainer,
                            fontSize: 12,
                            fontWeight: FontWeight.w600))))),
      ],
      bodyHasCardSurfaces: true,
      body: !_current
          ? const EmojiStateView(title: '账号已切换，请返回')
          : AppRefreshIndicator(
              onRefresh: _load,
              child: LayoutBuilder(builder: (context, bounds) {
                final scale = MediaQuery.textScalerOf(context).scale(16) / 16;
                final columns =
                    bounds.maxWidth >= 720 && bounds.maxWidth >= 600 * scale
                        ? 2
                        : 1;
                return ListView.builder(
                  physics: const AlwaysScrollableScrollPhysics(),
                  keyboardDismissBehavior:
                      ScrollViewKeyboardDismissBehavior.onDrag,
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
                  itemCount: 1 + (entries.length / columns).ceil(),
                  itemBuilder: (context, index) {
                    if (index == 0) {
                      return Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            PackStoreSearch(
                              fieldKey: const ValueKey('emoji-store-search'),
                              controller: _search,
                              hint: '搜索包名、作者或标签',
                              instant: true,
                              onSearch: (query) =>
                                  setState(() => _query = query.toLowerCase()),
                            ),
                            PackStoreTabs(
                              items: const {
                                'all': '全部',
                                'official': '官方',
                                'community': '校园分享'
                              },
                              value: _filter,
                              onChanged: (value) =>
                                  setState(() => _filter = value),
                            ),
                            if (_error != null)
                              EmojiInlineError(
                                  message: '表情商城暂不可用，已有表情仍可使用', onRetry: _load),
                            if (_installationError)
                              EmojiInlineError(
                                  message: '本机安装状态读取失败',
                                  onRetry: _reloadInstalled),
                            if (!_manager.flags.officialPackDownload)
                              const Text('官方下载暂未开放，已有表情仍可使用。'),
                            if (_entries == null && _error == null)
                              const Padding(
                                  padding: EdgeInsets.all(AppSpacing.xxl),
                                  child: Center(
                                      child: CircularProgressIndicator()))
                            else if (_entries?.isEmpty == true)
                              const EmojiStateView(
                                  title: '暂无可下载的表情', detail: '稍后再来看看。')
                            else if (_entries != null && entries.isEmpty)
                              EmojiStateView(
                                  title: '没有符合条件的表情包',
                                  action: TextButton(
                                      onPressed: () => setState(() {
                                            _search.clear();
                                            _query = '';
                                            _filter = 'all';
                                          }),
                                      child: const Text('清除筛选'))),
                            const SizedBox(height: 5),
                          ]);
                    }
                    final start = (index - 1) * columns;
                    return Padding(
                      padding: const EdgeInsets.only(bottom: 12),
                      child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            for (var i = 0; i < columns; i++) ...[
                              if (i != 0) const SizedBox(width: 12),
                              Expanded(
                                  child: start + i < entries.length
                                      ? _tile(entries[start + i])
                                      : const SizedBox.shrink()),
                            ],
                          ]),
                    );
                  },
                );
              }),
            ),
    );
  }

  Widget _tile(EmojiCatalogEntry entry) {
    final tokens = AppThemeTokens.of(context);
    final previews = entry.mediaVersion == 0
        ? const <String>[]
        : entry.previewAssetIds.take(4).toList();
    final owner = entry.authorName.isEmpty
        ? entry.sourceLabel
        : '${entry.authorName} · ${entry.source == 'community' ? '已审核' : '官方'}';
    final installation = _installed[entry.id];
    void open() => _openPreview(entry);
    return EmojiContentCard(
        key: ValueKey((entry.id, entry.version)),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(children: [
              Expanded(
                  child: InkWell(
                onTap: open,
                borderRadius: BorderRadius.circular(AppShape.of(context).md),
                child: Row(children: [
                  _CatalogCover(
                      key:
                          ValueKey('${entry.id}:${entry.version}:$_generation'),
                      catalog: _catalog,
                      entry: entry),
                  const SizedBox(width: 10),
                  Expanded(
                      child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                        Text(entry.name,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                                fontSize: 16,
                                fontWeight: FontWeight.w600,
                                color: tokens.textPrimary)),
                        Text(owner,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                                fontSize: 12.5, color: tokens.textSecondary)),
                      ])),
                ]),
              )),
              const SizedBox(width: 6),
              ConstrainedBox(
                  constraints: BoxConstraints(
                      maxWidth: (MediaQuery.sizeOf(context).width * .32)
                          .clamp(94.0, 152.0)),
                  child: _PackAction(
                    key: ValueKey('emoji-quick-${entry.id}'),
                    entry: entry,
                    manager: _manager,
                    installation: installation,
                    compact: true,
                    ready: !_installationError,
                    current: () => _current,
                    returnToPicker: widget.returnToPicker,
                    onUse: () => Navigator.of(context).pop(entry.id),
                  )),
            ]),
            if (previews.isNotEmpty) ...[
              const SizedBox(height: 12),
              LayoutBuilder(builder: (context, size) {
                final side = ((size.maxWidth - 3 * 8) / 4).clamp(44.0, 120.0);
                return Wrap(spacing: 8, runSpacing: 8, children: [
                  for (final (index, id) in previews.indexed)
                    SizedBox.square(
                        dimension: side,
                        child: Material(
                          color: tokens.surfaceMuted,
                          clipBehavior: Clip.antiAlias,
                          borderRadius:
                              BorderRadius.circular(AppShape.of(context).md),
                          child: InkWell(
                            onTap: () => _viewImage(entry, id),
                            child: Padding(
                                padding: const EdgeInsets.all(4),
                                child: _viewing == (entry.id, id)
                                    ? const Center(
                                        child: CircularProgressIndicator(
                                            strokeWidth: 2))
                                    : Image.network(
                                        _catalogAssetUrl(_catalog, entry, id,
                                            thumbnail: true),
                                        fit: BoxFit.contain,
                                        semanticLabel:
                                            '${entry.name}，预览第 ${index + 1} 张',
                                        errorBuilder: (_, __, ___) => Icon(
                                            AppIcons.imageOff,
                                            color: tokens.textSecondary))),
                          ),
                        )),
                ]);
              }),
            ],
            const SizedBox(height: 8),
            InkWell(
                onTap: open,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(minHeight: 44),
                  child: Row(children: [
                    Expanded(
                        child: Text(
                            [
                              '${entry.assetCount} 个',
                              emojiBytesLabel(entry.totalSize),
                              ...entry.tags.take(2),
                            ].join(' · '),
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                                fontSize: 12.5, color: tokens.textSecondary))),
                    Icon(AppIcons.right,
                        size: 18, color: tokens.chevron),
                  ]),
                )),
            ListenableBuilder(
                listenable: _manager,
                builder: (context, _) {
                  final task = _manager.tasks[entry.id];
                  if (task == null ||
                      task.entry.version != entry.version ||
                      task.status == EmojiDownloadStatus.installed) {
                    return const SizedBox.shrink();
                  }
                  if (task.error != null) {
                    return Text(task.error!,
                        style: TextStyle(
                            color: Theme.of(context).colorScheme.error));
                  }
                  return LinearProgressIndicator(
                      value: task.status == EmojiDownloadStatus.installing ||
                              entry.totalSize == 0
                          ? null
                          : (task.receivedBytes / entry.totalSize).clamp(0, 1));
                }),
          ],
        ));
  }
}

class _CatalogCover extends StatefulWidget {
  const _CatalogCover({super.key, required this.catalog, required this.entry});
  final EmojiPackCatalogRepository catalog;
  final EmojiCatalogEntry entry;
  @override
  State<_CatalogCover> createState() => _CatalogCoverState();
}

class _CatalogCoverState extends State<_CatalogCover> {
  final CancelToken _token = CancelToken();
  late final Future<EmojiPackManifest> _manifest;
  @override
  void initState() {
    super.initState();
    if (widget.entry.mediaVersion == 0) {
      _manifest = widget.catalog.manifest(widget.entry, _token);
    }
  }

  @override
  void dispose() {
    _token.cancel('封面已离开');
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.entry.mediaVersion > 0
      ? EmojiCover(
          label: '${widget.entry.name}封面',
          image: NetworkImage(_coverUrl(widget.catalog, widget.entry)))
      : FutureBuilder<EmojiPackManifest>(
          future: _manifest,
          builder: (context, snapshot) {
            final assets = snapshot.data?.assets;
            return EmojiCover(
                label: '${widget.entry.name}封面',
                image: _legacyCover(widget.catalog, widget.entry, assets));
          });
}

class EmojiPackPreviewScreen extends StatefulWidget {
  const EmojiPackPreviewScreen(
      {super.key,
      required this.entry,
      required this.catalog,
      required this.manager,
      this.returnToPicker = true,
      this.installedVersion,
      this.installation,
      this.recentManager});
  final EmojiCatalogEntry entry;
  final EmojiPackCatalogRepository catalog;
  final EmojiPackDownloadManager manager;
  final int? installedVersion;
  final bool returnToPicker;
  final EmojiPackInstallation? installation;
  final EmojiRecentManager? recentManager;
  @override
  State<EmojiPackPreviewScreen> createState() => _EmojiPackPreviewScreenState();
}

class _EmojiPackPreviewScreenState extends State<EmojiPackPreviewScreen> {
  late final EmojiRecentManager _recentManager;
  late final String? _account;
  EmojiPackManifest? _manifest;
  Object? _error;
  CancelToken? _manifestToken;
  bool _invalidated = false;
  bool get _current =>
      mounted && !_invalidated && _account == _recentManager.userId;

  @override
  void initState() {
    super.initState();
    _recentManager = widget.recentManager ?? EmojiRecentManager.instance;
    _account = _recentManager.userId;
    _recentManager.addListener(_sessionChanged);
    unawaited(_loadManifest());
  }

  void _sessionChanged() {
    if (_account == _recentManager.userId) return;
    _invalidated = true;
    _manifestToken?.cancel('账号已切换');
    widget.manager.pause(widget.entry.id);
    if (mounted) setState(() => _manifest = null);
  }

  @override
  void dispose() {
    _manifestToken?.cancel('预览页面已关闭');
    _recentManager.removeListener(_sessionChanged);
    super.dispose();
  }

  Future<void> _loadManifest() async {
    if (!_current) return;
    _manifestToken?.cancel('重新加载预览');
    final token = CancelToken();
    _manifestToken = token;
    setState(() {
      _manifest = null;
      _error = null;
    });
    try {
      final manifest = await widget.catalog.manifest(widget.entry, token);
      if (_current && !token.isCancelled) setState(() => _manifest = manifest);
    } catch (error) {
      if (_current && !token.isCancelled) setState(() => _error = error);
    }
  }

  @override
  Widget build(BuildContext context) => EmojiPageScaffold(
        title: _current ? widget.entry.name : '表情预览',
        bodyHasCardSurfaces: true,
        body: !_current
            ? const EmojiStateView(title: '账号已切换，请返回')
            : ListView(
                padding: const EdgeInsets.all(AppSpacing.lg),
                children: [
                  EmojiContentCard(
                      child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                        EmojiPackRow(
                            name: widget.entry.name,
                            detail:
                                '${widget.entry.assetCount} 个表情 · ${emojiBytesLabel(widget.entry.totalSize)}',
                            status: widget.entry.sourceLabel,
                            cover: EmojiCover(
                                size: 72,
                                image: widget.entry.mediaVersion > 0
                                    ? NetworkImage(
                                        _coverUrl(widget.catalog, widget.entry))
                                    : _legacyCover(widget.catalog, widget.entry,
                                        _manifest?.assets))),
                        if (widget.entry.description.isNotEmpty)
                          Padding(
                              padding: const EdgeInsets.symmetric(
                                  vertical: AppSpacing.sm),
                              child: Text(widget.entry.description)),
                        if (widget.entry.authorName.isNotEmpty)
                          Text('创作者：${widget.entry.authorName}'),
                        if (widget.entry.tags.isNotEmpty)
                          Text(widget.entry.tags.join(' · ')),
                        Text('版本 ${widget.entry.version}',
                            style: Theme.of(context)
                                .textTheme
                                .bodySmall
                                ?.copyWith(color: emojiMuted(context))),
                      ])),
                  const EmojiSectionHeader(title: '表情内容', detail: '点开查看原图或动图'),
                  if (_error != null)
                    EmojiStateView(
                        title: '预览加载失败',
                        detail: '请检查网络后重试。',
                        icon: AppIcons.offline,
                        action: OutlinedButton(
                            onPressed: _loadManifest, child: const Text('重试')))
                  else if (_manifest == null)
                    const Padding(
                        padding: EdgeInsets.all(AppSpacing.xxl),
                        child: Center(child: CircularProgressIndicator()))
                  else if (_manifest!.assets.isEmpty)
                    const EmojiStateView(title: '这个表情包还没有内容')
                  else
                    EmojiPreviewGrid(
                        key: ValueKey('emoji-pack-preview-${widget.entry.id}'),
                        shrinkWrap: true,
                        items: [
                          for (final asset in _manifest!.assets)
                            _previewItem(widget.catalog, widget.entry, asset),
                        ],
                        onSelected: (item) => showEmojiPreview(context, item,
                            session: _recentManager,
                            isCurrent: () => _current)),
                ],
              ),
        bottomNavigationBar: _current
            ? _PackAction(
                manager: widget.manager,
                entry: widget.entry,
                installation: widget.installation,
                installedVersion: widget.installedVersion,
                current: () => _current,
                ready: _manifest != null,
                returnToPicker: widget.returnToPicker,
                onUse: () => Navigator.of(context).pop(widget.entry.id))
            : null,
      );
}

/// 列表和详情共享同一套状态转换，避免损坏、停用和升级时出现相互冲突的操作。
class _PackAction extends StatefulWidget {
  const _PackAction(
      {super.key,
      required this.manager,
      required this.entry,
      required this.installation,
      required this.current,
      required this.ready,
      required this.returnToPicker,
      required this.onUse,
      this.compact = false,
      this.installedVersion});
  final EmojiPackDownloadManager manager;
  final EmojiCatalogEntry entry;
  final EmojiPackInstallation? installation;
  final bool Function() current;
  final bool ready;
  final bool returnToPicker;
  final VoidCallback onUse;
  final bool compact;
  final int? installedVersion;

  @override
  State<_PackAction> createState() => _PackActionState();
}

class _PackActionState extends State<_PackAction> {
  EmojiDownloadTask? _initialTask;
  bool _initialTaskInstalled = false;
  bool _using = false;
  String? _actionError;

  @override
  void initState() {
    super.initState();
    _initialTask = widget.manager.tasks[widget.entry.id];
    _initialTaskInstalled =
        _initialTask?.status == EmojiDownloadStatus.installed;
  }

  Future<void> _use() async {
    if (!mounted || !widget.current() || _using) return;
    setState(() {
      _using = true;
      _actionError = null;
    });
    try {
      final packs = await widget.manager.store.load();
      if (!mounted || !widget.current()) return;
      final matches = packs.where((pack) =>
          pack.packId == widget.entry.id &&
          pack.version == widget.entry.version &&
          pack.status == EmojiPackInstallStatus.installed);
      if (matches.isEmpty) throw StateError('本机安装尚不可用，请重新下载');
      if (!matches.first.enabled) {
        await widget.manager.store.setEnabled(widget.entry.id, true);
      }
      if (!mounted || !widget.current()) return;
      widget.onUse();
    } catch (error) {
      if (mounted && widget.current()) {
        setState(() => _actionError =
            error is StateError ? error.message.toString() : '启用表情未完成，请重试');
      }
    } finally {
      if (mounted && widget.current()) setState(() => _using = false);
    }
  }

  Future<void> _start() async {
    if (!mounted || !widget.current()) return;
    setState(() => _actionError = null);
    try {
      await widget.manager.start(widget.entry);
    } catch (_) {
      if (mounted && widget.current()) {
        setState(() => _actionError = '下载未完成，请重试');
      }
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
      listenable: widget.manager,
      builder: (context, _) => _downloadAction(context));

  Widget _downloadAction(BuildContext context) {
    final latest = widget.manager.tasks[widget.entry.id];
    final different =
        latest != null && latest.entry.version != widget.entry.version;
    final oldBusy = different &&
        (latest.status == EmojiDownloadStatus.downloading ||
            latest.status == EmojiDownloadStatus.installing);
    final task = different ? null : latest;
    // 恢复出来的旧 installed 任务不能掩盖损坏；本次新任务完成才解除修复态。
    final completedNow = task?.status == EmojiDownloadStatus.installed &&
        task?.entry.version == widget.entry.version &&
        (!identical(task, _initialTask) || !_initialTaskInstalled);
    final damaged =
        widget.installation?.status == EmojiPackInstallStatus.damaged &&
            !completedNow;
    final installedVersion =
        widget.installation?.version ?? widget.installedVersion;
    final installed =
        !damaged && (installedVersion == widget.entry.version || completedNow);
    final downloading = task?.status == EmojiDownloadStatus.downloading;
    final installing = task?.status == EmojiDownloadStatus.installing;
    final paused = task?.status == EmojiDownloadStatus.paused;
    final label = installed
        ? widget.installation?.enabled == false
            ? '启用并使用'
            : widget.returnToPicker
                ? '返回使用'
                : '返回管理'
        : downloading
            ? '暂停下载'
            : installing
                ? '校验并安装中…'
                : paused
                    ? '继续下载并安装'
                    : task?.status == EmojiDownloadStatus.failed
                        ? '重试下载'
                        : damaged
                            ? '重新下载并修复'
                            : installedVersion == null
                                ? '免费下载并添加'
                                : '更新到 v${widget.entry.version}';
    final disabled = _using ||
        oldBusy ||
        installing ||
        (!installed &&
            (!widget.ready || !widget.manager.flags.officialPackDownload));
    final onAction = disabled
        ? null
        : installed
            ? _use
            : downloading
                ? () => widget.manager.pause(widget.entry.id)
                : _start;
    if (widget.compact) {
      final short = oldBusy
          ? '旧版处理中'
          : installed
              ? widget.installation?.enabled == false
                  ? '启用'
                  : widget.returnToPicker
                      ? '使用'
                      : '已添加'
              : downloading
                  ? '暂停'
                  : installing
                      ? '安装中'
                      : paused
                          ? '继续'
                          : task?.status == EmojiDownloadStatus.failed
                              ? '重试'
                              : damaged
                                  ? '修复'
                                  : installedVersion != null
                                      ? '更新'
                                      : '免费添加';
      return Column(mainAxisSize: MainAxisSize.min, children: [
        FilledButton.tonal(
          style: FilledButton.styleFrom(
              minimumSize: const Size(64, 44),
              padding: const EdgeInsets.symmetric(horizontal: 12)),
          onPressed: onAction,
          child: Text(short, style: const TextStyle(fontSize: 13)),
        ),
        if (_actionError != null)
          Text('操作失败',
              style: TextStyle(color: Theme.of(context).colorScheme.error)),
      ]);
    }
    return DecoratedBox(
      decoration: BoxDecoration(
          color: emojiSurface(context),
          border: Border(
              top: BorderSide(
                  color: appCardDividerColor(context, emojiBorder(context))))),
      child: SafeArea(
          top: false,
          child: Padding(
              padding: const EdgeInsets.all(AppSpacing.lg),
              child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (!installed &&
                        !widget.manager.flags.officialPackDownload)
                      const Padding(
                          padding: EdgeInsets.only(bottom: AppSpacing.sm),
                          child: Text('官方下载暂未开放，已有表情仍可使用。')),
                    if (downloading || paused || installing) ...[
                      Text(
                          installing
                              ? '下载完成，正在校验并安装'
                              : '${paused ? '已暂停' : '正在下载'} · ${emojiBytesLabel(task!.receivedBytes)} / ${emojiBytesLabel(widget.entry.totalSize)}',
                          style: Theme.of(context)
                              .textTheme
                              .bodySmall
                              ?.copyWith(color: emojiMuted(context))),
                      const SizedBox(height: AppSpacing.sm),
                      LinearProgressIndicator(
                          value: installing || widget.entry.totalSize == 0
                              ? null
                              : (task!.receivedBytes / widget.entry.totalSize)
                                  .clamp(0, 1)),
                      const SizedBox(height: AppSpacing.md),
                    ],
                    if (_actionError != null || task?.error != null || damaged)
                      Padding(
                          padding: const EdgeInsets.only(bottom: AppSpacing.sm),
                          child: Text(
                              _actionError ?? task?.error ?? '本机文件损坏，重新下载可以修复。',
                              style: Theme.of(context)
                                  .textTheme
                                  .bodySmall
                                  ?.copyWith(
                                      color: Theme.of(context)
                                          .colorScheme
                                          .error))),
                    FilledButton(
                        onPressed: onAction,
                        style: FilledButton.styleFrom(
                            minimumSize: const Size.fromHeight(48)),
                        child: _using
                            ? const SizedBox(
                                width: 20,
                                height: 20,
                                child:
                                    CircularProgressIndicator(strokeWidth: 2))
                            : Text(oldBusy ? '上一版本处理中…' : label)),
                  ]))),
    );
  }
}
