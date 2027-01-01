import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../theme/app_colors.dart';
import '../../theme/app_theme_tokens.dart';
import '../../utils/app_feedback.dart';
import '../../widgets/app_dialog.dart';
import 'device_art.dart';
import 'laundry_controller.dart';
import 'laundry_forms.dart';
import 'laundry_orders.dart';
import 'laundry_programs.dart';
import 'laundry_widgets.dart';
import 'ujing_api.dart';
import 'package:shenliyuan/theme/app_icons.dart';

typedef WashSelection = ({
  WashTarget target,
  String name,
  int baseFen,
  int total,
  Map<String, WashOption> extras,
});

/// 核对、付款、启动都在这一个面板里。[action] 让主页按钮直达确认步骤。
Future<bool> showCheckout(BuildContext context, LaundryController model,
    {WashSelection? selection, String? orderId, WasherAction? action}) async {
  final submitted = await laundryPanel<bool>(
      context, _Checkout(model, selection, orderId, action),
      lock: true, name: 'checkout');
  if (submitted == true && model.active && model.connected) {
    model.refresh();
  }
  return submitted == true;
}

class _Checkout extends StatefulWidget {
  const _Checkout(this.model, this.selection, this.orderId, this.action);
  final LaundryController model;
  final WashSelection? selection;
  final String? orderId;
  final WasherAction? action;

  @override
  State<_Checkout> createState() => _CheckoutState();
}

class _CheckoutState extends State<_Checkout> {
  static const _channel = MethodChannel('shenliyuan/laundry_pay');
  LaundryController get model => widget.model;
  late String? _id = widget.orderId;
  WashOrder? _order;
  String? _error, _busy;
  bool _submitted = false;
  WasherAction? _confirmation;
  StreamSubscription<int>? _countdown;
  int? _remaining;

  @override
  void dispose() {
    model.removeListener(_follow);
    _countdown?.cancel();
    super.dispose();
  }

  void _syncCountdown() {
    _remaining = _order?.cancelSecondsLeft;
    _countdown = _order?.cancellationCountdown.listen((seconds) {
      if (!mounted) return;
      setState(() {
        _remaining = seconds;
        if (seconds == 0) _confirmation = null;
      });
    });
  }

  @override
  void initState() {
    super.initState();
    model.addListener(_follow);
    if (_id != null) _open();
  }

  Future<void> _open() async {
    await _run('正在核对订单', _check);
    final action = widget.action;
    if (action == null ||
        !mounted ||
        !_actionable ||
        !action.allowed(_order!)) {
      return;
    }
    if (action == WasherAction.cancel) return _cancel();
    setState(() => _confirmation = action);
  }

  // 主页查到的状态变了就重查一次，启动后不用一直点刷新。
  void _follow() {
    final order = _order;
    final live = model.orders.where((o) => o.orderId == _id).firstOrNull;
    if (_busy == null &&
        order != null &&
        live != null &&
        order.status < 40 &&
        live.status != order.status) {
      _run('正在更新状态', _check);
    }
  }

  bool get _actionable {
    final order = _order;
    return _busy == null &&
        _error == null &&
        order != null &&
        model.verifyingOrder != _id &&
        _matches(order) &&
        !model.isAwaitingWasherStatus(order.id) &&
        _remaining != 0;
  }

  Future<void> _cancel() async {
    final order = _order!;
    final paid = order.status != 10;
    final ok = await showAppDialog<bool>(
        context: context,
        routeSettings: const RouteSettings(name: 'dorm/cancel'),
        builder: (context) => AppAlertDialog(
                title: const Text('取消这笔订单？'),
                content: Text(paid
                    ? '${order.number} 号机会放给别人用。\n${washPrice(order.amount!)} 由 U净 退回，\n到账时间以 U净 为准。'
                    : '还没付款，取消后这台会放给别人用。'),
                actions: [
                  TextButton(
                      onPressed: () => Navigator.pop(context),
                      child: const Text('先不取消')),
                  FilledButton(
                      style: FilledButton.styleFrom(
                          backgroundColor: AppColors.dangerFill),
                      onPressed: () => Navigator.pop(context, true),
                      child: const Text('取消订单')),
                ]));
    if (ok == true && mounted && _actionable) {
      await _run('正在取消订单', () => _perform(WasherAction.cancel));
    }
  }

  Future<void> _run(String label, Future<void> Function() action) async {
    if (_busy != null) return;
    setState(() {
      _busy = label;
      _error = null;
      _confirmation = null;
      _countdown?.cancel();
      _remaining = null;
    });
    try {
      await action();
    } on UjingFailure catch (e) {
      _error = _submitted && _id == null
          ? '下单结果未确认。请先在 U净 查看我的订单，勿重复下单。'
          : e.message;
    } finally {
      if (mounted) {
        _syncCountdown();
        setState(() => _busy = null);
      }
    }
  }

