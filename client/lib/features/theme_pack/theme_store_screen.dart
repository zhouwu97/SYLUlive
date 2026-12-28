import '../../utils/app_feedback.dart';
import '../../widgets/app_popup_menu.dart';
import '../../widgets/motion/app_refresh_indicator.dart';
import '../../widgets/fading_app_bar.dart';
import 'dart:async';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:provider/provider.dart';
import 'package:share_plus/share_plus.dart';
import '../../utils/share_position.dart';

import '../../providers/auth_provider.dart';
import '../../providers/theme_provider.dart';
import '../../screens/user_home_screen.dart';
import '../../widgets/app_page_app_bar.dart';
import '../../widgets/app_page_background.dart';
import '../../widgets/pack_store_controls.dart';
import 'theme_motion_preview.dart';
import '../../theme/app_palette.dart';
import '../../theme/app_radius.dart';
import '../../theme/app_theme_tokens.dart';
import '../../widgets/app_card.dart';
import '../../widgets/app_choice_chip.dart';
import '../../widgets/app_dialog.dart';
import '../../widgets/cached_avatar.dart';
import '../../widgets/state_placeholder.dart';
import '../../widgets/app_bottom_sheet.dart';
import 'theme_current_banner.dart';
import '../../widgets/report_sheet.dart';
import '../../services/publish_session_scope.dart';
import '../../widgets/security_session_guard.dart';
import 'admin_theme_review_screen.dart' show showThemeReasonDialog;
import 'theme_appearance.dart';
import 'theme_manifest.dart';
import 'theme_pack_store.dart';
import 'theme_store_repository.dart';
import 'theme_workshop_samples.dart';

abstract final class ThemeShareLink {
  static final RegExp _uuidExpr = RegExp(
    r'^[a-fA-F0-9]{8}-[a-fA-F0-9]{4}-[a-fA-F0-9]{4}-[a-fA-F0-9]{4}-[a-fA-F0-9]{12}$',
  );

  static String? parseFamilyId(String rawUri) {
    final uri = Uri.tryParse(rawUri.trim());
    if (uri == null) return null;
    if (uri.scheme == 'sylulive' &&
        uri.host == 'theme' &&
        uri.pathSegments.length == 1) {
      final id = uri.pathSegments.single;
      return _uuidExpr.hasMatch(id) ? id.toLowerCase() : null;
    }
    if ((uri.scheme == 'https' || uri.scheme == 'http') &&
        uri.host == 'sylulive.online' &&
        uri.pathSegments.length == 2 &&
        uri.pathSegments.first == 'theme') {
      final id = uri.pathSegments[1];
      return _uuidExpr.hasMatch(id) ? id.toLowerCase() : null;
    }
    return null;
  }

  static String buildWebUrl(String familyId) =>
      'https://sylulive.online/theme/${familyId.toLowerCase()}';
}

class ThemeStoreScreen extends StatefulWidget {
  const ThemeStoreScreen({
    super.key,
    this.repository,
    this.downloadManager,
    this.library = false,
    this.fromStore = false,
    this.appVersion,
  });

  final ThemeStoreRepository? repository;
  final ThemePackDownloadManager? downloadManager;
  final bool library;
  final bool fromStore;
  final String? appVersion;

  @override
  State<ThemeStoreScreen> createState() => _ThemeStoreScreenState();
}

class _ThemeStoreScreenState extends State<ThemeStoreScreen> {
  final TextEditingController _searchController = TextEditingController();
  String _sort = 'latest';
  String? _selectedTag;
  bool _motionOnly = false;
  final _checked = <String>{};
  int _balanceRequest = 0;
  String _appliedQuery = '';

  List<ThemeCatalogItem> _items = const [];
  String? _nextCursor;

  bool _loading = true;
  bool _loadingMore = false;
  bool _storeDisabled = false;
  String? _error;
  bool _applyingOriginal = false;
  bool _removingTheme = false;
  bool _searchVisible = false;
  int? _balance;
  Set<String> _owned = {};
  PublishSessionScope? _storeSession;

  PublishSessionScope? _librarySession;
  bool _syncedLegacy = false;

  bool get _showOriginalDefault =>
      widget.library &&
      !_motionOnly &&
      (_selectedTag == null ||
          const ['浅色', '深色', '明暗自适应', '简约', '纯色'].contains(_selectedTag)) &&
      '默认主题（经典） 原始外观 官方 内置 青绿 纯色 明暗自适应'.contains(_appliedQuery);

  Map<String, InstalledTheme> _installedThemes = const {};
  int _loadGeneration = 0;
  CancelToken? _cancelToken;

  ThemeStoreRepository _repo() {
    if (widget.repository != null) return widget.repository!;
    final dio = context.read<AuthProvider>().dio;
    return ThemeStoreRepository(dio);
  }

  @override
  void initState() {
    super.initState();
    if (!widget.library) unawaited(_refreshAll());
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final auth = context.watch<AuthProvider?>();
    final uid = auth?.isLoggedIn == true ? auth?.user?.id : null;
    if (!widget.library) {
      if (uid != _storeSession?.accountId ||
          (uid != null &&
              auth!.accountSessionEpoch !=
                  _storeSession?.accountSessionEpoch)) {
        _storeSession = uid == null
            ? null
            : PublishSessionScope(
                accountId: uid, accountSessionEpoch: auth!.accountSessionEpoch);
        _balance = null;
        _owned = {};
        _checked.clear();
        if (_items.isNotEmpty && _storeSession != null) {
          unawaited(_syncPurchases(_items));
        }
      }
      return;
    }
    if (uid == _librarySession?.accountId &&
        (uid == null ||
            auth!.accountSessionEpoch ==
                _librarySession?.accountSessionEpoch)) {
      if (uid == null) _loading = false;
      return;
    }
    _cancelToken?.cancel('账号已切换');
    _syncedLegacy = false;
    _loadGeneration++;
    _items = const [];
    _nextCursor = null;
    _error = null;
    _loading = uid != null;
    _librarySession = uid == null
        ? null
        : PublishSessionScope(
            accountId: uid, accountSessionEpoch: auth!.accountSessionEpoch);
    if (_librarySession != null) unawaited(_refreshAll());
  }

  @override
  void dispose() {
    _cancelToken?.cancel('离开商城页');
    _searchController.dispose();
    super.dispose();
  }

  Future<void> _syncInstalledIndex() async {
    final provider = context.read<ThemeProvider?>();
    if (provider == null) return;
    try {
      final installed = await provider.installedThemes();
      final map = <String, int>{};
      final themes = <String, InstalledTheme>{};
      for (final item in installed) {
        final key = (item.familyId ?? item.manifest.id).toLowerCase();
        final prev = map[key];
        if (prev == null || item.manifest.version > prev) {
          map[key] = item.manifest.version;
          themes[key] = item;
        }
      }
      if (mounted) {
        setState(() {
          _installedThemes = themes;
        });
      }
    } catch (_) {}
  }

  // 公共目录保持可匿名浏览。余额和拥有状态只查询当前账号，并随目录换页更新。
  Future<void> _syncPurchases(List<ThemeCatalogItem> page,
      {bool readCards = true}) async {
    final session = _storeSession;
    if (session == null) return;
    final token = _cancelToken;
    final repo = _repo();
    bool current() =>
        mounted && _storeSession == session && token == _cancelToken;
    Future<void> readBalance() async {
      final request = ++_balanceRequest;
      try {
        final balance = await repo.cardBalance(session, token);
        if (current() && request == _balanceRequest) {
          setState(() => _balance = balance);
        }
      } on DioException {
        if (current() && request == _balanceRequest) {
          setState(() => _balance = null);
        }
      }
    }

    // 余额和作品权益互不依赖，任一请求失败仍可查看详情并刷新。
    if (readCards) unawaited(readBalance());
    try {
      final owned = await repo.ownedFamilies(page, session, token);
      if (!current()) return;
      setState(() {
        _checked.addAll(page.map((item) => item.familyId));
        _owned = {..._owned, ...owned};
      });
    } on DioException {
      if (current()) {
        setState(() => _checked.removeAll(page.map((item) => item.familyId)));
      }
    }
  }

