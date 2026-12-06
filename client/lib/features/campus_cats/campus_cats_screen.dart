import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../platform/app_platform.dart';
import '../../platform/contracts/external_navigator.dart';
import '../../platform/contracts/preferences_store.dart';
import '../../providers/auth_provider.dart';
import '../../theme/app_theme_tokens.dart';
import '../../widgets/app_dialog.dart';
import 'cat_api.dart';
import 'cat_community.dart';
import 'cat_layout.dart';
import 'cat_diary_feed.dart';
import 'cat_recognition.dart';
import 'cat_sighting_map_screen.dart';

class CampusCatsScreen extends StatefulWidget {
  const CampusCatsScreen({super.key, required this.dio});
  final Dio dio;

  @override
  State<CampusCatsScreen> createState() => _CampusCatsScreenState();
}

class _CampusCatsScreenState extends State<CampusCatsScreen> {
  static const _legacyBookmarkKey = 'campus_cats_bookmarks';
  late final _api = CatApi(widget.dio);
  final _search = TextEditingController();
  final _scroll = ScrollController();
  final _items = <CampusCat>[];
  final _favorites = <int>{};
  AppPreferencesStore? _prefs;
  CancelToken? _request;
  Timer? _debounce;
  String? _afterSeen;
  String _coat = '';
  int? _bookmarkOwnerId;
  bool _bookmarkLoaded = false;
  int _after = 0;
  int _total = 0;
  int _active = 0;
  int _pending = 0;
  bool _recent = true;
  bool _onlySaved = false;
  bool _savingBookmark = false;
  bool _loading = true;
  int _tabIndex = 0;
  int _feedRevision = 0;
  final _searchFocus = FocusNode();
  String? _error;
  bool _unavailable = false;

  String _bookmarkKeyFor(int? userId) => userId == null
      ? 'campus_cats_bookmarks_guest'
      : 'campus_cats_bookmarks_u_$userId';

  @override
  void initState() {
    super.initState();
    _scroll.addListener(_onScroll);
    _load();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final auth = context.read<AuthProvider?>();
    final ownerId = auth?.isLoggedIn == true ? auth?.user?.id : null;
    if (!_bookmarkLoaded || ownerId != _bookmarkOwnerId) {
      _bookmarkLoaded = true;
      _favorites.clear();
      _bookmarkOwnerId = ownerId;
      _readBookmarks(ownerId);
    }
  }

  @override
  void dispose() {
    _scroll.removeListener(_onScroll);
    _scroll.dispose();
    _request?.cancel();
    _debounce?.cancel();
    _searchFocus.dispose();
    _search.dispose();
    super.dispose();
  }

  void _onScroll() {
    if (_loading || _onlySaved || _after == 0 || _error != null) return;
    if (!_scroll.hasClients) return;
    if (_scroll.position.extentAfter < 240) {
      _load(append: true);
    }
  }

  Future<void> _readBookmarks(int? ownerId) async {
    try {
      final prefs = await AppPreferencesStore.getInstance();
      if (!mounted || ownerId != _bookmarkOwnerId) return;
      final scopedKey = _bookmarkKeyFor(ownerId);
      final raw = prefs.getStringList(scopedKey) ??
          prefs.getStringList(_legacyBookmarkKey) ??
          const <String>[];
      setState(() {
        _prefs = prefs;
        _favorites
          ..clear()
          ..addAll(raw.map(int.tryParse).whereType<int>());
      });
      if (_onlySaved) _load();
    } catch (_) {
      if (mounted) catMessage(context, '无法读取本机收藏');
    }
  }

  Future<bool> _toggleBookmark(int id, DateTime lastSeen) async {
    if (_savingBookmark) return _favorites.contains(id);
    _savingBookmark = true;
    try {
      final owner = _bookmarkOwnerId;
      final prefs = _prefs ?? await AppPreferencesStore.getInstance();
      if (!mounted || owner != _bookmarkOwnerId) return false;
      final updated = {..._favorites};
      if (!updated.remove(id)) updated.add(id);
      final key = _bookmarkKeyFor(_bookmarkOwnerId);
      if (!await prefs.setStringList(
          key, updated.map((id) => '$id').toList())) {
        throw StateError('保存本机收藏失败');
      }
      if (updated.contains(id)) {
        await prefs.setInt('${key}_seen_$id', lastSeen.microsecondsSinceEpoch);
      }
      if (!mounted || owner != _bookmarkOwnerId) return false;
      setState(() {
        _favorites
          ..clear()
          ..addAll(updated);
      });
      if (_onlySaved) _load();
      return updated.contains(id);
    } catch (_) {
      if (mounted) catMessage(context, '保存本机收藏失败，请重试');
      return _favorites.contains(id);
    } finally {
      _savingBookmark = false;
    }
  }

