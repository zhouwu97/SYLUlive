import 'package:flutter/material.dart';

import '../../theme/app_colors.dart';
import '../../theme/app_theme_tokens.dart';
import '../../utils/app_feedback.dart';
import '../../widgets/app_card.dart';
import '../../widgets/app_dialog.dart';
import '../../widgets/settings/settings_section.dart';
import '../../widgets/settings/settings_tile.dart';
import '../../widgets/state_placeholder.dart';
import 'device_art.dart';
import 'dorm_building.dart';
import 'dorm_found.dart';
import 'dorm_platform.dart';
import 'laundry_account.dart';
import 'laundry_controller.dart';
import 'laundry_forms.dart';
import 'laundry_programs.dart';
import 'laundry_repository.dart';
import 'laundry_scan.dart';
import 'laundry_widgets.dart';
import 'ujing_api.dart';
import 'washer_watch.dart';

String floorName(int floor) {
  const numbers = '零一二三四五六七八九';
  if (floor < 10) return '${numbers[floor]}层';
  if (floor == 10) return '十层';
  return '$floor 层';
}

String buildingName(LaundryHome home, int id) =>
    home.buildings.where((b) => b.id == id).firstOrNull?.name ?? '楼栋已更新，请刷新';
String washerRoom(LaundryHome home, Washer w) =>
    '${buildingName(home, w.building)}${floorName(w.floor)}';

/// 状态文字：空闲、剩余分钟或 U净 给出的原因。查不到时返回空。
String? washerStatus(LaundryController model, String code,
    {bool long = false}) {
  final state = model.states[code];
  if (state == null && model.atHome) {
    final row = model.live?.observations[code];
    if (row != null &&
        DateTime.now().difference(row.at) < const Duration(minutes: 2)) {
      return row.free ? '报空闲' : '报占用';
    }
  }
  if (state == null) return null;
  if (state.free) return '空闲';
  final direct = model.washerFreeAt(state);
  final end = direct ?? model.sharedEnd(code);
  if (end == null) {
    return long || state.reason.length <= 4 ? state.reason : '不可用';
  }
  final minutes = laundryMinutes(end);
  if (minutes < 1) return '快好了';
  return '${direct == null ? '约' : ''}$minutes ${long ? '分钟' : '分'}';
}

/// 一台机器在楼里的位置。饮水机按开水间称呼。
String deviceSpot(Washer w) => w.device == DormDevice.water
    ? '${floorName(w.floor)}开水间${w.position > 1 ? '第 ${w.position} 台' : ''}'
    : '${floorName(w.floor)}第 ${w.position} 台';

/// 扫码登记一台，设备类型和平台由二维码认出。
Future<void> registerDevice(
    BuildContext context, LaundryController model) async {
  final found = await scanDevice(context, model, title: '登记机器');
  if (found != null && context.mounted && model.active) {
    await placeWasher(context, model, found);
  }
}

/// 本楼洗衣机。
class LaundryDirectory extends StatelessWidget {
  const LaundryDirectory(this.model, {super.key});
  final LaundryController model;

