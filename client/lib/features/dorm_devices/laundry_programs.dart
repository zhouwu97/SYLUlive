import 'dart:async';
import 'package:flutter/material.dart';

import '../../theme/app_theme_tokens.dart';
import '../../utils/app_feedback.dart';
import '../../widgets/app_art_icon.dart';
import '../../widgets/app_choice_chip.dart';
import '../../widgets/market_post_card.dart';
import '../../widgets/settings/campus_segmented_control.dart';
import '../../widgets/settings/settings_section.dart';
import 'device_art.dart';
import 'dorm_platform.dart';
import 'laundry_checkout.dart';
import 'laundry_controller.dart';
import 'laundry_forms.dart';
import 'laundry_history.dart';
import 'laundry_locations.dart';
import 'laundry_widgets.dart';
import 'ujing_api.dart';
import 'washer_watch.dart';

/// 看这台机器的程序和价格，空闲时可以下单。
void showPrograms(BuildContext context, LaundryController model,
        {required String code}) =>
    Navigator.of(context).push(MaterialPageRoute<void>(
        settings: const RouteSettings(name: 'dorm/query'),
        builder: (_) => ListenableBuilder(
            listenable: model, builder: (_, __) => _ProgramPage(model, code))));

class _ProgramPage extends StatefulWidget {
  const _ProgramPage(this.model, this.code);
  final LaundryController model;
  final String code;
  @override
  State<_ProgramPage> createState() => _ProgramPageState();
}