  void _onSearch() {
    _debounce?.cancel();
    _request?.cancel();
    setState(() {
      _loading = true;
      _items.clear();
    });
    _debounce = Timer(const Duration(milliseconds: 280), _load);
  }

  Future<void> _load({bool append = false}) async {
    _debounce?.cancel();
    _request?.cancel();
    final request = _request = CancelToken();
    setState(() {
      _loading = true;
      _error = null;
      _unavailable = false;
      if (!append) _items.clear();
    });
    final term = _search.text.trim();
    final coat = _coat;
    final recent = _recent;
    try {
      if (_onlySaved) {
        final ids = _favorites.toList(growable: false);
        final saved = <CampusCat>[];
        var total = _total;
        var active = _active;
        var pending = _pending;
        for (var start = 0; start < ids.length; start += 200) {
          final group = ids.skip(start).take(200).toList();
          var after = 0;
          do {
            final result = await _api.home(
                term: term,
                coat: coat,
                recent: false,
                ids: group,
                after: after,
                cancel: request);
            if (!mounted || request.isCancelled) return;
            saved.addAll(result.page.items);
            total = result.count;
            active = result.active;
            pending = result.pending;
            after = result.page.after;
          } while (after != 0);
        }
        saved.sort((a, b) {
          final time = recent ? b.lastSeen.compareTo(a.lastSeen) : 0;
          return time == 0
              ? (recent ? b.id.compareTo(a.id) : a.id.compareTo(b.id))
              : time;
        });
        if (!mounted || request.isCancelled) return;
        setState(() {
          _items.addAll(saved);
          _total = total;
          _active = active;
          _pending = pending;
          _after = 0;
          _afterSeen = null;
        });
        return;
      }
      final result = await _api.home(
          term: term,
          coat: coat,
          recent: recent,
          after: append ? _after : 0,
          afterSeen: append ? _afterSeen : null,
          cancel: request);
      if (!mounted || request.isCancelled) return;
      setState(() {
        final seen = _items.map((cat) => cat.id).toSet();
        _items.addAll(result.page.items.where((cat) => seen.add(cat.id)));
        _total = result.count;
        _active = result.active;
        _pending = result.pending;
        _after = result.page.after;
        _afterSeen = result.page.afterSeen;
      });
    } catch (error) {
      if (!mounted || request.isCancelled) return;
      setState(() {
        _unavailable = catErrorStatus(error) == 404;
        _error = _unavailable ? '校园猫服务暂未开放' : catErrorText(error);
      });
    } finally {
      if (mounted && !request.isCancelled) setState(() => _loading = false);
    }
  }

  void _refreshPublic() {
    setState(() => _feedRevision++);
    _load();
  }

  Future<void> _recognize() async {
    final account = await requireCatAccount(context, _api);
    if (account == null || !mounted) return;
    final posted = await showCatPage<bool>(
      context,
      CatRecognition(account: account, openCat: _openCat),
    );
    if (posted == true && mounted) _refreshPublic();
  }

  Future<void> _openCat(BuildContext from, int id) async {
    final owner = _bookmarkOwnerId;
    final changed = await showCatPage<bool>(
        from,
        _CatDetail(
          api: _api,
          id: id,
          favorite: _favorites.contains(id),
          onFavorite: (id, seen) => owner == _bookmarkOwnerId
              ? _toggleBookmark(id, seen)
              : Future.value(false),
          onRead: (lastSeen) async {
            if (!mounted ||
                _bookmarkOwnerId != owner ||
                !_favorites.contains(id)) {
              return;
            }
            final key = '${_bookmarkKeyFor(owner)}_seen_$id';
            await _prefs?.setInt(key, lastSeen.microsecondsSinceEpoch);
            if (mounted && owner == _bookmarkOwnerId) setState(() {});
          },
          openCat: _openCat,
        ));
    if (changed == true && mounted) _refreshPublic();
  }

  Future<void> _own() async {
    final account = await requireCatAccount(context, _api);
    if (account == null || !mounted) return;
    await showCatPage<void>(
        context, CatReceipts(account: account, onCat: _openCat));
    if (mounted) _refreshPublic();
  }

