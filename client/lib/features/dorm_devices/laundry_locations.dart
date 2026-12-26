import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../theme/app_theme_tokens.dart';
import '../../utils/app_feedback.dart';
import '../../widgets/state_placeholder.dart';
import 'laundry_controller.dart';
import 'laundry_forms.dart';
import 'laundry_repository.dart';
import 'laundry_timer.dart';
import 'laundry_widgets.dart';
import 'ujing_api.dart';

String _floor(int floor) {
  const numbers = '零一二三四五六七八九';
  if (floor < 10) return '${numbers[floor]}层';
  if (floor == 10) return '十层';
  return '$floor 层';
}

String _building(LaundryHome home, int id) =>
    home.buildings.where((b) => b.id == id).firstOrNull?.name ?? '楼栋已更新，请刷新';
String _room(LaundryHome home, Washer w) =>
    '${_building(home, w.building)}${_floor(w.floor)}';

Future<int?> _pickBuilding(BuildContext context, LaundryHome home,
    {int? current, bool bind = false}) {
  final options = home.buildings.where((b) => b.active).toList();
  int? selection = options.any((b) => b.id == current) ? current : null;
  return laundryPanel<int>(context, StatefulBuilder(builder: (context, update) {
    final large = compactLaundry(context);
    return LaundryPanelBody(
        bind ? '你住哪栋楼？' : '选择洗衣机所在楼栋',
        bind ? '用来显示本楼的洗衣机。别人看不到，搬宿舍后可以再改。' : '更改这里不会改变你绑定的宿舍楼。',
        [
          if (options.isEmpty) const Text('暂无可选楼栋'),
          LaundryChoices(columns: large ? 2 : 4, items: [
            for (final option in options)
              LaundryChoice(option.name, selection == option.id,
                  () => update(() => selection = option.id))
          ]),
        ],
        action: bind && current != null
            ? TextButton(
                onPressed: () => Navigator.pop(context, 0),
                child: const Text('清除绑定'))
            : null,
        footer: LaundryButton(
            '确定',
            selection == null
                ? null
                : () => Navigator.pop(context, selection)));
  }), name: 'buildings');
}

class LaundryDirectory extends StatefulWidget {
  const LaundryDirectory(this.model, {super.key});
  final LaundryController model;
  @override
  State<LaundryDirectory> createState() => _LaundryDirectoryState();
}

class _LaundryDirectoryState extends State<LaundryDirectory> {
  bool _saving = false;
  String? _error;

