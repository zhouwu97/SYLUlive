import 'dart:async';

import 'package:flutter/material.dart';

import '../../platform/contracts/external_navigator.dart';
import '../../theme/app_colors.dart';
import '../../theme/app_motion.dart';
import '../../theme/app_theme_tokens.dart';
import '../../utils/app_feedback.dart';
import '../../widgets/settings/settings_page_scaffold.dart';
import '../../widgets/settings/settings_section.dart';
import '../../widgets/settings/settings_tile.dart';
import 'device_art.dart';
import 'dorm_found.dart';
import 'dorm_platform.dart';
import 'laundry_controller.dart';
import 'laundry_forms.dart';
import 'laundry_locations.dart';
import 'laundry_repository.dart';
import 'laundry_widgets.dart';
import 'water_service.dart';

const _brand = DormBrand.life798;

Widget _art(double size) => SizedBox.square(
    dimension: size, child: const DeviceArt(device: DormDevice.water));

Future<void> bindWater(BuildContext context, WaterModel water) =>
    laundryPanel<void>(
        context,
        ConnectAccount(
            brand: _brand.label,
            note: '绑一次，接水不用再开他们的 App',
            send: water.service.sendCode,
            bind: water.bind),
        name: 'connect');

/// 「热水」分段：余额、本楼饮水机。
class WaterSection extends StatelessWidget {
  const WaterSection(this.model, this.building, {super.key});
  final LaundryController model;
  final Dorm building;

  Future<void> _topUp(BuildContext context, WaterModel water) =>
      laundryPanel<void>(context, _TopUp(water), name: 'top-up');

  @override
  Widget build(BuildContext context) {
    final water = model.water;
    if (water == null) {
      return LaundryHero(
          title: '热水还没开放',
          note: '开放后在这里扫码接水、\n看余额和充值',
          device: DormDevice.water,
          brands: model.home!.brands(building.id, DormDevice.water));
    }
    return ListenableBuilder(
        listenable: water,
        builder: (context, _) =>
            Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              _account(context, water),
              ..._machines(context),
            ]));
  }

  Widget _account(BuildContext context, WaterModel water) {
    if (!water.ready) {
      return LaundryState(
          loading: water.error == null,
          icon: Icons.cloud_off_outlined,
          title: water.error ?? '正在读取余额',
          actionLabel: water.error == null ? null : '重试',
          onAction: water.load);
    }
    final account = water.account;
    if (account == null) {
      return LaundryHero(
          title: '先绑定${_brand.label}',
          note: '绑一次，接水不用\n再开他们的 App',
          device: DormDevice.water,
          brand: _brand,
          children: [
            const SizedBox(height: 16),
            LaundryButton('绑定账号', () => bindWater(context, water)),
          ]);
    }
    return LaundryHero(
        eyebrow: '余额',
        title: washPrice(account.balanceFen),
        titleSize: 34,
        note: water.error ??
            (account.todayCount == 0
                ? '今天还没接过水'
                : '今天接了 ${account.todayCount} 次，用了 ${washPrice(account.todayFen)}'),
        device: DormDevice.water,
        brand: _brand,
        children: [
          const SizedBox(height: 16),
          LaundryButtons([
            LaundryButton('扫码接水', () => scanDorm(context, model)),
            LaundryButton('充值', () => _topUp(context, water), soft: true),
          ])
        ]);
  }

  List<Widget> _machines(BuildContext context) {
    final machines = model.home!.machines(DormDevice.water);
    if (machines.isEmpty) {
      return [
        EmptyDevices(
            '${building.name}还没有人登记饮水机',
            '扫一下你楼里的那台，自动认出是哪家的，审核后同楼同学都能用',
            '扫第一台',
            () => registerDevice(context, model),
            device: DormDevice.water)
      ];
    }
    return [
      LaundryTitle('本楼饮水机', actions: [
        LaundryLink('登记饮水机', () => registerDevice(context, model))
      ]),
      SettingsSection(children: [
        for (final w in machines)
          SettingsTile(
              customIcon: _art(36),
              title: deviceSpot(w),
              subtitle: '尾号 ${deviceTail(w.code)}',
              onTap: () => openWasher(context, model, w.code, place: w),
              trailing: _TakeTag()),
      ]),
    ];
  }
}