  @override
  Widget build(BuildContext context) {
    final auth = context.watch<AuthProvider?>();
    final ownerId = auth?.isLoggedIn == true ? auth?.user?.id : null;
    if (ownerId != _bookmarkOwnerId) {
      _bookmarkOwnerId = ownerId;
      _favorites.clear();
      scheduleMicrotask(() => _readBookmarks(ownerId));
    }
    final account = auth?.isLoggedIn == true && auth?.user != null
        ? CatAccount(_api, auth!)
        : null;
    return CatScaffold(
      title: '校园猫',
      actions: [
        if (_tabIndex == 0 && !_unavailable)
          IconButton(
              tooltip: '目击地图',
              icon: const Icon(Icons.map_outlined),
              onPressed: () async {
                final url = Uri.parse(_api.publicUrl('/cats/map'));
                if (AppPlatforms.current.isAndroid ||
                    AppPlatforms.current.isIOS) {
                  await showCatPage<void>(context,
                      CatSightingMapScreen(api: _api, openCat: _openCat));
                  return;
                }
                try {
                  final opened = AppPlatforms.current.isOhos
                      ? await ExternalNavigator.current().open(url)
                      : await launchUrl(url,
                          mode: LaunchMode.externalApplication);
                  if (opened) return;
                } on Exception {
                  // 系统未提供可用浏览器时，保留当前图鉴与重试入口。
                }
                if (context.mounted) catMessage(context, '未能打开目击地图，请检查浏览器后重试');
              }),
        IconButton(
            tooltip: '搜索图鉴',
            icon: const Icon(Icons.search),
            onPressed: () {
              setState(() => _tabIndex = 1);
              WidgetsBinding.instance.addPostFrameCallback((_) {
                if (mounted) _searchFocus.requestFocus();
              });
            }),
        TextButton.icon(
            onPressed: _unavailable ? null : _own,
            icon: const Icon(Icons.article_outlined, size: 19),
            label: const Text('我的投稿')),
        const SizedBox(width: 8),
      ],
      footer: _tabIndex == 2
          ? null
          : FilledButton.icon(
              onPressed: _unavailable ? null : _recognize,
              icon: const Icon(Icons.photo_camera_outlined),
              label: const Text('拍照识猫'),
            ),
      body: Column(
        children: [
          Padding(
            padding: catPadding.copyWith(bottom: 6),
            child: Row(
              children: [
                _tab(0, '逛逛'),
                _tab(1, '图鉴'),
                const SizedBox(width: 6),
                _tab(2, '待辨认'),
              ],
            ),
          ),
          Expanded(
            child: IndexedStack(index: _tabIndex, children: [
              CatDiaryFeed(
                  key: ValueKey(_feedRevision),
                  api: _api,
                  openCat: (id) => _openCat(context, id),
                  isNewFavorite: (item) {
                    if (!_favorites.contains(item.catId)) return false;
                    final seen = _prefs?.getInt(
                        '${_bookmarkKeyFor(ownerId)}_seen_${item.catId}');
                    return seen != null &&
                        item.time.microsecondsSinceEpoch > seen;
                  },
                  recognize: _recognize),
              _tabIndex == 1 ? _atlas() : const SizedBox.shrink(),
              _tabIndex != 2
                  ? const SizedBox.shrink()
                  : account == null
                      ? CatStateView(
                          title: '登录后参与辨认',
                          icon: Icons.lock_outline,
                          description: '登录后可查看待辨认照片并投票。',
                          action: '去登录',
                          onAction: () => requireCatAccount(context, _api))
                      : CatBallots(
                          key: ValueKey(account.epoch),
                          account: account,
                          onCat: _openCat,
                          onChanged: _refreshPublic,
                        ),
            ]),
          ),
        ],
      ),
    );
  }