  Future<void> _refreshAll() async {
    final session = _librarySession;
    if (widget.library && session == null) return;
    final generation = ++_loadGeneration;
    _cancelToken?.cancel('重新加载');
    final token = CancelToken();
    _cancelToken = token;

    setState(() {
      _loading = true;
      _loadingMore = false;
      _error = null;
      _storeDisabled = false;
    });

    await _syncInstalledIndex();
    if (!mounted || generation != _loadGeneration) return;
    final repo = _repo();
    try {
      if (session != null && !_syncedLegacy) {
        for (final installed in _installedThemes.values) {
          if (installed.familyId == null || installed.source == 'local') {
            continue;
          }
          try {
            await repo.themeAccess(installed.familyId!,
                session: session, installed: installed);
          } on ThemeStoreApiException catch (e) {
            if (e.code != 'theme_not_found') rethrow;
          }
          if (!mounted || token.isCancelled) return;
        }
        _syncedLegacy = true;
      }
      final page = await repo.listCatalog(
        librarySession: session,
        sort: _sort,
        tag: _selectedTag,
        motionOnly: _motionOnly,
        query: _appliedQuery,
        cancelToken: token,
      );
      if (!mounted || token.isCancelled || generation != _loadGeneration) {
        return;
      }
      setState(() {
        _items = page.items;
        _nextCursor = page.nextCursor;
        _loading = false;
      });
      if (!widget.library) unawaited(_syncPurchases(page.items));
    } on ThemeStoreDisabledException catch (e) {
      if (!mounted || token.isCancelled || generation != _loadGeneration) {
        return;
      }
      setState(() {
        _storeDisabled = true;
        _error = e.message;
        _loading = false;
      });
    } catch (e) {
      if (!mounted || token.isCancelled || generation != _loadGeneration) {
        return;
      }
      setState(() {
        _error = e is ThemeStoreApiException
            ? e.message
            : widget.library
                ? '加载主题仓库失败，请检查网络后重试'
                : '加载主题商城失败，请检查网络后重试';
        _loading = false;
      });
    }
  }

  Future<void> _loadMore() async {
    final cursor = _nextCursor;
    if (_loading || _loadingMore || cursor == null || cursor.isEmpty) return;
    final generation = _loadGeneration;
    setState(() => _loadingMore = true);
    try {
      final page = await _repo().listCatalog(
        librarySession: _librarySession,
        sort: _sort,
        tag: _selectedTag,
        motionOnly: _motionOnly,
        query: _appliedQuery,
        cursor: cursor,
        cancelToken: _cancelToken,
      );
      if (!mounted || generation != _loadGeneration) return;
      setState(() {
        _items = [..._items, ...page.items];
        _nextCursor = page.nextCursor;
      });
      if (!widget.library) {
        unawaited(_syncPurchases(page.items, readCards: false));
      }
    } catch (_) {
      if (mounted && generation == _loadGeneration) {
        AppFeedback.error('加载更多主题失败，请重试', context: context);
      }
    } finally {
      if (mounted && generation == _loadGeneration) {
        setState(() => _loadingMore = false);
      }
    }
  }

  Future<void> _removeTheme(ThemeCatalogItem item) async {
    if (_removingTheme) return;
    final auth = context.read<AuthProvider>();
    if (!auth.isLoggedIn || auth.user?.isAdmin != true) return;
    final session = PublishSessionScope(
      accountId: auth.user!.id,
      accountSessionEpoch: auth.accountSessionEpoch,
    );
    setState(() => _removingTheme = true);
    try {
      final decision = await showThemeReasonDialog(
        context,
        title: '下架《${item.name}》',
        confirmLabel: '确认下架',
      );
      if (decision == null ||
          !mounted ||
          !SecuritySessionGuard.owns(auth, session, requireAdmin: true)) {
        return;
      }
      await _repo().adminRemove(
        item.familyId,
        reasonCode: decision.$1,
        note: decision.$2,
        session: session,
      );
      if (!mounted ||
          !SecuritySessionGuard.owns(auth, session, requireAdmin: true)) {
        return;
      }
      AppFeedback.success('已下架《${item.name}》，本机已安装副本保留', context: context);
      await _refreshAll();
    } catch (error) {
      if (!mounted ||
          !SecuritySessionGuard.owns(auth, session, requireAdmin: true)) {
        return;
      }
      AppFeedback.error('下架失败：$error，请重试', context: context);
    } finally {
      if (mounted) setState(() => _removingTheme = false);
    }
  }