class _TakeTag extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    final t = AppThemeTokens.of(context);
    return Container(
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 8),
        decoration: BoxDecoration(
            color: t.primaryContainer, borderRadius: BorderRadius.circular(20)),
        child: Text('接水',
            style: TextStyle(
                fontSize: 15,
                height: 1.35,
                fontWeight: FontWeight.w600,
                color: t.onPrimaryContainer)));
  }
}

/// 从确认到结算的一次接水，没绑定先绑定。
Future<void> takeWater(BuildContext context, LaundryController model,
    DormCode machine, String place) async {
  final water = model.water;
  if (water == null) {
    AppFeedback.info('热水还没开放', context: context);
    return;
  }
  if (!water.ready) await water.load();
  if (!context.mounted) return;
  if (!water.ready) {
    AppFeedback.error(water.error!, context: context);
    return;
  }
  if (water.account == null) {
    await bindWater(context, water);
    if (water.account == null || !context.mounted) return;
  }
  while (true) {
    final started = await laundryPanel<bool>(
        context, _ReadyPanel(water, machine, place),
        name: 'water-ready');
    if (started != true || !context.mounted || !model.active) return;
    final receipt = await Navigator.push<WaterReceipt>(
        context,
        MaterialPageRoute(
            settings: const RouteSettings(name: 'dorm/water'),
            builder: (_) => _RunningPage(water.service, machine.code, place)));
    if (!model.active) return;
    unawaited(water.load());
    if (receipt == null || !context.mounted) return;
    final again = await laundryPanel<bool>(context, _DonePanel(receipt, place),
        name: 'water-done');
    if (again != true || !context.mounted || !model.active) return;
  }
}

class _ReadyPanel extends StatefulWidget {
  const _ReadyPanel(this.water, this.machine, this.place);
  final WaterModel water;
  final DormCode machine;
  final String place;
  @override
  State<_ReadyPanel> createState() => _ReadyPanelState();
}

class _ReadyPanelState extends State<_ReadyPanel> {
  bool _busy = false;
  String? _error;

  Future<void> _start() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await widget.water.service.start(widget.machine.code);
      if (mounted) Navigator.pop(context, true);
    } on WaterFailure catch (e) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = e.message;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final balance = widget.water.account?.balanceFen;
    return PopScope(
        canPop: !_busy,
        child: LaundryPanelBody(
            widget.place,
            '${widget.machine.brand.label} · 尾号 ${deviceTail(widget.machine.code)}',
            [
              Center(child: _art(84)),
              const SizedBox(height: 14),
              Text('杯子放稳再开始',
                  textAlign: TextAlign.center,
                  style: laundryHeading(context, size: 18)),
              const SizedBox(height: 4),
              Text('水很烫，接的时候别离开',
                  textAlign: TextAlign.center, style: laundryNote(context)),
              const SizedBox(height: 22),
              LaundryButton(_busy ? '正在启动…' : '开始接水', _busy ? null : _start),
              const SizedBox(height: 12),
              Semantics(
                  liveRegion: _error != null,
                  child: Text(
                      _error ??
                          (balance == null
                              ? '按实际用量扣'
                              : '余额 ${washPrice(balance)}，按实际用量扣'),
                      textAlign: TextAlign.center,
                      style: laundryNote(context, size: 13).copyWith(
                          color: _error == null
                              ? null
                              : AppThemeTokens.of(context).error))),
            ]));
  }
}

class _RunningPage extends StatefulWidget {
  const _RunningPage(this.service, this.code, this.place);
  final WaterService service;
  final String code, place;
  @override
  State<_RunningPage> createState() => _RunningPageState();
}

class _RunningPageState extends State<_RunningPage> {
  final _since = DateTime.now();
  bool _stopping = false, _checking = false, _done = false;
  String? _error;
  late final Timer _tick;

  @override
  void initState() {
    super.initState();
    _tick = Timer.periodic(const Duration(seconds: 1), (timer) {
      setState(() {});
      if (timer.tick % 3 == 0) _check();
    });
  }

  @override
  void dispose() {
    _tick.cancel();
    super.dispose();
  }

  void _finish(WaterReceipt receipt) {
    if (!mounted || _done) return;
    _done = true;
    Navigator.pop(context, receipt);
  }