  @override
  Widget build(BuildContext context) {
    final t = AppThemeTokens.of(context);
    final home = model.home;
    final error = model.directoryError;
    // 下拉刷新时保留已有格子。换楼未完成或失败时，不把旧楼机器画在新楼名下。
    if (error != null || home == null || !model.directoryCurrent) {
      return LaundryState(
          loading: error == null,
          icon: Icons.cloud_off_outlined,
          title: error ?? '正在读取宿舍楼',
          actionLabel: error == null ? null : '重试',
          onAction: model.reloadBuilding);
    }
    final selected = model.viewing ?? home.selected;
    final building = home.buildings.where((b) => b.id == selected).firstOrNull;
    final closed = building?.active == false;
    final floors = <int, List<Washer>>{};
    final washers = home.machines(DormDevice.washer);
    for (final w in washers) {
      (floors[w.floor] ??= []).add(w);
    }
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      LaundryTitle('本楼洗衣机', actions: [
        if (floors.isNotEmpty && !closed)
          LaundryLink('登记机器', () => registerDevice(context, model)),
      ]),
      if (floors.isEmpty)
        closed
            ? LaundryState(
                icon: Icons.domain_disabled_outlined,
                title: '${building!.name}已停用',
                subtitle: '点上方楼号换一栋')
            : EmptyDevices(
                '${building?.name ?? '本楼'}还没有人登记洗衣机',
                '扫一下你楼里的那台，自动认出是哪家的，审核后同楼同学都能用',
                '扫第一台',
                () => registerDevice(context, model))
      else
        SettingsSection(
            footer: closed
                ? '本楼已停用，登记过的机器仍会保留。'
                : washers.every((w) => w.brand != DormBrand.ujing)
                    ? '${washers.first.brand.label} 暂时查不到空闲，点一台可以直接去付款'
                    : null,
            children: [
              for (final group in floors.entries)
                Padding(
                    padding: const EdgeInsets.fromLTRB(14, 12, 14, 14),
                    child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Padding(
                              padding: const EdgeInsets.fromLTRB(2, 0, 2, 9),
                              child: Row(children: [
                                Text(floorName(group.key),
                                    style: TextStyle(
                                        fontSize: 15,
                                        height: 1.4,
                                        color: t.textPrimary,
                                        fontWeight: FontWeight.w600)),
                                const SizedBox(width: 8),
                                Expanded(
                                    child: Text(
                                        group.key == floors.keys.first
                                            ? '从门口往里数'
                                            : '',
                                        style: laundryNote(context, size: 13))),
                                _freeCount(context, t, group.value),
                              ])),
                          LaundryChoices(
                              columns: compactLaundry(context) ? 4 : 6,
                              items: [
                                for (final w in group.value) _Tile(model, w)
                              ])
                        ])),
            ]),
      if (model.atHome)
        ..._notices(context, home.homeId, closed ? const [] : floors.keys),
    ]);
  }

  // 同学共享和服务器空闲通知。
  List<Widget> _notices(
      BuildContext context, int? building, Iterable<int> floors) {
    final live = model.live;
    final own = live?.own ?? const <WashShare>[];
    final subscribe = live?.subscriptionsEnabled == true &&
        building != null &&
        floors.isNotEmpty;
    if (live == null ||
        own.isEmpty && live.subscription == null && !subscribe) {
      return const [];
    }
    void Function()? act(Future<void> Function() action) =>
        model.savingLive ? null : () => _liveAction(context, action);
    return [
      SettingsSection(children: [
        if (subscribe && model.connected)
          SettingsTile(
              title: '自动共享本楼查询结果',
              subtitle: '共享机器码、是否可用和查询时间，有效两分钟。',
              value: model.sharingStatus ? '已开启' : '已关闭',
              showChevron: false,
              onTap: model.toggleStatusSharing),
        if (subscribe && model.connected)
          SettingsTile(
              title: '自动共享在洗倒计时',
              subtitle: '只共享本楼机器和预计结束时间。关闭后撤回已共享进度。',
              value: model.sharingProgress ? '已开启' : '已关闭',
              showChevron: false,
              onTap: act(model.toggleProgressSharing)),
        for (final row in own)
          SettingsTile(
              title: '正在共享剩余时间',
              subtitle:
                  '尾号 ${deviceTail(row.code)} · 预计 ${clockTime(row.endsAt)} 洗完',
              value: '关闭共享',
              showChevron: false,
              onTap: act(model.toggleProgressSharing)),
        if (live.subscription != null)
          SettingsTile(
              title: '等待同学反馈空闲',
              subtitle: '等到 ${clockTime(live.subscription!.expiresAt)}',
              value: '取消',
              showChevron: false,
              onTap: act(model.unsubscribeFree)),
        if (subscribe)
          SettingsTile(
              title: live.subscription == null ? '有空闲时通知我' : '换个范围通知',
              subtitle: '两小时内收到同学的空闲反馈时提醒一次',
              onTap: model.savingLive
                  ? null
                  : () => _subscribe(context, building, floors)),
      ])
    ];
  }

  Future<void> _subscribe(
      BuildContext context, int building, Iterable<int> floors) async {
    final scope = await laundryPanel<int>(
        context,
        Builder(
            builder: (context) =>
                LaundryPanelBody('等哪里空出来？', '两小时内第一次有空闲时通知，会替换之前的', [
                  LaundryChoices(
                      columns: compactLaundry(context) ? 2 : 4,
                      items: [
                        for (final f in [0, ...floors])
                          LaundryChoice(f == 0 ? '整栋楼' : floorName(f), false,
                              () => Navigator.pop(context, f))
                      ]),
                ])),
        name: 'subscribe');
    if (scope != null && context.mounted) {
      await _liveAction(
          context, () => model.subscribeFree(building, floor: scope));
    }
  }

  Widget _freeCount(
      BuildContext context, AppThemeTokens t, List<Washer> washers) {
    final known = washers.where((w) => model.states[w.code] != null);
    if (known.isEmpty) return const SizedBox.shrink();
    final free = known.where((w) => model.states[w.code]!.free).length;
    return Text(free == 0 ? '暂无空闲' : '$free 台空闲',
        style: TextStyle(
            fontSize: 13,
            height: 1.4,
            fontWeight: FontWeight.w600,
            color: free == 0
                ? appContentSecondaryColor(context, t.textSecondary)
                : AppColors.successText(t.isDark)));
  }
}

