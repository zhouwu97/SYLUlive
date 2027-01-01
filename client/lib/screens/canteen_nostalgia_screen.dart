import 'package:shenliyuan/theme/app_theme_tokens.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../models/canteen.dart';
import '../providers/canteen_provider.dart';
import '../providers/auth_provider.dart';
import '../widgets/app_card.dart';
import '../widgets/app_page_background.dart';
import '../widgets/canteen/canteen_empty_state.dart';
import '../widgets/canteen/canteen_status_image.dart';
import '../widgets/canteen/canteen_theme.dart';
import '../widgets/grouped_list_row.dart';
import 'canteen_detail_screen.dart';
import 'admin_canteen_operations_screen.dart';
import 'package:shenliyuan/widgets/motion/app_refresh_indicator.dart';
import '../widgets/fading_app_bar.dart';
import 'package:shenliyuan/theme/app_icons.dart';

/// 下架食堂的独立存档；按下架时间展示，不显示名次或综合排行分。
class CanteenNostalgiaScreen extends StatefulWidget {
  const CanteenNostalgiaScreen({super.key});

  @override
  State<CanteenNostalgiaScreen> createState() => _CanteenNostalgiaScreenState();
}

class _CanteenNostalgiaScreenState extends State<CanteenNostalgiaScreen> {
  List<Canteen> _items = const [];
  bool _loading = true;
  String? _error;
  int _generation = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  Future<void> _load() async {
    if (!mounted) return;
    final generation = ++_generation;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final items =
          await context.read<CanteenProvider>().loadNostalgiaCanteens();
      if (!mounted || generation != _generation) return;
      setState(() {
        _items = items;
        _loading = false;
      });
    } catch (_) {
      if (!mounted || generation != _generation) return;
      setState(() {
        _loading = false;
        _error = '怀旧食堂加载失败，请重试';
      });
    }
  }

  @override
  Widget build(BuildContext context) => AppPageBackground(builder: (context) {
        final isDark = Theme.of(context).brightness == Brightness.dark;
        return Scaffold(
          backgroundColor:
              AppPageBackground.color(context, CanteenTheme.pageBg(isDark)),
          appBar: FadingAppBar(child: AppBar(title: const Text('怀旧食堂'), actions: [
            if (context.watch<AuthProvider>().user?.role == 'super_admin')
              TextButton(
                onPressed: () async {
                  await Navigator.push<void>(
                      context,
                      MaterialPageRoute(
                          builder: (_) =>
                              const AdminCanteenOperationsScreen()));
                  if (mounted) await _load();
                },
                child: const Text('维护资料'),
              ),
          ])),
          body: Column(children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 4, 20, 10),
              child: Text(
                '已经撤出的商家，不参与排行。评价和图片只读保留，仅超级管理员可维护。',
                style: TextStyle(
                  fontSize: 14,
                  height: 1.45,
                  color: appContentSecondaryColor(
                      context, CanteenTheme.textSecondaryColor(isDark)),
                ),
              ),
            ),
            if (_loading) const LinearProgressIndicator(),
            if (_error != null)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: Row(children: [
                  Expanded(child: Text(_error!, semanticsLabel: _error)),
                  TextButton(onPressed: _load, child: const Text('重试'))
                ]),
              ),
            Expanded(
                child: _items.isEmpty
                    ? _loading
                        ? const Center(child: CircularProgressIndicator())
                        : CanteenEmptyState(
                            title: _error == null ? '暂时没有怀旧食堂' : '加载失败',
                            subtitle: _error ?? '下架后的食堂会保存在这里',
                            actionLabel: '重新加载',
                            onAction: _load,
                          )
                    : AppRefreshIndicator(
                        onRefresh: _load,
                        child: ListView.builder(
                          physics: const AlwaysScrollableScrollPhysics(),
                          padding: const EdgeInsets.fromLTRB(16, 0, 16, 32),
                          itemCount: _items.length,
                          itemBuilder: (context, index) {
                            final item = _items[index];
                            return GroupedListRow(
                                first: index == 0,
                                last: index == _items.length - 1,
                                child: ListTile(
                                  contentPadding: const EdgeInsets.symmetric(
                                      horizontal: 16, vertical: 6),
                                  leading: ClipRRect(
                                      borderRadius: BorderRadius.circular(
                                          CanteenTheme.radiusMd),
                                      child: CanteenStatusImage(
                                        imageUrl: item.image,
                                        width: 54,
                                        height: 54,
                                        offline: true,
                                        fit: BoxFit.cover,
                                        errorWidget: (_, __, ___) => const Icon(
                                            AppIcons.market),
                                        placeholder: (_, __) => const Icon(
                                            AppIcons.market),
                                      )),
                                  title: Text(item.name),
                                  subtitle: Text([
                                    item.locationLabel,
                                    if (item.ratingCount > 0)
                                      '历史评分 ${item.averageStar.toStringAsFixed(1)} · ${item.ratingCount} 人评价',
                                  ].where((s) => s.isNotEmpty).join('\n')),
                                  trailing: Icon(AppIcons.right,
                    size: 20,
                    color: AppThemeTokens.of(context).chevron),
                                  onTap: () async {
                                    await Navigator.push<void>(
                                        context,
                                        MaterialPageRoute(
                                            builder: (_) => CanteenDetailScreen(
                                                  canteenId: item.id,
                                                  canteenName: item.name,
                                                  initialImage: item.image,
                                                  initialOffline: true,
                                                )));
                                    if (mounted) await _load();
                                  },
                                ));
                          },
                        ))),
          ]),
        );
      });
}
