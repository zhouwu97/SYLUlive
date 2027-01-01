import 'package:flutter/material.dart';

import '../../theme/app_theme_tokens.dart';
import '../../utils/app_feedback.dart';
import '../../widgets/settings/settings_section.dart';
import '../../widgets/settings/settings_switch.dart';
import '../../widgets/settings/settings_tile.dart';
import 'device_art.dart';
import 'dorm_platform.dart';
import 'laundry_controller.dart';
import 'laundry_locations.dart';
import 'laundry_repository.dart';
import 'laundry_widgets.dart';
import 'package:shenliyuan/theme/app_icons.dart';

void showLaundryAdmin(BuildContext context, LaundryController model) =>
    _push(context, _BuildingsPage(model));

void _push(BuildContext context, Widget page) => Navigator.push(
    context,
    MaterialPageRoute<void>(
        settings: const RouteSettings(name: 'dorm/admin'),
        builder: (_) => page));

/// 两个管理页共用的读取、保存和报错。
mixin _AdminTask<T extends StatefulWidget> on State<T> {
  LaundryController get model;
  bool busy = false;
  String? error;

  Future<bool> run(Future<void> Function() task) async {
    setState(() {
      busy = true;
      error = null;
    });
    try {
      await task();
      return true;
    } on LaundryFailure catch (e) {
      error = e.message;
      return false;
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<String?> askName(String title, String name) =>
      laundryPanel<String>(context, StatefulBuilder(builder: (context, update) {
        return LaundryPanelBody(
            title,
            null,
            [
              SettingsSection(children: [
                LaundryField('楼栋名称',
                    initial: name,
                    hint: '例如 8 号楼',
                    limit: 32,
                    autofocus: true,
                    onChanged: (value) => update(() => name = value.trim()))
              ])
            ],
            footer: LaundryButton('保存',
                name.isEmpty ? null : () => Navigator.pop(context, name)));
      }), name: 'building-edit');
}

class _BuildingsPage extends StatefulWidget {
  const _BuildingsPage(this.model);
  final LaundryController model;
  @override
  State<_BuildingsPage> createState() => _BuildingsPageState();
}

class _BuildingsPageState extends State<_BuildingsPage>
    with _AdminTask<_BuildingsPage> {
  @override
  LaundryController get model => widget.model;
  final _reviewing = <(bool, int)>{};

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() => run(model.loadReviews);

  // 只锁正在处理的几台，其余可以接着点；全部处理完再刷新一次本楼。
  Future<void> _review(List<WasherRegistration> rows, bool approve) async {
    setState(() {
      _reviewing.addAll(rows.map((r) => (r.dorm, r.id)));
      error = null;
    });
    try {
      for (final row in rows) {
        await model.review(row, approve);
        if (!mounted || !model.active) return;
      }
      if (rows.length > 1) {
        AppFeedback.success('已通过 ${rows.length} 台', context: context);
      }
    } on LaundryFailure catch (e) {
      // 别人先处理了或位置冲突：重查列表，保留原因。
      if (!mounted) return;
      await _load();
      error ??= e.message;
    } finally {
      if (mounted) {
        setState(() => _reviewing.removeAll(rows.map((r) => (r.dorm, r.id))));
      }
      if (model.active && _reviewing.isEmpty) model.reloadBuilding();
    }
  }

  Future<void> _add() async {
    final name = await askName('新增楼栋', '');
    if (name == null || !mounted || !model.active) return;
    await run(() async {
      await model.repository.saveBuilding(name: name, active: true);
      await model.reloadBuilding();
    });
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
      listenable: model,
      builder: (context, _) {
        final home = model.home;
        if (!model.active || home == null) return const SizedBox.shrink();
        final t = AppThemeTokens.of(context);
        final waiting = model.waiting;
        return LaundryPage(title: '管理楼栋和设备', actions: [
          LaundryAction('新增楼栋', AppIcons.plus, busy ? null : _add)
        ], children: [
          if (error != null)
            SettingsSection(children: [
              SettingsTile(
                  title: error!,
                  danger: true,
                  value: '刷新',
                  showChevron: false,
                  onTap: busy ? null : _load)
            ]),
          LaundryTitle(
              '待审核${waiting?.isNotEmpty == true ? ' · ${waiting!.length} 台' : ''}',
              actions: [
                if ((waiting?.length ?? 0) > 1)
                  LaundryLink(
                      '全部通过',
                      busy || _reviewing.isNotEmpty
                          ? null
                          : () => _review(List.of(waiting!), true))
              ]),
          SettingsSection(footer: '通过后同楼同学才能看到这台', children: [
            if (waiting == null || waiting.isEmpty)
              SettingsTile(
                  title: waiting == null
                      ? busy
                          ? '正在读取'
                          : '没有读到'
                      : '没有待审核的登记'),
            for (final row in waiting ?? const <WasherRegistration>[])
              Padding(
                  padding: const EdgeInsets.fromLTRB(16, 12, 12, 12),
                  child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Text(
                            '${buildingName(home, row.washer.building)}${deviceSpot(row.washer)}',
                            style: TextStyle(
                                fontSize: 16,
                                height: 1.4,
                                color: t.textPrimary)),
                        Text(
                            '${row.washer.brand.label}${row.washer.device.label} · 尾号 ${deviceTail(row.washer.code)} · ${row.createdAt.month} 月 ${row.createdAt.day} 日 ${clockTime(row.createdAt)}',
                            style: laundryNote(context, size: 13)),
                        const SizedBox(height: 10),
                        LaundryButtons([
                          LaundryButton(
                              '驳回',
                              busy || _reviewing.contains((row.dorm, row.id))
                                  ? null
                                  : () => _review([row], false),
                              soft: true),
                          LaundryButton(
                              '通过',
                              busy || _reviewing.contains((row.dorm, row.id))
                                  ? null
                                  : () => _review([row], true)),
                        ]),
                      ])),
          ]),
          SettingsSection(title: '楼栋', children: [
            for (final b in home.buildings)
              SettingsTile(
                  title: b.name,
                  value: b.active ? null : '已停用',
                  onTap: () => _push(context, _BuildingPage(model, b.id))),
          ]),
        ]);
      });
}