/// 一台机器的格子：编号，下面是空闲或剩余时间。
class _Tile extends StatelessWidget {
  const _Tile(this.model, this.washer);
  final LaundryController model;
  final Washer washer;

  @override
  Widget build(BuildContext context) {
    final t = AppThemeTokens.of(context);
    final code = washer.code;
    final status = washerStatus(model, code);
    final free = model.states[code]?.free == true;
    final booked = !free && model.freeBooked(code);
    final color = free
        ? AppColors.successText(t.isDark)
        : booked
            ? t.onPrimaryContainer
            : t.textPrimary;
    final radius = BorderRadius.circular(12);
    final common = model.favorites.any((w) => w.code == code);
    return Semantics(
        button: true,
        excludeSemantics: true,
        label: [
          deviceSpot(washer),
          if (status != null) washerStatus(model, code, long: true)!,
          if (booked) '已约提醒',
          if (common) '常用',
          if (washer.pending) '审核中',
        ].join('，'),
        onTap: () => openWasher(context, model, code, place: washer),
        child: Stack(clipBehavior: Clip.none, fit: StackFit.expand, children: [
          Material(
              color: free
                  ? laundryGreen(t)
                  : booked
                      ? t.primaryContainer
                      : t.surfaceMuted,
              borderRadius: radius,
              child: InkWell(
                  borderRadius: radius,
                  onTap: () => openWasher(context, model, code, place: washer),
                  child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 2),
                      child: FittedBox(
                          fit: BoxFit.scaleDown,
                          child:
                              Column(mainAxisSize: MainAxisSize.min, children: [
                            Text('${washer.position}',
                                style: TextStyle(
                                    fontSize: status == null ? 19 : 18,
                                    height: 1.25,
                                    fontWeight: FontWeight.w700,
                                    color: color)),
                            if (washer.pending)
                              Text('审核中',
                                  style: TextStyle(
                                      fontSize: 11.5,
                                      height: 1.3,
                                      color: t.textSecondary))
                            else if (status != null)
                              Text(status,
                                  style: TextStyle(
                                      fontSize: 11.5,
                                      height: 1.3,
                                      fontWeight: free
                                          ? FontWeight.w600
                                          : FontWeight.w400,
                                      color: free || booked
                                          ? color
                                          : t.textSecondary))
                          ]))))),
          if (booked || common)
            Positioned(
                top: -4,
                right: -4,
                child: IgnorePointer(
                    child: CircleAvatar(
                        radius: 9,
                        backgroundColor: t.primaryFill,
                        child: Icon(
                            booked
                                ? Icons.notifications_rounded
                                : Icons.star_rounded,
                            size: 12,
                            color: t.onPrimaryFill)))),
        ]));
  }
}

String _machineTitle(LaundryController model, String code, Washer? place) {
  if (place != null) return deviceSpot(place);
  final saved = model.favorites.where((w) => w.code == code).firstOrNull;
  if (saved != null) return favoriteName(saved);
  final number = model.states[code]?.number ?? '';
  return number.isEmpty ? '这台' : '$number 号机';
}

