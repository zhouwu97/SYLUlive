import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../../theme/app_theme_tokens.dart';
import 'cat_api.dart';
import 'cat_layout.dart';
import 'package:shenliyuan/widgets/motion/app_refresh_indicator.dart';
import 'package:shenliyuan/theme/app_icons.dart';

class CatDiaryFeed extends StatefulWidget {
  const CatDiaryFeed(
      {super.key,
      required this.api,
      required this.openCat,
      required this.isNewFavorite,
      required this.recognize});
  final CatApi api;
  final Future<void> Function(int) openCat;
  final bool Function(CatSighting) isNewFavorite;
  final VoidCallback recognize;
  @override
  State<CatDiaryFeed> createState() => _CatDiaryFeedState();
}

class _CatDiaryFeedState extends State<CatDiaryFeed> {
  final _items = <CatSighting>[];
  final _scroll = ScrollController();
  CancelToken? _request;
  int _after = 0;
  String? _afterSeen, _error;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _scroll.addListener(_onScroll);
    _load();
  }

  @override
  void dispose() {
    _request?.cancel();
    _scroll.dispose();
    super.dispose();
  }

  void _onScroll() {
    if (!_loading &&
        _error == null &&
        _after != 0 &&
        _scroll.position.extentAfter < 260) {
      _load(append: true);
    }
  }

  Future<void> _load({bool append = false}) async {
    _request?.cancel();
    final request = _request = CancelToken();
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final page = await widget.api.feed(request,
          after: append ? _after : 0, afterSeen: append ? _afterSeen : null);
      if (!mounted || request.isCancelled) return;
      setState(() {
        if (!append) _items.clear();
        final ids = _items.map((item) => item.id).toSet();
        _items.addAll(page.items.where((item) => ids.add(item.id)));
        _after = page.after;
        _afterSeen = page.afterSeen;
      });
    } catch (error) {
      if (!mounted || request.isCancelled) return;
      setState(() => _error =
          catErrorStatus(error) == 404 ? '目击日记暂未开放' : catErrorText(error));
    } finally {
      if (mounted && !request.isCancelled) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_items.isEmpty) {
      if (_loading) {
        return const Center(
            child: CircularProgressIndicator(semanticsLabel: '加载目击日记'));
      }
      if (_error != null) {
        return CatStateView(
            title: _error!,
            icon: AppIcons.offline,
            action: '重试',
            onAction: _load);
      }
      return const CatStateView(
          title: '还没有公开目击',
          description: '遇见校园里的猫，可以留下第一条记录。',
          icon: AppIcons.paw);
    }
    final colors = AppThemeTokens.of(context);
    // 顺序来自服务端的目击时间游标；同一天同一只猫只占一个照片位，跨天保留。
    final days = <DateTime, Map<int, List<CatSighting>>>{};
    for (final item in _items) {
      final day = DateUtils.dateOnly(item.time.toLocal());
      ((days[day] ??= {})[item.catId!] ??= []).add(item);
    }
    final update = _items.where(widget.isNewFavorite).firstOrNull;
    final today = DateUtils.dateOnly(DateTime.now());
    return AppRefreshIndicator(
        onRefresh: _load,
        child: CustomScrollView(
            controller: _scroll,
            physics: const AlwaysScrollableScrollPhysics(),
            slivers: [
              if (update != null)
                SliverToBoxAdapter(
                    child: Padding(
                        padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
                        child: Material(
                            color: colors.primaryContainer,
                            borderRadius: BorderRadius.circular(10),
                            child: ListTile(
                                onTap: () => widget.openCat(update.catId!),
                                leading: SizedBox.square(
                                    dimension: 44,
                                    child: CatPhoto(
                                        url: widget.api.publicUrl(update.thumb),
                                        radius: 22)),
                                title: Text('你收藏的${update.catName}有了新目击',
                                    style: TextStyle(
                                        fontSize: 14,
                                        color: colors.onPrimaryContainer)),
                                subtitle: const Text('翻开它的日记',
                                    style: TextStyle(fontSize: 12)),
                                trailing: Icon(AppIcons.right,
                    size: 20,
                    color: AppThemeTokens.of(context).chevron))))),
              for (final entry in days.entries) ...[
                SliverToBoxAdapter(
                    child: Padding(
                        padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
                        child: Row(children: [
                          Container(
                              width: 3, height: 14, color: colors.primary),
                          const SizedBox(width: 8),
                          Text(
                              entry.key == today
                                  ? '今天'
                                  : entry.key ==
                                          DateTime(today.year, today.month,
                                              today.day - 1)
                                      ? '昨天'
                                      : catTime(entry.key),
                              style: const TextStyle(
                                  fontSize: 14, fontWeight: FontWeight.w600)),
                          if (entry.key == today ||
                              entry.key ==
                                  DateTime(
                                      today.year, today.month, today.day - 1))
                            Padding(
                                padding: const EdgeInsets.only(left: 12),
                                child: Text(
                                    DateFormat('MM / dd').format(entry.key),
                                    style: TextStyle(
                                        fontSize: 12,
                                        color: colors.textSecondary))),
                        ]))),
                _rows(
                    entry.value.values.toList(), entry.key == days.keys.first),
              ],
              SliverToBoxAdapter(
                  child: Center(
                      child: _loading
                          ? const LinearProgressIndicator()
                          : _error != null || _after != 0
                              ? TextButton(
                                  onPressed: () => _load(append: _after != 0),
                                  child:
                                      Text(_error != null ? '加载失败，重试' : '加载更多'))
                              : const SizedBox(height: 12))),
            ]));
  }

  Widget _rows(List<List<CatSighting>> groups, bool firstDay) =>
      SliverList.builder(
          itemCount: (groups.length + 1) ~/ 2,
          itemBuilder: (context, row) {
            final i = row * 2;
            return Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                child: LayoutBuilder(builder: (context, box) {
                  final h = box.maxWidth.clamp(0, 480) *
                      (firstDay && i == 0 ? 0.55 : 0.44);
                  return Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(
                            flex: firstDay && i == 0 ? 3 : 2,
                            child: _tile(groups[i], h)),
                        if (i + 1 < groups.length) ...[
                          const SizedBox(width: 8),
                          Expanded(flex: 2, child: _tile(groups[i + 1], h))
                        ],
                      ]);
                }));
          });
  Widget _tile(List<CatSighting> group, double height) {
    final item = group.first;
    final colors = AppThemeTokens.of(context);
    return InkWell(
        onTap: () => widget.openCat(item.catId!),
        borderRadius: BorderRadius.circular(9),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          SizedBox(
              height: height,
              child: Stack(fit: StackFit.expand, children: [
                CatPhoto(
                    url: widget.api.publicUrl(item.thumb),
                    label: item.catName,
                    radius: 9),
                if (group.length > 1)
                  Positioned(
                      right: 6,
                      bottom: 6,
                      child: Chip(
                          visualDensity: VisualDensity.compact,
                          label: Text('${group.length} 条目击',
                              style: const TextStyle(fontSize: 12)))),
              ])),
          const SizedBox(height: 6),
          Wrap(
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 8,
              children: [
                Text(item.catName,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                        fontSize: 16, fontWeight: FontWeight.w600)),
                Text(DateFormat('HH:mm').format(item.time.toLocal()),
                    style:
                        TextStyle(fontSize: 12, color: colors.textSecondary)),
              ]),
          if (item.observation.isNotEmpty)
            Text(item.observation,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 13, color: colors.textSecondary)),
        ]));
  }
}