  Future<void> _check() async {
    final id = _id!;
    _order = null;
    _order = await model.orderDetail(id);
  }

  Future<void> _create() async {
    final choice = widget.selection!;
    _submitted = true;
    _id = await model.read(
        (token) => model.api.createOrder(token, choice.target, choice.extras));
    if (mounted) await _check();
  }

  bool _matches(WashOrder order) {
    final choice = widget.selection;
    return order.number.isNotEmpty &&
        (order.amount ?? 0) > 0 &&
        (choice == null ||
            ((order.deviceId == null ||
                    order.deviceId == choice.target.deviceId) &&
                (order.storeId == null ||
                    order.storeId == choice.target.storeId) &&
                order.number == choice.target.number &&
                order.amount == choice.total));
  }

  Future<void> _pay() async {
    final before = _order!;
    await _check();
    final current = _order!;
    if (!mounted || current.status != 10) return;
    if (current.amount != before.amount ||
        current.number != before.number ||
        !_matches(current)) {
      throw const UjingFailure('机号或金额已变化，请重新核对订单');
    }
    final info =
        await model.read((token) => model.api.alipayOrder(token, current.id));
    if (!mounted) return;
    // SDK 回执不能确认扣款成功，仅明确退出收银台时允许重新发起。
    model.verifyingOrder = current.id;
    try {
      final status = await _channel.invokeMethod<String>('pay', info);
      if (status == '6001' && model.verifyingOrder == current.id) {
        model.verifyingOrder = null;
      }
    } on PlatformException {
      _error = '收银台返回异常，请核对 U净 订单';
    } on MissingPluginException {
      _error = '此版本未安装支付宝支付组件，请在 U净 完成付款';
    }
    if (mounted && model.active) await _check();
  }

  Future<void> _perform(WasherAction action) async {
    final before = _order!;
    _order = null;
    _order = await model.performWasherAction(before, action,
        isCurrent: () => mounted);
  }