/// 点机器：空闲或状态未知直接看这台，使用中先问要不要提醒。
Future<void> openWasher(
    BuildContext context, LaundryController model, String code,
    {Washer? place}) async {
  place ??= model.home?.washers.where((w) => w.code == code).firstOrNull;
  if (place != null && place.brand != DormBrand.ujing) {
    return showDevice(
        context, model, (brand: place.brand, device: place.device, code: code),
        place: place);
  }
  final state = model.states[code];
  if (state == null || state.free) {
    return showWasher(context, model, code, place: place);
  }
  final name = _machineTitle(model, code, place);
  final direct = model.washerFreeAt(state);
  final end = direct ?? model.sharedEnd(code);
  final booked = model.freeBooked(code);
  final waiting = end != null && end.isAfter(DateTime.now());
  final inUse = waiting || state.reason == '使用中';
  final canBook =
      inUse && ((waiting && direct != null) || WasherWatch.supported);
  final result = await showAppDialog<String>(
      context: context,
      routeSettings: const RouteSettings(name: 'dorm/busy'),
      builder: (context) {
        void close([String? value]) => Navigator.pop(context, value);
        return AppAlertDialog(
            title: Text(inUse ? '$name运行中' : '$name暂时不能用'),
            contentPadding: const EdgeInsets.fromLTRB(18, 8, 18, 0),
            content: Column(mainAxisSize: MainAxisSize.min, children: [
              Text(
                  [
                    if (waiting)
                      direct == null
                          ? '同学共享的预计时间，还需约 ${laundryMinutes(end)} 分钟。'
                          : '还要 ${laundryMinutes(end)} 分钟，大约 ${clockTime(end)} 洗完。'
                    else if (!inUse)
                      state.reason,
                    if (booked)
                      '已预约，等待同学反馈空闲。'
                    else if (canBook)
                      '预约后，等待同学反馈空闲。'
                    else if (inUse)
                      '过会儿下拉刷新再看看。',
                  ].join('\n'),
                  textAlign: TextAlign.center),
              const SizedBox(height: 22),
              AppDialogActions(children: [
                FilledButton(onPressed: close, child: const Text('知道了')),
              ]),
              const SizedBox(height: 6),
              if (inUse &&
                  place != null &&
                  model.live?.subscriptionsEnabled == true)
                LaundryLink('同学反馈空闲时提醒（替换已有订阅）', () => close('server')),
              if (booked)
                LaundryLink('取消预约', () => close('off'))
              else if (canBook)
                LaundryLink('预约空闲', () => close('on'))
              else
                LaundryLink('查看这台机器', () => close('show')),
            ]));
      });
  if (!context.mounted || !model.active) return;
  switch (result) {
    case 'server':
      await _liveAction(
          context, () => model.subscribeFree(place!.building, code: code));
    case 'on':
      await bookFree(context, model, code, waiting ? direct : null, name);
    case 'off':
      await cancelFree(context, model, code);
    case 'show':
      await showWasher(context, model, code, place: place);
  }
}

Future<void> cancelFree(
    BuildContext context, LaundryController model, String code) async {
  try {
    await model.cancelFree(code);
  } catch (_) {
    if (context.mounted) {
      AppFeedback.error('没能取消预约，请重试', context: context);
    }
  }
}

Future<void> bookFree(BuildContext context, LaundryController model,
    String code, DateTime? at, String name) async {
  try {
    await model.bookFree(code, at: at, label: name);
    if (context.mounted) {
      AppFeedback.success(
          at == null
              ? '已预约，等待同学反馈空闲，最多等两小时'
              : '已预约，${clockTime(at)} 提醒你去看$name',
          context: context);
    }
  } catch (e) {
    if (context.mounted) {
      AppFeedback.error(e is UjingFailure ? e.message : '没设好提醒，请检查通知权限',
          context: context);
    }
  }
}

/// 一台机器的面板：选程序、常用、改位置和帮助。
Future<void> showWasher(
    BuildContext context, LaundryController model, String code,
    {Washer? place, bool scanned = false}) async {
  place ??= model.home?.washers.where((w) => w.code == code).firstOrNull;
  final next = await laundryPanel<String>(
      context,
      ListenableBuilder(
          listenable: model,
          builder: (context, _) =>
              _WasherPanel(model, code, place, scanned: scanned)),
      name: 'washer');
  if (next == null || !context.mounted || !model.active) return;
  switch (next) {
    case 'program':
      showPrograms(context, model, code: code);
    case 'bind':
      await connectUjing(context, model);
    case 'place':
      await placeWasher(context, model,
          (brand: DormBrand.ujing, device: DormDevice.washer, code: code),
          known: place);
    case 'favorite':
      await editFavorite(context, model, code,
          room: place == null ? '' : washerRoom(model.home!, place));
    case 'help':
      showLaundryAccount(context, model);
  }
}

