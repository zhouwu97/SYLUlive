import 'dart:async';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';

import '../../theme/app_theme_tokens.dart';
import '../../widgets/app_dialog.dart';
import 'cat_api.dart';
import 'cat_layout.dart';

class CatBallots extends StatefulWidget {
  const CatBallots({
    super.key,
    required this.account,
    required this.onChanged,
    this.onCat,
    this.id,
  });
  final CatAccount account;
  final VoidCallback onChanged;
  final Future<void> Function(BuildContext, int)? onCat;
  final int? id;

  @override
  State<CatBallots> createState() => _CatBallotsState();
}

class _CatBallotsState extends State<CatBallots> {
  CatAccount get _account => widget.account;
  final _cancel = CancelToken();
  final _queue = <CatBallot>[];
  int _index = 0;
  int _after = 0;
  int? _selected;
  bool _loading = true;
  bool _voting = false;
  String? _error;
  Future<Uint8List>? _photo;
  Timer? _deadline;

  @override
  void initState() {
    super.initState();
    _account.auth.addListener(_sessionChanged);
    _load();
  }

  @override
  void dispose() {
    _deadline?.cancel();
    _account.auth.removeListener(_sessionChanged);
    _cancel.cancel();
    super.dispose();
  }

  void _sessionChanged() {
    if (_account.active) return;
    _cancel.cancel();
    setState(() {
      _queue.clear();
      _index = 0;
      _photo = null;
    });
  }

  bool get _active => mounted && _account.active;
  CatBallot? get _current =>
      _index >= 0 && _index < _queue.length ? _queue[_index] : null;

  Future<void> _load({bool reset = true, int? stay}) async {
    if (!_active) return;
    setState(() {
      _loading = _queue.isEmpty || stay == null;
      _error = null;
    });
    try {
      final page = await _account.ballots(_cancel,
          after: reset ? 0 : _after, id: stay ?? widget.id);
      if (!_active) return;
      setState(() {
        if (reset) {
          _queue.clear();
          _index = 0;
        }
        final seen = _queue.map((item) => item.id).toSet();
        _queue.addAll(page.items.where((item) => seen.add(item.id)));
        _after = page.after;
        _loading = false;
        if (_index >= _queue.length) _index = 0;
        _showCurrent();
      });
    } catch (error) {
      if (!_active) return;
      setState(() {
        _loading = false;
        _error = catErrorText(error);
      });
    }
  }

  void _showCurrent() {
    _deadline?.cancel();
    final current = _current;
    if (current == null) {
      _photo = null;
      _selected = null;
      return;
    }
    _selected = current.myVote;
    _photo = _account.ballotPhoto(current.id, _cancel);
    final remaining = current.deadline.difference(DateTime.now());
    if (remaining.isNegative) return;
    _deadline = Timer(remaining, () {
      if (_active) setState(() {});
    });
  }

  void _removeCurrent() {
    if (_queue.isEmpty || !_active) return;
    setState(() {
      _queue.removeAt(_index);
      if (_index >= _queue.length && _queue.isNotEmpty) {
        _index = _queue.length - 1;
      }
      _showCurrent();
    });
    if (_queue.isEmpty && _after != 0) _load(reset: false);
  }

  void _next() {
    if (_queue.isEmpty || !_active) return;
    if (_index + 1 < _queue.length) {
      setState(() {
        _index++;
        _showCurrent();
      });
      return;
    }
    if (_after != 0) {
      _load(reset: false);
      return;
    }
    if (_queue.length > 1) {
      setState(() {
        _index = 0;
        _showCurrent();
      });
      catMessage(context, '已回到第一张待辨认照片');
    }
  }

  void _prev() {
    if (_index <= 0 || !_active) return;
    setState(() {
      _index--;
      _showCurrent();
    });
  }