  Future<void> _openDetail(ThemeCatalogItem item) async {
    await Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (_) => ThemeDetailScreen(
          familyId: item.familyId,
          initialItem: item,
          library: widget.library,
          repository: widget.repository,
          downloadManager: widget.downloadManager,
          appVersion: widget.appVersion,
        ),
      ),
    );
    if (!mounted) return;
    await _syncInstalledIndex();
    if (mounted && !widget.library) await _syncPurchases([item]);
  }

  Future<void> _applyOriginalDefault() async {
    if (_applyingOriginal) return;
    final provider = context.read<ThemeProvider>();
    setState(() => _applyingOriginal = true);
    try {
      final confirmed = await showAppDialog<bool>(
        context: context,
        builder: (context) => AppAlertDialog(
          title: const Text('应用默认主题（经典）？'),
          content: const Text('恢复原始青绿配色、纯色背景、默认字体和布局。应用后可在主题设置中恢复上一个外观。'),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(false),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(context).pop(true),
              child: const Text('应用'),
            ),
          ],
        ),
      );
      if (!mounted || confirmed != true) return;
      await provider.applyOriginalDefaultAppearance();
      if (mounted) {
        AppFeedback.success('已应用默认主题（经典）', context: context);
      }
    } catch (_) {
      if (mounted) {
        AppFeedback.error('默认主题未能应用，请重试。', context: context);
      }
    } finally {
      if (mounted) setState(() => _applyingOriginal = false);
    }
  }

  Future<void> _chooseFilter() async {
    final value = await showAppModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (ctx) => SafeArea(
          child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(18, 0, 18, 24),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          if (widget.library) ...[
            const Text('排序',
                style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
            const SizedBox(height: 8),
            Wrap(spacing: 8, children: [
              for (final entry in const {
                'latest': '最新',
                'popular': '热门',
                'official': '官方'
              }.entries)
                AppChoiceChip(
                    label: Text(entry.value),
                    selected: _sort == entry.key,
                    onSelected: (_) => Navigator.pop(ctx, entry.key)),
            ]),
            const SizedBox(height: 16),
          ],
          AppChoiceChip(
              key: const ValueKey('theme-store-motion-filter'),
              label: const Text('只看动态主题'),
              selected: _motionOnly,
              onSelected: (_) => Navigator.pop(ctx, 'motion')),
          const SizedBox(height: 14),
          const Text('主题风格',
              style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
          const SizedBox(height: 10),
          Wrap(spacing: 8, runSpacing: 5, children: [
            for (final tag in ['全部', ...ThemeReviewReasons.allowedTags])
              AppChoiceChip(
                  label: Text(tag),
                  selected: (_selectedTag ?? '全部') == tag,
                  onSelected: (_) => Navigator.pop(ctx, tag)),
          ]),
        ]),
      )),
    );
    if (!mounted || value == null) return;
    setState(() {
      if (value == 'motion') {
        _motionOnly = !_motionOnly;
      } else if (const ['latest', 'popular', 'official'].contains(value)) {
        _sort = value;
      } else {
        _selectedTag = value == '全部' ? null : value;
      }
    });
    await _refreshAll();
  }

  Widget _search() => PackStoreSearch(
        fieldKey: const ValueKey('theme-store-search-input'),
        controller: _searchController,
        autofocus: widget.library,
        hint: '搜索主题名称或风格',
        filtered: _selectedTag != null || _motionOnly,
        onFilter: _chooseFilter,
        onSearch: (query) {
          setState(() => _appliedQuery = query);
          unawaited(_refreshAll());
        },
      );

  void _clearFilters() {
    _searchController.clear();
    setState(() {
      _appliedQuery = '';
      _selectedTag = null;
      _motionOnly = false;
      _sort = 'latest';
    });
    unawaited(_refreshAll());
  }

  Widget _state(Widget child) => SliverToBoxAdapter(
      child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 28),
          // 本页自带实底，占位内容不用再垫一层卡片。
          child: AppSolidSurfaceScope(child: child)));

  Future<void> _openOther() async {
    if (widget.library && Navigator.canPop(context) && widget.fromStore) {
      Navigator.pop(context);
      return;
    }
    await Navigator.of(context).push(MaterialPageRoute<void>(
      builder: (_) => ThemeStoreScreen(
        library: !widget.library,
        fromStore: !widget.library,
        repository: widget.repository,
        downloadManager: widget.downloadManager,
        appVersion: widget.appVersion,
      ),
    ));
    if (mounted) await _refreshAll();
  }

  Widget _toolbar() {
    if (widget.library) {
      return Row(children: [
        const Expanded(
            child: Text('我的主题',
                style: TextStyle(fontSize: 17, fontWeight: FontWeight.w600))),
        TextButton(
            onPressed: _chooseFilter,
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              Text(_selectedTag ??
                  switch (_sort) {
                    'popular' => '热门',
                    'official' => '官方',
                    _ => '全部'
                  }),
              const Icon(Icons.keyboard_arrow_down_rounded, size: 18),
            ])),
      ]);
    }
    return PackStoreTabs(
      items: const {'latest': '最新', 'popular': '热门', 'official': '官方'},
      value: _sort,
      onChanged: (sort) {
        setState(() => _sort = sort);
        unawaited(_refreshAll());
      },
      trailing: TextButton.icon(
        onPressed: _openOther,
        icon: const Icon(Icons.inventory_2_outlined, size: 17),
        label: const Text('主题仓库'),
        style: TextButton.styleFrom(
            padding: const EdgeInsets.symmetric(horizontal: 5)),
      ),
    );
  }

  Widget _cover(ThemeCatalogItem item, ThemeStoreRepository repo) {
    final installed = _installedThemes[item.familyId.toLowerCase()];
    final source = Theme.of(context).brightness == Brightness.dark
        ? item.previewDark
        : item.previewLight;
    final uri = Uri.parse(repo.resolveUrl(source));
    return _ThemeCover(
      url: source.isEmpty
          ? ''
          : uri.replace(queryParameters: {
              ...uri.queryParameters,
              'size': 'thumb'
            }).toString(),
      alignment: Alignment.topCenter,
      installed: installed?.manifest.version == item.version ? installed : null,
    );
  }

  /// 预览图多是浅底，加一圈细边才和卡片分得开。
  Widget _framed(AppThemeTokens t, double radius, Widget child) => Container(
        clipBehavior: Clip.antiAlias,
        decoration: BoxDecoration(borderRadius: BorderRadius.circular(radius)),
        foregroundDecoration: BoxDecoration(
            borderRadius: BorderRadius.circular(radius),
            border: Border.all(color: t.outline.withValues(alpha: .35))),
        child: child,
      );

  Widget _catalogItem(
      ThemeCatalogItem item, ThemeStoreRepository repo, bool canRemove) {
    final t = AppThemeTokens.of(context);
    final owned =
        _checked.contains(item.familyId) && _owned.contains(item.familyId);
    final known = _storeSession == null || _checked.contains(item.familyId);
    final ownWork = context.read<AuthProvider?>()?.user?.id == item.author.id;
    return Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: () => _openDetail(item),
          borderRadius: BorderRadius.circular(17),
          child:
              Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Expanded(
                child: Stack(fit: StackFit.expand, children: [
              _framed(t, 17, _cover(item, repo)),
              if (item.motion.effects.isNotEmpty)
                Positioned(
                    left: 7,
                    bottom: 7,
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 8, vertical: 4),
                      decoration: BoxDecoration(
                          color: t.primaryContainer,
                          borderRadius: BorderRadius.circular(14)),
                      child: Row(mainAxisSize: MainAxisSize.min, children: [
                        Icon(Icons.motion_photos_on_outlined,
                            size: 15, color: t.onPrimaryContainer),
                        const SizedBox(width: 4),
                        Text('动效',
                            style: TextStyle(
                                fontSize: 12, color: t.onPrimaryContainer)),
                      ]),
                    )),
              if (canRemove)
                Positioned(
                    top: 6,
                    right: 6,
                    child: TextButton(
                        key: ValueKey('theme-store-remove-${item.familyId}'),
                        style: TextButton.styleFrom(
                            backgroundColor: t.card,
                            foregroundColor:
                                Theme.of(context).colorScheme.error,
                            side: BorderSide(color: t.divider),
                            padding: const EdgeInsets.symmetric(horizontal: 12),
                            visualDensity: VisualDensity.compact,
                            minimumSize: const Size(48, 34)),
                        onPressed:
                            _removingTheme ? null : () => _removeTheme(item),
                        child: const Text('下架'))),
            ])),
            const SizedBox(height: 10),
            Row(children: [
              Expanded(
                  child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                    Text(item.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w600,
                            color: t.textPrimary)),
                    const SizedBox(height: 3),
                    Text(item.author.nickname,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style:
                            TextStyle(fontSize: 12.5, color: t.textSecondary)),
                  ])),
              const SizedBox(width: 3),
              Icon(
                  owned || ownWork
                      ? Icons.check_rounded
                      : known
                          ? Icons.confirmation_number_outlined
                          : Icons.chevron_right_rounded,
                  size: 17,
                  color: t.primary),
              const SizedBox(width: 4),
              Text(
                  ownWork
                      ? '本人'
                      : owned
                          ? '已购'
                          : known
                              ? '3 张'
                              : '详情',
                  style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                      color: t.primary)),
            ]),
          ]),
        ));
  }

  Widget _libraryRow(ThemeCatalogItem? item, ThemeStoreRepository repo) {
    final t = AppThemeTokens.of(context);
    final classic = item == null;
    final local = _installedThemes[item?.familyId.toLowerCase()];
    final update =
        item != null && local != null && local.manifest.version < item.version;
    final label = classic
        ? '内置  ·  离线可用'
        : '${item.author.nickname}  ·  ${update ? '可更新至 v${item.version}' : local == null ? '未下载' : '已安装'}';
    final action = classic
        ? (_applyingOriginal ? null : _applyOriginalDefault)
        : () => _openDetail(item);
    return Material(
      key: classic
          ? const ValueKey('theme-store-original-default')
          : ValueKey(item.familyId),
      color: Colors.transparent,
      child: InkWell(
        onTap: action,
        child: Padding(
            padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
            child: Row(children: [
              _framed(
                  t,
                  10,
                  SizedBox(
                    width: 60,
                    height: 80,
                    child: classic
                        ? IgnorePointer(
                            child: ExcludeSemantics(
                                child: FittedBox(
                                    fit: BoxFit.cover,
                                    alignment: Alignment.topCenter,
                                    child: ThemeWorkshopExportStage(
                                        appearance: const ThemeAppearance
                                            .originalDefault(),
                                        brightness:
                                            Theme.of(context).brightness,
                                        assetResolver: (_) => null))))
                        : _cover(item, repo),
                  )),
              const SizedBox(width: 14),
              Expanded(
                  child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                    Text(item?.name ?? '默认主题（经典）',
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w600,
                            color: t.textPrimary)),
                    const SizedBox(height: 6),
                    Text(label,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style:
                            TextStyle(color: t.textSecondary, fontSize: 12.5)),
                  ])),
              const SizedBox(width: 7),
              FilledButton(
                  style: FilledButton.styleFrom(
                      minimumSize: const Size(64, 36),
                      padding: const EdgeInsets.symmetric(horizontal: 14),
                      backgroundColor: update ? t.primaryFill : t.primaryContainer,
                      foregroundColor:
                          update ? t.onPrimaryFill : t.onPrimaryContainer),
                  onPressed: action,
                  child: Text(update
                      ? '更新'
                      : !classic && local == null
                          ? '下载'
                          : '使用')),
            ])),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final t = AppThemeTokens.of(context);
    final auth = context.watch<AuthProvider?>();
    final theme = context.watch<ThemeProvider?>();
    final canRemove = auth?.isLoggedIn == true && auth?.user?.isAdmin == true;
    final repo = _repo();
    final large = MediaQuery.textScalerOf(context).scale(14) / 14;
    final active = widget.library
        ? _items
            .where((item) =>
                theme?.isThemeVersionActive(item.familyId, item.version) ==
                true)
            .firstOrNull
        : null;
    final showBanner = widget.library &&
        _librarySession != null &&
        theme != null &&
        _selectedTag == null &&
        !_motionOnly &&
        _appliedQuery.isEmpty;
    final libraryItems = [
      for (final item in _items)
        if (!showBanner || item != active) item,
      if (_showOriginalDefault) null
    ];
    return AppPageBackground(builder: (context) => Scaffold(
      backgroundColor: AppPageBackground.color(context, t.background),
      appBar: AppPageAppBar(
        title: Text(widget.library ? '主题仓库' : '主题商城'),
        actions: [
          if (widget.library)
            IconButton(
                tooltip: '搜索主题',
                onPressed: () {
                  setState(() {
                    _searchVisible = !_searchVisible;
                  });
                  if (!_searchVisible && _appliedQuery.isNotEmpty) {
                    _searchController.clear();
                    _appliedQuery = '';
                    unawaited(_refreshAll());
                  }
                },
                icon: Icon(_searchVisible
                    ? Icons.close_rounded
                    : Icons.search_rounded))
          else if (_balance != null)
            Padding(
                padding: const EdgeInsets.only(right: 14),
                child: Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 11, vertical: 8),
                    decoration: BoxDecoration(
                        color: t.primaryContainer,
                        borderRadius: BorderRadius.circular(22)),
                    child: Row(mainAxisSize: MainAxisSize.min, children: [
                      Icon(Icons.confirmation_number_outlined,
                          size: 17, color: t.onPrimaryContainer),
                      const SizedBox(width: 5),
                      Text(large > 1.3 ? '$_balance 张' : '$_balance 张补签卡',
                          style: TextStyle(
                              color: t.onPrimaryContainer,
                              fontWeight: FontWeight.w600,
                              fontSize: 12)),
                    ]))),
        ],
      ),
      body: SafeArea(
          top: false,
          child: Center(
              child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 840),
            child: AppRefreshIndicator(
                onRefresh: _refreshAll,
                child: CustomScrollView(
                  physics: const AlwaysScrollableScrollPhysics(),
                  slivers: [
                    SliverPadding(
                        padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
                        sliver: SliverToBoxAdapter(
                          child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                if (showBanner) ...[
                                  ThemeCurrentBanner(
                                      library: true,
                                      subtitle: active == null
                                          ? null
                                          : '${active.author.nickname}  ·  v${active.version}',
                                      onDetails: active == null
                                          ? null
                                          : () => _openDetail(active)),
                                  const SizedBox(height: 14),
                                ],
                                if (!widget.library || _searchVisible) ...[
                                  _search(),
                                  const SizedBox(height: 7),
                                ],
                                _toolbar(),
                                if (_motionOnly) Align(alignment: Alignment.centerLeft,
                                  child: AppChoiceChip(selected: true, label: const Text('仅动态 · 清除'),
                                    onSelected: (_) {
                                      setState(() => _motionOnly = false);
                                      unawaited(_refreshAll());
                                    })),
                                if (_selectedTag != null && !widget.library)
                                  Align(
                                      alignment: Alignment.centerLeft,
                                      child: AppChoiceChip(
                                          selected: true,
                                          tooltip: '取消筛选',
                                          label: Row(
                                              mainAxisSize: MainAxisSize.min,
                                              children: [
                                                Text(_selectedTag!),
                                                const SizedBox(width: 4),
                                                Icon(Icons.close_rounded,
                                                    size: 15, color: t.card),
                                              ]),
                                          onSelected: (_) {
                                            setState(() => _selectedTag = null);
                                            unawaited(_refreshAll());
                                          })),
                              ]),
                        )),
                    if (widget.library && _librarySession == null)
                      _state(const StatePlaceholder(
                        compact: true,
                        icon: Icons.person_outline_rounded,
                        title: '登录后查看账号中的主题',
                        subtitle: '离线主题可以在「本机主题」中使用',
                      ))
                    else if (!_loading && _error != null)
                      _state(StatePlaceholder(
                        compact: true,
                        icon: Icons.cloud_off_rounded,
                        title: _error!,
                        actionLabel: '重试',
                        onAction: _refreshAll,
                      ))
                    else if (!_loading && _items.isEmpty)
                      _state(widget.library &&
                              _selectedTag == null && !_motionOnly &&
                              _appliedQuery.isEmpty
                          ? const StatePlaceholder(
                              key: ValueKey('theme-library-empty'),
                              compact: true,
                              icon: Icons.palette_outlined,
                              title: '还没有已购主题',
                              subtitle: '可以去主题商城选一款',
                            )
                          : StatePlaceholder(
                              actionLabel: '清除筛选',
                              onAction: _clearFilters,
                              compact: true,
                              icon: Icons.search_off_rounded,
                              title: '暂无符合条件的主题',
                            )),
                    if (widget.library && libraryItems.isNotEmpty)
                      SliverPadding(
                          padding: const EdgeInsets.symmetric(horizontal: 16),
                          sliver: SliverToBoxAdapter(
                              child: AppCardSurface(
                                  clipBehavior: Clip.antiAlias,
                                  decoration: BoxDecoration(
                                      color: t.card,
                                      borderRadius: BorderRadius.circular(
                                          AppShape.of(context).lg)),
                                  child: Column(children: [
                                    for (final (i, item)
                                        in libraryItems.indexed) ...[
                                      if (i > 0)
                                        const AppCardDivider(
                                            height: 1,
                                            thickness: .5,
                                            indent: 88),
                                      _libraryRow(item, repo),
                                    ],
                                  ]))))
                    else if (!widget.library && !_storeDisabled)
                      SliverPadding(
                          padding: const EdgeInsets.symmetric(horizontal: 16),
                          sliver: SliverLayoutBuilder(builder: (context, size) {
                            final columns = size.crossAxisExtent >= 620
                                ? 3
                                : (large > 1.45 || size.crossAxisExtent < 300
                                    ? 1
                                    : 2);
                            final width =
                                (size.crossAxisExtent - 10 * (columns - 1)) /
                                    columns;
                            return SliverGrid(
                              gridDelegate:
                                  SliverGridDelegateWithFixedCrossAxisCount(
                                crossAxisCount: columns,
                                mainAxisSpacing: 23,
                                crossAxisSpacing: 10,
                                mainAxisExtent: (width * 1.27).clamp(166, 330) +
                                    15 +
                                    large * 44,
                              ),
                              delegate: SliverChildBuilderDelegate(
                                  (context, i) =>
                                      _catalogItem(_items[i], repo, canRemove),
                                  childCount: _items.length),
                            );
                          })),
                    if (_loading)
                      SliverToBoxAdapter(
                        key: const ValueKey('theme-store-skeleton'),
                        child: Semantics(
                          label: '正在加载主题',
                          child: Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 16),
                            child: Row(children: [
                              for (int i = 0; i < 2; i++) ...[
                                if (i != 0) const SizedBox(width: 10),
                                const Expanded(
                                    child: AspectRatio(
                                  aspectRatio: .79,
                                  child: ClipRRect(
                                      borderRadius:
                                          BorderRadius.all(Radius.circular(17)),
                                      child: _PreviewSkeleton()),
                                )),
                              ],
                            ]),
                          ),
                        ),
                      )
                    else if (_nextCursor != null && _error == null)
                      SliverToBoxAdapter(
                          child: Center(
                              child: TextButton(
                                  key: const ValueKey('theme-store-load-more'),
                                  onPressed: _loadingMore ? null : _loadMore,
                                  child:
                                      Text(_loadingMore ? '加载中…' : '加载更多')))),
                    if (widget.library)
                      SliverToBoxAdapter(
                          child: Padding(
                              padding:
                                  const EdgeInsets.fromLTRB(16, 18, 16, 24),
                              child: FilledButton.tonalIcon(
                                  onPressed: _openOther,
                                  icon: const Icon(Icons.storefront_outlined,
                                      size: 19),
                                  style: FilledButton.styleFrom(
                                      minimumSize: const Size.fromHeight(48),
                                      backgroundColor: t.primaryContainer,
                                      foregroundColor: t.onPrimaryContainer),
                                  label: const Text('去主题商城'))))
                    else
                      SliverToBoxAdapter(
                          child: SizedBox(height: _balance == null ? 28 : 112)),
                  ],
                )),
          ))),
    ));
  }
}

