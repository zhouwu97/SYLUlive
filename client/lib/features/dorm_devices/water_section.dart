import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../platform/app_platform.dart';
import '../../platform/contracts/external_navigator.dart';
import '../../theme/app_colors.dart';
import '../../theme/app_motion.dart';
import '../../theme/app_theme_tokens.dart';
import '../../utils/app_feedback.dart';
import '../../widgets/app_dialog.dart';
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
import 'life798.dart';
import 'water_service.dart';

const _brand = DormBrand.life798;

Widget _art(double size) => SizedBox.square(
    dimension: size, child: const DeviceArt(device: DormDevice.water));

/// 仅跳转到作者发布页，链接不携带设备编号和账号信息。
class WaterWidgetDownload extends StatefulWidget {
  const WaterWidgetDownload({super.key});

  @override
  State<WaterWidgetDownload> createState() => _WaterWidgetDownloadState();
}

class _WaterWidgetDownloadState extends State<WaterWidgetDownload> {
  static final _release =
      Uri.https('github.com', '/nocookies111/life-798/releases/latest');
  bool _opening = false, _failed = false;

  Future<void> _open() async {
    if (_opening) return;
    setState(() {
      _opening = true;
      _failed = false;
    });
    var opened = false;
    try {
      opened = await ExternalNavigator.current().open(_release);
    } on Exception {
      opened = false;
    }
    if (!mounted) return;
    setState(() {
      _opening = false;
      _failed = !opened;
    });
  }

  Future<void> _copy() async {
    try {
      await Clipboard.setData(ClipboardData(text: _release.toString()));
      if (mounted) AppFeedback.info('已复制下载链接', context: context);
    } on PlatformException {
      if (mounted) AppFeedback.error('复制失败，请长按链接选择复制', context: context);
    }
  }

  @override
  Widget build(BuildContext context) {
    final android = AppPlatforms.current.isAndroid;
    return LaundryHero(
        title: '饮水机接水',
        device: DormDevice.water,
        brand: _brand,
        note: android ? '第三方安卓应用' : 'WaterWidget 仅支持 Android。请按饮水机上的提示接水。',
        children: [
          if (android) ...[
            const SizedBox(height: 16),
            Text(
                '在 GitHub 发布页的 Assets 中选择 .apk 安装包。打开 WaterWidget 登录慧生活798，再扫饮水机屏幕码。',
                style: laundryNote(context, size: 14)),
            const SizedBox(height: 16),
            LaundryButton(
                _opening
                    ? '正在打开…'
                    : _failed
                        ? '重新打开下载页'
                        : '下载 WaterWidget',
                _opening ? null : _open,
                icon: Icons.open_in_new_rounded),
            if (_failed) ...[
              const SizedBox(height: 12),
              Semantics(
                  liveRegion: true,
                  child:
                      Text('未能打开下载页，可复制链接到浏览器。', style: laundryNote(context))),
              SelectableText(_release.toString(),
                  style: laundryNote(context, size: 13)),
              LaundryLink('复制下载链接', _copy)
            ],
          ],
        ]);
  }
}

Future<void> _send(
    BuildContext context, WaterService service, String phone) async {
  if (service is Life798) {
    final bytes = await service.captcha();
    if (!context.mounted) return;
    var text = '';
    final answer = await showAppDialog<String>(
        context: context,
        routeSettings: const RouteSettings(name: 'dorm/water-captcha'),
        builder: (dialog) => AlertDialog(
                title: const Text('图形验证码'),
                content: Column(mainAxisSize: MainAxisSize.min, children: [
                  Image.memory(bytes,
                      errorBuilder: (_, __, ___) =>
                          const Text('图片无法显示，请取消后重试')),
                  TextField(
                      autofocus: true,
                      onChanged: (value) => text = value,
                      decoration: const InputDecoration(hintText: '输入图中字符')),
                ]),
                actions: [
                  TextButton(
                      onPressed: () => Navigator.pop(dialog),
                      child: const Text('取消')),
                  FilledButton(
                      onPressed: () => Navigator.pop(dialog, text.trim()),
                      child: const Text('发送短信'))
                ]));
    if (!context.mounted || answer == null) throw const WaterFailure('未发送短信');
    service.answer = answer;
  }
  await service.sendCode(phone);
}

