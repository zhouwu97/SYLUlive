import 'dart:math' show max;

import 'package:flutter/material.dart';

import '../../theme/app_theme_tokens.dart';
import 'laundry_controller.dart';
import 'laundry_forms.dart';
import 'laundry_widgets.dart';
import 'penguin_api.dart';
import 'penguin_session.dart';
import 'package:shenliyuan/theme/app_icons.dart';

Future<void> showDryerCheckout(
        BuildContext context, PenguinApi api, String nqt) =>
    laundryPanel<void>(context, _DryerCheckout(api, nqt),
        lock: true, name: 'dryer-checkout');

Future<void> showPenguinLogin(BuildContext context, PenguinSession session) =>
    laundryPanel<void>(context, PenguinLogin(session), name: 'penguin-login');

class PenguinLogin extends StatelessWidget {
  const PenguinLogin(this.session, {super.key, this.onMiniProgram});
  final PenguinSession session;
  final VoidCallback? onMiniProgram;

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    return ConnectAccount(
      brand: '胖乖生活',
      note: '仅支持已绑定微信或支付宝的胖乖生活账号。请填写该账号的手机号。'
          '${onMiniProgram == null ? '' : '登录后继续选机位，无需重新扫码。'}'
          '手机号和验证码只发给胖乖生活，登录凭据仅保存在本机安全存储。',
      loginAgreements: (
        terms:
            Uri.https('h5.qiekj.com', '/user/UserAgreement/newUserAgreement'),
        privacy: Uri.https(
            'h5.qiekj.com', '/user/UserAgreement/userPrivacy/legalPrivacy'),
      ),
      send: (phone) => session.sendCode(phone, dark: dark),
      bind: (phone, code) => session.signIn(phone, code, dark: dark),
      active: () => session.active,
      help: onMiniProgram == null ? null : ('改用支付宝小程序', onMiniProgram!),
    );
  }
}

class _DryerCheckout extends StatefulWidget {
  const _DryerCheckout(this.api, this.nqt);
  final PenguinApi api;
  final String nqt;
  @override
  State<_DryerCheckout> createState() => _DryerCheckoutState();
}

class _DryerCheckoutState extends State<_DryerCheckout> {
  PenguinApi get api => widget.api;
  DryerDevice? _device;
  DryerSide? _side;
  DryerTier? _tier;
  int? _fen;
  String? _busy, _error;
  late DryerOrder? _order = api.pending;
  late final bool _resuming;
  DryerState? _state;
  bool _submitting = false;

  bool get _active =>
      mounted && api.isCurrent() && ModalRoute.of(context)?.isCurrent == true;

  @override
  void initState() {
    super.initState();
    _resuming = _order != null;
    if (_order == null) {
      _load();
    } else {
      _refresh();
    }
  }

  Future<void> _run(String label, Future<void> Function() task,
      {bool submitting = false}) async {
    if (_busy != null || !api.isCurrent()) return;
    setState(() {
      _busy = label;
      _error = null;
      _submitting = submitting;
    });
    try {
      await task();
    } on PenguinFailure catch (e) {
      _error = e.message;
    } on Exception {
      _error = '暂时无法连接胖乖生活，请检查网络';
    } finally {
      if (mounted) {
        setState(() {
          _busy = null;
          _submitting = false;
          _order ??= api.pending;
        });
      }
    }
  }

  void _load() => _run('正在读取设备', () async {
        _device = await api.scan(widget.nqt);
      });

  void _select(DryerSide side) {
    setState(() {
      _side = side;
      _tier = null;
      _fen = null;
      _error = null;
    });
  }

  DryerChoice get _choice => (device: _device!, side: _side!, tier: _tier!);

  void _quote(DryerTier tier) => _run('正在核对费用', () async {
        _tier = tier;
        _fen = null;
        _fen = await api.quote(_choice);
      });

  void _refresh() => _run('正在核对订单', () async {
        _state = null;
        _state = await api.check(_order!);
      });

  void _confirm() => _run('正在复核机位和费用', () async {
        final choice = _choice;
        final latest = await api.scan(widget.nqt);
        if (!_active) return;
        final side =
            latest.sides.where((s) => s.id == choice.side.id).firstOrNull;
        if (latest.id != choice.device.id ||
            latest.org != choice.device.org ||
            latest.name != choice.device.name ||
            side?.name != choice.side.name ||
            !side!.tiers.contains(choice.tier)) {
          _device = latest;
          _side = null;
          _tier = null;
          _fen = null;
          throw const PenguinFailure('机位或时长已变动，请重新选择');
        }
        final price = await api.quote(choice);
        if (!_active) return;
        if (price != _fen) {
          _fen = price;
          throw const PenguinFailure('实付金额已变化，请确认新价格');
        }
        setState(() => _busy = '正在创建订单');
        _order = await api.create(choice, price);
        if (_active) await _pay();
      }, submitting: true);

  Future<void> _pay() async {
    setState(() {
      _state = null;
      _busy = api.demo ? '正在模拟付款' : '正在核对付款结果';
    });
    _state = await api.pay(_order!, () => _active);
  }

  String get _heading => switch (_state) {
        DryerState.running => '使用中',
        DryerState.done => '已完成',
        DryerState.closed => '订单已关闭',
        DryerState.verifying => '正在确认付款',
        DryerState.unpaid => '等待付款',
        null => _order != null ? '核对吹风订单' : '选择吹风机',
      };

