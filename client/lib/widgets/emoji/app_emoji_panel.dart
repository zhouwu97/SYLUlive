import 'dart:async';
import 'dart:io';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../../providers/theme_provider.dart';
import '../app_card.dart';

import '../../config/api_constants.dart';
import '../../features/emoji/application/emoji_recent_manager.dart';
import '../../features/emoji/adapters/favorite_item_adapter.dart';
import '../../features/emoji/domain/emoji_recent_record.dart';
import '../../features/emoji/presentation/emoji_management_screen.dart';
import '../../features/emoji/data/emoji_pack_runtime.dart';
import '../../features/emoji/data/emoji_pack_local_store.dart';
import '../../features/emoji/domain/emoji_pack_installation.dart';
import '../../features/emoji/domain/emoji_pack.dart';
import '../../features/emoji/domain/emoji_asset_ref.dart';
import '../../features/emoji/domain/emoji_pack_manifest.dart';
import '../../services/emoji_favorite_repository.dart';
import '../../services/emoji_favorite_service.dart';
import '../../theme/app_colors.dart';
import '../../theme/app_motion.dart';
import '../../theme/app_radius.dart';
import '../../theme/app_spacing.dart';
import '../../features/emoji/presentation/emoji_ui.dart';
import '../../features/emoji/presentation/emoji_local_thumbnail.dart';
import '../../utils/private_message_media_cache.dart';
import 'emoji_catalog.dart';
import 'sticker_catalog.dart';

/// 内嵌式表情选择面板。
///
/// 页面从左到右依次为收藏、普通 Emoji 和各个表情包。点击底部标签或
/// 横向滑动都能切换页面；具体发送策略由聊天或评论页面决定。
class AppEmojiPanel extends StatefulWidget {
  final ValueChanged<String> onEmojiSelected;
  final VoidCallback onBackspace;
  final ValueChanged<AppSticker>? onStickerSelected;
  final ValueChanged<EmojiFavoriteItem>? onFavoriteImageSelected;
  final VoidCallback? onAddImage;
  final ValueChanged<EmojiFavoriteItem>? onFavoriteRemoved;
  final ValueChanged<EmojiFavoriteItem>? onFavoriteUndo;
  final Map<String, String> favoriteImageHeaders;
  final bool enabled;

  /// 评论输入栏已提供连续玻璃底面，内嵌时只绘制面板内容。
  final bool embedded;
  final EmojiFavoriteService? favoriteService;
  final EmojiRecentManager? recentManager;
  final void Function(String path, EmojiAssetRef asset)? onPackAssetSelected;

  const AppEmojiPanel({
    super.key,
    required this.onEmojiSelected,
    required this.onBackspace,
    this.onStickerSelected,
    this.onFavoriteImageSelected,
    this.onAddImage,
    this.onFavoriteRemoved,
    this.onFavoriteUndo,
    this.favoriteImageHeaders = const <String, String>{},
    this.enabled = true,
    this.embedded = false,
    this.favoriteService,
    this.recentManager,
    this.onPackAssetSelected,
  });

  @override
  State<AppEmojiPanel> createState() => _AppEmojiPanelState();
}

class _AppEmojiPanelState extends State<AppEmojiPanel> {
  static const int _favoriteTabIndex = 0;
  static const int _emojiTabIndex = 1;
  static const int _recentTabIndex = 2;
  static const int _stickerTabStartIndex = 3;

  late final PageController _pageController;
  late final ScrollController _tabScrollController;
  late final EmojiFavoriteService _favoriteService;
  late final EmojiRecentManager _recentManager;
  List<EmojiRecentRecord> _recent = const [];
  Object? _recentError;
  bool _recentLoading = true;
  int _recentGeneration = 0;
  int _packGeneration = 0;
  String? _displayedAccount;
  String? _favoriteAccount;
  int _accountEpoch = 0;
  int _tabSelectionGeneration = 0;
  EmojiPackLocalStore? _packStore;
  List<EmojiPackInstallation> _installedPacks = const [];
  final Map<String, String> _packQueries = {};
  int get _installedTabStart =>
      _stickerTabStartIndex +
      (widget.onStickerSelected == null ? 0 : appStickerGroups.length);

  int _tabIndex = _favoriteTabIndex;
  bool _initialTabResolved = false;
  List<EmojiFavoriteItem> _favorites = const [];
  bool _favoritesLoading = true;
  String? _favoritesError;
  int _favoritesGeneration = 0;
  String? _packsError;

  int get _tabCount => _installedTabStart + _installedPacks.length;

  (EmojiPackInstallation, EmojiManifestAsset)? _installedSticker(String? id) {
    if (id == null || id.isEmpty) return null;
    for (final pack in _installedPacks) {
      for (final asset in pack.manifest.assets) {
        if (asset.id == id) return (pack, asset);
      }
    }
    return null;
  }

  List<EmojiFavoriteItem> get _visibleFavorites => _favorites.where((item) {
        if (item.type == EmojiFavoriteType.image) {
          return item.imageUrl?.isNotEmpty == true || item.fileId != null;
        }
        return appStickerById(item.stickerId) != null ||
            _installedSticker(item.stickerId) != null;
      }).toList(growable: false);