Future<void> bindWater(BuildContext context, WaterModel water) =>
    laundryPanel<void>(
        context,
        Builder(
            builder: (context) => ConnectAccount(
                brand: _brand.label,
                note: '手机号和验证码直传慧生活798，登录凭证保存在本机。接水时向平台发送设备号，按平台账单扣费。',
                send: (phone) => _send(context, water.service, phone),
                bind: water.bind)),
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
    if (!building.active) {
      return LaundryState(
          icon: Icons.domain_disabled_outlined,
          title: '${building.name}已停用',
          subtitle: '点上方楼号换一栋');
    }
    if (water == null) return const WaterWidgetDownload();
    return ListenableBuilder(
        listenable: water,
        builder: (context, _) =>
            Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              _account(context, water),
              ..._machines(context),
            ]));
  }

  Future<void> _acknowledge(
      BuildContext context, WaterModel water, Life798 service) async {
    final ok = await AppFeedback.confirmDanger(context,
        title: '已在机身确认结束？',
        message: '这只会清除本机待核对记录，不会停止出水或结算。请先确认机身已停止计费。',
        confirmText: '已确认结束');
    if (!ok || !context.mounted || !model.active) return;
    try {
      await service.confirmStopped();
      await water.load();
    } on WaterFailure catch (e) {
      if (context.mounted) AppFeedback.error(e.message, context: context);
    }
  }

  Widget _account(BuildContext context, WaterModel water) {
    final service = water.service;
    if (service is Life798 && service.device != null) {
      final code = service.device!;
      return LaundryHero(
          title: '接水待核对',
          note: '尾号 ${deviceTail(code)} · 请确认机身已停水',
          device: DormDevice.water,
          brand: _brand,
          children: [
            const SizedBox(height: 16),
            LaundryButton(
                '核对接水状态',
                () => takeWater(
                    context,
                    model,
                    (brand: _brand, device: DormDevice.water, code: code),
                    '饮水机 · 尾号 ${deviceTail(code)}')),
            LaundryLink('已在机身结束', () => _acknowledge(context, water, service)),
          ]);
    }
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
          note: water.error ?? '绑定后现场扫码接水，费用以平台账单为准',
          device: DormDevice.water,
          brand: _brand,
          children: [
            const SizedBox(height: 16),
            LaundryButton('绑定账号', () => bindWater(context, water)),
          ]);
    }
    return LaundryHero(
        eyebrow: '余额',
        title: account.balanceFen == null
            ? '暂未提供'
            : washPrice(account.balanceFen!),
        titleSize: 34,
        note: water.error ??
            (service is Life798
                ? '现场扫码，按慧生活798 实际账单扣费'
                : account.todayCount == 0
                    ? '今天还没接过水'
                    : '今天接了 ${account.todayCount} 次，用了 ${washPrice(account.todayFen)}'),
        device: DormDevice.water,
        brand: _brand,
        children: [
          const SizedBox(height: 16),
          LaundryButtons([
            LaundryButton('扫码接水',
                () => scanDorm(context, model, title: '扫码接水', waterOnly: true)),
            if (service is! Life798)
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
            () => registerDevice(context, model, waterOnly: true),
            device: DormDevice.water)
      ];
    }
    return [
      LaundryTitle('本楼饮水机', actions: [
        LaundryLink(
            '登记饮水机', () => registerDevice(context, model, waterOnly: true))
      ]),
      SettingsSection(children: [
        for (final w in machines)
          SettingsTile(
              customIcon: _art(36),
              title: deviceSpot(w),
              subtitle: '尾号 ${deviceTail(w.code)}',
              onTap: () => openWasher(context, model, w.code, place: w),
              trailing: w.pending
                  ? const Text('审核中')
                  : model.water == null
                      ? const Text('查看')
                      : _TakeTag()),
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
  if (water == null) return;
  final service = water.service;
  if (!water.ready) await water.load();
  if (!context.mounted || !model.active) return;
  final resume = service is Life798 && service.device != null;
  if (resume && service.device != machine.code) {
    AppFeedback.error('请先核对上次接水结果', context: context);
    return;
  }
  if (!water.ready && !resume) {
    AppFeedback.error(water.error ?? '正在读取账号', context: context);
    return;
  }
  if (!resume && water.account == null) {
    await bindWater(context, water);
    if (water.account == null || !context.mounted || !model.active) return;
  }
  while (true) {
    if (!resume) {
      final started = await laundryPanel<bool>(
          context, _ReadyPanel(water, machine, place),
          name: 'water-ready', lock: true);
      if (started != true || !context.mounted || !model.active) return;
    }
    final receipt = await Navigator.push<WaterReceipt>(
        context,
        MaterialPageRoute(
            settings: const RouteSettings(name: 'dorm/water'),
            builder: (_) => _RunningPage(water.service, machine.code, place)));
    if (!model.active) return;
    unawaited(water.load());
    if (receipt == null || !context.mounted) return;
    final again = await laundryPanel<bool>(
        context, _DonePanel(receipt, place, service is! Life798),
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
      final service = widget.water.service;
      if (service is Life798) {
        await service.start(widget.machine.code,
            present: () =>
                mounted &&
                ModalRoute.of(context)?.isCurrent == true &&
                WidgetsBinding.instance.lifecycleState ==
                    AppLifecycleState.resumed);
      } else {
        await service.start(widget.machine.code);
      }
      if (mounted) Navigator.pop(context, true);
    } on WaterSessionExpired catch (e) {
      unawaited(widget.water.load());
      if (mounted) {
        Navigator.pop(context);
        AppFeedback.error(e.message, context: context);
      }
    } on WaterUnconfirmed {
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
              Text(
                  widget.water.service is Life798
                      ? '请核对机身费率，开始后按平台规则计费。热水出水时请勿离开。'
                      : '水很烫，接的时候别离开',
                  textAlign: TextAlign.center,
                  style: laundryNote(context)),
              const SizedBox(height: 22),
              LaundryButton(_busy ? '正在启动…' : '开始接水', _busy ? null : _start),
              LaundryLink('取消', _busy ? null : () => Navigator.pop(context)),
              const SizedBox(height: 12),
              Semantics(
                  liveRegion: _error != null,
                  child: Text(
                      _error ??
                          (balance == null
                              ? '费用以平台账单为准'
                              : '余额 ${washPrice(balance)}，费用以平台账单为准'),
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
  bool get _waiting =>
      widget.service is Life798 && (widget.service as Life798).stopping;
  String? _checkError;

  @override
  void initState() {
    super.initState();
    if (widget.service case Life798(uncertain: true, stopping: false)) {
      _error = '启动结果未知，请检查机身，勿重复启动';
    }
    _tick = Timer.periodic(const Duration(seconds: 1), (timer) {
      setState(() {});
      if (timer.tick % 3 == 0 &&
          WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed) {
        _check();
      }
    });
  }

  @override
  void dispose() {
    _tick.cancel();
    super.dispose();
  }

  bool _leaving = false;
  WaterReceipt? _pending;
  void _finish(WaterReceipt receipt) {
    if (_leaving) {
      _pending = receipt;
      return;
    }
    if (!mounted || _done) return;
    _done = true;
    Navigator.pop(context, receipt);
  }

  // 机器上手动停的也要收尾；查询失败不打断接水。
  Future<void> _check() async {
    if (_checking || _stopping || _leaving || _done) return;
    _checking = true;
    try {
      final receipt = await widget.service.progress(widget.code);
      if (receipt != null) _finish(receipt);
      _checkError = null;
    } on WaterFailure catch (e) {
      _checkError = e.message;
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
      final receipt = await widget.service.stop(widget.code);
      if (receipt != null) return _finish(receipt);
      if (mounted) setState(() => _stopping = false);
    } on WaterFailure catch (e) {
      if (!mounted || _done) return;
      setState(() {
        _stopping = false;
        _error = e.message;
      });
    }
  }

  Future<void> _leave() async {
    if (_leaving || _stopping) return;
    _leaving = true;
    final ok = await AppFeedback.confirmDanger(context,
        title: widget.service is Life798 ? '确认机身已经停水了吗？' : '水还没停，要离开吗？',
        message: '离开后不会自动停水，请先按机器上的按钮停止。',
        confirmText: '离开');
    _leaving = false;
    if (!mounted || _done) return;
    if (_pending case final receipt?) return _finish(receipt);
    if (ok) {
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
                      onPressed: _stopping || _waiting ? null : _stop,
                      icon: const Icon(Icons.stop_rounded, size: 26),
                      label: Text(_stopping
                          ? '正在停止…'
                          : _waiting
                              ? '等待平台结算'
                              : '停止接水'))),
              const SizedBox(height: 8),
              Semantics(
                  liveRegion: _error != null,
                  child: Text(_error ?? _checkError ?? '停不下来时，直接按机器上的按钮',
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
                if (widget.service is Life798)
                  Text('尾号 ${deviceTail(widget.code)}',
                      style: laundryHeading(context, size: 24))
                else
                  Text(
                      '${seconds ~/ 60}:${(seconds % 60).toString().padLeft(2, '0')}',
                      style: laundryHeading(context, size: 46).copyWith(
                          height: 1.2,
                          fontFeatures: const [FontFeature.tabularFigures()])),
                Text(
                    widget.service is Life798
                        ? (_waiting ? '核对账单中' : '请核对机身状态')
                        : '正在接水',
                    style: laundryNote(context, size: 15)),
              ]))),
              const SizedBox(height: 36),
              Text(widget.service is Life798 ? '请确认机身已停水，再离开现场' : '快满了就点停止',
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
  const _DonePanel(this.receipt, this.place, this.again);
  final bool again;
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
                if (receipt.balanceFen case final balance?)
                  '余额 ${washPrice(balance)}'
              ].join(' · '),
              style: laundryNote(context)),
        ]),
        LaundryButton('好', () => Navigator.pop(context)),
        if (again) LaundryLink('再接一杯', () => Navigator.pop(context, true)),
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
              value: widget.water.account?.balanceFen == null
                  ? '暂未提供'
                  : washPrice(widget.water.account!.balanceFen!)),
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