class _WasherPanel extends StatelessWidget {
  const _WasherPanel(this.model, this.code, this.place, {this.scanned = false});
  final LaundryController model;
  final String code;
  final Washer? place;
  final bool scanned;

  Future<void> _favorite(BuildContext context, FavoriteWasher? saved) async {
    try {
      await model.saveFavorites([
        ...model.favorites.where((w) => w.code != code),
        if (saved == null)
          (
            code: code,
            room: washerRoom(model.home!, place!),
            name: '第 ${place!.position} 台'
          )
      ]);
    } on UjingFailure catch (e) {
      if (context.mounted) AppFeedback.error(e.message, context: context);
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = AppThemeTokens.of(context);
    final state = model.states[code];
    final saved = model.favorites.where((w) => w.code == code).firstOrNull;
    final status = washerStatus(model, code, long: true);
    void go(String next) => Navigator.pop(context, next);
    final title = place != null
        ? '${scanned ? '你面前的是' : ''}第 ${place!.position} 台'
        : saved != null
            ? favoriteName(saved)
            : '设备尾号 ${deviceTail(code)}';
    return LaundryPanelBody(
        title,
        [
          if (place != null)
            washerRoom(model.home!, place!)
          else if (saved?.room.isNotEmpty == true)
            saved!.room,
          if (state != null && state.number.isNotEmpty) '${state.number} 号机'
        ].join(' · '),
        [
          if (model.connected)
            LaundryButton('选程序洗衣', () => go('program'))
          else if (model.api.enabled) ...[
            LaundryButton('绑定账号后洗衣', () => go('bind')),
            const SizedBox(height: 10),
            LaundryButton('支付宝打开 U净',
                () => openUjing(context, link: washerMiniProgram(code)),
                soft: true),
          ] else
            LaundryButton('支付宝打开 U净',
                () => openUjing(context, link: washerMiniProgram(code))),
          const SizedBox(height: 14),
          LaundryShortcuts([
            (
              icon: Icon(
                  saved == null
                      ? Icons.star_outline_rounded
                      : Icons.star_rounded,
                  size: 25,
                  color: saved == null ? t.textPrimary : t.primary),
              label: saved == null ? '设为常用' : '取消常用',
              press: model.loading
                  ? null
                  : place == null && saved == null
                      ? () => go('favorite')
                      : () => _favorite(context, saved)
            ),
            if (model.home != null &&
                model.directoryError == null &&
                place?.pending != true)
              (
                icon: Icon(Icons.edit_location_alt_outlined,
                    size: 25, color: t.textPrimary),
                label: place == null ? '登记位置' : '改位置',
                press: () => go('place')
              ),
          ]),
          SettingsSection(footer: '位置由同学登记，备注只有你自己能看到', children: [
            if (saved != null)
              SettingsTile(
                  title: '备注名',
                  value: favoriteName(saved),
                  onTap: () => go('favorite')),
            SettingsTile(
                title: '机器坏了、扣错钱', value: '帮助', onTap: () => go('help')),
          ]),
        ],
        tag: status == null ? null : LaundryTag(status, good: state!.free),
        action: SizedBox.square(
            dimension: compactLaundry(context) ? 52 : 68,
            child: const DeviceArt()));
  }
}

/// 登记或修改位置。先查这台有没有登记过，有就直接打开它。
///
/// [use] 用于扫码使用时遇到没登记的机器，结果交给调用方：
/// 已有登记返回那台，登记成功返回 true，先不登记返回 false。
Future<Object?> placeWasher(
    BuildContext context, LaundryController model, DormCode device,
    {Washer? known, bool admin = false, bool use = false}) async {
  final found = await laundryPanel<Object>(
      context, _PlacePanel(model, device, known, admin, use),
      name: 'place');
  if (use || found is! Washer || !model.active || !context.mounted) {
    return found;
  }
  if (found.brand == DormBrand.ujing) {
    await showWasher(context, model, found.code,
        place: found, scanned: found.code == device.code);
  } else {
    await openWasher(context, model, found.code, place: found);
  }
  return null;
}

class _PlacePanel extends StatefulWidget {
  const _PlacePanel(this.model, this.device, this.known, this.admin, this.use);
  final LaundryController model;
  final DormCode device;
  final Washer? known;
  final bool admin, use;
  @override
  State<_PlacePanel> createState() => _PlacePanelState();
}

class _PlacePanelState extends State<_PlacePanel> {
  LaundryController get model => widget.model;
  LaundryHome get home => model.home!;
  DormCode get device => widget.device;
  bool get _water => device.device == DormDevice.water;
  late bool _ready = widget.known != null;
  bool _busy = false, _more = false;
  String? _error;
  Washer? _conflict;
  late int? _buildingId =
      _usable(widget.known?.building ?? model.viewing ?? home.selected);
  late int _floor = widget.known?.floor ?? 1;
  late int? _position = widget.known?.position;

