import 'package:flutter/material.dart';

import '../../theme/app_colors.dart';
import '../../theme/app_theme_tokens.dart';
import '../../utils/app_feedback.dart';
import '../../widgets/settings/settings_section.dart';
import '../../widgets/settings/settings_switch.dart';
import '../../widgets/settings/settings_tile.dart';
import 'laundry_checkout.dart';
import 'laundry_controller.dart';
import 'laundry_forms.dart';
import 'laundry_repository.dart';
import 'laundry_widgets.dart';
import 'ujing_api.dart';

/// 每秒重绘一次，到点停在 0。
class LaundryClock extends StatelessWidget {
  const LaundryClock(this.end, this.builder, {super.key});
  final DateTime end;
  final Widget Function(BuildContext, Duration left) builder;

  @override
  Widget build(BuildContext context) => StreamBuilder<int>(
      stream: Stream.periodic(const Duration(seconds: 1), (i) => i)
          .takeWhile((_) => end.isAfter(DateTime.now())),
      builder: (context, _) {
        final left = end.difference(DateTime.now());
        return builder(context, left.isNegative ? Duration.zero : left);
      });
}

String laundryClock(int seconds) =>
    '${seconds ~/ 60}:${(seconds % 60).toString().padLeft(2, '0')}';

/// 倒计时提示，小时钟图标加一句话。
class LaundryDeadline extends StatelessWidget {
  const LaundryDeadline(this.text, {super.key, this.center = false});
  final String text;
  final bool center;

  @override
  Widget build(BuildContext context) {
    final color = AppColors.warningText(AppThemeTokens.of(context).isDark);
    return Row(
        mainAxisAlignment:
            center ? MainAxisAlignment.center : MainAxisAlignment.start,
        children: [
          Icon(Icons.schedule_rounded, size: 17, color: color),
          const SizedBox(width: 6),
          Flexible(
              child: Text(text,
                  style: TextStyle(
                      fontSize: 14.5,
                      height: 1.4,
                      fontWeight: FontWeight.w600,
                      color: color)))
        ]);
  }
}

String _name(WashProgress order) => [
      if (order.number.isNotEmpty) '${order.number} 号机',
      if (order.program.isNotEmpty) order.program
    ].join(' · ');

/// 主页上的本人订单。第一单占大卡，其余各占一行。
class LaundryOrders extends StatelessWidget {
  const LaundryOrders(this.model, {super.key});
  final LaundryController model;

  @override
  Widget build(BuildContext context) {
    // 等付款和等启动有时限，排在正在洗的前面。
    bool urgent(WashProgress o) => const {10, 20, 35}.contains(o.status);
    final orders = [
      ...model.orders.where(urgent),
      ...model.orders.where((o) => !urgent(o))
    ];
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      _OrderCard(model, orders.first),
      if (orders.length > 1)
        SettingsSection(
            children: [for (final o in orders.skip(1)) _row(context, o)]),
    ]);
  }

  Widget _row(BuildContext context, WashProgress order) {
    final id = order.orderId;
    final finish = order.finish;
    final title = _name(order).isEmpty ? order.phase : _name(order);
    if (finish == null) {
      return SettingsTile(
          title: title,
          subtitle: title == order.phase ? order.store : order.phase,
          value: id != null && model.api.checkoutEnabled ? '查看' : null,
          onTap: id != null && model.api.checkoutEnabled
              ? () => showCheckout(context, model, orderId: id)
              : null);
    }
    return LaundryClock(finish, (context, left) {
      final running = left > Duration.zero;
      final on = id != null && model.pickupScheduled(id);
      return SettingsTile(
          title: title,
          subtitle: running ? '预计 ${clockTime(finish)} 洗完' : '应该洗完了',
          value: running ? '${laundryMinutes(finish)} 分钟' : null,
          valueColor: AppThemeTokens.of(context).primary,
          trailing: id == null || !running
              ? null
              : IconButton(
                  tooltip: on ? '取消取衣提醒' : '洗完提醒我',
                  onPressed: model.changingAlarm || model.loading
                      ? null
                      : () => togglePickup(context, model, id, !on),
                  icon: Icon(on
                      ? Icons.notifications_active_rounded
                      : Icons.notifications_none_rounded)));
    });
  }
}

Future<void> togglePickup(
    BuildContext context, LaundryController model, String id, bool on) async {
  try {
    await model.setPickupReminder(id, on);
  } on UjingFailure catch (e) {
    if (context.mounted) AppFeedback.error(e.message, context: context);
  }
}

class _OrderCard extends StatelessWidget {
  const _OrderCard(this.model, this.order);
  final LaundryController model;
  final WashProgress order;

