import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../platform/contracts/preferences_store.dart';
import '../../providers/auth_provider.dart';
import '../../theme/app_theme_tokens.dart';
import 'cat_api.dart';
import 'cat_community.dart';
import 'cat_layout.dart';
import 'cat_recognition.dart';

class CampusCatsScreen extends StatefulWidget {
  const CampusCatsScreen({super.key, required this.dio});
  final Dio dio;

  @override
  State<CampusCatsScreen> createState() => _CampusCatsScreenState();
}

class _CampusCatsScreenState extends State<CampusCatsScreen> {
  static const _bookmarkKey = 'campus_cats_bookmarks';
  late final _api = CatApi(widget.dio);
  final _search = TextEditingController();
  final _items = <CampusCat>[];
  final _favorites = <int>{};
  AppPreferencesStore? _prefs;
  CancelToken? _request;
  Timer? _debounce;
  String? _afterSeen;
  int _after = 0;
  int _total = 0;
  int _pending = 0;
  bool _recent = true;
  bool _onlySaved = false;
  bool _savingBookmark = false;
  bool _loading = true;
  bool _ballots = false;
  String? _error;
  bool _unavailable = false;

  @override
  void initState() {
    super.initState();
    _load();
    _readBookmarks();
  }

  @override
  void dispose() {
    _request?.cancel();
    _debounce?.cancel();
    _search.dispose();
    super.dispose();
  }

  Future<void> _readBookmarks() async {
    try {
      final prefs = await AppPreferencesStore.getInstance();
      if (!mounted) return;
      setState(() {
        _prefs = prefs;
        _favorites.addAll((prefs.getStringList(_bookmarkKey) ?? [])
            .map(int.tryParse)
            .whereType<int>());
      });
      if (_onlySaved) _load();
    } catch (_) {
      if (mounted) catMessage(context, '无法读取本机收藏');
    }
  }