  int? _usable(int? id) =>
      home.buildings.any((b) => b.active && b.id == id) ? id : null;

  @override
  void initState() {
    super.initState();
    _more = (_position ?? 0) > 11;
    if (!_ready) _lookup();
  }

  Future<void> _lookup() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final found =
          await model.repository.lookup(device.code, brand: device.brand);
      if (!mounted || !model.active) return;
      if (found == null) {
        _ready = true;
        return;
      }
      if (!home.buildings.any((b) => b.id == found.building)) {
        await model.reloadBuilding();
        if (!mounted) return;
        if (model.directoryError != null) {
          _error = model.directoryError;
          return;
        }
      }
      Navigator.pop(context, found);
    } on LaundryFailure catch (e) {
      _error = e.message;
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _change(VoidCallback edit) => setState(() {
        edit();
        _error = null;
        _conflict = null;
      });

  // 只有本楼的登记在手上，别的楼由服务端判断冲突。
  Set<int> get _taken => {
        if (_buildingId == (model.viewing ?? home.selected))
          for (final w in home.machines(device.device))
            if (w.floor == _floor && w.code != device.code) w.position
      };

  // 一层通常只有一个开水间，不让人数第几台，占了就往后排。
  int get _waterPosition {
    final known = widget.known;
    if (known?.building == _buildingId && known?.floor == _floor) {
      return known!.position;
    }
    final taken = _taken;
    var next = 1;
    while (taken.contains(next)) {
      next++;
    }
    return next;
  }

  Future<void> _submit() async {
    final position = _water ? _waterPosition : _position ?? 0;
    if (_buildingId == null || position < 1) {
      setState(() => _error = _buildingId == null ? '请先选楼栋' : '请选从门口数第几台');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
      _conflict = null;
    });
    try {
      final correction = widget.known != null;
      final pending = await model.repository.place((
        id: widget.known?.id,
        code: device.code,
        building: _buildingId!,
        floor: _floor,
        position: position,
        brand: device.brand,
        device: device.device,
        pending: widget.known?.pending ?? false,
        mine: widget.known?.mine ?? true
      ), correction: correction, admin: widget.admin);
      if (!mounted || !model.active) return;
      AppFeedback.success(
          pending
              ? correction
                  ? '已提交，另一位同学确认相同位置后生效'
                  : '已提交登记，等待管理员审核'
              : correction
                  ? '位置已更新'
                  : '已登记${device.device.label}',
          context: context);
      Navigator.pop(context, widget.use ? true : null);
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

  @override
  Widget build(BuildContext context) {
    final t = AppThemeTokens.of(context);
    if (!_ready) {
      return Padding(
          padding: const EdgeInsets.symmetric(vertical: 24),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            StatePlaceholder(
                loading: _busy,
                compact: true,
                icon: Icons.cloud_off_outlined,
                title: _error ?? '正在查找这台机器',
                actionLabel: _busy ? null : '重试',
                onAction: _lookup),
            if (widget.use && !_busy) _skip(context),
          ]));
    }
    final taken = _water ? const <int>{} : _taken;
    final next = !widget.use
        ? '保存'
        : _water
            ? '登记并接水'
            : '登记并去付款';
    final conflict = _conflict;
    return PopScope(
        canPop: !_busy,
        child: LaundryPanelBody(
            widget.use
                ? '这台还没登记'
                : _water
                    ? '在哪个开水间？'
                    : '这是第几台？',
            widget.use
                ? '登记一次，同楼同学以后直接点'
                : _water
                    ? '选楼栋和楼层就好'
                    : '从门口往里数',
            [
              if (widget.known == null && device.brand != DormBrand.ujing)
                DeviceCard(device.device, device.brand,
                    '尾号 ${deviceTail(device.code)}'),
              SettingsSection(children: [
                SettingsTile(
                    title: '楼栋',
                    value: _buildingId == null
                        ? '选择楼栋'
                        : buildingName(home, _buildingId!),
                    onTap: _busy
                        ? null
                        : () async {
                            final next = await pickBuilding(context, home,
                                current: _buildingId);
                            if (next != null && mounted) {
                              _change(() => _buildingId = next);
                            }
                          }),
                SettingsTile(
                    title: '楼层',
                    trailing: LaundryFloorStepper(
                        _floor,
                        _busy
                            ? null
                            : (value) => _change(() => _floor = value))),
              ]),
              if (!_water) ...[
                Padding(
                    padding: const EdgeInsets.fromLTRB(4, 0, 4, 8),
                    child: Text('从门口数', style: laundryNote(context, size: 13))),
                LaundryChoices(
                    columns: compactLaundry(context) ? 4 : 6,
                    items: [
                      for (int i = 1; i <= 11; i++)
                        LaundryChoice(
                            '$i',
                            !_more && i == _position,
                            _busy || taken.contains(i)
                                ? null
                                : () => _change(() {
                                      _position = i;
                                      _more = false;
                                    }),
                            size: 18,
                            semantics:
                                taken.contains(i) ? '第 $i 台，已有登记' : '第 $i 台'),
                      LaundryChoice(
                          '其他',
                          _more,
                          _busy
                              ? null
                              : () => _change(() {
                                    _more = true;
                                    _position = null;
                                  })),
                    ]),
                if (_more) ...[
                  const SizedBox(height: 12),
                  SettingsSection(children: [
                    LaundryField('第几台',
                        initial: _position?.toString(),
                        hint: '12 至 99',
                        digits: true,
                        limit: 2,
                        enabled: !_busy,
                        onChanged: (value) =>
                            _change(() => _position = int.tryParse(value)))
                  ])
                ],
              ],
              Padding(
                  padding: const EdgeInsets.fromLTRB(4, 12, 4, 14),
                  child: Text(
                      [
                        if (taken.isNotEmpty) '灰色的位置已经有人登记。',
                        widget.known == null
                            ? '管理员审核通过后同楼同学可见，不显示你的名字。'
                            : widget.admin
                                ? '保存后立即生效。'
                                : '登记人改了直接生效，其他同学需两人提交相同位置。',
                      ].join(),
                      style: laundryNote(context, size: 13))),
            ],
            footer: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (_error != null)
                    Padding(
                        padding: const EdgeInsets.only(bottom: 10),
                        child: Semantics(
                            liveRegion: true,
                            child: Text(
                                conflict == null
                                    ? _error!
                                    : '$_error：${buildingName(home, conflict.building)}${deviceSpot(conflict)}',
                                textAlign: TextAlign.center,
                                style: TextStyle(
                                    fontSize: 14,
                                    height: 1.4,
                                    color: t.error)))),
                  conflict != null
                      ? LaundryButton(
                          '查看已有登记', () => Navigator.pop(context, conflict))
                      : LaundryButton(
                          _busy ? '正在保存…' : next, _busy ? null : _submit),
                  if (widget.use) _skip(context),
                ])));
  }

  Widget _skip(BuildContext context) =>
      LaundryLink('这次先不登记', _busy ? null : () => Navigator.pop(context, false),
          muted: true);
}

Future<void> _liveAction(
    BuildContext context, Future<void> Function() action) async {
  try {
    await action();
    if (context.mounted) AppFeedback.success('已更新', context: context);
  } on LaundryFailure catch (e) {
    if (context.mounted) AppFeedback.error(e.message, context: context);
  }
}