  @override
  void initState() {
    super.initState();
    _pageController = PageController();
    _tabScrollController = ScrollController();
    _favoriteService = widget.favoriteService ?? EmojiFavoriteService.instance;
    _favoriteAccount = _favoriteService.userId;
    _favoriteService.addListener(_handleFavoritesChanged);
    _recentManager = widget.recentManager ?? EmojiRecentManager.instance;
    _recentManager.addListener(_handleRecentChanged);
    _displayedAccount = _recentManager.userId;
    if (widget.onPackAssetSelected != null) unawaited(_loadInstalledPacks());
    unawaited(_loadRecent());
    unawaited(_loadFavorites());
  }

  @override
  void dispose() {
    _recentManager.removeListener(_handleRecentChanged);
    _favoriteService.removeListener(_handleFavoritesChanged);
    _pageController.dispose();
    _tabScrollController.dispose();
    super.dispose();
  }

  void _handleFavoritesChanged() {
    if (_favoriteService.userId != _favoriteAccount) {
      _favoriteAccount = _favoriteService.userId;
      _accountEpoch++;
      _favoritesGeneration++;
      _favorites = const [];
      _favoritesLoading = true;
      _favoritesError = null;
      ScaffoldMessenger.maybeOf(context)?.hideCurrentSnackBar();
    }
    unawaited(_loadFavorites());
  }

  void _handleRecentChanged() {
    if (_displayedAccount != _recentManager.userId) {
      _accountEpoch++;
      _tabSelectionGeneration++;
      _displayedAccount = _recentManager.userId;
      _favorites = const [];
      _favoritesLoading = true;
      _favoritesError = null;
      _favoritesGeneration++;
      _installedPacks = const [];
      _packQueries.clear();
      _packStore = null;
      _packsError = null;
      unawaited(_loadFavorites());
      if (widget.onPackAssetSelected != null) unawaited(_loadInstalledPacks());
    }
    // 账号切换后立即丢弃旧视图，异步加载结果也必须属于当前代次。
    if (mounted) {
      setState(() {
        _recent = const [];
        _recentLoading = true;
      });
    }
    unawaited(_loadRecent());
  }

  Future<void> _loadInstalledPacks() async {
    final generation = ++_packGeneration;
    try {
      final store = await EmojiPackRuntime.forAccount(_recentManager.userId);
      final packs = await store.load();
      if (!mounted || generation != _packGeneration) return;
      setState(() {
        _packStore = store;
        _installedPacks = packs
            .where((p) =>
                p.enabled && p.status == EmojiPackInstallStatus.installed)
            .where((p) => p.packId != appStickerGroups.first.id)
            .toList();
        _packsError = null;
      });
      if (_tabIndex >= _tabCount && _pageController.hasClients) {
        _pageController.jumpToPage(_emojiTabIndex);
      }
    } catch (_) {
      if (mounted && generation == _packGeneration) {
        setState(() => _packsError = '已安装表情尚未读取，其他表情仍可使用');
      }
    }
  }