  Widget _tab(int index, String title) {
    final tokens = AppThemeTokens.of(context);
    final selected = _tabIndex == index;
    return Semantics(
      selected: selected,
      button: true,
      child: Material(
        color: Colors.transparent,
        borderRadius: BorderRadius.circular(13),
        child: InkWell(
          borderRadius: BorderRadius.circular(13),
          onTap: () => setState(() => _tabIndex = index),
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 44),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              child: Center(
                child: Wrap(
                  alignment: WrapAlignment.center,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  spacing: 7,
                  children: [
                    Text(title,
                        style: TextStyle(
                          fontSize: 15,
                          decoration:
                              selected ? TextDecoration.underline : null,
                          color:
                              selected ? tokens.primary : tokens.textSecondary,
                          fontWeight:
                              selected ? FontWeight.w700 : FontWeight.w500,
                        )),
                    if (index == 2 && _pending > 0)
                      Badge.count(
                        count: _pending,
                        backgroundColor:
                            selected ? tokens.card : tokens.feedFeaturedSurface,
                        textColor: selected
                            ? tokens.onPrimaryContainer
                            : tokens.feedFeaturedText,
                      ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _atlas() {
    final tokens = AppThemeTokens.of(context);
    final filtered =
        _onlySaved || _search.text.trim().isNotEmpty || _coat.isNotEmpty;
    return Column(
      children: [
        Padding(
          padding: catPadding.copyWith(top: 6, bottom: 8),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              TextField(
                controller: _search,
                focusNode: _searchFocus,
                onChanged: (_) => _onSearch(),
                onSubmitted: (_) => _load(),
                textInputAction: TextInputAction.search,
                decoration: InputDecoration(
                  hintText: '搜索名称、别名、花色、片区或编号',
                  prefixIcon: const Icon(Icons.search_rounded),
                  suffixIcon: _search.text.isEmpty
                      ? null
                      : IconButton(
                          tooltip: '清除搜索',
                          onPressed: () {
                            _search.clear();
                            _load();
                          },
                          icon: const Icon(Icons.clear_rounded),
                        ),
                  filled: true,
                  fillColor: tokens.searchFill,
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(14),
                    borderSide: BorderSide.none,
                  ),
                ),
              ),
              const SizedBox(height: 7),
              Wrap(
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: 10,
                runSpacing: 6,
                children: [
                  Wrap(
                    spacing: 8,
                    runSpacing: 6,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      PopupMenuButton<bool>(
                        tooltip: '排序',
                        initialValue: _recent,
                        onSelected: (value) {
                          if (_recent == value) return;
                          setState(() => _recent = value);
                          _load();
                        },
                        itemBuilder: (_) => const [
                          PopupMenuItem(value: true, child: Text('最近目击')),
                          PopupMenuItem(value: false, child: Text('档案编号')),
                        ],
                        child: Chip(
                          label: Text(_recent ? '最近目击' : '档案编号'),
                          avatar:
                              const Icon(Icons.expand_more_rounded, size: 18),
                          backgroundColor: tokens.primaryContainer,
                        ),
                      ),
                      PopupMenuButton<String>(
                        tooltip: '按花色筛选',
                        initialValue: _coat,
                        onSelected: (value) {
                          if (_coat == value) return;
                          setState(() => _coat = value);
                          _load();
                        },
                        itemBuilder: (_) => [
                          const PopupMenuItem(value: '', child: Text('全部花色')),
                          for (final option in catCoatOptions)
                            PopupMenuItem(value: option, child: Text(option)),
                        ],
                        child: Chip(
                          label: Text(_coat.isEmpty ? '全部花色' : _coat),
                          avatar: const Icon(Icons.palette_outlined, size: 17),
                          backgroundColor:
                              _coat.isEmpty ? null : tokens.primaryContainer,
                        ),
                      ),
                      FilterChip(
                        label: const Text('已收藏'),
                        avatar: Icon(_onlySaved
                            ? Icons.bookmark
                            : Icons.bookmark_border),
                        selected: _onlySaved,
                        showCheckmark: false,
                        onSelected: (value) {
                          setState(() => _onlySaved = value);
                          _load();
                        },
                      ),
                    ],
                  ),
                  if (!_loading && _error == null)
                    Text(
                        filtered
                            ? '已显示 ${_items.length} 份档案'
                            : _active > 0
                                ? '$_total 份档案 · 近30天活跃 $_active 只'
                                : '$_total 份档案',
                        style: TextStyle(color: tokens.textSecondary)),
                ],
              ),
            ],
          ),
        ),
        Expanded(child: _gallery()),
      ],
    );
  }

  Widget _gallery() {
    if (_items.isEmpty) {
      if (_loading) {
        return const Center(
            child: CircularProgressIndicator(semanticsLabel: '图鉴加载中'));
      }
      if (_error != null) {
        return CatStateView(
            title: _error!,
            icon: Icons.cloud_off_outlined,
            action: '重试',
            onAction: _load);
      }
      final searched = _search.text.trim().isNotEmpty || _coat.isNotEmpty;
      return CatStateView(
        title: searched
            ? '未找到匹配档案'
            : _onlySaved
                ? '还没有收藏'
                : '还没有猫咪档案',
        icon: searched ? Icons.search_rounded : Icons.pets_rounded,
        action: searched
            ? '清除筛选'
            : _onlySaved
                ? '浏览全部'
                : '拍照识猫',
        onAction: () {
          if (!searched && !_onlySaved) {
            _recognize();
            return;
          }
          if (_search.text.isNotEmpty) _search.clear();
          setState(() {
            if (_coat.isNotEmpty) _coat = '';
            if (!searched) _onlySaved = false;
          });
          _load();
        },
      );
    }
    final scale = MediaQuery.textScalerOf(context).scale(14) / 14;
    return LayoutBuilder(builder: (context, constraints) {
      final columns = constraints.maxWidth >= 720
          ? 4
          : constraints.maxWidth >= 530
              ? 3
              : 2;
      final cardWidth =
          (constraints.maxWidth - 44 - (columns - 1) * 12) / columns;
      return RefreshIndicator(
        onRefresh: _load,
        child: CustomScrollView(
          controller: _scroll,
          physics: const AlwaysScrollableScrollPhysics(),
          slivers: [
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(22, 0, 22, 12),
              sliver: SliverGrid.builder(
                gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: columns,
                  crossAxisSpacing: 12,
                  mainAxisSpacing: 12,
                  mainAxisExtent: cardWidth * .79 + 28 + 60 * scale,
                ),
                itemCount: _items.length,
                itemBuilder: (context, index) {
                  final cat = _items[index];
                  final saved = _favorites.contains(cat.id);
                  final meta = cat.metaTags.take(2).join(' · ');
                  return CatCard(
                    key: ValueKey(cat.id),
                    onTap: () => _openCat(context, cat.id),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        SizedBox(
                          height: cardWidth * .79,
                          child: Stack(
                            fit: StackFit.expand,
                            children: [
                              CatPhoto(
                                  url: _api.publicUrl(cat.thumb),
                                  label: cat.name,
                                  radius: 0),
                              Positioned(
                                right: 4,
                                top: 4,
                                child: IconButton.filledTonal(
                                  onPressed: () =>
                                      _toggleBookmark(cat.id, cat.lastSeen),
                                  tooltip: saved
                                      ? '取消收藏 ${cat.name}'
                                      : '收藏 ${cat.name}',
                                  isSelected: saved,
                                  icon: const Icon(Icons.bookmark_border,
                                      size: 19),
                                  selectedIcon:
                                      const Icon(Icons.bookmark, size: 19),
                                ),
                              ),
                            ],
                          ),
                        ),
                        Padding(
                          padding: const EdgeInsets.fromLTRB(12, 8, 8, 0),
                          child: Text(cat.name,
                              overflow: TextOverflow.ellipsis,
                              maxLines: 1,
                              style: Theme.of(context).textTheme.titleSmall),
                        ),
                        if (meta.isNotEmpty)
                          Padding(
                            padding: const EdgeInsets.fromLTRB(12, 2, 8, 0),
                            child: Text(meta,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: Theme.of(context)
                                    .textTheme
                                    .bodySmall
                                    ?.copyWith(
                                        color: AppThemeTokens.of(context)
                                            .primary)),
                          ),
                        Padding(
                          padding: const EdgeInsets.fromLTRB(12, 2, 8, 0),
                          child: Text('${catTime(cat.lastSeen)}目击',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: Theme.of(context).textTheme.bodySmall),
                        ),
                      ],
                    ),
                  );
                },
              ),
            ),
            if (_loading)
              const SliverToBoxAdapter(
                  child: Center(child: CircularProgressIndicator())),
            if (!_loading && (_after != 0 || _error != null))
              SliverToBoxAdapter(
                  child: Center(
                      child: TextButton(
                onPressed: () => _load(append: true),
                child: Text(_error != null ? '加载失败，重试' : '加载更多'),
              ))),
          ],
        ),
      );
    });
  }
}