  @override
  Widget build(BuildContext context) {
    final choice = widget.selection;
    final order = _order;
    final confirmation = _confirmation;
    final review = !_submitted && _id == null;
    final status = order?.status;
    final checking =
        status == 17 || status == 10 && model.verifyingOrder == _id;
    final matches = order == null || _matches(order);
    final waiting = order != null && model.isAwaitingWasherStatus(order.id);
    final paid = status == 20 || status == 35;
    final canPay = status == 10 && _actionable;
    final canOperate = paid && _actionable;
    final machine =
        [choice?.target.number ?? order?.number ?? '', '号机'].join(' ').trim();
    final title = switch (confirmation) {
      WasherAction.start => '启动 $machine？',
      WasherAction.selfClean => '先洗一遍内筒？',
      _ when review => '核对订单',
      _ when _error != null => order == null ? '没查到订单' : '没有完成',
      _ when checking => '正在核对付款',
      _ when waiting => '等机器回应',
      _ when status == 10 => '等待付款',
      _ when paid => '可以启动了',
      _ => order?.phase ?? '我的洗衣订单',
    };
    final hint = switch (confirmation) {
      WasherAction.start => '放好衣物、关紧门，确认机身上是 $machine',
      WasherAction.selfClean => '先把衣物全部取出来，空筒关紧门再开始',
      _ when review => '先看清机号和门牌，衣服放进这一台',
      _ when checking => '先别重复付款，刷新看看最新结果',
      _ when waiting => '一般几秒内开始，请不要重复点',
      _ when canPay => '付款时在支付宝核对收款方和金额，付完自动回到这里',
      _ when canOperate && status == 35 => '内筒洗好了，放好衣物、关紧门再启动',
      _ when canOperate => '放好衣物、关紧门，再点启动',
      _ => null,
    };
    void close() => Navigator.pop(context, !review);
    return PopScope(
        canPop: _busy == null && review,
        onPopInvokedWithResult: (popped, _) {
          if (!popped && _busy == null && !review) close();
        },
        child: LaundryPanelBody(
            title,
            null,
            [
              if (_step(status) case final step?) ...[
                _Steps(step),
                const SizedBox(height: 14),
              ],
              ..._machine(choice, order, matches, paid, waiting),
              if (confirmation == null) ..._receipt(choice, order, matches),
              if (_busy != null) ...[
                const LinearProgressIndicator(),
                const SizedBox(height: 10),
                Text(_busy!,
                    textAlign: TextAlign.center, style: laundryNote(context)),
              ] else if (_error != null ||
                  !matches && (status == 10 || paid)) ...[
                _Warning(_error ?? '订单机号或金额缺失或与选择不符，请在 U净 核对。'),
              ],
            ],
            action: IconButton(
                tooltip: '关闭订单页',
                style: IconButton.styleFrom(
                    backgroundColor: AppThemeTokens.of(context).surfaceMuted,
                    minimumSize: const Size.square(36)),
                onPressed: _busy == null ? close : null,
                icon: Icon(AppIcons.close,
                    size: 20, color: AppThemeTokens.of(context).textSecondary)),
            footer: _busy != null
                ? null
                : Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                        if (hint != null && _error == null && matches)
                          Padding(
                              padding: const EdgeInsets.fromLTRB(8, 0, 8, 12),
                              child: Text(hint,
                                  textAlign: TextAlign.center,
                                  style: laundryNote(context, size: 13.5))),
                        ..._actions(review, canPay, canOperate),
                      ])));
  }

  int? _step(int? status) => switch (status) {
        null => _submitted || _id != null ? null : 0,
        10 || 17 => 1,
        20 || 21 || 22 || 24 || 30 || 35 => 2,
        _ => null,
      };

  List<Widget> _actions(bool review, bool canPay, bool canOperate) {
    final confirmation = _confirmation;
    if (review) {
      return [LaundryButton('确认下单', () => _run('正在提交订单', _create))];
    }
    // 返回和确认上下对调，避免连点启动入口时直接开机。
    if (confirmation != null) {
      return [
        LaundryButton('返回订单', () => setState(() => _confirmation = null),
            soft: true),
        const SizedBox(height: 10),
        LaundryButton(
            '确认${confirmation.label}',
            () =>
                _run('正在${confirmation.label}', () => _perform(confirmation))),
      ];
    }
    final order = _order;
    if (canPay) {
      return [
        LaundryButton(
            '支付宝付款 ${washPrice(order!.amount!)}', () => _run('正在核对付款结果', _pay)),
        if (order.canCancel) LaundryLink('取消订单', _cancel, muted: true),
      ];
    }
    final help =
        LaundryLink('机器没反应？联系客服', () => openUjing(context, link: ujingSupport));
    if (canOperate && order!.canStart) {
      return [
        LaundryButton(
            '启动洗衣', () => setState(() => _confirmation = WasherAction.start)),
        if (order.canClean || order.canCancel) ...[
          const SizedBox(height: 10),
          LaundryButtons([
            if (order.canClean)
              LaundryButton('先筒自洁',
                  () => setState(() => _confirmation = WasherAction.selfClean),
                  soft: true),
            if (order.canCancel) LaundryButton('取消订单', _cancel, soft: true),
          ]),
        ],
        help,
      ];
    }
    return [
      if (_id != null)
        LaundryButton('刷新状态', () => _run('正在查询订单', _check), soft: true),
      if (order == null || _error != null || !_matches(order))
        LaundryLink('去 U净 查看', () => openUjing(context))
      else
        help,
    ];
  }

  List<Widget> _machine(WashSelection? choice, WashOrder? order, bool matches,
      bool paid, bool waiting) {
    final number =
        matches ? choice?.target.number ?? order?.number : order?.number;
    final store = matches ? choice?.target.store ?? order?.store : order?.store;
    if (number?.isNotEmpty != true && store?.isNotEmpty != true) {
      return const [];
    }
    final name = number?.isNotEmpty == true ? '$number 号机' : store!;
    if (!paid || waiting) {
      return [MachineCard(name, number?.isNotEmpty == true ? store ?? '' : '')];
    }
    final t = AppThemeTokens.of(context);
    final seconds = _remaining;
    return [
      Container(
          margin: const EdgeInsets.only(bottom: 14),
          padding: const EdgeInsets.fromLTRB(18, 14, 14, 14),
          decoration: BoxDecoration(
              color: Color.alphaBlend(laundryGreen(t), t.card),
              borderRadius: BorderRadius.circular(20)),
          child: Row(children: [
            Expanded(
                child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                  Text(name,
                      style: laundryHeading(context, size: 26)
                          .copyWith(color: AppColors.successText(t.isDark))),
                  if (store?.isNotEmpty == true && store != name)
                    Text(store!,
                        style: TextStyle(
                            fontSize: 15, height: 1.4, color: t.textPrimary)),
                  if (seconds != null) ...[
                    const SizedBox(height: 10),
                    LaundryDeadline(seconds == 0
                        ? '启动时限已到，刷新看看是否已取消'
                        : '${laundryClock(seconds)} 后自动取消'),
                  ]
                ])),
            const SizedBox(width: 10),
            SizedBox.square(
                dimension: compactLaundry(context) ? 56 : 78,
                child: const DeviceArt()),
          ])),
    ];
  }

  List<Widget> _receipt(WashSelection? choice, WashOrder? order, bool matches) {
    final t = AppThemeTokens.of(context);
    final price =
        choice != null && order == null ? choice.total : order?.amount;
    if (price == null) return const [];
    Widget line(String name, String value, {bool total = false}) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 5),
        child: Row(children: [
          Expanded(
              child: Text(name,
                  style: total
                      ? laundryHeading(context, size: 17)
                      : laundryNote(context, size: 15))),
          const SizedBox(width: 10),
          Text(value,
              style: total
                  ? laundryHeading(context, size: 26)
                  : TextStyle(
                      color: t.textPrimary,
                      fontSize: 15.5,
                      fontWeight: FontWeight.w500)),
        ]));
    final program = order?.program ?? '';
    return [
      LaundryCard([
        if (choice != null && matches) ...[
          line('${choice.name} · 常温', washPrice(choice.baseFen)),
          for (final item in choice.extras.entries)
            line('${item.key} ${item.value.name}',
                washPrice(item.value.priceFen)),
        ] else if (program.isNotEmpty)
          line('程序', program),
        line(
            order == null
                ? '合计'
                : order.status == 10
                    ? '应付'
                    : '订单金额',
            washPrice(price),
            total: true),
        if (order != null)
          Row(children: [
            Expanded(
                child: Text('订单号 ${order.serial}',
                    style: laundryNote(context, size: 13))),
            IconButton(
                tooltip: '复制订单号',
                visualDensity: VisualDensity.compact,
                onPressed: () {
                  Clipboard.setData(ClipboardData(text: order.serial));
                  AppFeedback.success('订单号已复制', context: context);
                },
                icon:
                    Icon(AppIcons.copy, size: 17, color: t.textSecondary)),
          ]),
      ], padding: const EdgeInsets.fromLTRB(18, 12, 18, 10)),
    ];
  }
}