class _BuildingPage extends StatefulWidget {
  const _BuildingPage(this.model, this.id);
  final LaundryController model;
  final int id;
  @override
  State<_BuildingPage> createState() => _BuildingPageState();
}

class _BuildingPageState extends State<_BuildingPage>
    with _AdminTask<_BuildingPage> {
  @override
  LaundryController get model => widget.model;
  List<Washer>? _washers;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() => run(
      () async => _washers = await model.repository.buildingWashers(widget.id));

  Future<void> _save({String? name, bool? active}) => run(() async {
        await model.repository
            .saveBuilding(id: widget.id, name: name, active: active);
        await model.reloadBuilding();
      });

  Future<void> _rename(String current) async {
    final name = await askName('楼栋名称', current);
    if (name != null && mounted && model.active) await _save(name: name);
  }

  Future<void> _place(Washer w) async {
    await placeWasher(
        context, model, (brand: w.brand, device: w.device, code: w.code),
        known: w, admin: true);
    if (mounted && model.active) await _load();
  }

  Future<bool> _confirm(Dorm building, Washer w) =>
      AppFeedback.confirmDanger(context,
          title: '删除这条登记？',
          message: '${building.name}${deviceSpot(w)}会从共享目录移除，同学自己的收藏保留。',
          confirmText: '删除');

  Widget _summary(DormDevice device, Iterable<Washer> machines) => SettingsTile(
      customIcon:
          SizedBox.square(dimension: 36, child: DeviceArt(device: device)),
      title: device.label,
      subtitle: '${{for (final w in machines) w.brand.label}.join('、')} · 自动识别',
      value: '${machines.length} 台');

  Future<void> _remove(Washer w) => run(() async {
        await model.repository.remove(w);
        _washers!.remove(w);
        await model.reloadBuilding();
      });

  @override
  Widget build(BuildContext context) => ListenableBuilder(
      listenable: model,
      builder: (context, _) {
        final building =
            model.home?.buildings.where((b) => b.id == widget.id).firstOrNull;
        if (!model.active || building == null) return const SizedBox.shrink();
        final floors = <(DormDevice, int), List<Washer>>{};
        for (final w in _washers ?? const <Washer>[]) {
          (floors[(w.device, w.floor)] ??= []).add(w);
        }
        return LaundryPage(title: building.name, actions: [
          LaundryAction('改名', AppIcons.edit,
              busy ? null : () => _rename(building.name))
        ], children: [
          if (error != null)
            SettingsSection(children: [
              SettingsTile(
                  title: error!,
                  danger: true,
                  value: '刷新',
                  showChevron: false,
                  onTap: busy ? null : _load)
            ]),
          SettingsSection(footer: '停用后不能再选，已绑定的同学和机器会保留', children: [
            SettingsTile(
                title: '启用这栋楼',
                trailing: SettingsSwitch(
                    value: building.active,
                    onChanged: busy ? null : (on) => _save(active: on))),
          ]),
          if (_washers == null)
            LaundryState(
                loading: busy,
                icon: AppIcons.offline,
                title: busy ? '正在读取设备' : '没有读到设备')
          else if (floors.isEmpty)
            const LaundryState(icon: AppIcons.inbox, title: '这栋楼还没有登记设备')
          else
            SettingsSection(
                title: '这栋楼的设备',
                footer: '平台按登记的二维码认出，不用手动选',
                children: [
                  for (final device in DormDevice.values)
                    if (_washers!.any((w) => w.device == device))
                      _summary(
                          device, _washers!.where((w) => w.device == device)),
                ]),
          for (final group in floors.entries)
            SettingsSection(
                title:
                    '${group.key.$1.label} · ${floorName(group.key.$2)} · ${group.value.length} 台',
                footer: group.key == floors.keys.last ? '点一台改位置，左滑删除登记' : null,
                children: [
                  for (final w in group.value)
                    LaundrySwipe(
                        key: ValueKey(w.code),
                        confirm: () => _confirm(building, w),
                        delete: () => _remove(w),
                        child: SettingsTile(
                            title: w.device == DormDevice.water
                                ? deviceSpot(w)
                                : '第 ${w.position} 台',
                            value: '尾号 ${deviceTail(w.code)}',
                            onTap: busy ? null : () => _place(w)))
                ]),
        ]);
      });
}
