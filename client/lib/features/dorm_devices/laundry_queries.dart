import 'package:flutter/material.dart';

import '../../theme/app_theme_tokens.dart';
import '../../widgets/settings/settings_page_scaffold.dart';
import '../../widgets/settings/settings_section.dart';
import '../../widgets/settings/settings_tile.dart';
import '../../widgets/state_placeholder.dart';
import 'laundry_controller.dart';
import 'laundry_forms.dart';
import 'ujing_api.dart';

String availability(int? free, int? total) =>
    free == null ? '空闲数未知' : '$free / $total 台空闲';

void showLaundryRooms(BuildContext context, LaundryController model) {
  _open<LaundryRoom>(
    context,
    model,
    title: '校区附近洗衣房',
    note: '按沈理浑南校区中心附近 2 公里查询，包含校外门店。最多显示 100 个结果，不读取手机定位。',
    load: model.api.rooms,
    tile: (context, room) => SettingsTile(
      title: room.name,
      subtitle: availability(room.free, room.total),
      onTap: () => _open<WasherType>(
        context,
        model,
        title: '洗衣房设备',
        note: room.name,
        load: (token) => model.api.types(token, room.id),
        tile: (context, type) => SettingsTile(
          title: type.name.isEmpty ? '查看机型套餐' : type.name,
          subtitle: availability(type.free, type.total),
          onTap: () => showPrograms(context, model,
              name: '${room.name} · ${type.name}',
              storeId: room.id,
              typeId: type.typeId),
        ),
      ),
    ),
  );
}

void showPrograms(BuildContext context, LaundryController model,
    {required String name, String? deviceId, String? storeId, String? typeId}) {
  _open<WashProgram>(
    context,
    model,
    title: '洗衣套餐',
    note: '$name\n基础价格仅供参考，实际费用以 U净 确认页为准。',
    load: (token) => model.api
        .programs(token, deviceId: deviceId, storeId: storeId, typeId: typeId),
    tile: (_, program) => SettingsTile(
        title: program.name,
        subtitle: (program.minutes ?? 0) > 0 ? '${program.minutes} 分钟' : null,
        value: '¥${(program.priceFen / 100).toStringAsFixed(2)}',
        showChevron: false),
  );
}

void _open<T>(BuildContext context, LaundryController model,
    {required String title,
    required String note,
    required Future<List<T>> Function(String) load,
    required Widget Function(BuildContext, T) tile}) {
  Navigator.of(context).push(MaterialPageRoute<void>(
    settings: const RouteSettings(name: 'dorm/query'),
    builder: (_) => _QueryPage<T>(model, title, note, load, tile),
  ));
}

class _QueryPage<T> extends StatefulWidget {
  const _QueryPage(this.model, this.title, this.note, this.load, this.tile);
  final LaundryController model;
  final String title, note;
  final Future<List<T>> Function(String) load;
  final Widget Function(BuildContext, T) tile;

  @override
  State<_QueryPage<T>> createState() => _QueryPageState<T>();
}

class _QueryPageState<T> extends State<_QueryPage<T>> {
  late Future<List<T>> _result = widget.model.read(widget.load);
  String _keyword = '';

  @override
  Widget build(BuildContext context) {
    final tokens = AppThemeTokens.of(context);
    return ListenableBuilder(
        listenable: widget.model,
        builder: (context, _) {
          final connected = widget.model.active && widget.model.connected;
          return SettingsPageScaffold(title: widget.title, children: [
            if (!connected)
              const StatePlaceholder(
                  icon: Icons.lock_outline_rounded, title: '请返回洗衣页重新连接 U净')
            else ...[
              Padding(
                  padding: const EdgeInsets.fromLTRB(4, 6, 4, 16),
                  child: Text(widget.note,
                      style: TextStyle(color: tokens.textSecondary))),
              FutureBuilder<List<T>>(
                  future: _result,
                  builder: (context, snapshot) {
                    if (snapshot.connectionState != ConnectionState.done) {
                      return const StatePlaceholder(
                          loading: true, title: '正在查询 U净');
                    }
                    final error = snapshot.error;
                    if (error != null) {
                      return StatePlaceholder(
                          icon: Icons.cloud_off_rounded,
                          title: error is UjingFailure ? error.message : '查询失败',
                          actionLabel: '重试',
                          onAction: () {
                            final retry = widget.model.read(widget.load);
                            setState(() {
                              _result = retry;
                            });
                          });
                    }
                    final data = snapshot.requireData;
                    if (data.isEmpty) {
                      return const StatePlaceholder(
                          icon: Icons.inbox_outlined, title: 'U净 暂无相关信息');
                    }
                    final visible = data.where((item) =>
                        item is! LaundryRoom || item.name.contains(_keyword));
                    return Column(children: [
                      if (T == LaundryRoom)
                        Padding(
                            padding: const EdgeInsets.only(bottom: 14),
                            child: TextField(
                                decoration: const InputDecoration(
                                    hintText: '搜索楼栋或洗衣房',
                                    prefixIcon: Icon(Icons.search_rounded)),
                                onChanged: (value) =>
                                    setState(() => _keyword = value.trim()))),
                      if (visible.isEmpty)
                        const StatePlaceholder(
                            compact: true,
                            icon: Icons.search_off_rounded,
                            title: '未找到匹配的洗衣房')
                      else
                        SettingsSection(
                            children: visible
                                .map((item) => widget.tile(context, item))
                                .toList()),
                    ]);
                  }),
              OutlinedButton(
                  onPressed: () => openUjing(context),
                  child: const Text('打开 U净 首页')),
            ],
          ]);
        });
  }
}