  Future<void> _bind() async {
    final model = widget.model;
    final home = model.home!;
    final id =
        await _pickBuilding(context, home, current: home.selected, bind: true);
    if (id == null || !mounted || !model.active) return;
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await model.repository.bind(id == 0 ? null : id);
      if (model.active) await model.reloadBuilding();
    } on LaundryFailure catch (e) {
      _error = e.message;
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _scan() async {
    final model = widget.model;
    final code =
        await laundrySheet<String>(context, EditWasher(model, lookup: true));
    if (mounted && model.active && code != null) {
      await lookupWasher(context, model, code);
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = AppThemeTokens.of(context);
    final model = widget.model;
    final home = model.home;
    final error = _error ?? model.directoryError;
    if (_saving || model.loadingDirectory || error != null || home == null) {
      return StatePlaceholder(
          compact: true,
          loading: error == null,
          icon: Icons.cloud_off_outlined,
          title: error ?? '正在读取宿舍楼',
          actionLabel: error == null ? null : '重试',
          onAction: () {
            setState(() => _error = null);
            model.reloadBuilding();
          });
    }
    final selected = home.selected;
    final building = home.buildings.where((b) => b.id == selected).firstOrNull;
    final compact = compactLaundry(context);
    final floors = <int, List<Washer>>{};
    for (final w in home.washers) {
      (floors[w.floor] ??= []).add(w);
    }
    final common = model.favorites.map((w) => w.code).toSet();
    Widget action(String label, VoidCallback press) => TextButton(
        style: TextButton.styleFrom(
            padding: EdgeInsets.zero,
            minimumSize: const Size(44, 44),
            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            foregroundColor: t.isDark ? t.onPrimaryContainer : t.primary,
            visualDensity: VisualDensity.standard,
            textStyle: Theme.of(context)
                .textTheme
                .labelLarge!
                .copyWith(fontSize: 14, fontWeight: FontWeight.w500)),
        onPressed: press,
        child: Text(label));
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      LaundryTitle(building?.name ?? '本楼洗衣机', actions: [
        if (selected != null) ...[
          action('换楼', _bind),
          const SizedBox(width: 6),
          action('扫码', _scan)
        ]
      ]),
      if (building?.active == false)
        Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: Text('本楼已停用，已有登记保留。可更换或清除绑定。', style: laundryNote(context))),
      if (selected == null)
        LaundryCard([LaundryRow('选择宿舍楼', note: '选好后显示本楼的洗衣机', press: _bind)])
      else if (floors.isEmpty)
        LaundryCard([
          building?.active == false
              ? LaundryRow('更换宿舍楼', press: _bind)
              : LaundryRow('登记第一台洗衣机', note: '扫机身二维码，同楼同学都能看到', press: _scan)
        ])
      else ...[
        LaundryCard([
          for (final group in floors.entries) ...[
            if (group.key != floors.keys.first)
              Divider(height: 1, color: t.divider),
            Padding(
                padding: const EdgeInsets.fromLTRB(16, 14, 16, 10),
                child: Row(children: [
                  Expanded(
                      child: Text(_floor(group.key),
                          style: TextStyle(
                              fontSize: 15,
                              height: 1.4,
                              color: t.textPrimary,
                              fontWeight: FontWeight.w600))),
                  Text('${group.value.length} 台',
                      style: laundryNote(context, size: 13))
                ])),
            Padding(
                padding: EdgeInsets.fromLTRB(
                    compact ? 14 : 16, 0, compact ? 14 : 16, compact ? 14 : 16),
                child: LaundryChoices(columns: compact ? 4 : 6, items: [
                  for (final w in group.value)
                    LaundryChoice('${w.position}', common.contains(w.code),
                        () => lookupWasher(context, model, w.code, known: w),
                        tile: true,
                        semantics:
                            '${_floor(w.floor)}第 ${w.position} 台${common.contains(w.code) ? '，常用' : ''}')
                ]))
          ]
        ]),
        Padding(
            padding: const EdgeInsets.fromLTRB(4, 10, 4, 0),
            child: Text('数字是从门口数第几台，蓝色是你常用的。空闲情况请在 U净 查看。',
                style: laundryNote(context, size: 13))),
      ]
    ]);
  }
}

Future<void> lookupWasher(
    BuildContext context, LaundryController model, String code,
    {Washer? known, bool admin = false}) async {
  final action = await laundryPanel<Washer>(
      context, _WasherPanel(model, code, known, admin),
      name: 'washer');
  if (action != null && model.active && context.mounted) {
    await chooseLaundryAlarm(context, model,
        label: '${_room(model.home!, action)}，第 ${action.position} 台');
  }
}

class _WasherPanel extends StatefulWidget {
  const _WasherPanel(this.model, this.code, this.known, this.admin);
  final bool admin;
  final LaundryController model;
  final String code;
  final Washer? known;
  @override
  State<_WasherPanel> createState() => _WasherPanelState();
}

class _WasherPanelState extends State<_WasherPanel> {
  LaundryController get model => widget.model;
  LaundryHome get home => model.home!;
  Washer? _item;
  Washer? _conflict;
  bool _editing = false, _busy = false;
  String? _error;
  int? _buildingID, _level, _position;

  @override
  void initState() {
    super.initState();
    _item = widget.known;
    if (_item == null) _lookup();
    if (widget.admin) _edit();
  }