class _CatDetail extends StatefulWidget {
  const _CatDetail(
      {required this.api,
      required this.id,
      required this.favorite,
      required this.onFavorite,
      required this.onRead,
      required this.openCat});
  final CatApi api;
  final int id;
  final bool favorite;
  final Future<bool> Function(int, DateTime) onFavorite;
  final Future<void> Function(DateTime) onRead;
  final Future<void> Function(BuildContext, int) openCat;

  @override
  State<_CatDetail> createState() => _CatDetailState();
}

class _CatDetailState extends State<_CatDetail> {
  late bool _favorite = widget.favorite;
  CancelToken? _request;
  CampusCat? _cat;
  final _sightings = <CatSighting>[];
  int _after = 0;
  String? _afterSeen;
  bool _loading = true;
  bool _bookmarkBusy = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _request?.cancel();
    super.dispose();
  }

  Future<void> _load({bool append = false}) async {
    _request?.cancel();
    final request = _request = CancelToken();
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final result = await widget.api.detail(widget.id,
          cancel: request,
          after: append ? _after : 0,
          afterSeen: append ? _afterSeen : null);
      if (!mounted || request.isCancelled) return;
      setState(() {
        _cat = result.cat;
        if (!append) _sightings.clear();
        final seen = _sightings.map((item) => item.id).toSet();
        _sightings.addAll(result.page.items.where((item) => seen.add(item.id)));
        _after = result.page.after;
        _afterSeen = result.page.afterSeen;
      });
      if (!append) await widget.onRead(result.cat.lastSeen);
    } catch (error) {
      if (!mounted || request.isCancelled) return;
      setState(() {
        _error =
            catErrorStatus(error) == 404 ? '该猫咪档案暂不可查看' : catErrorText(error);
        if (catErrorStatus(error) == 404) _cat = null;
      });
    } finally {
      if (mounted && !request.isCancelled) setState(() => _loading = false);
    }
  }

  Future<void> _addSighting() async {
    final account = await requireCatAccount(context, widget.api);
    if (!mounted || account == null) return;
    final added = await showCatPage<bool>(
        context,
        CatRecognition(
            account: account, reference: _cat, openCat: widget.openCat));
    if (mounted && added == true) _load();
  }

  Future<void> _suggestProfile() async {
    final cat = _cat;
    if (cat == null) return;
    final account = await requireCatAccount(context, widget.api);
    if (!mounted || account == null) return;
    final submitted = await showAppDialog<bool>(
      context: context,
      builder: (context) => _CatSuggestionDialog(account: account, cat: cat),
    );
    if (submitted == true && mounted) {
      catMessage(context, '命名/资料建议已提交，等待管理员审核');
    }
  }

  void _showProfile(CampusCat cat) {
    final tokens = AppThemeTokens.of(context);
    showModalBottomSheet<void>(
        context: context,
        showDragHandle: true,
        isScrollControlled: true,
        builder: (sheet) => SafeArea(
            child: SingleChildScrollView(
                padding: catPadding,
                child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(cat.name,
                          style: const TextStyle(
                              fontSize: 16, fontWeight: FontWeight.w600)),
                      if (cat.aliases.isNotEmpty) ...[
                        const SizedBox(height: 4),
                        Text('别名：${cat.aliases}',
                            style: TextStyle(color: tokens.textSecondary)),
                      ],
                      const SizedBox(height: 6),
                      Text('最近目击  ${catTime(cat.lastSeen, clock: true)}',
                          style: TextStyle(color: tokens.textSecondary)),
                      if (cat.metaTags.isNotEmpty) ...[
                        const SizedBox(height: 10),
                        Wrap(
                          spacing: 8,
                          runSpacing: 6,
                          children: [
                            for (final tag in cat.metaTags)
                              Chip(
                                label: Text(tag),
                                visualDensity: VisualDensity.compact,
                              ),
                          ],
                        ),
                      ],
                      if (cat.summary.isNotEmpty) ...[
                        const SizedBox(height: 10),
                        CatCard(
                          padding: const EdgeInsets.all(12),
                          child: Text(cat.summary,
                              style: TextStyle(color: tokens.textPrimary)),
                        ),
                      ],
                      const SizedBox(height: 10),
                      Align(
                        alignment: Alignment.centerLeft,
                        child: OutlinedButton.icon(
                          onPressed: () {
                            Navigator.pop(sheet);
                            _suggestProfile();
                          },
                          icon: const Icon(Icons.edit_note_rounded, size: 18),
                          label: const Text('提供名字 / 补充资料'),
                        ),
                      ),
                    ]))));
  }

  @override
  Widget build(BuildContext context) {
    final cat = _cat;
    final tokens = AppThemeTokens.of(context);
    return CatScaffold(
      title: '猫咪日记',
      actions: [
        if (cat != null)
          TextButton(
              onPressed: () => _showProfile(cat), child: const Text('查看档案 ›'))
      ],
      footer: cat == null
          ? null
          : FilledButton.icon(
              onPressed: _addSighting,
              icon: const Icon(Icons.add_a_photo_outlined),
              label: const Text('我也遇见它了'),
            ),
      body: cat == null
          ? _loading
              ? const Center(child: CircularProgressIndicator())
              : CatStateView(
                  title: _error!,
                  icon: Icons.cloud_off_outlined,
                  action: '重试',
                  onAction: _load)
          : RefreshIndicator(
              onRefresh: _load,
              child: ListView(
                padding: catPadding,
                physics: const AlwaysScrollableScrollPhysics(),
                children: [
                  Row(children: [
                    SizedBox.square(
                        dimension: 64,
                        child: CatPhoto(
                            url: widget.api.publicUrl(cat.thumb),
                            radius: 32,
                            label: cat.name,
                            onTap: () => viewCatPhoto(context,
                                url: widget.api.publicUrl(cat.photo)))),
                    const SizedBox(width: 12),
                    Expanded(
                        child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                          Text(cat.name,
                              style: const TextStyle(
                                  fontSize: 16, fontWeight: FontWeight.w600)),
                          if (cat.coat.isNotEmpty || cat.area.isNotEmpty)
                            Text(
                                [
                                  if (cat.coat.isNotEmpty) cat.coat,
                                  if (cat.area.isNotEmpty) '常出没于${cat.area}'
                                ].join(' · '),
                                style: TextStyle(
                                    fontSize: 13, color: tokens.textSecondary)),
                        ])),
                    TextButton.icon(
                        icon: Icon(
                            _favorite ? Icons.bookmark : Icons.bookmark_border,
                            size: 18),
                        label: Text(_favorite ? '已收藏' : '收藏'),
                        onPressed: _bookmarkBusy
                            ? null
                            : () async {
                                setState(() => _bookmarkBusy = true);
                                final value = await widget.onFavorite(
                                    cat.id, cat.lastSeen);
                                if (mounted) {
                                  setState(() {
                                    _favorite = value;
                                    _bookmarkBusy = false;
                                  });
                                }
                              }),
                  ]),
                  const SizedBox(height: 18),
                  const Divider(),
                  const Padding(
                      padding: EdgeInsets.symmetric(vertical: 12),
                      child: Text('目击时间线',
                          style: TextStyle(
                              fontSize: 15, fontWeight: FontWeight.w600))),
                  for (final item in _sightings)
                    Container(
                        margin: const EdgeInsets.only(left: 8),
                        padding: const EdgeInsets.fromLTRB(16, 0, 0, 18),
                        decoration: BoxDecoration(
                            border: Border(
                                left: BorderSide(color: tokens.divider))),
                        child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              Text(catTime(item.time, clock: true),
                                  style: TextStyle(
                                      fontSize: 13,
                                      color: tokens.textSecondary)),
                              const SizedBox(height: 8),
                              AspectRatio(
                                  aspectRatio: 1.85,
                                  child: CatPhoto(
                                      url: widget.api.publicUrl(item.thumb),
                                      radius: 9,
                                      label: cat.name,
                                      onTap: () => viewCatPhoto(context,
                                          url: widget.api
                                              .publicUrl(item.photo)))),
                              if (item.observation.isNotEmpty)
                                Padding(
                                    padding: const EdgeInsets.only(top: 8),
                                    child: Text(item.observation,
                                        style: const TextStyle(fontSize: 14))),
                            ])),
                  if (_loading) const LinearProgressIndicator(),
                  if (!_loading && (_after != 0 || _error != null))
                    TextButton(
                        onPressed: () => _load(append: _after != 0),
                        child: Text(_error == null ? '加载更多' : '加载失败，重试')),
                ],
              ),
            ),
    );
  }
}