  Future<bool> _toggleBookmark(int id) async {
    if (_savingBookmark) return _favorites.contains(id);
    _savingBookmark = true;
    try {
      final prefs = _prefs ?? await AppPreferencesStore.getInstance();
      final updated = {..._favorites};
      if (!updated.remove(id)) updated.add(id);
      if (!await prefs.setStringList(
          _bookmarkKey, updated.map((id) => '$id').toList())) {
        throw StateError('保存本机收藏失败');
      }
      if (!mounted) return updated.contains(id);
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
    final recent = _recent;
    try {
      if (_onlySaved) {
        final ids = _favorites.toList(growable: false);
        final saved = <CampusCat>[];
        for (var start = 0; start < ids.length; start += 200) {
          final group = ids.skip(start).take(200).toList();
          var after = 0;
          do {
            final result = await _api.home(
                term: term,
                recent: false,
                ids: group,
                after: after,
                cancel: request);
            if (!mounted || request.isCancelled) return;
            saved.addAll(result.page.items);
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
          _after = 0;
          _afterSeen = null;
        });
        return;
      }
      final result = await _api.home(
          term: term,
          recent: recent,
          after: append ? _after : 0,
          afterSeen: append ? _afterSeen : null,
          cancel: request);
      if (!mounted || request.isCancelled) return;
      setState(() {
        final seen = _items.map((cat) => cat.id).toSet();
        _items.addAll(result.page.items.where((cat) => seen.add(cat.id)));
        _total = result.count;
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

  Future<void> _recognize() async {
    final account = await requireCatAccount(context, _api);
    if (account == null || !mounted) return;
    final posted = await showCatPage<bool>(
      context,
      CatRecognition(account: account, openCat: _openCat),
    );
    if (posted == true && mounted) _load();
  }

  Future<void> _openCat(BuildContext from, int id) async {
    final changed = await showCatPage<bool>(
        from,
        _CatDetail(
          api: _api,
          id: id,
          favorite: _favorites.contains(id),
          onFavorite: _toggleBookmark,
          openCat: _openCat,
        ));
    if (changed == true && mounted) _load();
  }

  Future<void> _own() async {
    final account = await requireCatAccount(context, _api);
    if (account == null || !mounted) return;
    await showCatPage<void>(
        context, CatReceipts(account: account, onCat: _openCat));
    if (mounted) _load();
  }

  @override
  Widget build(BuildContext context) {
    final auth = context.watch<AuthProvider?>();
    final account = auth?.isLoggedIn == true && auth?.user != null
        ? CatAccount(_api, auth!)
        : null;
    return CatScaffold(
      title: '校园猫',
      actions: [
        TextButton.icon(
            onPressed: _unavailable ? null : _own,
            icon: const Icon(Icons.article_outlined, size: 19),
            label: const Text('我的投稿')),
        const SizedBox(width: 8),
      ],
      footer: _ballots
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
                Expanded(child: _tab(false, '图鉴')),
                const SizedBox(width: 6),
                Expanded(child: _tab(true, '待辨认')),
              ],
            ),
          ),
          Expanded(
            child: !_ballots
                ? _atlas()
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
                        onChanged: _load,
                      ),
          ),
        ],
      ),
    );
  }

  Widget _tab(bool ballots, String title) {
    final tokens = AppThemeTokens.of(context);
    final selected = _ballots == ballots;
    return Semantics(
      selected: selected,
      button: true,
      child: Material(
        color: selected ? tokens.primaryContainer : Colors.transparent,
        borderRadius: BorderRadius.circular(13),
        child: InkWell(
          borderRadius: BorderRadius.circular(13),
          onTap: () => setState(() => _ballots = ballots),
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 44),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
              child: Center(
                child: Wrap(
                  alignment: WrapAlignment.center,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  spacing: 7,
                  children: [
                    Text(title,
                        style: TextStyle(
                          color: selected
                              ? tokens.onPrimaryContainer
                              : tokens.textSecondary,
                          fontWeight:
                              selected ? FontWeight.w700 : FontWeight.w500,
                        )),
                    if (ballots && _pending > 0)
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
    return Column(
      children: [
        Padding(
          padding: catPadding.copyWith(top: 6, bottom: 8),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              TextField(
                controller: _search,
                onChanged: (_) => _onSearch(),
                onSubmitted: (_) => _load(),
                textInputAction: TextInputAction.search,
                decoration: InputDecoration(
                  hintText: '搜索猫咪名称或编号',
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
                children: [
                  Wrap(
                    spacing: 8,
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
                        _onlySaved || _search.text.trim().isNotEmpty
                            ? '已显示 ${_items.length} 份档案'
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
      final searched = _search.text.trim().isNotEmpty;
      return CatStateView(
        title: searched
            ? '未找到匹配档案'
            : _onlySaved
                ? '还没有收藏'
                : '还没有猫咪档案',
        icon: searched ? Icons.search_rounded : Icons.pets_rounded,
        action: searched
            ? '清除搜索'
            : _onlySaved
                ? '浏览全部'
                : '拍照识猫',
        onAction: () {
          if (!searched && !_onlySaved) {
            _recognize();
            return;
          }
          if (searched) _search.clear();
          if (!searched) setState(() => _onlySaved = false);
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
          physics: const AlwaysScrollableScrollPhysics(),
          slivers: [
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(22, 0, 22, 12),
              sliver: SliverGrid.builder(
                gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: columns,
                  crossAxisSpacing: 12,
                  mainAxisSpacing: 12,
                  mainAxisExtent: cardWidth * .79 + 24 + 43 * scale,
                ),
                itemCount: _items.length,
                itemBuilder: (context, index) {
                  final cat = _items[index];
                  final saved = _favorites.contains(cat.id);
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
                                  onPressed: () => _toggleBookmark(cat.id),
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
                        Padding(
                          padding: const EdgeInsets.fromLTRB(12, 4, 8, 0),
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
      required this.openCat});
  final CatApi api;
  final int id;
  final bool favorite;
  final Future<bool> Function(int) onFavorite;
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

  @override
  Widget build(BuildContext context) {
    final cat = _cat;
    final tokens = AppThemeTokens.of(context);
    return CatScaffold(
      title: '猫咪档案',
      footer: cat == null
          ? null
          : FilledButton.icon(
              onPressed: _addSighting,
              icon: const Icon(Icons.add_a_photo_outlined),
              label: const Text('补一条目击'),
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
                  AspectRatio(
                    aspectRatio: 1.38,
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        CatPhoto(
                            url: widget.api.publicUrl(cat.photo),
                            label: cat.name,
                            onTap: () => viewCatPhoto(context,
                                url: widget.api.publicUrl(cat.photo))),
                        Positioned(
                            right: 8,
                            bottom: 8,
                            child: IconButton.filledTonal(
                              icon: const Icon(Icons.fullscreen_rounded),
                              tooltip: '全屏查看照片',
                              onPressed: () => viewCatPhoto(context,
                                  url: widget.api.publicUrl(cat.photo)),
                            )),
                      ],
                    ),
                  ),
                  const SizedBox(height: 16),
                  Row(children: [
                    Expanded(
                        child: Text(cat.name,
                            style: Theme.of(context).textTheme.headlineMedium)),
                    OutlinedButton.icon(
                      onPressed: _bookmarkBusy
                          ? null
                          : () async {
                              setState(() => _bookmarkBusy = true);
                              final value = await widget.onFavorite(cat.id);
                              if (mounted) {
                                setState(() {
                                  _favorite = value;
                                  _bookmarkBusy = false;
                                });
                              }
                            },
                      icon: Icon(
                          _favorite ? Icons.bookmark : Icons.bookmark_border),
                      label: Text(_favorite ? '已收藏' : '收藏'),
                    ),
                  ]),
                  const SizedBox(height: 6),
                  Text('最近目击  ${catTime(cat.lastSeen, clock: true)}',
                      style: TextStyle(color: tokens.textSecondary)),
                  const SizedBox(height: 12),
                  const Divider(),
                  Row(children: [
                    Expanded(
                        child: Text('目击记录',
                            style: Theme.of(context).textTheme.titleMedium)),
                    Text('${cat.sightings} 条',
                        style: TextStyle(color: tokens.textSecondary)),
                  ]),
                  const SizedBox(height: 8),
                  for (final item in _sightings)
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      leading: SizedBox.square(
                          dimension: 52,
                          child: CatPhoto(
                              url: widget.api.publicUrl(item.thumb),
                              radius: 10)),
                      title: Text(catTime(item.time, clock: true)),
                      trailing: const Icon(Icons.chevron_right_rounded),
                      onTap: () => viewCatPhoto(context,
                          url: widget.api.publicUrl(item.photo)),
                    ),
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