class _ProgramPageState extends State<_ProgramPage> {
  LaundryController get model => widget.model;
  String get code => widget.code;
  WasherState? _machine;
  List<WashProgram> _programs = const [];
  bool _loading = true;
  String? _error;
  int _selected = 0;
  final _extras = <String, WashOption>{};

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      _machine = await model.read((token) => model.api.washer(token, code));
      final fresh = <Map<String, Object>>[];
      model.collectObservation(fresh, code, _machine!);
      unawaited(model.sendObservations(fresh));
      if (_machine!.free) {
        _programs =
            await model.read((token) => model.api.programs(token, _machine!));
      }
    } on UjingFailure catch (e) {
      _error = e.message;
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  // 回到主页看本楼格子。
  void _others() => Navigator.of(context)
      .popUntil((route) => route.settings.name != 'dorm/query');

  String get _place {
    final target = _programs.firstOrNull?.target;
    if (target != null) return target.store;
    final washer = model.home?.washers.where((w) => w.code == code).firstOrNull;
    if (washer != null) return washerRoom(model.home!, washer);
    return _machine?.label.split(' · ').first ?? '设备尾号 ${deviceTail(code)}';
  }

  @override
  Widget build(BuildContext context) {
    final t = AppThemeTokens.of(context);
    if (!model.active || !model.connected) {
      return const LaundryPage(title: '选程序', children: [
        LaundryState(icon: Icons.lock_outline_rounded, title: '请返回洗衣页重新绑定 U净')
      ]);
    }
    final machine = _machine;
    final busy = !_loading && _error == null && machine?.free == false;
    final ready = !_loading && !busy && _error == null && _programs.isNotEmpty;
    final saved = model.favorites.any((w) => w.code == code);
    final numbered = machine?.number.isNotEmpty == true;
    return LaundryPage(
        title: '选程序',
        actions: [
          LaundryAction(
              saved ? '修改收藏' : '收藏这台',
              saved ? Icons.star_rounded : Icons.star_outline_rounded,
              () => editFavorite(context, model, code,
                  room: _place, name: numbered ? '${machine!.number} 号机' : ''),
              color: saved ? t.primary : null)
        ],
        bar: ready ? _bar() : null,
        children: [
          Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            if (!_loading && (_error == null || machine != null))
              MachineCard(numbered ? '${machine!.number} 号机' : _place,
                  numbered ? _place : '',
                  tag: machine == null
                      ? null
                      : LaundryTag(machine.reason, good: machine.free)),
            if (_loading)
              const LaundryState(loading: true, title: '正在查询 U净')
            else if (_error != null)
              LaundryState(
                  icon: Icons.info_outline_rounded,
                  title: _error!,
                  actionLabel: '重试',
                  onAction: _load)
            else if (busy)
              _busy(machine!)
            else if (_programs.isEmpty)
              const LaundryState(
                  icon: Icons.inbox_outlined, title: 'U净 没给出可选的程序')
            else ...[
              SettingsSection(title: '洗衣程序', children: [
                for (final (i, program) in _programs.indexed)
                  _program(t, i, program)
              ]),
              if (_programs[_selected].extras.isNotEmpty)
                SettingsSection(title: '自动投放', children: [
                  for (final group in _programs[_selected].extras.entries)
                    _extra(group.key, group.value)
                ]),
              Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: Text('水温固定常温，价格以 U净 下单结果为准',
                      style: laundryNote(context, size: 13))),
            ],
          ])
        ]);
  }

  Widget _busy(WasherState machine) {
    final end = model.washerFreeAt(machine);
    final waiting = end != null && end.isAfter(DateTime.now());
    final booked = model.freeBooked(code);
    final inUse = waiting || machine.reason == '使用中';
    return Padding(
        padding: const EdgeInsets.fromLTRB(28, 32, 28, 0),
        child:
            Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          const Center(child: AppArtIcon(AppArt.timer, size: 64)),
          const SizedBox(height: 14),
          Text(inUse ? '这台运行中' : '这台暂时不能用',
              textAlign: TextAlign.center,
              style: laundryHeading(context, size: 20)),
          const SizedBox(height: 4),
          Text(
              waiting
                  ? '大约 ${clockTime(end)} 洗完，还要 ${laundryMinutes(end)} 分钟'
                  : inUse
                      ? '预约后，空出来会通知你'
                      : machine.reason,
              textAlign: TextAlign.center,
              style: laundryNote(context)),
          const SizedBox(height: 22),
          if (inUse && (waiting || WasherWatch.supported)) ...[
            LaundryButton(
                booked ? '取消预约' : '预约空闲',
                model.changingAlarm
                    ? null
                    : () => booked
                        ? cancelFree(context, model, code)
                        : bookFree(context, model, code, waiting ? end : null,
                            '${machine.number} 号机'),
                soft: booked),
            const SizedBox(height: 10),
          ],
          if (model.home?.washers.isNotEmpty == true) ...[
            LaundryButton('看看哪台空闲', _others, soft: true),
            const SizedBox(height: 4),
          ],
          LaundryLink('重新查询', _load),
        ]));
  }

  Widget _program(AppThemeTokens t, int index, WashProgram program) {
    final on = index == _selected;
    return Semantics(
        inMutuallyExclusiveGroup: true,
        checked: on,
        child: Material(
            color: Colors.transparent,
            child: InkWell(
                onTap: () => setState(() {
                      if (!on) _extras.clear();
                      _selected = index;
                    }),
                child: ConstrainedBox(
                    constraints: const BoxConstraints(minHeight: 58),
                    child: Padding(
                        padding: const EdgeInsets.fromLTRB(16, 8, 18, 8),
                        child: Row(children: [
                          Icon(
                              on
                                  ? Icons.check_circle_rounded
                                  : Icons.circle_outlined,
                              size: 25,
                              color: on ? t.primaryFill : t.chevron),
                          const SizedBox(width: 13),
                          Expanded(
                              child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                Text(program.name,
                                    style: TextStyle(
                                        fontSize: 16,
                                        height: 1.35,
                                        fontWeight: on
                                            ? FontWeight.w600
                                            : FontWeight.w400,
                                        color: t.textPrimary)),
                                if ((program.minutes ?? 0) > 0)
                                  Text('${program.minutes} 分钟',
                                      style: laundryNote(context, size: 13)),
                              ])),
                          const SizedBox(width: 10),
                          Text(washPrice(program.priceFen),
                              style: TextStyle(
                                  fontSize: 17,
                                  fontWeight: FontWeight.w600,
                                  color: MarketPostCard.priceColor(t.isDark))),
                        ]))))));
  }

  Widget _extra(String name, List<WashOption> options) {
    String label(WashOption o) => '${o.name} +${washPrice(o.priceFen)}';
    void choose(WashOption? option) => setState(
        () => option == null ? _extras.remove(name) : _extras[name] = option);
    final title = Text(name,
        style: TextStyle(
            fontSize: 16, color: AppThemeTokens.of(context).textPrimary));
    if (options.length == 1 && !compactLaundry(context)) {
      return Padding(
          padding: const EdgeInsets.fromLTRB(16, 7, 12, 7),
          child: Row(children: [
            Expanded(child: title),
            SizedBox(
                width: 224,
                child: CampusSegmentedControl<WashOption?>(items: [
                  const CampusSegmentItem(value: null, label: '不加'),
                  CampusSegmentItem(
                      value: options.single, label: label(options.single))
                ], selectedValue: _extras[name], onSelectionChanged: choose)),
          ]));
    }
    return Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
        child:
            Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          title,
          const SizedBox(height: 8),
          Wrap(spacing: 8, runSpacing: 4, children: [
            for (final option in [null, ...options])
              AppChoiceChip(
                  showCheckmark: false,
                  label: Text(option == null ? '不加' : label(option)),
                  selected: _extras[name] == option,
                  onSelected: (_) => choose(option)),
          ]),
        ]));
  }

  Widget _bar() {
    final program = _programs[_selected];
    final total = program.priceFen +
        _extras.values.fold<int>(0, (sum, o) => sum + o.priceFen);
    final target = program.target;
    final summary = Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Semantics(
              liveRegion: true,
              child: Text(washPrice(total),
                  style:
                      laundryHeading(context, size: 24).copyWith(height: 1.2))),
          Text([program.name, ..._extras.keys].join(' · '),
              style: laundryNote(context, size: 13)),
        ]);
    final Widget button;
    if (target != null &&
        model.api.checkoutEnabled &&
        _extras.values.every((o) => (o.id ?? 0) > 0)) {
      button = LaundryButton('核对订单', () async {
        final submitted = await showCheckout(context, model, selection: (
          target: target,
          name: program.name,
          baseFen: program.priceFen,
          total: total,
          extras: Map.of(_extras)
        ));
        if (submitted && mounted && model.active) {
          Navigator.of(context)
              .popUntil((route) => route.settings.name != 'dorm/query');
        }
      });
    } else {
      button = LaundryButton(
          '去支付宝付款', () => openUjing(context, link: washerMiniProgram(code)));
    }
    final row = compactLaundry(context)
        ? Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [summary, const SizedBox(height: 8), button])
        : Row(children: [
            Expanded(child: summary),
            const SizedBox(width: 12),
            ConstrainedBox(
                constraints: const BoxConstraints(minWidth: 160), child: button)
          ]);
    if (model.api.checkoutEnabled) return row;
    return Column(mainAxisSize: MainAxisSize.min, children: [
      row,
      LaundryLink('洗完了，记一笔', () async {
        if (await recordWash(context, model,
            program: program.name, estimate: total)) {
          AppFeedback.success('已记入洗衣记录');
        }
      }, muted: true),
    ]);
  }
}

/// 机器卡：插画、机号、门店和状态。
class MachineCard extends StatelessWidget {
  const MachineCard(this.title, this.note, {super.key, this.tag});
  final String title, note;
  final Widget? tag;

  @override
  Widget build(BuildContext context) => LaundryCard([
        Row(children: [
          const SizedBox.square(dimension: 54, child: DeviceArt()),
          const SizedBox(width: 14),
          Expanded(
              child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                Text(title, style: laundryHeading(context, size: 19)),
                if (note.isNotEmpty) Text(note, style: laundryNote(context)),
              ])),
          if (tag != null) ...[const SizedBox(width: 8), tag!],
        ])
      ], padding: const EdgeInsets.fromLTRB(16, 14, 16, 14));
}