  Future<void> _vote(CatBallot ballot, {int? catId}) async {
    if (!_active || _voting || ballot.isOwn) return;
    if (catId == null && _selected == null) return;
    setState(() => _voting = true);
    try {
      await _account.vote(
        ballot.id,
        _cancel,
        option: catId == null ? _selected : null,
        catId: catId,
      );
      if (!mounted || !_account.active) return;
      final page = await _account.ballots(_cancel, id: ballot.id);
      if (!mounted || !_account.active) return;
      if (page.items.isEmpty) {
        _removeCurrent();
      } else {
        setState(() {
          _queue[_index] = page.items.first;
          _selected = page.items.first.myVote;
        });
      }
      catMessage(context, '投票已提交');
      widget.onChanged();
    } catch (error) {
      if (!mounted || !_account.active) return;
      catMessage(context, catErrorText(error));
      if (catErrorStatus(error) == 409 || catErrorStatus(error) == 404) {
        _removeCurrent();
        widget.onChanged();
      }
    } finally {
      if (_active) setState(() => _voting = false);
    }
  }

  Future<void> _pickCatalogCat(CatBallot ballot) async {
    final picked = await showAppDialog<CampusCat>(
      context: context,
      builder: (context) => _CatalogCatPickerDialog(api: _account.api),
    );
    if (picked == null || !_active) return;
    await _vote(ballot, catId: picked.id);
  }

