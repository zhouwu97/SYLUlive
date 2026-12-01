import 'dart:async';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';

import '../../theme/app_theme_tokens.dart';
import 'cat_api.dart';
import 'cat_layout.dart';

class CatBallots extends StatefulWidget {
  const CatBallots(
      {super.key, required this.account, required this.onChanged, this.id});
  final CatAccount account;
  final VoidCallback onChanged;
  final int? id;

  @override
  State<CatBallots> createState() => _CatBallotsState();
}

class _CatBallotsState extends State<CatBallots> {
  CatAccount get _account => widget.account;
  final _cancel = CancelToken();
  final _queue = <CatBallot>[];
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
      _photo = null;
    });
  }

  bool get _active => mounted && _account.active;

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
        if (reset) _queue.clear();
        _queue.addAll(page.items);
        _after = page.after;
        _loading = false;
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
    if (_queue.isEmpty) {
      _photo = null;
      _selected = null;
      return;
    }
    final current = _queue.first;
    _selected = current.myVote;
    _photo = _account.ballotPhoto(current.id, _cancel);
    final remaining = current.deadline.difference(DateTime.now());
    if (remaining.isNegative) return;
    _deadline = Timer(remaining, () {
      if (_active) setState(() {});
    });
  }

  void _skip() {
    if (_queue.isEmpty || !_active) return;
    setState(() {
      _queue.removeAt(0);
      _showCurrent();
    });
    if (_queue.isEmpty && _after != 0) _load(reset: false);
  }

  Future<void> _vote(CatBallot ballot) async {
    if (!_active || _selected == null || _voting) return;
    setState(() => _voting = true);
    try {
      await _account.vote(ballot.id, _selected!, _cancel);
      if (!mounted || !_account.active) return;
      final page = await _account.ballots(_cancel, id: ballot.id);
      if (!mounted || !_account.active) return;
      if (page.items.isEmpty) {
        _skip();
      } else {
        setState(() {
          _queue[0] = page.items.first;
          _selected = page.items.first.myVote;
        });
      }
      catMessage(context, '投票已提交');
      widget.onChanged();
    } catch (error) {
      if (!mounted || !_account.active) return;
      catMessage(context, catErrorText(error));
      if (catErrorStatus(error) == 409 || catErrorStatus(error) == 404) {
        _skip();
        widget.onChanged();
      }
    } finally {
      if (_active) setState(() => _voting = false);
    }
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
    if (_queue.isEmpty) {
      return CatStateView(
          title: '暂时没有待辨认照片',
          icon: Icons.pets_rounded,
          action: '刷新',
          onAction: _load);
    }
    final current = _queue.first;
    final tokens = AppThemeTokens.of(context);
    final choice =
        current.options.where((item) => item.id == _selected).firstOrNull;
    final closed = !current.deadline.isAfter(DateTime.now());
    final reference = choice?.thumb;
    return Column(
      children: [
        Expanded(
          child: RefreshIndicator(
            onRefresh: _voting ? () async {} : _load,
            child: ListView(
              physics: const AlwaysScrollableScrollPhysics(),
              padding: catPadding,
              children: [
                Text('对照照片辨认',
                    style: Theme.of(context).textTheme.headlineSmall),
                const SizedBox(height: 8),
                Align(
                  alignment: Alignment.centerLeft,
                  child: Chip(
                    avatar: const Icon(Icons.schedule_rounded, size: 17),
                    label: Text(closed
                        ? '投票已截止'
                        : '${catTime(current.deadline, clock: true)} 截止'),
                  ),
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
                      child: reference != null
                          ? CatPhoto(
                              url: _account.api.publicUrl(reference),
                              fit: BoxFit.contain,
                              onTap: () => viewCatPhoto(context,
                                  url: _account.api.publicUrl(reference)))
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
                  onChanged: (value) => setState(() => _selected = value),
                  child: Column(
                    children: [
                      for (final option in current.options)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 8),
                          child: CatCard(
                            selected: option.id == _selected,
                            child: RadioListTile<int>(
                              value: option.id,
                              enabled: !_voting && !closed,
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
                const SizedBox(height: 4),
                if (!closed)
                  Text('截止前可改选。',
                      style: TextStyle(color: tokens.textSecondary)),
              ],
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(22, 8, 22, 12),
          child: Row(
            children: [
              OutlinedButton(
                onPressed: _voting ? null : _skip,
                child: const Text('跳过'),
              ),
              const SizedBox(width: 12),
              Expanded(
                  child: FilledButton(
                onPressed: closed ||
                        _voting ||
                        _selected == null ||
                        _selected == current.myVote
                    ? null
                    : () => _vote(current),
                child: Text(_voting
                    ? '提交中…'
                    : _selected != null && _selected == current.myVote
                        ? '已投票'
                        : '提交投票'),
              )),
            ],
          ),
        ),
      ],
    );
  }
}

class _Comparison extends StatelessWidget {
  const _Comparison({required this.title, required this.child});
  final String title;
  final Widget child;

  @override
  Widget build(BuildContext context) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(title, maxLines: 2, overflow: TextOverflow.ellipsis),
          const SizedBox(height: 8),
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
    setState(_items.clear);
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
      if (!append) _items.clear();
    });
    try {
      final page = await _account.receipts(request,
          status: _filter, after: append ? _after : 0);
      if (!mounted || !_account.active || request.isCancelled) return;
      setState(() {
        _items.addAll(page.items);
        _after = page.after;
      });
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
    final confirm = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('撤回这条投稿？'),
        content: const Text('裁剪照片会从图鉴或待辨认列表移除。'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('取消')),
          FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('撤回投稿')),
        ],
      ),
    );
    if (confirm != true || !mounted || !_account.active) return;
    setState(() => _withdrawing = item.id);
    try {
      await _account.withdraw(item.id, _mutation);
      if (!mounted || !_account.active) return;
      setState(() => _items.removeWhere((entry) => entry.id == item.id));
      catMessage(context, '投稿已撤回');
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
                    padding: catPadding.copyWith(bottom: 8),
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: Wrap(
                        spacing: 8,
                        children: [
                          for (final (key, title) in const [
                            ('', '全部'),
                            ('review', '待审核'),
                            ('pending', '待辨认'),
                            ('confirmed', '已归档'),
                            ('rejected', '未通过'),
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
                  Expanded(child: _body()),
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

  Widget _receipt(CatReceipt item) {
    final tokens = AppThemeTokens.of(context);
    final (title, icon) = switch (item.status) {
      'review' => ('待审核', Icons.hourglass_top_rounded),
      'rejected' => ('未通过', Icons.info_outline),
      'pending' => ('待辨认', Icons.schedule_rounded),
      'confirmed' => ('已归档', Icons.check_rounded),
      _ => ('未归档', Icons.info_outline),
    };
    final deadline = item.deadline;
    final open = item.status == 'pending' &&
        deadline != null &&
        deadline.isAfter(DateTime.now());
    final description = switch (item.status) {
      'review' => '管理员审核通过后将归档或发起待辨认投票',
      'rejected' => item.reason ?? '这条投稿未通过审核',
      'pending' when open => '投票将于 ${catTime(deadline, clock: true)} 截止',
      'pending' => '投票已截止，正在结算',
      'confirmed' => '这次目击已加入校园猫档案',
      _ => '投票结束，暂无有效辨认结果',
    };
    return CatCard(
      padding: const EdgeInsets.fromLTRB(14, 10, 14, 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(children: [
            Icon(icon, color: tokens.primary),
            const SizedBox(width: 10),
            Expanded(
                child: Text(catTime(item.time, clock: true),
                    style: Theme.of(context).textTheme.titleSmall)),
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
                              account: _account, id: item.id, onChanged: () {}),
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
                child: Text(_withdrawing == item.id ? '撤回中…' : '撤回投稿'),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