  // 机器上手动停的也要收尾；查询失败不打断接水。
  Future<void> _check() async {
    if (_checking || _stopping) return;
    _checking = true;
    try {
      final receipt = await widget.service.progress(widget.code);
      if (receipt != null) _finish(receipt);
    } on WaterFailure catch (_) {
    } finally {
      _checking = false;
    }
  }

  Future<void> _stop() async {
    setState(() {
      _stopping = true;
      _error = null;
    });
    try {
      _finish(await widget.service.stop(widget.code));
    } on WaterFailure catch (e) {
      if (!mounted || _done) return;
      setState(() {
        _stopping = false;
        _error = e.message;
      });
    }
  }

  Future<void> _leave() async {
    final ok = await AppFeedback.confirmDanger(context,
        title: '水还没停，要离开吗？',
        message: '离开后不会自动停水，请先按机器上的按钮停止。',
        confirmText: '离开');
    if (ok && mounted && !_done) {
      _done = true;
      Navigator.pop(context);
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = AppThemeTokens.of(context);
    final seconds = DateTime.now().difference(_since).inSeconds;
    return PopScope(
        canPop: false,
        onPopInvokedWithResult: (popped, _) {
          if (!popped) _leave();
        },
        child: LaundryPage(
            title: widget.place,
            bar: Column(mainAxisSize: MainAxisSize.min, children: [
              SizedBox(
                  width: double.infinity,
                  child: FilledButton.icon(
                      style: FilledButton.styleFrom(
                          backgroundColor: AppColors.dangerFill,
                          foregroundColor: Colors.white,
                          minimumSize: const Size(0, 60),
                          shape: const StadiumBorder(),
                          textStyle: Theme.of(context)
                              .textTheme
                              .labelLarge!
                              .copyWith(
                                  fontSize: 18, fontWeight: FontWeight.w600)),
                      onPressed: _stopping ? null : _stop,
                      icon: const Icon(Icons.stop_rounded, size: 26),
                      label: Text(_stopping ? '正在停止…' : '停止接水'))),
              const SizedBox(height: 8),
              Semantics(
                  liveRegion: _error != null,
                  child: Text(_error ?? '停不下来时，直接按机器上的按钮',
                      textAlign: TextAlign.center,
                      style: laundryNote(context, size: 13)
                          .copyWith(color: _error == null ? null : t.error))),
            ]),
            children: [
              const SizedBox(height: 36),
              Center(
                  child:
                      _Ripple(Column(mainAxisSize: MainAxisSize.min, children: [
                _art(56),
                Text(
                    '${seconds ~/ 60}:${(seconds % 60).toString().padLeft(2, '0')}',
                    style: laundryHeading(context, size: 46).copyWith(
                        height: 1.2,
                        fontFeatures: const [FontFeature.tabularFigures()])),
                Text('正在接水', style: laundryNote(context, size: 15)),
              ]))),
              const SizedBox(height: 36),
              Text('快满了就点停止',
                  textAlign: TextAlign.center,
                  style: laundryHeading(context, size: 18)),
            ]));
  }
}

/// 向外散开的水波。不知道会接多少，所以不画进度。
class _Ripple extends StatefulWidget {
  const _Ripple(this.child);
  final Widget child;
  @override
  State<_Ripple> createState() => _RippleState();
}

class _RippleState extends State<_Ripple> with SingleTickerProviderStateMixin {
  late final _wave = AnimationController(
      vsync: this, duration: const Duration(milliseconds: 2800));

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    AppMotion.reducedMotion(context) ? _wave.stop() : _wave.repeat();
  }

  @override
  void dispose() {
    _wave.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final t = AppThemeTokens.of(context);
    Widget ring(double phase) => AnimatedBuilder(
        animation: _wave,
        builder: (_, __) {
          final p = (_wave.value + phase) % 1;
          return Container(
              width: 212 + 84 * p,
              height: 212 + 84 * p,
              decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: t.primary.withValues(alpha: .14 * (1 - p))));
        });
    return RepaintBoundary(
        child: SizedBox.square(
            dimension: 296,
            child: Stack(alignment: Alignment.center, children: [
              ring(.35),
              ring(.85),
              Container(
                  width: 212,
                  height: 212,
                  padding: const EdgeInsets.all(24),
                  decoration:
                      BoxDecoration(shape: BoxShape.circle, color: t.card),
                  child: FittedBox(fit: BoxFit.scaleDown, child: widget.child)),
            ])));
  }
}

