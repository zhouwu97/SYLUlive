import 'package:flutter/material.dart';

import '../../theme/app_theme_tokens.dart';
import 'laundry_controller.dart';
import 'laundry_locations.dart';
import 'laundry_repository.dart';
import 'laundry_widgets.dart';

class LaundryAdmin extends StatefulWidget {
  const LaundryAdmin(this.model, {super.key});
  final LaundryController model;
  @override
  State<LaundryAdmin> createState() => _LaundryAdminState();
}

class _LaundryAdminState extends State<LaundryAdmin> {
  LaundryController get model => widget.model;
  Dorm? building;
  List<Washer>? washers;
  String? error;
  bool busy = false;

  Future<void> _run(Future<void> Function() task) async {
    setState(() {
      busy = true;
      error = null;
    });
    try {
      await task();
    } on LaundryFailure catch (e) {
      error = e.message;
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> _load(Dorm dorm) => _run(() async {
        building = dorm;
        washers = null;
        washers = await model.repository.buildingWashers(dorm.id);
      });

  Future<void> _editBuilding(Dorm? dorm) async {
    String name = dorm?.name ?? '';
    bool active = dorm?.active ?? true;
    final save = await laundryPanel<bool>(
        context,
        StatefulBuilder(
            builder: (context, update) => LaundryPanelBody(
                dorm == null ? '新增楼栋' : '编辑楼栋',
                '停用后不再提供选择，已绑定的同学和登记的设备会保留。',
                [
                  TextFormField(
                      initialValue: name,
                      maxLength: 32,
                      decoration: const InputDecoration(labelText: '楼栋名称'),
                      onChanged: (v) => update(() => name = v.trim())),
                  SwitchListTile(
                      title: const Text('启用楼栋'),
                      value: active,
                      onChanged: (v) => update(() => active = v)),
                ],
                footer: LaundryButton('保存',
                    name.isEmpty ? null : () => Navigator.pop(context, true)))),
        name: 'building-edit');
    if (save != true || !mounted || !model.active) return;
    await _run(() async {
      await model.repository
          .saveBuilding(id: dorm?.id, name: name, active: active);
      building = null;
      await model.reloadBuilding();
      error = model.directoryError;
    });
  }

  Future<void> _change(Washer w, {bool remove = false}) async {
    if (remove) {
      final confirm = await laundryPanel<bool>(
          context,
          LaundryPanelBody(
              '删除这条登记？',
              '将移除${building!.name} ${w.floor} 层第 ${w.position} 台及对应纠错意见，其他同学的本机收藏会保留。',
              [LaundryButton('取消', () => Navigator.pop(context))],
              footer:
                  LaundryButton('确认删除', () => Navigator.pop(context, true))),
          name: 'remove');
      if (confirm != true || !mounted || !model.active) return;
      await _run(() async {
        await model.repository.remove(w.code);
        await model.reloadBuilding();
      });
      if (error != null) return;
    } else {
      await lookupWasher(context, model, w.code, known: w, admin: true);
    }
    if (mounted && model.active) await _load(building!);
  }

  @override
  Widget build(BuildContext context) {
    final selected = building;
    final all = model.home!.buildings;
    return LaundryPanelBody(
        selected?.name ?? '管理楼栋和洗衣机',
        selected == null ? '选择楼栋，管理名称、启用状态和设备位置。' : '可直接修改位置或删除登记。',
        [
          if (busy) const LinearProgressIndicator(),
          if (error != null) ...[
            Text(error!,
                style: TextStyle(color: AppThemeTokens.of(context).error)),
            TextButton(
                onPressed: () => selected == null
                    ? _run(() async {
                        await model.reloadBuilding();
                        error = model.directoryError;
                      })
                    : _load(selected),
                child: const Text('刷新')),
          ],
          if (selected == null)
            LaundryCard([
              for (final b in all)
                LaundryRow(b.name,
                    note: b.active ? null : '已停用',
                    divider: b != all.first,
                    press: busy ? null : () => _load(b))
            ])
          else ...[
            LaundryCard([
              LaundryRow('编辑楼栋',
                  note: selected.active ? '已启用' : '已停用',
                  press: busy ? null : () => _editBuilding(selected))
            ]),
            if (washers != null) ...[
              LaundryTitle(washers!.isEmpty ? '暂无设备' : '洗衣机'),
              LaundryCard([
                for (final w in washers!)
                  Row(children: [
                    Expanded(
                        child: LaundryRow('${w.floor} 层第 ${w.position} 台',
                            note: '设备尾号 ${w.code.substring(14)}',
                            divider: w != washers!.first,
                            press: busy ? null : () => _change(w))),
                    IconButton(
                        tooltip: '删除登记',
                        onPressed: busy ? null : () => _change(w, remove: true),
                        icon: const Icon(Icons.delete_outline)),
                  ])
              ])
            ]
          ],
        ],
        footer: selected == null
            ? LaundryButton('新增楼栋', busy ? null : () => _editBuilding(null))
            : LaundryButton(
                '返回楼栋列表',
                busy
                    ? null
                    : () => setState(() {
                          building = null;
                          error = null;
                        })));
  }
}