  List<Widget> _choices(BuildContext context, DryerDevice device) {
    final compact = compactLaundry(context);
    // 两行选项随字号增高，窄屏单列时给底部金额留出空间。
    final twoLines = MediaQuery.textScalerOf(context).scale(15) * 2.4 + 4;
    final side = _side;
    final none = device.sides.every((s) => s.tiers.isEmpty);
    return [
      if (device.sides.isNotEmpty)
        LaundryChoices(
            columns: compact ? 1 : 2,
            height: max(58, twoLines),
            items: [
              for (final s in device.sides)
                LaundryChoice(
                    s.tiers.isEmpty ? '${s.name} · 暂不可用' : s.name,
                    side == s,
                    _busy != null || s.tiers.isEmpty ? null : () => _select(s))
            ]),
      if (none) ...[
        const SizedBox(height: 16),
        Text('暂无可用机位，请稍后再试', style: laundryNote(context)),
      ] else if (side != null) ...[
        const SizedBox(height: 18),
        Text('选择时长', style: laundryHeading(context, size: 17)),
        const SizedBox(height: 10),
        LaundryChoices(
            columns: compact || side.tiers.length == 1 ? 1 : 2,
            height: max(60, twoLines),
            items: [
              for (final tier in side.tiers)
                LaundryChoice('${tier.minutes} 分钟 · ${washPrice(tier.fen)}',
                    _tier == tier, _busy != null ? null : () => _quote(tier))
            ]),
      ],
    ];
  }

  @override
  Widget build(BuildContext context) {
    if (!api.isCurrent() && _busy == null && _error == null) {
      return LaundryPanelBody('账号已切换', '请关闭后重新扫码', const [],
          footer: LaundryButton('关闭', () => Navigator.pop(context)));
    }
    final order = _order;
    final device = order?.choice.device ?? _device;
    final price = order?.fen ?? _fen;
    final demo = api.demo;
    final unknown = order != null && order.id == null;
    final status = switch (_state) {
      DryerState.verifying => '付款结果尚未确认，请先刷新订单，避免重复付款。',
      DryerState.running => demo ? '模拟付款已确认，未扣款，未启动真实设备。' : '付款已确认，请按面板提示使用。',
      DryerState.unpaid => '未完成付款，可继续支付这笔订单。',
      _ => null,
    };
    return PopScope(
        canPop: !_submitting,
        child: LaundryPanelBody(
          _heading,
          device == null ? null : '${device.shop} · ${device.name}',
          [
            if (demo) ...[
              Text('本地演示 · 不扣款，不启动设备', style: laundryNote(context)),
              const SizedBox(height: 14)
            ],
            if (_resuming) ...[
              Text('上次的订单还需核对，请确认设备和机位。', style: laundryNote(context)),
              const SizedBox(height: 10),
            ],
            if (device != null && order == null) ..._choices(context, device),
            if (price != null) ...[
              const SizedBox(height: 16),
              LaundryCard([
                Text(
                    '${order?.choice.side.name ?? _side!.name} · ${order?.choice.tier.minutes ?? _tier!.minutes} 分钟',
                    style: laundryNote(context)),
                const SizedBox(height: 4),
                Text('订单金额  ${washPrice(price)}',
                    style: laundryHeading(context, size: 20)),
              ]),
            ],
            if (_busy != null) ...[
              const SizedBox(height: 12),
              const LinearProgressIndicator(),
              const SizedBox(height: 8),
              Semantics(
                  liveRegion: true,
                  child: Text(_busy!, style: laundryNote(context))),
            ] else if (unknown || _error != null || status != null) ...[
              const SizedBox(height: 12),
              Semantics(
                  liveRegion: true,
                  child: Text(
                      unknown ? '下单结果未知，请在胖乖生活核对，切勿重复下单。' : _error ?? status!,
                      style: unknown || _error != null
                          ? laundryNote(context)
                              .copyWith(color: AppThemeTokens.of(context).error)
                          : laundryNote(context))),
            ],
            const SizedBox(height: 16),
          ],
          action: IconButton(
              tooltip: '关闭吹风订单',
              onPressed: _submitting ? null : () => Navigator.pop(context),
              icon: const Icon(AppIcons.close)),
          footer: api.isCurrent()
              ? _footer(context)
              : LaundryButton('关闭', () => Navigator.pop(context)),
        ));
  }

  Widget? _footer(BuildContext context) {
    if (_busy != null) return null;
    final order = _order;
    if (order != null) {
      if (order.id == null) return null;
      return switch (_state) {
        DryerState.unpaid => LaundryButton(api.demo ? '继续模拟付款' : '继续支付宝付款',
            () => _run('正在核对订单', _pay, submitting: true)),
        null || DryerState.verifying => LaundryButton('刷新订单', _refresh),
        _ => LaundryButton('完成', () => Navigator.pop(context)),
      };
    }
    if (_device == null || _device!.sides.every((s) => s.tiers.isEmpty)) {
      return LaundryButton('重新读取设备', _load);
    }
    if (_tier == null) {
      return LaundryButton(_side == null ? '请先选择机位' : '请选择时长', null);
    }
    if (_fen == null) {
      return LaundryButton('重新核对费用', () => _quote(_tier!));
    }
    final total = washPrice(_fen!);
    return LaundryButton(
        api.demo ? '模拟下单并付款 $total' : '确认下单并用支付宝付 $total', _confirm);
  }
}