  @override
  Widget build(BuildContext context) {
    final id = order.orderId;
    final machine = order.number.isEmpty ? '我的洗衣订单' : '${order.number} 号机';
    final inApp = id != null && model.api.checkoutEnabled;
    void open([WasherAction? action]) =>
        showCheckout(context, model, orderId: id, action: action);
    final reload =
        LaundryButton('刷新状态', model.loading ? null : model.refresh, soft: true);
    final sent = id != null && model.isAwaitingWasherStatus(id);

    if (const {10, 20, 35}.contains(order.status) && !sent) {
      final pay = order.status == 10;
      final end = order.cancelAt;
      return LaundryHero(
          tag: LaundryTag(
              pay
                  ? '等你付款'
                  : order.status == 35
                      ? '自洁好了，等你启动'
                      : '已付款，等你启动',
              good: !pay),
          title: machine,
          titleSize: 29,
          note: [
            if (order.store.isNotEmpty) order.store,
            if (order.program.isNotEmpty) order.program
          ].join(' · '),
          children: [
            const SizedBox(height: 12),
            if (end != null) ...[
              LaundryClock(
                  end,
                  (_, left) => LaundryDeadline(left == Duration.zero
                      ? '启动时限已到，刷新看看是否已取消'
                      : '${laundryClock(left.inSeconds)} 后自动取消')),
              const SizedBox(height: 12),
            ],
            if (!inApp)
              LaundryButton('去 U净 处理', () => openUjing(context))
            else if (pay)
              LaundryButton('去付款', open)
            else ...[
              LaundryButton('启动洗衣', () => open(WasherAction.start)),
              if (order.status == 20) ...[
                const SizedBox(height: 10),
                LaundryButtons([
                  LaundryButton('筒自洁', () => open(WasherAction.selfClean),
                      soft: true),
                  LaundryButton('取消订单', () => open(WasherAction.cancel),
                      soft: true),
                ]),
              ]
            ]
          ]);
    }

    final finish = order.finish;
    if (finish == null) {
      return LaundryHero(
          eyebrow: _name(order),
          title: sent ? '已通知机器，等它回应' : order.phase,
          note: switch (order.status) {
            17 => '付款结果还在核对，先别重复付款',
            21 || 22 || 24 => '一般几秒内开始',
            30 => '洗好内筒再放衣服，结束后回来启动',
            _ => order.store,
          },
          running: order.status == 30,
          children: [
            const SizedBox(height: 14),
            inApp && order.status != 40
                ? LaundryButtons([
                    reload,
                    LaundryButton('查看订单', open, soft: true),
                  ])
                : reload
          ]);
    }
    return LaundryClock(finish, (context, left) {
      if (left == Duration.zero) {
        return LaundryHero(
            tag: const LaundryTag('应该洗完了', good: true),
            title: '该取衣服了',
            titleSize: 27,
            note: [
              if (order.number.isNotEmpty) machine,
              if (order.store.isNotEmpty) order.store
            ].join(' · '),
            children: [const SizedBox(height: 14), reload]);
      }
      final code = model.shareCode(order);
      final minutes = order.minutes ?? 0;
      final on = id != null && model.pickupScheduled(id);
      return LaundryHero(
          eyebrow: _name(order).isEmpty ? order.phase : _name(order),
          title: '${laundryMinutes(finish)}',
          unit: '分钟',
          titleSize: 46,
          note: '预计 ${clockTime(finish)} 洗完',
          running: true,
          children: [
            if (minutes > 0) ...[
              const SizedBox(height: 14),
              LinearProgressIndicator(
                  value: (1 - left.inSeconds / (minutes * 60)).clamp(0, 1),
                  minHeight: 8,
                  borderRadius: BorderRadius.circular(4),
                  color: AppThemeTokens.of(context).primary,
                  backgroundColor: AppThemeTokens.of(context).surfaceMuted),
            ],
            const SizedBox(height: 14),
            if (id == null)
              reload
            else
              MergeSemantics(
                  child: Row(children: [
                Expanded(
                    child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                      Text('洗完提醒我',
                          style: TextStyle(
                              fontSize: 16,
                              height: 1.4,
                              color: AppThemeTokens.of(context).textPrimary)),
                      Text(on ? '${clockTime(finish)} 发一次本机通知' : '已关闭',
                          style: laundryNote(context, size: 13)),
                    ])),
                SettingsSwitch(
                    value: on,
                    onChanged: model.changingAlarm || model.loading
                        ? null
                        : (next) => togglePickup(context, model, id, next)),
              ])),
            if (code != null &&
                model.live != null &&
                model.ownShare(code) == null &&
                !model.sharingProgress)
              LaundryLink(
                  '开启自动共享预计结束时间',
                  model.savingLive
                      ? null
                      : () async {
                          final ok = await showDialog<bool>(
                              context: context,
                              builder: (ctx) => AlertDialog(
                                      title: const Text('开启自动共享在洗进度？'),
                                      content: const Text(
                                          '校园服务器将关联你的账号，向绑定本楼的同学显示机器和预计结束时间。不上传订单号或 U净 凭据。到期自动失效，可随时停止。'),
                                      actions: [
                                        TextButton(
                                            onPressed: () => Navigator.pop(ctx),
                                            child: const Text('取消')),
                                        TextButton(
                                            onPressed: () =>
                                                Navigator.pop(ctx, true),
                                            child: const Text('确认共享'))
                                      ]));
                          if (ok != true || !context.mounted) return;
                          try {
                            await model.toggleProgressSharing();
                          } on LaundryFailure catch (e) {
                            if (context.mounted) {
                              AppFeedback.error(e.message, context: context);
                            }
                          }
                        }),
          ]);
    });
  }
}