  Widget _buildInstalledGrid(EmojiPackInstallation pack) {
    final query = (_packQueries[pack.packId] ?? '').trim().toLowerCase();
    final assets = pack.manifest.assets
        .where((asset) => asset.name.toLowerCase().contains(query))
        .toList();
    return Column(children: [
      Padding(
          padding: const EdgeInsets.fromLTRB(
              AppSpacing.md, AppSpacing.sm, AppSpacing.md, 0),
          child: TextFormField(
              key: ValueKey('emoji-search-${pack.packId}'),
              initialValue: _packQueries[pack.packId] ?? '',
              enabled: widget.enabled,
              onChanged: (value) =>
                  setState(() => _packQueries[pack.packId] = value),
              decoration: const InputDecoration(
                  isDense: true,
                  labelText: '搜索当前表情包',
                  hintText: '输入表情的对应文字',
                  prefixIcon: Icon(Icons.search)))),
      Expanded(
          child: assets.isEmpty
              ? const Center(child: Text('没有找到对应表情，试试其他文字'))
              : GridView.builder(
                  padding: const EdgeInsets.all(AppSpacing.md),
                  gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                      maxCrossAxisExtent: 84,
                      mainAxisExtent: 88,
                      mainAxisSpacing: AppSpacing.sm,
                      crossAxisSpacing: AppSpacing.sm),
                  itemCount: assets.length,
                  itemBuilder: (context, index) =>
                      _buildPackCell(pack, assets[index])))
    ]);
  }

  Widget _buildPackCell(EmojiPackInstallation pack, EmojiManifestAsset asset) {
    return Semantics(
        button: true,
        label: asset.name,
        child: Tooltip(
            message: asset.name,
            excludeFromSemantics: true,
            child: InkWell(
                onTap: widget.enabled
                    ? () => _selectInstalledSticker(pack, asset)
                    : null,
                borderRadius: BorderRadius.circular(AppRadius.md),
                child: Padding(
                    padding: const EdgeInsets.fromLTRB(3, 3, 3, 1),
                    child: Column(children: [
                      Expanded(
                          child: Image(
                              image: emojiInstalledThumbnail(
                                  _packStore!, pack, asset),
                              fit: BoxFit.contain,
                              errorBuilder: (_, __, ___) =>
                                  const Icon(Icons.broken_image_outlined))),
                      const SizedBox(height: 2),
                      ExcludeSemantics(
                          child: _stickerLabel(context, asset.name,
                              Theme.of(context).colorScheme.onSurfaceVariant)),
                    ])))));
  }

  Widget _stickerLabel(BuildContext context, String label, Color color) {
    return SizedBox(
      width: double.infinity,
      height: MediaQuery.textScalerOf(context).scale(14).clamp(14, 20),
      child: FittedBox(
        fit: BoxFit.scaleDown,
        child: Text(label,
            maxLines: 1, style: TextStyle(fontSize: 11, color: color)),
      ),
    );
  }

  File _installedStickerFile(
          EmojiPackInstallation pack, EmojiManifestAsset asset) =>
      File(
          '${_packStore!.versionDirectory(pack.packId, pack.version).path}/${asset.path}');

  void _selectInstalledSticker(
      EmojiPackInstallation pack, EmojiManifestAsset asset) {
    final namespace = pack.trustLevel == EmojiPackTrustLevel.serverOfficial
        ? 'official'
        : 'local';
    widget.onPackAssetSelected?.call(
        _installedStickerFile(pack, asset).path,
        EmojiAssetRef(
            assetKey: '$namespace:${pack.packId}:${asset.id}',
            packId: pack.packId,
            contentHash: asset.sha256,
            width: asset.width,
            height: asset.height,
            mimeType: asset.mimeType));
  }

  Future<void> _loadRecent() async {
    final generation = ++_recentGeneration;
    try {
      final records = await _recentManager.load();
      if (!mounted || generation != _recentGeneration) return;
      setState(() {
        _recent = records;
        _recentLoading = false;
        _recentError = null;
      });
    } catch (error) {
      if (!mounted || generation != _recentGeneration) return;
      setState(() {
        _recentError = error;
        _recentLoading = false;
      });
    }
  }

  Widget _buildRecentGrid(Color muted) {
    if (_recentLoading) return const Center(child: CircularProgressIndicator());
    if (_recentError != null) {
      return Center(
          child: TextButton(
              onPressed: _loadRecent, child: const Text('读取失败，点击重试')));
    }
    final favorites = <String, EmojiFavoriteItem>{};
    final installed = <String, (EmojiPackInstallation, EmojiManifestAsset)>{};
    for (final pack in _installedPacks) {
      final namespace = pack.trustLevel == EmojiPackTrustLevel.serverOfficial
          ? 'official'
          : 'local';
      for (final asset in pack.manifest.assets) {
        installed['$namespace:${pack.packId}:${asset.id}'] = (pack, asset);
      }
    }
    for (final item in _favorites) {
      try {
        favorites[FavoriteItemAdapter().adapt(item).key.serialized] = item;
      } on FormatException {
        continue;
      }
    }
    final records = _recent
        .where((e) =>
            e.key.namespace == 'unicode' ||
            (e.key.namespace == 'builtin' &&
                (appStickerById(e.key.assetId) != null ||
                    _installedSticker(e.key.assetId) != null)) ||
            favorites.containsKey(e.assetKey) ||
            installed.containsKey(e.assetKey))
        .toList();
    if (records.isEmpty) return const Center(child: Text('发送表情后会显示在这里'));
    return Column(children: [
      Align(
          alignment: Alignment.centerRight,
          child: TextButton(
              onPressed: widget.enabled
                  ? () async {
                      try {
                        await _recentManager.clear();
                      } catch (_) {
                        if (mounted) {
                          ScaffoldMessenger.maybeOf(context)?.showSnackBar(
                              const SnackBar(content: Text('清空失败，请重试')));
                        }
                      }
                    }
                  : null,
              child: const Text('清空最近'))),
      Expanded(
          child: GridView.builder(
        key: const ValueKey('emoji-recent-grid'),
        padding: const EdgeInsets.all(12),
        gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
            maxCrossAxisExtent: 66,
            mainAxisExtent: 64,
            crossAxisSpacing: 8,
            mainAxisSpacing: 8),
        itemCount: records.length,
        itemBuilder: (context, index) {
          final record = records[index];
          final installedAsset = installed[record.assetKey] ??
              (record.key.namespace == 'builtin'
                  ? _installedSticker(record.key.assetId)
                  : null);
          if (installedAsset != null) {
            return _buildPackCell(installedAsset.$1, installedAsset.$2);
          }
          final favorite = favorites[record.assetKey];
          if (favorite != null) {
            return _buildFavoriteCell(favorite, muted, allowRemove: false);
          }
          final sticker = record.key.namespace == 'builtin'
              ? appStickerById(record.key.assetId)
              : null;
          return Semantics(
              button: true,
              label: sticker?.label ?? record.key.assetId,
              child: InkWell(
                  onTap: !widget.enabled
                      ? null
                      : () {
                          if (sticker != null) {
                            widget.onStickerSelected?.call(sticker);
                          } else {
                            widget.onEmojiSelected(record.key.assetId);
                          }
                        },
                  child: Center(
                      child: sticker == null
                          ? Text(record.key.assetId,
                              style: const TextStyle(fontSize: 28))
                          : Image.asset(sticker.thumbnailAsset,
                              fit: BoxFit.contain))));
        },
      )),
    ]);
  }

  Future<void> _loadFavorites({bool sync = false}) async {
    final generation = ++_favoritesGeneration;
    final account = _favoriteService.userId;
    try {
      if (sync) await _favoriteService.syncFromServer();
      final favorites = await _favoriteService.load();
      if (mounted &&
          generation == _favoritesGeneration &&
          account == _favoriteService.userId) {
        setState(() {
          _favorites = favorites;
          _favoritesLoading = false;
          _favoritesError = _favoriteService.syncErrorMessage;
          if (!_initialTabResolved) {
            _initialTabResolved = true;
            if (_visibleFavorites.isEmpty && _tabIndex == _favoriteTabIndex) {
              _tabIndex = _emojiTabIndex;
              if (_pageController.hasClients) {
                _pageController.jumpToPage(_emojiTabIndex);
              }
            }
          }
        });
      }
    } catch (error) {
      // 平台偏好存储不可用时（例如桌面/纯 Flutter 测试环境），
      // 表情面板仍应可用，只降级为空收藏，不让异步异常污染页面。
      debugPrint('读取表情收藏失败，使用空收藏: $error');
      if (mounted &&
          generation == _favoritesGeneration &&
          account == _favoriteService.userId) {
        setState(() {
          _favoritesLoading = false;
          _favoritesError = '读取收藏失败，请重试';
          if (!_initialTabResolved) {
            _initialTabResolved = true;
            if (_tabIndex == _favoriteTabIndex) {
              _tabIndex = _emojiTabIndex;
              if (_pageController.hasClients) {
                _pageController.jumpToPage(_emojiTabIndex);
              }
            }
          }
        });
      }
    }
  }

  void _selectTab(int index) {
    if (index < 0 || index >= _tabCount) return;
    final generation = ++_tabSelectionGeneration;
    _initialTabResolved = true;
    // 等新包完成布局后定位，避免旧边界截断分页，并同步标题与标签。
    if (index >= _installedTabStart) {
      setState(() => _tabIndex = index);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted ||
            generation != _tabSelectionGeneration ||
            !_pageController.hasClients ||
            index >= _tabCount) {
          return;
        }
        _pageController.jumpToPage(index);
        _handlePageChanged(index);
      });
      return;
    }
    if (MediaQuery.disableAnimationsOf(context)) {
      _pageController.jumpToPage(index);
      return;
    }
    _pageController.animateToPage(
      index,
      duration: AppMotion.tab,
      curve: AppMotion.incoming,
    );
  }

  void _handlePageChanged(int index) {
    setState(() => _tabIndex = index);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_tabScrollController.hasClients) return;
      final target = (index * 46.0 - 50.0).clamp(
        0.0,
        _tabScrollController.position.maxScrollExtent,
      );
      if (MediaQuery.disableAnimationsOf(context)) {
        _tabScrollController.jumpTo(target);
        return;
      }
      _tabScrollController.animateTo(
        target,
        duration: AppMotion.fast,
        curve: AppMotion.incoming,
      );
    });
  }

  Future<void> _toggleStickerFavorite(AppSticker sticker) async {
    if (!widget.enabled) return;
    final account = _favoriteService.userId;
    final epoch = _accountEpoch;
    try {
      final added = await _favoriteService.toggleSticker(sticker.id);
      if (mounted && _favoriteSessionCurrent(account, epoch)) {
        _showFavoriteFeedback(added);
      }
    } on EmojiFavoriteException catch (error) {
      if (mounted && _favoriteSessionCurrent(account, epoch)) {
        ScaffoldMessenger.maybeOf(context)
            ?.showSnackBar(SnackBar(content: Text(error.message)));
      }
    }
  }

  Future<void> _removeFavorite(EmojiFavoriteItem item) async {
    if (!widget.enabled) return;
    final account = _favoriteService.userId;
    final epoch = _accountEpoch;
    final index = _favorites.indexWhere((entry) => entry.key == item.key);
    try {
      await _favoriteService.remove(item);
    } on EmojiFavoriteException catch (error) {
      if (mounted && _favoriteSessionCurrent(account, epoch)) {
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(
          SnackBar(content: Text(error.message)),
        );
      }
      return;
    }
    if (!mounted || !_favoriteSessionCurrent(account, epoch)) return;
    widget.onFavoriteRemoved?.call(item);
    final messenger = ScaffoldMessenger.maybeOf(context);
    if (messenger == null) return;
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: const Text('已从收藏移除'),
          duration: const Duration(seconds: 3),
          behavior: SnackBarBehavior.floating,
          margin: const EdgeInsets.fromLTRB(16, 0, 16, 16),
          action: SnackBarAction(
            label: '撤销',
            onPressed: () {
              if (mounted && _favoriteSessionCurrent(account, epoch)) {
                unawaited(_undoFavorite(item, index));
              }
            },
          ),
        ),
      );
  }

  Future<void> _undoFavorite(EmojiFavoriteItem item, int index) async {
    final account = _favoriteService.userId;
    final epoch = _accountEpoch;
    try {
      await _favoriteService.undo(item, index: index);
    } on EmojiFavoriteException catch (error) {
      if (mounted && _favoriteSessionCurrent(account, epoch)) {
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(
          SnackBar(content: Text(error.message)),
        );
      }
      return;
    } catch (error) {
      if (mounted && _favoriteSessionCurrent(account, epoch)) {
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(
          const SnackBar(content: Text('撤销收藏失败')),
        );
      }
      debugPrint('撤销表情收藏失败: $error');
      return;
    }
    if (!mounted || !_favoriteSessionCurrent(account, epoch)) return;
    widget.onFavoriteUndo?.call(item);
    _showFavoriteFeedback(true);
  }

  bool _favoriteSessionCurrent(String? account, int epoch) =>
      mounted && epoch == _accountEpoch && account == _favoriteService.userId;

  void _showFavoriteFeedback(bool added) {
    if (Scaffold.maybeOf(context) == null) return;
    final messenger = ScaffoldMessenger.of(context);
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(added ? '已添加到收藏' : '已取消收藏'),
          duration: const Duration(milliseconds: 900),
        ),
      );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final surface =
        isDark ? AppColors.composerSurfaceDark : AppColors.composerSurfaceLight;
    final muted = emojiMuted(context);

    final content = Column(
      children: [
        _buildPanelHeader(muted),
        if (_packsError != null)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: AppSpacing.md),
            child: EmojiInlineError(
                message: _packsError!, onRetry: () => _loadInstalledPacks()),
          ),
        Expanded(
          child: PageView.builder(
            key: const ValueKey('emoji-page-view'),
            controller: _pageController,
            itemCount: _tabCount,
            onPageChanged: _handlePageChanged,
            itemBuilder: (context, index) {
              if (index == _favoriteTabIndex) {
                return _buildFavoriteGrid(muted);
              }
              if (index == _emojiTabIndex) {
                return _buildEmojiGrid();
              }
              if (index == _recentTabIndex) return _buildRecentGrid(muted);
              if (index >= _installedTabStart) {
                return _buildInstalledGrid(
                    _installedPacks[index - _installedTabStart]);
              }
              return _buildStickerGrid(
                appStickerGroups[index - _stickerTabStartIndex],
                muted,
              );
            },
          ),
        ),
        _buildBottomTabs(theme, isDark, muted),
      ],
    );
    if (widget.embedded) {
      return Material(color: Colors.transparent, child: content);
    }
    return AppCardMaterial(
      key: const ValueKey('emoji-panel-surface'),
      followCardOpacity: false,
      color: surface,
      borderRadius: BorderRadius.zero,
      clipBehavior: Clip.hardEdge,
      child: content,
    );
  }

  Widget _buildPanelHeader(Color muted) {
    String title;
    int? count;
    Key? titleKey;
    if (_tabIndex == _favoriteTabIndex) {
      title = '收藏';
      count = _visibleFavorites.length;
    } else if (_tabIndex == _recentTabIndex) {
      title = '最近使用';
    } else if (_tabIndex == _emojiTabIndex) {
      title = '普通表情';
      count = appEmojiCatalog['表情']!.length;
    } else if (_tabIndex >= _installedTabStart && _tabIndex < _tabCount) {
      final pack = _installedPacks[_tabIndex - _installedTabStart];
      title = pack.name;
      titleKey = ValueKey('installed-pack-title-${pack.packId}');
      count = pack.manifest.assets.length;
    } else {
      final group = appStickerGroups[_tabIndex - _stickerTabStartIndex];
      title = group.name;
      titleKey = ValueKey('sticker-pack-title-${group.id}');
      count = group.items.length;
    }
    return Padding(
      padding: const EdgeInsets.fromLTRB(
          AppSpacing.md, AppSpacing.sm, AppSpacing.md, AppSpacing.xs),
      child: Row(children: [
        Expanded(
            child: Text(title,
                key: titleKey,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context)
                    .textTheme
                    .labelLarge
                    ?.copyWith(fontWeight: FontWeight.w600))),
        if (count != null)
          Text('共 $count 个',
              style: Theme.of(context)
                  .textTheme
                  .bodySmall
                  ?.copyWith(color: muted)),
      ]),
    );
  }

  Widget _buildFavoriteGrid(Color muted) {
    final favorites = _visibleFavorites;
    if (_favoritesLoading && favorites.isEmpty) {
      // 面板会被输入栏保留在 Offstage；静态加载提示不会在隐藏时持续驱动帧。
      return const Center(child: Text('正在读取收藏…'));
    }
    if (_favoritesError != null && favorites.isEmpty) {
      return Center(
          child: SingleChildScrollView(
              child: EmojiStateView(
        title: _favoritesError!,
        icon: Icons.cloud_off_outlined,
        action: TextButton(
            onPressed: widget.enabled ? () => _loadFavorites(sync: true) : null,
            child: const Text('重试')),
      )));
    }

    if (favorites.isEmpty) {
      return Center(
        child: SingleChildScrollView(
            child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 12),
          child: Column(
            key: const ValueKey('emoji-favorite-empty-state'),
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.favorite_border_rounded, size: 32, color: muted),
              const SizedBox(height: 8),
              Text(
                '暂无收藏的表情',
                style: TextStyle(
                  color: muted,
                  fontSize: 14,
                  fontWeight: FontWeight.w500,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                '长按图片或表情即可添加',
                style: TextStyle(
                  color: muted.withValues(alpha: 0.72),
                  fontSize: 12,
                ),
              ),
              const SizedBox(height: 16),
              OutlinedButton.icon(
                key: const ValueKey('emoji-add-image'),
                onPressed: widget.enabled ? widget.onAddImage : null,
                icon: const Icon(Icons.add_photo_alternate_outlined, size: 18),
                label: const Text('添加图片'),
                style: OutlinedButton.styleFrom(
                  foregroundColor: Theme.of(context).colorScheme.primary,
                  side: BorderSide(
                    color: Theme.of(context).colorScheme.outlineVariant,
                  ),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(AppRadius.md),
                  ),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 8,
                  ),
                ),
              ),
            ],
          ),
        )),
      );
    }

    return Column(
      children: [
        if (_favoritesError != null)
          Padding(
              padding: const EdgeInsets.symmetric(horizontal: AppSpacing.md),
              child: EmojiInlineError(
                  message: '收藏同步未完成，已保留原有内容',
                  onRetry: widget.enabled
                      ? () => _loadFavorites(sync: true)
                      : null)),
        Expanded(
          child: GridView.builder(
            key: const ValueKey('emoji-favorite-grid'),
            padding: const EdgeInsets.fromLTRB(10, 10, 10, 0),
            gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
              maxCrossAxisExtent: 66,
              mainAxisExtent: 72,
              mainAxisSpacing: 8,
              crossAxisSpacing: 8,
            ),
            itemCount: favorites.length + 1,
            itemBuilder: (context, index) {
              if (index == 0) return _buildAddImageCell(muted);
              final item = favorites[index - 1];
              return _buildFavoriteCell(item, muted);
            },
          ),
        ),
        // 收藏稀疏时在剩余空间给出低干扰提示，不参与网格滚动。
        if (favorites.length < 2)
          Padding(
            padding: const EdgeInsets.fromLTRB(10, 6, 10, 10),
            child: Align(
              alignment: Alignment.centerLeft,
              child: Text(
                '收藏常用图片和表情 · 长按聊天中的图片或表情即可收藏',
                style: TextStyle(
                  color: muted.withValues(alpha: 0.72),
                  fontSize: 11,
                ),
              ),
            ),
          ),
      ],
    );
  }

  Widget _buildAddImageCell(Color muted) {
    return Semantics(
      button: true,
      label: '添加图片到表情包',
      child: Tooltip(
        message: '添加图片',
        child: InkWell(
          key: const ValueKey('emoji-add-image'),
          onTap: widget.enabled ? widget.onAddImage : null,
          borderRadius: BorderRadius.circular(12),
          child: DecoratedBox(
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(12),
              border: Border.all(
                color: Theme.of(context).colorScheme.outlineVariant,
              ),
            ),
            child: Center(
              child: Icon(
                Icons.add_rounded,
                size: 36,
                color: muted,
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildFavoriteCell(EmojiFavoriteItem item, Color muted,
      {bool allowRemove = true}) {
    final sticker = item.type == EmojiFavoriteType.sticker
        ? appStickerById(item.stickerId)
        : null;
    final installedSticker = item.type == EmojiFavoriteType.sticker
        ? _installedSticker(item.stickerId)
        : null;
    final label = sticker?.label ??
        installedSticker?.$2.name ??
        (item.isAnimated ? '收藏图片（GIF 动图）' : '收藏图片');
    return Semantics(
      button: true,
      label: '发送$label',
      child: InkWell(
        key: ValueKey('favorite-${item.key}'),
        onTap: widget.enabled
            ? () {
                if (sticker != null) {
                  widget.onStickerSelected?.call(sticker);
                } else if (installedSticker != null) {
                  _selectInstalledSticker(
                      installedSticker.$1, installedSticker.$2);
                } else {
                  widget.onFavoriteImageSelected?.call(item);
                }
              }
            : null,
        onLongPress:
            widget.enabled && allowRemove ? () => _removeFavorite(item) : null,
        borderRadius: BorderRadius.circular(12),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(12),
          child: ColoredBox(
            color: Theme.of(context)
                .colorScheme
                .surfaceContainerHighest
                .withValues(alpha: 0.35),
            child: sticker != null
                ? Padding(
                    padding: const EdgeInsets.all(5),
                    child: Image.asset(
                      sticker.thumbnailAsset,
                      fit: BoxFit.contain,
                    ),
                  )
                : installedSticker != null
                    ? Padding(
                        padding: const EdgeInsets.all(5),
                        child: Image.file(
                          _installedStickerFile(
                              installedSticker.$1, installedSticker.$2),
                          fit: BoxFit.contain,
                        ),
                      )
                    : () {
                        final imageUrl =
                            ApiConstants.fullUrl(_favoriteImagePath(item));
                        return CachedNetworkImage(
                          imageUrl: imageUrl,
                          cacheKey:
                              PrivateMessageMediaCache.cacheKeyFor(imageUrl),
                          cacheManager:
                              PrivateMessageMediaCache.instance.manager,
                          httpHeaders: _favoriteHeadersFor(imageUrl),
                          fit: BoxFit.cover,
                          errorWidget: (_, __, ___) =>
                              Icon(Icons.broken_image_outlined, color: muted),
                        );
                      }(),
          ),
        ),
      ),
    );
  }

  String _favoriteImagePath(EmojiFavoriteItem item) {
    final path = item.thumbnailUrl ?? item.imageUrl;
    if (path?.isNotEmpty == true) return path!;
    final id = item.serverId;
    return id == null ? '' : '/api/emoji/favorites/$id/thumbnail';
  }

  Map<String, String> _favoriteHeadersFor(String url) {
    final origin = Uri.parse(ApiConstants.baseUrl), target = Uri.tryParse(url);
    return target != null &&
            target.scheme == origin.scheme &&
            target.host == origin.host &&
            target.port == origin.port
        ? widget.favoriteImageHeaders
        : const {};
  }

  Widget _buildEmojiGrid() {
    final emojis = appEmojiCatalog['表情']!;
    return GridView.builder(
      padding: const EdgeInsets.fromLTRB(8, 8, 8, 4),
      gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
        maxCrossAxisExtent: 56,
        mainAxisExtent: 48,
      ),
      itemCount: emojis.length,
      itemBuilder: (context, index) {
        final emoji = emojis[index];
        return Semantics(
          button: true,
          label: '插入表情 $emoji',
          child: InkWell(
            onTap: widget.enabled ? () => widget.onEmojiSelected(emoji) : null,
            borderRadius: BorderRadius.circular(8),
            child: Center(
              child: Text(
                emoji,
                style: const TextStyle(
                  fontSize: 28,
                  fontFamilyFallback: [
                    'Noto Color Emoji',
                    'Segoe UI Emoji',
                    'Apple Color Emoji',
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _buildStickerGrid(AppStickerGroup group, Color muted) {
    return Column(
      children: [
        Expanded(
          child: GridView.builder(
            key: ValueKey('sticker-group-${group.id}'),
            padding: const EdgeInsets.fromLTRB(8, 4, 8, 8),
            gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
              maxCrossAxisExtent: 84,
              mainAxisExtent: 88,
              mainAxisSpacing: 4,
              crossAxisSpacing: 2,
            ),
            itemCount: group.items.length,
            itemBuilder: (context, index) {
              final sticker = group.items[index];
              final isFavorite = _favorites.any(
                (item) =>
                    item.type == EmojiFavoriteType.sticker &&
                    item.stickerId == sticker.id,
              );
              return Semantics(
                button: true,
                label: '发送表情 ${sticker.label}',
                child: InkWell(
                  key: ValueKey('sticker-${sticker.id}'),
                  onTap: widget.enabled
                      ? () => widget.onStickerSelected?.call(sticker)
                      : null,
                  onLongPress: widget.enabled
                      ? () => _toggleStickerFavorite(sticker)
                      : null,
                  borderRadius: BorderRadius.circular(AppRadius.md),
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(3, 3, 3, 1),
                    child: Column(
                      children: [
                        Expanded(
                          child: Stack(
                            fit: StackFit.expand,
                            children: [
                              Image.asset(
                                sticker.thumbnailAsset,
                                fit: BoxFit.contain,
                                errorBuilder: (_, __, ___) => Icon(
                                  Icons.broken_image_outlined,
                                  color: muted,
                                ),
                              ),
                              if (isFavorite)
                                Positioned(
                                  top: 0,
                                  right: 0,
                                  child: Icon(
                                    Icons.favorite_rounded,
                                    size: 14,
                                    color:
                                        Theme.of(context).colorScheme.primary,
                                  ),
                                ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 2),
                        _stickerLabel(context, sticker.label, muted),
                      ],
                    ),
                  ),
                ),
              );
            },
          ),
        ),
      ],
    );
  }

  Widget _buildBottomTabs(
    ThemeData theme,
    bool isDark,
    Color muted,
  ) {
    final divider =
        isDark ? AppColors.composerDividerDark : AppColors.composerDividerLight;
    final glass = context.watch<ThemeProvider?>()?.frostedGlass == true;
    final customBackground =
        context.watch<ThemeProvider?>()?.shouldShowCustomBackground == true;
    return Container(
      height: 50,
      decoration: BoxDecoration(
        color: customBackground
            ? Colors.transparent
            : isDark
                ? AppColors.surfaceSecondaryDark
                : AppColors.surfaceSecondaryLight,
        border: Border(
            top: BorderSide(color: glass ? Colors.transparent : divider)),
      ),
      child: Row(
        children: [
          Expanded(
            child: LayoutBuilder(
              builder: (context, constraints) {
                final canScroll = _tabCount * 46 + 12 > constraints.maxWidth;
                return Scrollbar(
                  controller: _tabScrollController,
                  thumbVisibility: canScroll,
                  thickness: 2,
                  child: ListView.builder(
                    controller: _tabScrollController,
                    primary: false,
                    physics: const BouncingScrollPhysics(),
                    scrollDirection: Axis.horizontal,
                    padding:
                        const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                    itemExtent: 46,
                    itemCount: _tabCount,
                    itemBuilder: (context, index) => _buildTab(
                      theme: theme,
                      muted: muted,
                      index: index,
                    ),
                  ),
                );
              },
            ),
          ),
          SizedBox(
            width: 44,
            child: IconButton(
                tooltip: '表情管理',
                icon: const Icon(Icons.settings_outlined),
                onPressed: widget.enabled
                    ? () async {
                        final result = await Navigator.of(context)
                            .push<String>(MaterialPageRoute(
                                builder: (_) => EmojiManagementScreen(
                                      favoriteService: _favoriteService,
                                      recentManager: _recentManager,
                                      onAddImage: widget.onAddImage,
                                      favoriteHeaders: () =>
                                          widget.favoriteImageHeaders,
                                      returnToPicker: true,
                                    )));
                        if (mounted && widget.onPackAssetSelected != null) {
                          await _loadInstalledPacks();
                          if (mounted && result != null) {
                            final index = _installedPacks
                                .indexWhere((pack) => pack.packId == result);
                            if (index >= 0) {
                              _selectTab(_installedTabStart + index);
                            }
                          }
                        }
                      }
                    : null),
          ),
          SizedBox(
            width: 44,
            child: Tooltip(
              message: '删除前一个字符',
              child: IconButton(
                key: const ValueKey('emoji-backspace-button'),
                padding: EdgeInsets.zero,
                iconSize: 22,
                onPressed: widget.enabled ? widget.onBackspace : null,
                icon: const Icon(Icons.backspace_outlined),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildTab({
    required ThemeData theme,
    required Color muted,
    required int index,
  }) {
    final selected = _tabIndex == index;
    final selectedColor = theme.colorScheme.primary;
    final background =
        selected ? selectedColor.withValues(alpha: 0.12) : Colors.transparent;

    Widget icon;
    Key key;
    String tooltip;
    if (index == _favoriteTabIndex) {
      key = const ValueKey('emoji-tab-favorite');
      tooltip = '收藏';
      icon = Icon(
        selected ? Icons.favorite_rounded : Icons.favorite_border_rounded,
        size: 22,
        color: selected ? selectedColor : muted,
      );
    } else if (index == _recentTabIndex) {
      key = const ValueKey('emoji-tab-recent');
      tooltip = '最近使用';
      icon =
          Icon(Icons.history_rounded, color: selected ? selectedColor : muted);
    } else if (index == _emojiTabIndex) {
      key = const ValueKey('emoji-tab-face');
      tooltip = '普通表情';
      icon = Icon(
        Icons.sentiment_satisfied_alt_rounded,
        size: 23,
        color: selected ? selectedColor : muted,
      );
    } else if (index >= _installedTabStart) {
      final pack = _installedPacks[index - _installedTabStart];
      key = ValueKey('installed-pack-${pack.packId}');
      tooltip = pack.name;
      icon = pack.manifest.assets.isEmpty || _packStore == null
          ? Icon(Icons.collections_outlined,
              color: selected ? selectedColor : muted)
          : Image(
              image: emojiInstalledThumbnail(
                  _packStore!,
                  pack,
                  pack.manifest.assets
                          .where((asset) => asset.id == pack.iconAssetId)
                          .firstOrNull ??
                      pack.manifest.assets.first),
              width: 32,
              height: 32,
              fit: BoxFit.contain,
              errorBuilder: (_, __, ___) => Icon(Icons.collections_outlined,
                  color: selected ? selectedColor : muted));
    } else {
      final group = appStickerGroups[index - _stickerTabStartIndex];
      key = ValueKey('sticker-pack-tab-${group.id}');
      tooltip = group.name;
      icon = Image.asset(
        group.items.first.thumbnailAsset,
        width: 32,
        height: 32,
        fit: BoxFit.contain,
        errorBuilder: (_, __, ___) => Icon(Icons.image_outlined, color: muted),
      );
    }

    return Tooltip(
      message: tooltip,
      child: InkWell(
        key: key,
        onTap: widget.enabled ? () => _selectTab(index) : null,
        borderRadius: BorderRadius.circular(AppRadius.sm),
        child: Container(
          width: 44,
          margin: const EdgeInsets.symmetric(horizontal: 1),
          decoration: BoxDecoration(
            color: background,
            borderRadius: BorderRadius.circular(AppRadius.sm),
          ),
          alignment: Alignment.center,
          child: icon,
        ),
      ),
    );
  }
}