/// 预览图未就绪时，画一张抽象的手机界面骨架，避免卡片中间只剩一个图标。
class _PreviewSkeleton extends StatelessWidget {
  const _PreviewSkeleton();

  @override
  Widget build(BuildContext context) {
    final tokens = AppThemeTokens.of(context);
    final bar = tokens.textTertiary.withValues(alpha: .16);
    Widget line(double widthFactor, double height) => FractionallySizedBox(
          widthFactor: widthFactor,
          alignment: Alignment.centerLeft,
          child: Container(
            height: height,
            decoration: BoxDecoration(
              color: bar,
              borderRadius: BorderRadius.circular(AppRadius.pill),
            ),
          ),
        );
    return ColoredBox(
      color: tokens.surface,
      child: Stack(
        fit: StackFit.expand,
        children: [
          ClipRect(
            child: OverflowBox(
              alignment: Alignment.topCenter,
              maxHeight: double.infinity,
              child: Padding(
                padding: const EdgeInsets.all(10),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    line(.42, 7),
                    const SizedBox(height: 10),
                    Container(
                      height: 16,
                      decoration: BoxDecoration(
                        color: bar,
                        borderRadius: BorderRadius.circular(AppRadius.pill),
                      ),
                    ),
                    for (var i = 0; i < 2; i++) ...[
                      const SizedBox(height: 10),
                      Container(
                        padding: const EdgeInsets.all(8),
                        decoration: BoxDecoration(
                          color: tokens.surfaceMuted,
                          borderRadius: BorderRadius.circular(AppRadius.sm),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            line(.55, 6),
                            const SizedBox(height: 6),
                            line(.9, 5),
                            const SizedBox(height: 4),
                            line(.7, 5),
                          ],
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
          Positioned(
            left: 0,
            right: 0,
            bottom: 16,
            child: Icon(
              Icons.palette_outlined,
              size: 18,
              color: tokens.textTertiary,
            ),
          ),
        ],
      ),
    );
  }
}

class _ThemeCover extends StatelessWidget {
  const _ThemeCover({
    required this.url,
    this.alignment = Alignment.center,
    this.installed,
  });

  final String url;
  final Alignment alignment;
  final InstalledTheme? installed;

  @override
  Widget build(BuildContext context) {
    const placeholder = _PreviewSkeleton();
    Widget remotePreview() => url.isEmpty
        ? placeholder
        : Image.network(
            url,
            fit: BoxFit.cover,
            alignment: alignment,
            excludeFromSemantics: true,
            frameBuilder: (_, child, frame, synchronouslyLoaded) =>
                synchronouslyLoaded || frame != null ? child : placeholder,
            errorBuilder: (context, _, __) => ColoredBox(
                color: AppThemeTokens.of(context).surfaceMuted,
                child: const Center(
                    child: Icon(Icons.broken_image_outlined,
                        semanticLabel: '封面加载失败，打开详情重试'))),
          );
    final local = installed;
    if (local == null) return remotePreview();
    final mode =
        Theme.of(context).brightness == Brightness.dark ? 'dark' : 'light';
    final preview = (local.manifest.data['preview'] as Map)[mode] as String;
    return Image.file(
      File('${local.directory}/$preview'),
      fit: BoxFit.cover,
      alignment: alignment,
      excludeFromSemantics: true,
      errorBuilder: (_, __, ___) => remotePreview(),
    );
  }
}

class ThemeDetailScreen extends StatefulWidget {
  const ThemeDetailScreen({
    super.key,
    required this.familyId,
    this.initialItem,
    this.repository,
    this.downloadManager,
    this.library = false,
    this.appVersion,
    this.onShareLink,
  });

  final String familyId;
  final ThemeCatalogItem? initialItem;
  final ThemeStoreRepository? repository;
  final ThemePackDownloadManager? downloadManager;
  final bool library;
  final String? appVersion;
  final Future<void> Function(String url)? onShareLink;

  @override
  State<ThemeDetailScreen> createState() => _ThemeDetailScreenState();
}

class _ThemeDetailScreenState extends State<ThemeDetailScreen> {
  ThemeCatalogItem? _item;
  bool _loading = true;
  bool _notFound = false;
  String? _error;
  bool _busyAction = false;
  String _currentAppVersion = '1.0.0';

  InstalledTheme? _installedExact;
  InstalledTheme? _installedFamily;

  ThemePackDownloadManager? _downloader;
  CancelToken? _detailCancelToken;
  PublishSessionScope? _session;
  ({bool owned, int price, int balance})? _access;
  String? _accessError;
  bool _installStateReady = false;

  ThemeStoreRepository _repo() {
    if (widget.repository != null) return widget.repository!;
    final dio = context.read<AuthProvider>().dio;
    return ThemeStoreRepository(dio);
  }

  ThemePackDownloadManager _resolveDownloader(ThemeProvider provider) {
    return widget.downloadManager ??
        ThemePackDownloadManager.shared(provider.themePacks, _repo());
  }

  @override
  void initState() {
    super.initState();
    _item = widget.initialItem;
    if (_item != null) _loading = false;
    unawaited(_initialize());
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final auth = context.watch<AuthProvider?>();
    final uid = auth?.isLoggedIn == true ? auth?.user?.id : null;
    if (uid != _session?.accountId ||
        (uid != null &&
            auth!.accountSessionEpoch != _session?.accountSessionEpoch)) {
      _session = uid == null
          ? null
          : PublishSessionScope(
              accountId: uid, accountSessionEpoch: auth!.accountSessionEpoch);
      _busyAction = false;
      _access = null;
      _accessError = null;
      if (_installStateReady && _session != null) {
        unawaited(_loadAccess(_session!));
      }
    }
    final provider = context.read<ThemeProvider?>();
    if (provider != null) {
      final dl = _resolveDownloader(provider);
      if (_downloader != dl) {
        _downloader?.removeListener(_onDownloadChanged);
        _downloader = dl..addListener(_onDownloadChanged);
      }
    }
  }

  @override
  void dispose() {
    _detailCancelToken?.cancel('离开详情页');
    _downloader?.removeListener(_onDownloadChanged);
    super.dispose();
  }

  void _onDownloadChanged() {
    if (mounted) setState(() {});
  }

  Future<void> _initialize() async {
    _currentAppVersion = widget.appVersion ?? await _readPlatformVersion();
    if (!mounted) return;
    await _loadDetail();
  }

  Future<String> _readPlatformVersion() async {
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

  Future<void> _loadDetail() async {
    _detailCancelToken?.cancel('重新请求详情');
    final token = CancelToken();
    _detailCancelToken = token;
    setState(() {
      if (_item == null) _loading = true;
      _error = null;
      _notFound = false;
    });
    try {
      final detail = await _repo().getDetail(
        widget.familyId,
        cancelToken: token,
      );
      if (!mounted || token.isCancelled) return;
      setState(() {
        _item = detail;
        _loading = false;
      });
    } on ThemeStoreApiException catch (e) {
      if (!mounted || token.isCancelled) return;
      setState(() {
        _loading = false;
        if (e.code == 'theme_not_found') {
          _notFound = true;
          _item = null;
        } else {
          _error = e.message;
        }
      });
    } catch (_) {
      if (!mounted || token.isCancelled) return;
      setState(() {
        _loading = false;
        if (_item == null) _error = '加载主题详情失败，请重试';
      });
    }
    if (!mounted || token.isCancelled || _item == null) return;
    try {
      await _refreshLocalInstallState();
    } catch (_) {
      if (!mounted || token.isCancelled) return;
      setState(() => _accessError = '无法读取本机安装记录');
      return;
    }
    if (!mounted || token.isCancelled) return;
    _installStateReady = true;
    if (_session != null) await _loadAccess(_session!);
  }

  Future<void> _refreshLocalInstallState() async {
    if (!mounted) return;
    final provider = context.read<ThemeProvider?>();
    final item = _item;
    if (provider == null || item == null) return;
    final exact = await provider.themePacks.findInstalledVersion(
      item.familyId,
      item.version,
    );
    final list = await provider.installedThemes();
    InstalledTheme? familyMatch;
    for (final inst in list) {
      final fid = (inst.familyId ?? inst.manifest.id).toLowerCase();
      if (fid == item.familyId.toLowerCase()) {
        if (familyMatch == null ||
            inst.manifest.version > familyMatch.manifest.version) {
          familyMatch = inst;
        }
      }
    }
    if (!mounted) return;
    setState(() {
      _installedExact = exact;
      _installedFamily = familyMatch;
    });
  }

  bool _owns(PublishSessionScope session) =>
      mounted &&
      _session == session &&
      SecuritySessionGuard.owns(context.read<AuthProvider>(), session);

  Future<void> _loadAccess(PublishSessionScope session) async {
    try {
      final access = await _repo().themeAccess(
        widget.familyId,
        session: session,
        installed: _installedFamily,
      );
      if (_owns(session)) {
        setState(() {
          _access = access;
          _accessError = null;
        });
      }
    } catch (e) {
      if (!_owns(session)) return;
      setState(() =>
          _accessError = e is ThemeStoreApiException ? e.message : '无法获取购买状态');
    }
  }

  Future<void> _purchase(ThemeCatalogItem item) async {
    final session = _session!;
    final access = _access!;
    final auth = context.read<AuthProvider>();
    final t = AppThemeTokens.of(context);
    final url =
        _repo().resolveUrl(t.isDark ? item.previewDark : item.previewLight);
    final confirmed = await showAppModalBottomSheet<bool>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: t.card,
      builder: (ctx) => SecuritySessionGuard(
        auth: auth,
        session: session,
        dialog: false,
        child: SafeArea(
            child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(24, 0, 24, 20),
          child:
              Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Row(children: [
              const Expanded(
                  child: Text('确认购买',
                      style: TextStyle(
                          fontWeight: FontWeight.w700, fontSize: 21))),
              IconButton(
                  onPressed: () => Navigator.pop(ctx),
                  icon: const Icon(Icons.close),
                  tooltip: '关闭'),
            ]),
            const SizedBox(height: 10),
            Row(children: [
              ClipRRect(
                  borderRadius: BorderRadius.circular(10),
                  child: SizedBox(
                      width: 52,
                      height: 66,
                      child: _ThemeCover(
                          url: url, alignment: Alignment.topCenter))),
              const SizedBox(width: 14),
              Expanded(
                  child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                    Text(item.name,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                            fontSize: 16, fontWeight: FontWeight.w700)),
                    Text('${item.author.nickname} · v${item.version}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 13, color: t.textSecondary)),
                  ])),
              Icon(Icons.confirmation_number_outlined,
                  size: 20, color: t.primary),
              const SizedBox(width: 6),
              Text('${access.price} 张',
                  style: TextStyle(
                      color: t.primary,
                      fontSize: 16,
                      fontWeight: FontWeight.w700)),
            ]),
            Divider(height: 36, color: t.divider),
            Wrap(
                alignment: WrapAlignment.spaceBetween,
                runSpacing: 6,
                children: [
                  Text('补签卡余额',
                      style: TextStyle(fontSize: 14, color: t.textSecondary)),
                  Text(
                      '${access.balance} 张  →  ${access.balance - access.price} 张',
                      style: TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w700,
                          color: t.textPrimary)),
                ]),
            const SizedBox(height: 16),
            Text('购买后可在主题仓库使用，更新与重新下载免费。\n通过教务认证的发布者将获得 1 张补签卡。',
                style: TextStyle(
                    fontSize: 13.5, height: 1.6, color: t.textSecondary)),
            const SizedBox(height: 24),
            Row(children: [
              Expanded(
                  child: FilledButton.tonal(
                      style: FilledButton.styleFrom(
                          minimumSize: const Size(0, 50),
                          padding: const EdgeInsets.symmetric(horizontal: 8),
                          backgroundColor: t.primaryContainer,
                          foregroundColor: t.onPrimaryContainer),
                      onPressed: () => Navigator.pop(ctx, false),
                      child: const Text('取消'))),
              const SizedBox(width: 12),
              Expanded(
                  flex: 2,
                  child: FilledButton(
                      style: FilledButton.styleFrom(
                          minimumSize: const Size(0, 50),
                          padding: const EdgeInsets.symmetric(horizontal: 8),
                          backgroundColor: t.primaryFill,
                          foregroundColor: t.onPrimaryFill),
                      onPressed: () => Navigator.pop(ctx, true),
                      child: Text('确认消耗 ${access.price} 张'))),
            ]),
          ]),
        )),
      ),
    );
    if (confirmed != true || !_owns(session) || _busyAction) return;
    setState(() => _busyAction = true);
    try {
      final result = await _repo().themeAccess(item.familyId,
          session: session, purchase: true, expectedVersion: item.version);
      if (!_owns(session)) return;
      setState(() => _access = result);
    } catch (e) {
      if (!mounted || !_owns(session)) return;
      AppFeedback.error(e is ThemeStoreApiException ? e.message : '未能确认购买结果，请刷新重试', context: context);
      if (e is ThemeStoreApiException &&
          (e.code == 'theme_conflict' || e.code == 'theme_not_found')) {
        await _loadDetail();
      } else {
        await _loadAccess(session);
      }
      return;
    } finally {
      if (_owns(session)) setState(() => _busyAction = false);
    }
    if (mounted && _owns(session) && _access!.owned) {
      AppFeedback.success('购买成功，已加入主题仓库', context: context);
    }
  }

  Future<void> _downloadAndApply() async {
    if (_busyAction || _item == null) return;
    final item = _item!;
    final session = _session!;
    final provider = context.read<ThemeProvider>();
    final downloader = _resolveDownloader(provider);

    setState(() => _busyAction = true);
    try {
      final installed = await downloader.downloadAndInstall(
        item: item,
        provider: provider,
        appVersion: _currentAppVersion,
        session: session,
      );
      if (!_owns(session)) return;
      await provider.applyInstalledTheme(installed, ThemeGroup.defaultApply);
      await _refreshLocalInstallState();
      if (mounted && _owns(session)) {
        AppFeedback.success('已应用《${item.name}》', context: context);
      }
    } on DioException catch (e) {
      if (e.type == DioExceptionType.cancel) return;
      if (mounted && _owns(session)) {
        AppFeedback.error('下载失败，请检查网络后重试', context: context);
      }
    } on ThemePackError catch (e) {
      if (mounted && _owns(session)) {
        AppFeedback.info(e.message, context: context);
      }
    } catch (_) {
      if (mounted && _owns(session)) {
        AppFeedback.error('安装主题失败，请重试', context: context);
      }
    } finally {
      if (_owns(session)) setState(() => _busyAction = false);
    }
  }

  Future<void> _applyAlreadyInstalled() async {
    if (_busyAction || _installedExact == null) return;
    final session = _session!;
    setState(() => _busyAction = true);
    try {
      await context.read<ThemeProvider>().applyInstalledTheme(
            _installedExact!,
            ThemeGroup.defaultApply,
          );
    } on ThemePackError catch (e) {
      if (mounted && _owns(session)) {
        AppFeedback.info(e.message, context: context);
      }
    } finally {
      if (_owns(session)) setState(() => _busyAction = false);
    }
  }

  Future<void> _startStoreTrial() async {
    if (_busyAction || _item == null) return;
    final item = _item!;
    final session = _session!;
    final provider = context.read<ThemeProvider>();
    final downloader = _resolveDownloader(provider);

    setState(() => _busyAction = true);
    try {
      final installed = _installedExact ??
          await downloader.downloadAndInstall(
            item: item,
            provider: provider,
            appVersion: _currentAppVersion,
            session: session,
          );
      if (!_owns(session)) return;
      await _refreshLocalInstallState();
      if (!_owns(session)) return;
      await provider.startTrial(
        installed: installed,
        groups: ThemeGroup.defaultApply,
      );
      if (mounted && _owns(session)) {
        AppFeedback.info('正在试用《${item.name}》，离开此页后仍可跨页面体验', context: context);
      }
    } on DioException catch (e) {
      if (e.type == DioExceptionType.cancel) return;
      if (mounted && _owns(session)) {
        AppFeedback.error('下载试用包失败，请重试', context: context);
      }
    } on ThemePackError catch (e) {
      if (mounted && _owns(session)) {
        AppFeedback.info(e.message, context: context);
      }
    } finally {
      if (_owns(session)) setState(() => _busyAction = false);
    }
  }

  Future<void> _shareLink(ThemeCatalogItem item) async {
    final link = ThemeShareLink.buildWebUrl(item.familyId);
    if (widget.onShareLink != null) {
      await widget.onShareLink!(link);
      return;
    }
    await Share.share('来看看这套沈理校园主题《${item.name}》：$link',
        sharePositionOrigin: sharePosition(context));
  }

  void _openFullScreenPreview(List<String> urls, int initialIndex) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (ctx) => Scaffold(
          backgroundColor: Colors.black,
          appBar: FadingAppBar(child: AppBar(
            backgroundColor: Colors.black,
            foregroundColor: Colors.white,
            title: const Text('预览大图'),
          )),
          body: PageView.builder(
            controller: PageController(initialPage: initialIndex),
            itemCount: urls.length,
            itemBuilder: (_, idx) => InteractiveViewer(
              child: Center(
                child: Image.network(
                  urls[idx],
                  fit: BoxFit.contain,
                  errorBuilder: (_, __, ___) => const Icon(
                    Icons.broken_image_outlined,
                    color: Colors.white54,
                    size: 48,
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final provider = context.watch<ThemeProvider?>();
    final tokens = AppThemeTokens.of(context);
    final item = _item;

    return AppPageBackground(builder: (context) => Scaffold(
      backgroundColor: AppPageBackground.color(context, tokens.background),
      appBar: AppPageAppBar(
        title: Text(widget.library ? '主题仓库' : '主题详情'),
        actions: [
          if (item != null)
            AppPopupMenuButton<String>(
              key: const ValueKey('theme-detail-more-menu'),
              icon: const Icon(Icons.more_horiz_rounded),
              onSelected: (action) {
                if (action == 'share') {
                  unawaited(_shareLink(item));
                } else if (action == 'report') {
                  showReportSheet(
                    context,
                    targetType: 'theme',
                    targetKey: item.familyId,
                  );
                }
              },
              itemBuilder: (_) => const [
                PopupMenuItem(value: 'share', child: Text('分享链接')),
                PopupMenuItem(value: 'report', child: Text('举报')),
              ],
            ),
        ],
      ),
      body: _loading
          ? const AppSolidSurfaceScope(
              child: StatePlaceholder(loading: true, title: '正在加载主题'))
          : _notFound
              ? const AppSolidSurfaceScope(
                  child: StatePlaceholder(
                  key: ValueKey('theme-detail-not-found'),
                  icon: Icons.remove_circle_outline_rounded,
                  title: '主题不存在或已下架',
                ))
              : _error != null && item == null
                  ? AppSolidSurfaceScope(
                      child: StatePlaceholder(
                      icon: Icons.cloud_off_rounded,
                      title: _error!,
                      actionLabel: '重试',
                      onAction: _loadDetail,
                    ))
                  : _buildContent(context, item!, tokens),
      bottomNavigationBar: item == null
          ? null
          : DecoratedBox(
              decoration: BoxDecoration(
                color: tokens.surface,
                border: Border(top: BorderSide(color: tokens.divider)),
              ),
              child: SafeArea(
                top: false,
                minimum: const EdgeInsets.fromLTRB(18, 10, 18, 12),
                child: FilledButtonTheme(
                  data: FilledButtonThemeData(
                      style: FilledButton.styleFrom(
                    visualDensity: VisualDensity.standard,
                    minimumSize: const Size(0, 49),
                    padding: const EdgeInsets.symmetric(
                        horizontal: 14, vertical: 10),
                    textStyle: const TextStyle(
                        fontWeight: FontWeight.w600, fontSize: 16),
                    shape: const StadiumBorder(),
                  )),
                  child: Center(
                    heightFactor: 1,
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 624),
                      child: SizedBox(width: double.infinity,
                          child: _buildBottomBar(context, item, provider)),
                    ),
                  ),
                ),
              ),
            ),
    ));
  }

  Widget _buildContent(
      BuildContext context, ThemeCatalogItem item, AppThemeTokens t) {
    final repo = _repo();
    final urls = [
      repo.resolveUrl(item.previewLight),
      repo.resolveUrl(item.previewDark)
    ];
    final owned = _access?.owned == true;
    final accent = owned ? t.onPrimaryContainer : t.primary;
    final secondary = TextStyle(fontSize: 12.5, color: t.textSecondary);
    final facts = {
      '版本': 'v${item.version}',
      '大小': ThemeReviewReasons.formatBytes(item.packageSize),
      '下载': '${item.downloads} 次'
    };
    Widget preview(int i) {
      final label = i == 0 ? '浅色' : '深色';
      return Expanded(
          child: Column(children: [
        Semantics(
            button: true,
            label: '全屏查看$label预览',
            child: GestureDetector(
              onTap: () => _openFullScreenPreview(urls, i),
              child: Container(
                clipBehavior: Clip.antiAlias,
                decoration: BoxDecoration(
                    color: t.surface,
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(color: t.card, width: 2),
                    boxShadow: [
                      BoxShadow(
                          color: Colors.black.withValues(alpha: .09),
                          blurRadius: 8,
                          offset: const Offset(0, 3))
                    ]),
                child: AspectRatio(
                    aspectRatio: .55,
                    child: _ThemeCover(
                        url: urls[i], alignment: Alignment.topCenter)),
              ),
            )),
        const SizedBox(height: 9),
        Text(label,
            style: TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w600,
                color: t.textPrimary)),
      ]));
    }

    return Center(
        child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 660),
            child: ListView(
                padding: const EdgeInsets.fromLTRB(18, 8, 18, 22),
                children: [
                  Container(
                    padding: const EdgeInsets.fromLTRB(14, 20, 14, 12),
                    decoration: BoxDecoration(
                        color: t.surfaceMuted,
                        borderRadius: BorderRadius.circular(22)),
                    child: Row(children: [
                      preview(0),
                      const SizedBox(width: 12),
                      preview(1)
                    ]),
                  ),
                  if (item.motion.effects.isNotEmpty) ...[
                    const SizedBox(height: 12),
                    ThemeMotionPreview(
                      key: ValueKey((item.familyId, item.version)),
                      info: item.motion,
                      imageFor: (mode) {
                        final url = Uri.parse(urls[mode == 'light' ? 0 : 1]);
                        return NetworkImage(url.replace(queryParameters: {
                          ...url.queryParameters,
                          'variant': 'motion',
                        }).toString());
                      },
                    ),
                  ],
                  const SizedBox(height: 19),
                  Row(children: [
                    Expanded(
                        child: Text(item.name,
                            style: TextStyle(
                                fontSize: 22,
                                fontWeight: FontWeight.w600,
                                color: t.textPrimary))),
                    const SizedBox(width: 10),
                    if (_access != null)
                      Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 13, vertical: 7),
                          decoration: BoxDecoration(
                              color: owned
                                  ? t.primaryContainer
                                  : accent.withValues(alpha: .1),
                              borderRadius: BorderRadius.circular(20)),
                          child: Row(mainAxisSize: MainAxisSize.min, children: [
                            Icon(
                                owned
                                    ? Icons.check_rounded
                                    : Icons.confirmation_number_outlined,
                                color: accent,
                                size: 17),
                            const SizedBox(width: 6),
                            Text(owned ? '已入库' : '${_access!.price} 张',
                                style: TextStyle(
                                    fontSize: 13,
                                    color: accent,
                                    fontWeight: FontWeight.w700)),
                          ])),
                  ]),
                  InkWell(
                      key: const ValueKey('theme-detail-author-row'),
                      onTap: item.author.id <= 0
                          ? null
                          : () => Navigator.push(
                              context,
                              MaterialPageRoute<void>(
                                  builder: (_) =>
                                      UserHomeScreen(userId: item.author.id))),
                      child: ConstrainedBox(
                          constraints: const BoxConstraints(minHeight: 44),
                          child: Row(children: [
                            CachedAvatar(
                                radius: 12,
                                imageUrl: item.author.avatarUrl.isEmpty
                                    ? null
                                    : repo.resolveUrl(item.author.avatarUrl),
                                fallbackText: item.author.nickname),
                            const SizedBox(width: 8),
                            Flexible(
                                child: Text(item.author.nickname,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                        fontSize: 14, color: t.textSecondary))),
                            Icon(Icons.chevron_right_rounded,
                                size: 17, color: t.textSecondary),
                            if (item.isOfficial)
                              Text('官方主题',
                                  style: TextStyle(
                                      fontSize: 12, color: t.primary)),
                          ]))),
                  Wrap(spacing: 7, runSpacing: 6, children: [
                    for (final tag in item.tags)
                      Container(
                          decoration: BoxDecoration(
                              color: t.tagBackground,
                              borderRadius: BorderRadius.circular(8)),
                          padding: const EdgeInsets.symmetric(
                              horizontal: 11, vertical: 5),
                          child: Text(tag,
                              style: TextStyle(color: t.tagText, fontSize: 12)))
                  ]),
                  if (item.description.isNotEmpty) ...[
                    const SizedBox(height: 17),
                    Text(item.description,
                        style: TextStyle(
                            fontSize: 14, height: 1.6, color: t.textPrimary)),
                  ],
                  Divider(height: 34, color: t.divider),
                  Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    for (final fact in facts.entries)
                      Expanded(
                          child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                            Text(fact.key, style: secondary),
                            const SizedBox(height: 5),
                            Text(fact.value,
                                style: TextStyle(
                                    color: t.textPrimary,
                                    fontSize: 15,
                                    fontWeight: FontWeight.w600)),
                          ]))
                  ]),
                  const SizedBox(height: 16),
                  Text(
                      '${ThemeReviewReasons.licenseLabel(item.license)}  ·  需要 App ${item.minAppVersion} 或以上版本',
                      style: secondary),
                ])));
  }

  Widget _buildBottomBar(
    BuildContext context,
    ThemeCatalogItem item,
    ThemeProvider? provider,
  ) {
    final activeTask = _downloader?.activeTaskForFamily(item.familyId);

    // 状态 2：下载中（进度 + 取消）
    if (widget.library && _access?.owned == true && activeTask != null) {
      final pct = activeTask.progress == null
          ? ''
          : ' ${(activeTask.progress! * 100).round()}%';
      return Row(
        children: [
          Expanded(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  activeTask.status == ThemeDownloadStatus.installing
                      ? '正在安装…'
                      : '下载中$pct',
                  style: const TextStyle(fontSize: 12),
                ),
                const SizedBox(height: 6),
                LinearProgressIndicator(value: activeTask.progress),
              ],
            ),
          ),
          const SizedBox(width: 12),
          OutlinedButton(
            key: const ValueKey('theme-detail-cancel-download'),
            onPressed: () => unawaited(
              _downloader!.cancel(item.familyId, activeTask.version),
            ),
            child: const Text('取消'),
          ),
        ],
      );
    }

    // 状态 6：App 版本过低
    if (ThemeManifest.compareSemver(
          _currentAppVersion,
          item.minAppVersion,
        ) <
        0) {
      return SizedBox(
        width: double.infinity,
        child: FilledButton(
          key: const ValueKey('theme-detail-state-too-old'),
          onPressed: null,
          child: Text('需要更新 App（最低 ${item.minAppVersion}）'),
        ),
      );
    }

    final session = _session;
    if (session == null) {
      return const FilledButton(onPressed: null, child: Text('请登录后购买或下载主题'));
    }
    final access = _access;
    if (access == null && _accessError == null) {
      return const LinearProgressIndicator(semanticsLabel: '正在查询购买状态');
    }
    final t = AppThemeTokens.of(context);
    void reload() {
      setState(() {
        _accessError = null;
        _access = null;
      });
      unawaited(_installStateReady ? _loadAccess(session) : _loadDetail());
    }

    if (_accessError != null) {
      return Row(children: [
        Expanded(child: Text(_accessError!)),
        TextButton(onPressed: reload, child: const Text('重试')),
      ]);
    }
    if (!widget.library && !access!.owned && access.balance < access.price) {
      return Column(mainAxisSize: MainAxisSize.min, children: [
        Row(children: [
          Icon(Icons.confirmation_number_outlined, color: t.primary, size: 21),
          const SizedBox(width: 8),
          Expanded(
              child: Text('还差 ${access.price - access.balance} 张补签卡',
                  style: TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w700,
                      color: t.textPrimary))),
          Text('当前有 ${access.balance} 张',
              style: TextStyle(fontSize: 13, color: t.textSecondary)),
        ]),
        const SizedBox(height: 8),
        Row(children: [
          Expanded(
              child: Text('教务认证通过后，每连签 7 天可获得 1 张。帖子首次加精或主题售出也能获得补签卡。',
                  style: TextStyle(
                      fontSize: 13, height: 1.5, color: t.textSecondary))),
          TextButton(
              onPressed: reload,
              child: const Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [Icon(Icons.refresh_rounded), Text('刷新')])),
        ]),
      ]);
    }
    Widget bar(String message, Widget action) =>
        Column(mainAxisSize: MainAxisSize.min, children: [
          Text(message,
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 13, color: t.textSecondary)),
          const SizedBox(height: 11),
          SizedBox(width: double.infinity, child: action),
        ]);
    if (!access!.owned) {
      if (widget.library) {
        return const FilledButton(onPressed: null, child: Text('当前账号未拥有该主题'));
      }
      return bar(
          '购买后加入主题仓库，当前外观保持不变',
          FilledButton(
            style: FilledButton.styleFrom(
                backgroundColor: t.primaryFill, foregroundColor: t.onPrimaryFill),
            onPressed: _busyAction ? null : () => _purchase(item),
            child: Text(_busyAction ? '正在购买…' : '用 ${access.price} 张补签卡购买'),
          ));
    }

    if (!widget.library) {
      return FilledButton.icon(
        icon: const Icon(Icons.inventory_2_outlined),
        label: const Text('已拥有，前往主题仓库'),
        onPressed: () => Navigator.of(context).pushReplacement(
          MaterialPageRoute<void>(
            builder: (_) => ThemeStoreScreen(
              library: true,
              fromStore: true,
              repository: widget.repository,
              downloadManager: widget.downloadManager,
              appVersion: widget.appVersion,
            ),
          ),
        ),
      );
    }

    // 状态 4：正在使用
    final isActive =
        provider?.isThemeVersionActive(item.familyId, item.version) == true;
    if (isActive) {
      return SizedBox(
        width: double.infinity,
        child: FilledButton.tonal(
          style: AppThemeTokens.of(context).tonalButton,
          key: const ValueKey('theme-detail-state-active'),
          onPressed: null,
          child: const Text('已应用'),
        ),
      );
    }

    final update = _installedFamily != null &&
        _installedFamily!.manifest.version < item.version;
    final local = _installedExact != null;
    final label = update
        ? '更新并应用 v${item.version}'
        : local
            ? '应用主题'
            : '下载并应用';
    final key = update
        ? 'theme-detail-state-update'
        : local
            ? 'theme-detail-state-apply'
            : 'theme-detail-download-apply-button';
    return bar(
      update
          ? '当前 v${_installedFamily!.manifest.version}，免费更新至 v${item.version}'
          : local
              ? '本机已安装，后续更新免费'
              : '已加入主题仓库，下载和更新免费',
      Row(children: [
        Expanded(
            child: FilledButton.tonal(
                key: const ValueKey('theme-detail-trial-button'),
                style: FilledButton.styleFrom(
                    backgroundColor: t.primaryContainer,
                    foregroundColor: t.onPrimaryContainer),
                onPressed: _busyAction ? null : _startStoreTrial,
                child: Text(update ? '试用新版' : '试用'))),
        const SizedBox(width: 10),
        Expanded(
            flex: 2,
            child: FilledButton(
                key: ValueKey(key),
                style: FilledButton.styleFrom(
                    backgroundColor: t.primaryFill, foregroundColor: t.onPrimaryFill),
                onPressed: _busyAction
                    ? null
                    : local
                        ? _applyAlreadyInstalled
                        : _downloadAndApply,
                child: Text(label, textAlign: TextAlign.center))),
      ]),
    );
  }
}