class _DonePanel extends StatelessWidget {
  const _DonePanel(this.receipt, this.place);
  final WaterReceipt receipt;
  final String place;

  @override
  Widget build(BuildContext context) => LaundryPanelBody('接好了', place, [
        LaundryCard([
          Row(children: [
            Expanded(
                child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                  Text('这次用了', style: laundryNote(context)),
                  Text(washPrice(receipt.paidFen),
                      style: laundryHeading(context, size: 34)),
                ])),
            _art(58),
          ]),
          const SizedBox(height: 10),
          Text(
              [
                if (receipt.milliliters case final ml?)
                  '约 ${(ml / 1000).toStringAsFixed(1)} 升',
                '余额 ${washPrice(receipt.balanceFen)}'
              ].join(' · '),
              style: laundryNote(context)),
        ]),
        LaundryButton('好', () => Navigator.pop(context)),
        LaundryLink('再接一杯', () => Navigator.pop(context, true)),
        Text('扣款以${_brand.label}为准',
            textAlign: TextAlign.center, style: laundryNote(context, size: 13)),
      ]);
}

class _TopUp extends StatefulWidget {
  const _TopUp(this.water);
  final WaterModel water;
  @override
  State<_TopUp> createState() => _TopUpState();
}

class _TopUpState extends State<_TopUp> {
  int _yuan = 20;
  bool _busy = false;

  Future<void> _pay() async {
    setState(() => _busy = true);
    String? error;
    try {
      final link = await widget.water.service.topUp(_yuan * 100);
      if (!await ExternalNavigator.current().open(link)) error = '未能打开支付宝';
    } on WaterFailure catch (e) {
      error = e.message;
    } on Exception {
      error = '未能打开支付宝';
    }
    if (!mounted) return;
    if (error == null) return Navigator.pop(context);
    setState(() => _busy = false);
    AppFeedback.error(error, context: context);
  }

  @override
  Widget build(BuildContext context) =>
      LaundryPanelBody('充值', '充到你的${_brand.label}账户', [
        LaundryChoices(columns: 4, height: 62, items: [
          for (final yuan in const [10, 20, 30, 50])
            LaundryChoice('¥$yuan', yuan == _yuan,
                _busy ? null : () => setState(() => _yuan = yuan),
                size: 18)
        ]),
        const SizedBox(height: 16),
        SettingsSection(children: [
          SettingsTile(
              title: '当前余额',
              value: washPrice(widget.water.account!.balanceFen)),
        ]),
        LaundryButton(
            _busy ? '正在打开支付宝…' : '支付宝付款 ¥$_yuan', _busy ? null : _pay),
        const SizedBox(height: 12),
        Text('付完回到这里会刷新余额，到账以${_brand.label}为准',
            textAlign: TextAlign.center, style: laundryNote(context, size: 13)),
      ]);
}

void showWaterRecords(BuildContext context, WaterModel water) => Navigator.push(
    context,
    MaterialPageRoute<void>(
        settings: const RouteSettings(name: 'dorm/water-records'),
        builder: (_) => _RecordsPage(water.service)));

class _RecordsPage extends StatefulWidget {
  const _RecordsPage(this.service);
  final WaterService service;
  @override
  State<_RecordsPage> createState() => _RecordsPageState();
}

class _RecordsPageState extends State<_RecordsPage> {
  List<WaterRecord>? _records;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _error = null);
    try {
      _records = await widget.service.records();
    } on WaterFailure catch (e) {
      _error = e.message;
    }
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final records = _records;
    return SettingsPageScaffold(title: '接水记录', onRefresh: _load, children: [
      if (_error != null || records == null)
        LaundryState(
            loading: _error == null,
            icon: Icons.cloud_off_outlined,
            title: _error ?? '正在读取记录',
            actionLabel: _error == null ? null : '重试',
            onAction: _load)
      else if (records.isEmpty)
        const LaundryState(icon: Icons.receipt_long_outlined, title: '还没有接水记录')
      else
        SettingsSection(children: [
          for (final r in records)
            SettingsTile(
                title: r.place,
                subtitle: '${r.at.month} 月 ${r.at.day} 日 ${clockTime(r.at)}',
                value: washPrice(r.paidFen)),
        ]),
    ]);
  }
}