  @override
  Widget build(BuildContext context) {
    if (!_account.active) {
      return const CatStateView(title: '登录状态已变化', icon: Icons.lock_outline);
    }
    if (_loading) return const Center(child: CircularProgressIndicator());
    if (_error != null) {
      return CatStateView(
          title: _error!,
          icon: Icons.cloud_off_outlined,
          action: '重试',
          onAction: _load);
    }
    final current = _current;
    if (current == null) {
      return CatStateView(
          title: '暂时没有待辨认照片',
          icon: Icons.pets_rounded,
          action: '刷新',
          onAction: _load);
    }
    final tokens = AppThemeTokens.of(context);
    final choice =
        current.options.where((item) => item.id == _selected).firstOrNull;
    final closed = !current.deadline.isAfter(DateTime.now());
    final referenceThumb = choice?.thumb;
    final referenceFull = choice?.photo ?? choice?.thumb;
    final alreadyVotedSame =
        _selected != null && _selected == current.myVote && !closed;
    final hasNext = _index + 1 < _queue.length || _after != 0;
    return Column(
      children: [
        Expanded(
          child: RefreshIndicator(
            onRefresh: _voting ? () async {} : _load,
            child: ListView(
              physics: const AlwaysScrollableScrollPhysics(),
              padding: catPadding,
              children: [
                Wrap(
                  alignment: WrapAlignment.spaceBetween,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  spacing: 8,
                  children: [
                    Text('对照照片辨认',
                        style: Theme.of(context).textTheme.headlineSmall),
                    if (_queue.length > 1)
                      Text('${_index + 1} / ${_queue.length}',
                          style: TextStyle(color: tokens.textSecondary)),
                  ],
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  children: [
                    Chip(
                      avatar: const Icon(Icons.schedule_rounded, size: 17),
                      label: Text(closed
                          ? '投票已截止'
                          : '${catTime(current.deadline, clock: true)} 截止'),
                    ),
                    if (current.isOwn)
                      const Chip(
                        avatar: Icon(Icons.info_outline, size: 17),
                        label: Text('本人投稿不可自投'),
                      ),
                  ],
                ),
                const SizedBox(height: 12),
                Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Expanded(
                    child: _Comparison(
                      title: '待辨认照片',
                      child: FutureBuilder<Uint8List>(
                        key: ValueKey(current.id),
                        future: _photo,
                        builder: (context, snapshot) {
                          if (snapshot.hasError) {
                            return TextButton.icon(
                              onPressed: () => setState(() {
                                _photo =
                                    _account.ballotPhoto(current.id, _cancel);
                              }),
                              icon: const Icon(Icons.refresh),
                              label: const Text('重试加载'),
                            );
                          }
                          if (!snapshot.hasData) {
                            return const Center(
                                child: CircularProgressIndicator());
                          }
                          final bytes = snapshot.data!;
                          return CatPhoto(
                              bytes: bytes,
                              fit: BoxFit.contain,
                              label: '待辨认照片',
                              onTap: () => viewCatPhoto(context,
                                  bytes: bytes, account: _account));
                        },
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: _Comparison(
                      title: choice?.catId != null
                          ? '${choice!.name} · 参考照'
                          : '档案参考照',
                      action: choice?.catId != null && widget.onCat != null
                          ? TextButton(
                              onPressed: () =>
                                  widget.onCat!(context, choice!.catId!),
                              style: TextButton.styleFrom(
                                visualDensity: VisualDensity.compact,
                                padding:
                                    const EdgeInsets.symmetric(horizontal: 6),
                              ),
                              child: const Text('查看档案'),
                            )
                          : null,
                      child: referenceThumb != null
                          ? CatPhoto(
                              url: _account.api.publicUrl(referenceThumb),
                              fit: BoxFit.contain,
                              onTap: () => viewCatPhoto(context,
                                  url: _account.api.publicUrl(
                                      referenceFull ?? referenceThumb)))
                          : Center(
                              child: Padding(
                              padding: const EdgeInsets.all(10),
                              child: Text(
                                choice == null ? '选择候选查看参考照' : '当前选项没有参考照',
                                textAlign: TextAlign.center,
                                style: TextStyle(color: tokens.textSecondary),
                              ),
                            )),
                    ),
                  ),
                ]),
                const SizedBox(height: 16),
                RadioGroup<int>(
                  groupValue: _selected,
                  onChanged: (value) {
                    if (current.isOwn) return;
                    setState(() => _selected = value);
                  },
                  child: Column(
                    children: [
                      for (final option in current.options)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 8),
                          child: CatCard(
                            selected: option.id == _selected,
                            child: RadioListTile<int>(
                              value: option.id,
                              enabled: !_voting && !closed && !current.isOwn,
                              title: Text(option.name),
                              secondary: Text('${option.votes} 票',
                                  style:
                                      TextStyle(color: tokens.textSecondary)),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
                if (!closed && !current.isOwn)
                  Align(
                    alignment: Alignment.centerLeft,
                    child: TextButton.icon(
                      onPressed:
                          _voting ? null : () => _pickCatalogCat(current),
                      icon: const Icon(Icons.search_rounded, size: 18),
                      label: const Text('都不是？从图鉴选其他猫'),
                    ),
                  ),
                const SizedBox(height: 4),
                Text(
                  current.isOwn
                      ? '这是你的投稿，等待其他同学辨认。截止时需至少 2 票且无平票才自动归档。'
                      : closed
                          ? '投票已截止，等待系统结算。'
                          : '截止前可改选；至少 2 票且无平票时自动归档。',
                  style: TextStyle(color: tokens.textSecondary),
                ),
              ],
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(22, 8, 22, 12),
          child: Row(
            children: [
              if (_index > 0) ...[
                OutlinedButton(
                  onPressed: _voting ? null : _prev,
                  child: const Text('上一张'),
                ),
                const SizedBox(width: 8),
              ],
              if (!alreadyVotedSame && widget.id == null) ...[
                OutlinedButton(
                  onPressed: _voting || (_queue.length <= 1 && _after == 0)
                      ? null
                      : _next,
                  child: const Text('跳过'),
                ),
                const SizedBox(width: 12),
              ],
              Expanded(
                child: alreadyVotedSame && hasNext
                    ? FilledButton(
                        onPressed: _voting ? null : _next,
                        child: const Text('已投票 · 下一张'),
                      )
                    : FilledButton(
                        onPressed: closed ||
                                current.isOwn ||
                                _voting ||
                                _selected == null ||
                                _selected == current.myVote
                            ? null
                            : () => _vote(current),
                        child: Text(current.isOwn
                            ? '等待其他同学投票'
                            : _voting
                                ? '提交中…'
                                : alreadyVotedSame
                                    ? '已投票'
                                    : '提交投票'),
                      ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _CatalogCatPickerDialog extends StatefulWidget {
  const _CatalogCatPickerDialog({required this.api});
  final CatApi api;

  @override
  State<_CatalogCatPickerDialog> createState() =>
      _CatalogCatPickerDialogState();
}

class _CatalogCatPickerDialogState extends State<_CatalogCatPickerDialog> {
  final _search = TextEditingController();
  CancelToken? _request;
  Timer? _debounce;
  List<CampusCat> _cats = const [];
  bool _loading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _request?.cancel();
    _search.dispose();
    super.dispose();
  }

  void _onChanged(String _) {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 240), _load);
  }

  Future<void> _load() async {
    _request?.cancel();
    final cancel = _request = CancelToken();
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final result = await widget.api.home(
        term: _search.text.trim(),
        recent: true,
        cancel: cancel,
      );
      if (!mounted || cancel.isCancelled) return;
      setState(() {
        _cats = result.page.items;
        _loading = false;
      });
    } catch (error) {
      if (!mounted || cancel.isCancelled) return;
      setState(() {
        _error = catErrorText(error);
        _loading = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final tokens = AppThemeTokens.of(context);
    return AppAlertDialog(
      title: const Text('从图鉴选择猫咪'),
      content: SizedBox(
        width: 360,
        height: 400,
        child: Column(
          children: [
            TextField(
              controller: _search,
              onChanged: _onChanged,
              onSubmitted: (_) => _load(),
              decoration: const InputDecoration(
                hintText: '搜索名称、别名、花色、片区或编号',
                prefixIcon: Icon(Icons.search_rounded),
                isDense: true,
              ),
            ),
            const SizedBox(height: 10),
            Expanded(
              child: _loading
                  ? const Center(child: CircularProgressIndicator())
                  : _error != null
                      ? Center(
                          child: TextButton(
                              onPressed: _load, child: Text('$_error · 重试')))
                      : _cats.isEmpty
                          ? Center(
                              child: Text('未找到匹配档案',
                                  style:
                                      TextStyle(color: tokens.textSecondary)))
                          : ListView.separated(
                              itemCount: _cats.length,
                              separatorBuilder: (_, __) =>
                                  const Divider(height: 1),
                              itemBuilder: (context, index) {
                                final cat = _cats[index];
                                return ListTile(
                                  contentPadding: EdgeInsets.zero,
                                  leading: SizedBox.square(
                                    dimension: 44,
                                    child: CatPhoto(
                                        url: widget.api.publicUrl(cat.thumb),
                                        radius: 8),
                                  ),
                                  title: Text(cat.name),
                                  subtitle: cat.metaTags.isEmpty
                                      ? Text('#${cat.id}')
                                      : Text(cat.metaTags.join(' · ')),
                                  onTap: () => Navigator.pop(context, cat),
                                );
                              },
                            ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('取消'),
        ),
      ],
    );
  }
}

class _Comparison extends StatelessWidget {
  const _Comparison({required this.title, required this.child, this.action});
  final String title;
  final Widget child;
  final Widget? action;

  @override
  Widget build(BuildContext context) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SizedBox(
            height: 36,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                Expanded(
                    child: Text(title,
                        maxLines: 1, overflow: TextOverflow.ellipsis)),
                if (action != null) action!,
              ],
            ),
          ),
          const SizedBox(height: 6),
          AspectRatio(
            aspectRatio: 1,
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: AppThemeTokens.of(context).surfaceMuted,
                borderRadius: BorderRadius.circular(16),
              ),
              child: child,
            ),
          ),
        ],
      );
}

class CatReceipts extends StatefulWidget {
  const CatReceipts({super.key, required this.account, required this.onCat});
  final CatAccount account;
  final Future<void> Function(BuildContext, int) onCat;

  @override
  State<CatReceipts> createState() => _CatReceiptsState();
}

class _CatReceiptsState extends State<CatReceipts> {
  CatAccount get _account => widget.account;
  CancelToken? _request;
  final _mutation = CancelToken();
  final _items = <CatReceipt>[];
  final _suggestions = <CatSuggestion>[];
  final _privateThumbs = <int, Future<Uint8List>>{};
  bool _showSuggestions = false;
  bool _loading = true;
  int _after = 0;
  int? _withdrawing;
  String _filter = '';
  String? _error;

  @override
  void initState() {
    super.initState();
    _account.auth.addListener(_sessionChanged);
    _load();
  }

  void _sessionChanged() {
    if (_account.active) return;
    _request?.cancel();
    _mutation.cancel();
    setState(() {
      _items.clear();
      _suggestions.clear();
      _privateThumbs.clear();
    });
  }

  @override
  void dispose() {
    _account.auth.removeListener(_sessionChanged);
    _request?.cancel();
    _mutation.cancel();
    super.dispose();
  }

  Future<void> _load({bool append = false}) async {
    if (!_account.active) return;
    _request?.cancel();
    final request = _request = CancelToken();
    setState(() {
      _loading = true;
      _error = null;
      if (!append) {
        if (_showSuggestions) {
          _suggestions.clear();
        } else {
          _items.clear();
        }
      }
    });
    try {
      if (_showSuggestions) {
        final page = await _account.suggestions(request,
            after: append ? _after : 0);
        if (!mounted || !_account.active || request.isCancelled) return;
        setState(() {
          _suggestions.addAll(page.items);
          _after = page.after;
        });
      } else {
        final page = await _account.receipts(request,
            status: _filter, after: append ? _after : 0);
        if (!mounted || !_account.active || request.isCancelled) return;
        setState(() {
          _items.addAll(page.items);
          _after = page.after;
        });
      }
    } catch (error) {
      if (mounted && _account.active && !request.isCancelled) {
        setState(() => _error = catErrorText(error));
      }
    } finally {
      if (mounted && _account.active && !request.isCancelled) {
        setState(() => _loading = false);
      }
    }
  }

  Future<void> _withdraw(CatReceipt item) async {
    if (_withdrawing != null || !_account.active) return;
    final onlyRecord = item.status == 'rejected' || item.status == 'unresolved';
    final confirm = await showAppDialog<bool>(
      context: context,
      builder: (context) => AppAlertDialog(
        title: Text(onlyRecord ? '删除这条记录？' : '撤回这条投稿？'),
        content: Text(onlyRecord
            ? '这条记录将从「我的投稿」列表中移除。'
            : '裁剪照片会从图鉴或待辨认列表移除。'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('取消')),
          FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: Text(onlyRecord ? '删除记录' : '撤回投稿')),
        ],
      ),
    );
    if (confirm != true || !mounted || !_account.active) return;
    setState(() => _withdrawing = item.id);
    try {
      await _account.withdraw(item.id, _mutation);
      if (!mounted || !_account.active) return;
      setState(() {
        _items.removeWhere((entry) => entry.id == item.id);
        _privateThumbs.remove(item.id);
      });
      catMessage(context, onlyRecord ? '记录已删除' : '投稿已撤回');
    } catch (error) {
      if (mounted && _account.active) catMessage(context, catErrorText(error));
    } finally {
      if (mounted && _account.active) setState(() => _withdrawing = null);
    }
  }

  @override
  Widget build(BuildContext context) => CatScaffold(
        title: '我的投稿',
        body: !_account.active
            ? const CatStateView(title: '登录状态已变化', icon: Icons.lock_outline)
            : Column(
                children: [
                  Padding(
                    padding: catPadding.copyWith(bottom: 6),
                    child: Row(
                      children: [
                        Expanded(
                          child: ChoiceChip(
                            label: const Center(child: Text('目击投稿')),
                            selected: !_showSuggestions,
                            showCheckmark: false,
                            onSelected: (_) {
                              if (!_showSuggestions) return;
                              setState(() => _showSuggestions = false);
                              _load();
                            },
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: ChoiceChip(
                            label: const Center(child: Text('资料建议')),
                            selected: _showSuggestions,
                            showCheckmark: false,
                            onSelected: (_) {
                              if (_showSuggestions) return;
                              setState(() => _showSuggestions = true);
                              _load();
                            },
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (!_showSuggestions)
                    Padding(
                      padding: catPadding.copyWith(top: 4, bottom: 8),
                      child: Align(
                        alignment: Alignment.centerLeft,
                        child: Wrap(
                          spacing: 8,
                          runSpacing: 6,
                          children: [
                            for (final (key, title) in const [
                              ('', '全部'),
                              ('review', '待审核'),
                              ('pending', '待辨认'),
                              ('confirmed', '已归档'),
                              ('rejected', '未通过'),
                              ('unresolved', '未归档'),
                            ])
                              ChoiceChip(
                                label: Text(title),
                                selected: _filter == key,
                                onSelected: (_) {
                                  if (_filter == key) return;
                                  setState(() => _filter = key);
                                  _load();
                                },
                              ),
                          ],
                        ),
                      ),
                    ),
                  Expanded(
                      child: _showSuggestions ? _suggestionsBody() : _body()),
                ],
              ),
      );

  Widget _body() {
    if (_items.isEmpty) {
      if (_loading) return const Center(child: CircularProgressIndicator());
      if (_error != null) {
        return CatStateView(
            title: _error!,
            icon: Icons.cloud_off_outlined,
            action: '重试',
            onAction: _load);
      }
      return const CatStateView(title: '暂无投稿记录', icon: Icons.article_outlined);
    }
    return RefreshIndicator(
      onRefresh: _load,
      child: ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: catPadding,
        children: [
          for (final item in _items) ...[
            _receipt(item),
            const SizedBox(height: 12),
          ],
          if (_loading) const Center(child: CircularProgressIndicator()),
          if (!_loading && (_after != 0 || _error != null))
            TextButton(
                onPressed: () => _load(append: true),
                child: Text(_error == null ? '加载更多' : '加载失败，重试')),
        ],
      ),
    );
  }

  Widget _suggestionsBody() {
    if (_suggestions.isEmpty) {
      if (_loading) return const Center(child: CircularProgressIndicator());
      if (_error != null) {
        return CatStateView(
            title: _error!,
            icon: Icons.cloud_off_outlined,
            action: '重试',
            onAction: _load);
      }
      return const CatStateView(
        title: '暂无资料建议',
        icon: Icons.edit_note_rounded,
        description: '在猫咪档案页点「提供名字 / 补充资料」即可提交审核。',
      );
    }
    final tokens = AppThemeTokens.of(context);
    return RefreshIndicator(
      onRefresh: _load,
      child: ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: catPadding,
        children: [
          for (final item in _suggestions) ...[
            CatCard(
              padding: const EdgeInsets.fromLTRB(14, 12, 14, 6),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(children: [
                    Expanded(
                      child: Text(
                        item.catName.isNotEmpty
                            ? item.catName
                            : '校园猫 #${item.catId}',
                        style: Theme.of(context).textTheme.titleSmall,
                      ),
                    ),
                    Chip(
                      label: Text(switch (item.status) {
                        'approved' => '已通过',
                        'rejected' => '未通过',
                        _ => '待审核',
                      }),
                    ),
                  ]),
                  const SizedBox(height: 6),
                  Text(
                    [
                      if (item.proposedName.isNotEmpty)
                        '名称：${item.proposedName}',
                      if (item.proposedAliases.isNotEmpty)
                        '别名：${item.proposedAliases}',
                      if (item.proposedCoat.isNotEmpty)
                        '花色：${item.proposedCoat}',
                      if (item.proposedArea.isNotEmpty)
                        '常出没：${item.proposedArea}',
                      if (item.proposedNeutered.isNotEmpty)
                        '绝育：${catNeuteredLabel(item.proposedNeutered)}',
                      if (item.proposedSummary.isNotEmpty)
                        '备注：${item.proposedSummary}',
                    ].join('\n'),
                    style: TextStyle(color: tokens.textSecondary),
                  ),
                  if (item.reason.isNotEmpty) ...[
                    const SizedBox(height: 6),
                    Text('审核说明：${item.reason}',
                        style: TextStyle(color: tokens.error)),
                  ],
                  const SizedBox(height: 4),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(catTime(item.createdAt, clock: true),
                          style: Theme.of(context).textTheme.bodySmall),
                      TextButton(
                        onPressed: () => widget.onCat(context, item.catId),
                        child: const Text('查看档案'),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            const SizedBox(height: 12),
          ],
          if (_loading) const Center(child: CircularProgressIndicator()),
          if (!_loading && (_after != 0 || _error != null))
            TextButton(
                onPressed: () => _load(append: true),
                child: Text(_error == null ? '加载更多' : '加载失败，重试')),
        ],
      ),
    );
  }

  Widget _receiptThumb(CatReceipt item) {
    final thumb = item.thumb;
    if (thumb == null || thumb.isEmpty) {
      return const SizedBox.shrink();
    }
    if (thumb.startsWith('/cats/')) {
      return SizedBox.square(
        dimension: 52,
        child: CatPhoto(url: _account.api.publicUrl(thumb), radius: 10),
      );
    }
    final future = _privateThumbs[item.id] ??=
        _account.sightingThumb(item.id, _mutation);
    return SizedBox.square(
      dimension: 52,
      child: FutureBuilder<Uint8List>(
        future: future,
        builder: (context, snapshot) => snapshot.hasData
            ? CatPhoto(bytes: snapshot.data, radius: 10)
            : DecoratedBox(
                decoration: BoxDecoration(
                  color: AppThemeTokens.of(context).surfaceMuted,
                  borderRadius: BorderRadius.circular(10),
                ),
                child: const Icon(Icons.pets_rounded, size: 20),
              ),
      ),
    );
  }

  Widget _receipt(CatReceipt item) {
    final tokens = AppThemeTokens.of(context);
    final (title, icon) = switch (item.status) {
      'review' => ('待审核', Icons.hourglass_top_rounded),
      'rejected' => ('未通过', Icons.info_outline),
      'pending' => ('待辨认', Icons.schedule_rounded),
      'confirmed' => ('已归档', Icons.check_rounded),
      _ => ('未归档', Icons.info_outline),
    };
    final onlyRecord = item.status == 'rejected' || item.status == 'unresolved';
    final deadline = item.deadline;
    final open = item.status == 'pending' &&
        deadline != null &&
        deadline.isAfter(DateTime.now());
    final description = switch (item.status) {
      'review' => '管理员审核通过后将归档或发起待辨认投票',
      'rejected' => item.reason ?? '这条投稿未通过审核',
      'pending' when open => '投票将于 ${catTime(deadline, clock: true)} 截止',
      'pending' => '投票已截止，正在结算',
      'confirmed' => item.catName.isNotEmpty
          ? '这次目击已加入「${item.catName}」档案'
          : '这次目击已加入校园猫档案',
      _ => (item.reason != null && item.reason!.isNotEmpty)
          ? item.reason!
          : '投票结束，暂无有效辨认结果',
    };
    return CatCard(
      padding: const EdgeInsets.fromLTRB(14, 10, 14, 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(children: [
            if (item.thumb != null && item.thumb!.isNotEmpty) ...[
              _receiptThumb(item),
              const SizedBox(width: 10),
            ] else ...[
              Icon(icon, color: tokens.primary),
              const SizedBox(width: 10),
            ],
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(catTime(item.time, clock: true),
                      style: Theme.of(context).textTheme.titleSmall),
                  if (item.catName.isNotEmpty)
                    Text(item.catName,
                        style: TextStyle(
                            color: tokens.textSecondary, fontSize: 12)),
                ],
              ),
            ),
            Chip(label: Text(title)),
          ]),
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: Text(description,
                style: TextStyle(color: tokens.textSecondary)),
          ),
          const Divider(height: 1),
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            children: [
              if (open)
                TextButton(
                  onPressed: () async {
                    await showCatPage<void>(
                        context,
                        CatScaffold(
                          title: '待辨认',
                          body: CatBallots(
                            account: _account,
                            id: item.id,
                            onCat: widget.onCat,
                            onChanged: () {},
                          ),
                        ));
                    if (mounted && _account.active) _load();
                  },
                  child: const Text('查看投票'),
                ),
              if (item.catId != null)
                TextButton(
                    onPressed: () => widget.onCat(context, item.catId!),
                    child: const Text('查看档案')),
              TextButton(
                onPressed: _withdrawing != null ? null : () => _withdraw(item),
                style: TextButton.styleFrom(foregroundColor: tokens.error),
                child: Text(_withdrawing == item.id
                    ? (onlyRecord ? '删除中…' : '撤回中…')
                    : (onlyRecord ? '删除记录' : '撤回投稿')),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