  Future<void> _lookup() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      _item = await model.repository.lookup(widget.code);
      if (!model.active || !mounted) return;
      if (_item == null) {
        _edit();
      } else if (!home.buildings.any((b) => b.id == _item!.building)) {
        await model.reloadBuilding();
        if (model.directoryError != null) {
          _item = null;
          _error = model.directoryError;
        }
      }
    } on LaundryFailure catch (e) {
      _error = e.message;
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _edit() {
    final id = _item?.building ?? home.selected;
    setState(() {
      _buildingID =
          home.buildings.any((b) => b.active && b.id == id) ? id : null;
      _level = _item?.floor;
      _position = _item?.position;
      _editing = true;
      _error = null;
      _conflict = null;
    });
  }

  Future<void> _changeRoom() async {
    int? building = _buildingID;
    int? floor = _level;
    int? position = _position;
    String? error;
    final result = await laundryPanel<bool>(context,
        StatefulBuilder(builder: (context, update) {
      return LaundryPanelBody(
          '洗衣机位置',
          '只更改这台洗衣机的位置，不影响个人绑定。',
          [
            LaundryCard([
              LaundryRow(building == null ? '选择楼栋' : _building(home, building!),
                  press: () async {
                final next =
                    await _pickBuilding(context, home, current: building);
                if (next != null && context.mounted) {
                  update(() => building = next);
                }
              })
            ]),
            const SizedBox(height: 12),
            for (final isFloor in [true, false])
              Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: TextFormField(
                      initialValue: (isFloor ? floor : position)?.toString(),
                      keyboardType: TextInputType.number,
                      inputFormatters: [
                        FilteringTextInputFormatter.digitsOnly,
                        LengthLimitingTextInputFormatter(2)
                      ],
                      decoration: InputDecoration(
                          labelText: isFloor ? '楼层' : '从门口数第几台（选填）',
                          hintText: '输入 1 至 99'),
                      onChanged: (s) {
                        if (isFloor) {
                          floor = int.tryParse(s);
                        } else {
                          position = int.tryParse(s);
                        }
                      })),
            if (error != null)
              Text(error!,
                  style: TextStyle(color: AppThemeTokens.of(context).error)),
          ],
          footer: LaundryButton('确定', () {
            if (building == null || (floor ?? 0) < 1 || position == 0) {
              update(() => error = '请选择楼栋并填写有效楼层和序号');
              return;
            }
            Navigator.pop(context, true);
          }));
    }), name: 'room');
    if (mounted && result == true) {
      setState(() {
        _buildingID = building;
        _level = floor;
        _position = position;
        _error = null;
        _conflict = null;
      });
    }
  }

  Future<void> _submit() async {
    if (_buildingID == null || _level == null) {
      await _changeRoom();
      return;
    }
    if (_position == null) {
      setState(() => _error = '请选择从门口数第几台');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
      _conflict = null;
    });
    try {
      final pending = await model.repository.place((
        code: _item?.code ?? widget.code,
        building: _buildingID!,
        floor: _level!,
        position: _position!
      ), correction: _item != null, admin: widget.admin);
      if (!mounted || !model.active) return;
      AppFeedback.success(
          pending
              ? '已提交，另一位同学确认相同位置后生效'
              : _item == null
                  ? '已登记洗衣机'
                  : '位置已更新',
          context: context);
      Navigator.pop(context);
      await model.reloadBuilding();
    } on LaundryFailure catch (e) {
      if (mounted) {
        setState(() {
          _error = e.message;
          _conflict = e.conflict;
          _busy = false;
        });
      }
    }
  }

  Future<void> _favorite(Washer item, bool marked) async {
    setState(() => _busy = true);
    try {
      await model.saveFavorites([
        ...model.favorites.where((w) => w.code != item.code),
        if (!marked)
          (
            code: item.code,
            room: _room(home, item),
            name: '第 ${item.position} 台'
          )
      ]);
      if (mounted && model.active) Navigator.pop(context);
    } on UjingFailure catch (e) {
      if (mounted) {
        setState(() {
          _error = e.message;
          _busy = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final item = _item;
    final t = AppThemeTokens.of(context);
    if (_editing) {
      final selected = _buildingID != null && _level != null;
      final conflict = _conflict;
      Widget label(String text) => Padding(
          padding: const EdgeInsets.fromLTRB(4, 16, 4, 8),
          child: Text(text, style: laundryNote(context)));
      return PopScope(
          canPop: !_busy,
          child: LaundryPanelBody(
              '这是第几台？',
              '机身上没有编号，从门口往里数',
              [
                label('洗衣房'),
                Material(
                    color: t.card,
                    borderRadius: BorderRadius.circular(14),
                    child: InkWell(
                        onTap: _busy ? null : _changeRoom,
                        borderRadius: BorderRadius.circular(14),
                        child: Container(
                            constraints: const BoxConstraints(minHeight: 50),
                            padding: const EdgeInsets.symmetric(
                                horizontal: 16, vertical: 10),
                            child: Row(children: [
                              Expanded(
                                  child: Text(
                                      _buildingID == null
                                          ? '选择楼栋和楼层'
                                          : '${_building(home, _buildingID!)}${selected ? _floor(_level!) : ' · 填写楼层'}',
                                      style: TextStyle(
                                          fontSize: 16, color: t.textPrimary))),
                              Text('更换', style: laundryNote(context, size: 16))
                            ])))),
                label('从门口数'),
                LaundryChoices(
                    columns: compactLaundry(context) ? 4 : 6,
                    height: 48,
                    items: [
                      for (final pos in [
                        for (int i = 1; i <= 12; i++) i,
                        if ((_position ?? 0) > 12) _position!
                      ])
                        LaundryChoice('$pos', pos == _position, () {
                          if (!_busy) {
                            setState(() {
                              _position = pos;
                              _error = null;
                              _conflict = null;
                            });
                          }
                        }, position: true)
                    ]),
                Padding(
                    padding: const EdgeInsets.fromLTRB(4, 14, 4, 0),
                    child: Text(
                        item == null
                            ? '保存后同楼同学都能看到这台，不显示你的名字。'
                            : widget.admin
                                ? '管理员修改后立即生效。'
                                : '登记人可直接修改。其他同学提交相同位置，满两人后生效。',
                        style: laundryNote(context, size: 13))),
              ],
              tight: true,
              footer: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (_error != null)
                      Semantics(
                          liveRegion: true,
                          child:
                              Text(_error!, style: TextStyle(color: t.error))),
                    if (conflict != null) ...[
                      Text('${_room(home, conflict)}，第 ${conflict.position} 台',
                          style: laundryNote(context)),
                      const SizedBox(height: 8),
                      LaundryButton(
                          '查看已有登记',
                          () => setState(() {
                                _item = conflict;
                                _editing = false;
                                _error = null;
                                _conflict = null;
                              }))
                    ] else
                      LaundryButton(
                          _busy ? '正在保存…' : '保存', _busy ? null : _submit),
                  ])));
    }
    if (item == null) {
      return StatePlaceholder(
          loading: _busy,
          compact: true,
          icon: Icons.cloud_off_outlined,
          title: _error ?? '正在查找洗衣机',
          actionLabel: _busy ? null : '重试',
          onAction: _lookup);
    }
    final scanned = widget.known == null && item.code == widget.code;
    final favorite =
        model.favorites.where((w) => w.code == item.code).firstOrNull;
    void open() => openUjing(context, link: washerLink(item.code));
    void remind() => Navigator.pop(context, item);
    return LaundryPanelBody(
        '${scanned ? '你面前的是' : ''}第 ${item.position} 台', _room(home, item), [
      LaundryButton(scanned ? '为这台设取衣提醒' : '打开 U净', scanned ? remind : open),
      const SizedBox(height: 16),
      LaundryCard([
        if (scanned)
          LaundryRow('打开 U净', press: open)
        else ...[
          LaundryRow('为这台设取衣提醒', press: remind),
          if (favorite != null &&
              (favorite.name != '第 ${item.position} 台' ||
                  favorite.room != _room(home, item)))
            LaundryRow('编辑本机收藏',
                divider: true,
                press: _busy
                    ? null
                    : () async {
                        await laundrySheet<void>(
                            context, EditWasher(model, initial: favorite));
                        if (context.mounted && model.active) {
                          Navigator.pop(context);
                        }
                      }),
          LaundryRow(favorite != null ? '取消常用' : '设为常用',
              divider: true,
              press: _busy || model.loading
                  ? null
                  : () => _favorite(item, favorite != null)),
        ],
        LaundryRow('位置不对，改一下', divider: true, press: _busy ? null : _edit)
      ]),
      if (_error != null) Text(_error!, style: TextStyle(color: t.error)),
    ]);
  }
}