class _CatSuggestionDialog extends StatefulWidget {
  const _CatSuggestionDialog({required this.account, required this.cat});
  final CatAccount account;
  final CampusCat cat;

  @override
  State<_CatSuggestionDialog> createState() => _CatSuggestionDialogState();
}

class _CatSuggestionDialogState extends State<_CatSuggestionDialog> {
  final _cancel = CancelToken();
  late final _name = TextEditingController(text: widget.cat.name);
  late final _aliases = TextEditingController(text: widget.cat.aliases);
  late final _area = TextEditingController(text: widget.cat.area);
  late final _summary = TextEditingController(text: widget.cat.summary);
  final _note = TextEditingController();
  late String _coat = widget.cat.coat;
  late String _neutered = widget.cat.neutered;
  bool _saving = false;
  String? _error;

  @override
  void dispose() {
    _cancel.cancel();
    _name.dispose();
    _aliases.dispose();
    _area.dispose();
    _summary.dispose();
    _note.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_saving || !widget.account.active) return;
    final proposedName =
        _name.text.trim() == widget.cat.name ? '' : _name.text.trim();
    final proposedAliases =
        _aliases.text.trim() == widget.cat.aliases ? '' : _aliases.text.trim();
    final proposedCoat = _coat == widget.cat.coat ? '' : _coat;
    final proposedArea =
        _area.text.trim() == widget.cat.area ? '' : _area.text.trim();
    final proposedNeutered = _neutered == widget.cat.neutered ? '' : _neutered;
    final proposedSummary =
        _summary.text.trim() == widget.cat.summary ? '' : _summary.text.trim();
    if (proposedName.isEmpty &&
        proposedAliases.isEmpty &&
        proposedCoat.isEmpty &&
        proposedArea.isEmpty &&
        proposedNeutered.isEmpty &&
        proposedSummary.isEmpty) {
      setState(() => _error = '请至少修改或补充一项资料');
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await widget.account.submitSuggestion(
        widget.cat.id,
        name: proposedName,
        aliases: proposedAliases,
        coat: proposedCoat,
        area: proposedArea,
        neutered: proposedNeutered,
        summary: proposedSummary,
        note: _note.text.trim(),
        cancel: _cancel,
      );
      if (mounted) Navigator.pop(context, true);
    } catch (error) {
      if (mounted) {
        setState(() {
          _saving = false;
          _error = catErrorText(error);
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final tokens = AppThemeTokens.of(context);
    return AppAlertDialog(
      title: const Text('提供名字 / 补充资料'),
      content: SizedBox(
        width: 380,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text('提交后将由管理员审核，审核通过后更新到公开档案。',
                  style: TextStyle(color: tokens.textSecondary, fontSize: 13)),
              const SizedBox(height: 12),
              TextField(
                controller: _name,
                maxLength: 40,
                enabled: !_saving,
                decoration: const InputDecoration(
                  labelText: '猫咪名称',
                  hintText: '例如：大橘、图书馆小白',
                ),
              ),
              TextField(
                controller: _aliases,
                maxLength: 120,
                enabled: !_saving,
                decoration: const InputDecoration(
                  labelText: '常见别名（可选）',
                  hintText: '多个别名用顿号或空格隔开',
                ),
              ),
              DropdownButtonFormField<String>(
                initialValue: catCoatOptions.contains(_coat) ? _coat : '',
                decoration: const InputDecoration(labelText: '花色'),
                items: [
                  const DropdownMenuItem(value: '', child: Text('暂不填写')),
                  for (final option in catCoatOptions)
                    DropdownMenuItem(value: option, child: Text(option)),
                ],
                onChanged: _saving
                    ? null
                    : (value) => setState(() => _coat = value ?? ''),
              ),
              const SizedBox(height: 16),
              TextField(
                controller: _area,
                maxLength: 80,
                enabled: !_saving,
                decoration: const InputDecoration(
                  labelText: '常出没片区（粗粒度校内地点）',
                  hintText: '例如：图书馆草坪、一食堂南门',
                ),
              ),
              DropdownButtonFormField<String>(
                initialValue: const {'unknown', 'yes', 'no'}.contains(_neutered)
                    ? _neutered
                    : 'unknown',
                decoration: const InputDecoration(labelText: '绝育/剪耳情况'),
                items: const [
                  DropdownMenuItem(value: 'unknown', child: Text('未知')),
                  DropdownMenuItem(value: 'yes', child: Text('已绝育（如剪耳）')),
                  DropdownMenuItem(value: 'no', child: Text('未绝育')),
                ],
                onChanged: _saving
                    ? null
                    : (value) => setState(() => _neutered = value ?? 'unknown'),
              ),
              const SizedBox(height: 16),
              TextField(
                controller: _summary,
                maxLength: 300,
                maxLines: 3,
                enabled: !_saving,
                decoration: const InputDecoration(
                  labelText: '外貌特征与性格备注',
                  hintText: '例如：亲人可摸、左前爪白手套、尾巴尖弯曲',
                ),
              ),
              TextField(
                controller: _note,
                maxLength: 200,
                maxLines: 2,
                enabled: !_saving,
                decoration: const InputDecoration(
                  labelText: '给审核员的补充说明（可选）',
                ),
              ),
              if (_error != null) ...[
                const SizedBox(height: 8),
                Text(_error!, style: TextStyle(color: tokens.error)),
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: _saving ? null : () => Navigator.pop(context, false),
          child: const Text('取消'),
        ),
        FilledButton(
          onPressed: _saving ? null : _submit,
          child: Text(_saving ? '提交中…' : '提交审核'),
        ),
      ],
    );
  }
}