/// 下单、付款、启动三步。
class _Steps extends StatelessWidget {
  const _Steps(this.current);
  final int current;

  @override
  Widget build(BuildContext context) {
    final t = AppThemeTokens.of(context);
    const names = ['下单', '付款', '启动'];
    Widget line(bool on) => Expanded(
        child: Container(
            height: 2,
            margin: const EdgeInsets.symmetric(vertical: 11),
            color: on ? t.primaryFill : t.divider));
    return Semantics(
        label: '第 ${current + 1} 步，${names[current]}',
        excludeSemantics: true,
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          const SizedBox(width: 12),
          for (int i = 0; i < 3; i++) ...[
            if (i > 0) line(i <= current),
            SizedBox(
                width: 56,
                child: Column(children: [
                  CircleAvatar(
                      radius: 12,
                      backgroundColor:
                          i <= current ? t.primaryFill : t.surfaceMuted,
                      child: i < current
                          ? Icon(AppIcons.check,
                              size: 15, color: t.onPrimaryFill)
                          : Text('${i + 1}',
                              textScaler: TextScaler.noScaling,
                              style: TextStyle(
                                  fontSize: 13,
                                  fontWeight: FontWeight.w700,
                                  color: i == current
                                      ? t.onPrimaryFill
                                      : t.textSecondary))),
                  const SizedBox(height: 5),
                  Text(names[i],
                      style: TextStyle(
                          fontSize: 13,
                          height: 1.3,
                          fontWeight:
                              i == current ? FontWeight.w600 : FontWeight.w400,
                          color:
                              i == current ? t.textPrimary : t.textSecondary))
                ])),
          ],
          const SizedBox(width: 12),
        ]));
  }
}

class _Warning extends StatelessWidget {
  const _Warning(this.text);
  final String text;

  @override
  Widget build(BuildContext context) {
    final t = AppThemeTokens.of(context);
    final color = AppColors.warningText(t.isDark);
    return Container(
        margin: const EdgeInsets.only(bottom: 14),
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
            color: t.isDark
                ? AppColors.warningSurfaceDark
                : AppColors.warningSurfaceLight,
            borderRadius: BorderRadius.circular(18)),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Icon(AppIcons.warn, size: 21, color: color),
          const SizedBox(width: 10),
          Expanded(
              child: Semantics(
                  liveRegion: true,
                  child: Text(text,
                      style: TextStyle(
                          fontSize: 15, height: 1.45, color: t.textPrimary)))),
        ]));
  }
}
