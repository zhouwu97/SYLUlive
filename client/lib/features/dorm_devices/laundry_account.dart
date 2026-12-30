import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../theme/app_theme_tokens.dart';
import '../../utils/app_feedback.dart';
import '../../widgets/app_art_icon.dart';
import '../../widgets/settings/settings_page_scaffold.dart';
import '../../widgets/settings/settings_section.dart';
import '../../widgets/settings/settings_switch.dart';
import '../../widgets/settings/settings_tile.dart';
import 'device_art.dart';
import 'dorm_platform.dart';
import 'dryer_section.dart';
import 'laundry_admin.dart';
import 'laundry_controller.dart';
import 'laundry_forms.dart';
import 'laundry_repository.dart';
import 'laundry_widgets.dart';
import 'penguin_session.dart';
import 'water_section.dart';
import 'water_service.dart';

/// 新路由在宿舍页 Provider 之外，沿用当前校园账号的会话。
void showLaundryAccount(BuildContext context, LaundryController model,
    {bool admin = false}) {
  final penguin = context.read<PenguinSession?>();
  final accounts = Listenable.merge([model, model.water, penguin]);
  Navigator.push(
      context,
      MaterialPageRoute<void>(
          settings: const RouteSettings(name: 'dorm/account'),
          builder: (_) => ListenableBuilder(
              listenable: accounts,
              builder: (context, _) => _AccountPage(model, penguin, admin))));
}

class _AccountPage extends StatelessWidget {
  const _AccountPage(this.model, this.penguin, this.admin);
  final LaundryController model;
  final PenguinSession? penguin;
  final bool admin;

  Future<void> _disconnect(BuildContext context) async {
    final ok = await AppFeedback.confirmDanger(context,
        routeSettings: const RouteSettings(name: 'dorm/ujing-logout'),
        title: '解绑 U净 账号？',
        message: '会清除这台手机上的登录凭据和提醒，收藏和洗衣记录保留。U净 里的订单不受影响。',
        confirmText: '解绑');
    if (ok && model.active) await model.disconnect();
  }

  Future<void> _unbindWater(BuildContext context, WaterModel water) async {
    final ok = await AppFeedback.confirmDanger(context,
        routeSettings: const RouteSettings(name: 'dorm/water-logout'),
        title: '解绑慧生活798 账号？',
        message: '余额还在慧生活798 里，重新绑定后可以接着用。',
        confirmText: '解绑');
    if (!ok || !model.active) return;
    try {
      await water.unbind();
    } on WaterFailure catch (e) {
      if (context.mounted) AppFeedback.error(e.message, context: context);
    }
  }

  Widget _row(BuildContext context, DormDevice device, String name, String note,
      {String? action, bool danger = false, VoidCallback? onTap}) {
    final t = AppThemeTokens.of(context);
    return SettingsTile(
        customIcon:
            SizedBox.square(dimension: 36, child: DeviceArt(device: device)),
        title: name,
        subtitle: note,
        value: action,
        valueColor: danger ? t.error : t.primary,
        showChevron: false,
        onTap: onTap);
  }

  Widget _penguinRow(BuildContext context, PenguinSession session) {
    if (!session.ready) {
      return _row(context, DormDevice.dryer, '胖乖生活', '正在读取胖乖登录状态…');
    }
    if (session.loadError case final error?) {
      return _row(context, DormDevice.dryer, '胖乖生活', error,
          action: '重试', onTap: session.retryLoad);
    }
    if (session.profile case final profile?) {
      return _row(
          context, DormDevice.dryer, '胖乖生活', '吹风 · ${profile.maskedPhone}',
          action: '退出',
          danger: true,
          onTap: () => disconnectPenguin(context, session));
    }
    return _row(context, DormDevice.dryer, '胖乖生活', '吹风 · 仅限已绑定微信或支付宝的账号',
        action: '登录', onTap: () => connectPenguin(context, session));
  }

  Widget _sharingSwitch(BuildContext context, String title, String note,
      bool value, Future<void> Function(bool)? save) {
    Future<void> change(bool next) async {
      try {
        await save!(next);
      } on LaundryFailure catch (e) {
        if (context.mounted && model.active) {
          AppFeedback.error(e.message, context: context);
        }
      }
    }

    return MergeSemantics(
        child: SettingsTile(
            title: title,
            subtitle: note,
            maxSubtitleLines: 4,
            trailing: SettingsSwitch(
                value: value, onChanged: save == null ? null : change),
            onTap: save == null ? null : () => change(!value)));
  }

  @override
  Widget build(BuildContext context) {
    if (!model.active) return const SizedBox.shrink();
    final water = model.water;
    final connected = model.connected;
    final home = model.home;
    final washer =
        home?.brand(home.homeId ?? home.selected, DormDevice.washer) ??
            DormBrand.ujing;
    final bound = water?.account;
    SettingsTile phoneHelp(String title) => compactLaundry(context)
        ? SettingsTile(title: title, subtitle: '拨打机身上的电话')
        : SettingsTile(title: title, value: '拨打机身上的电话');
    return SettingsPageScaffold(title: '账号与帮助', children: [
      SettingsSection(
          title: '我的账号',
          footer: penguin == null ? null : '企鹅共享和维码器均可用支付宝付款。',
          children: [
            if (model.api.enabled)
              _row(context, DormDevice.washer, 'U净',
                  connected ? '洗衣 · 登录凭据只存在本机' : '洗衣 · 绑定后可查空闲、价格和进度',
                  action: connected ? '解绑' : '绑定',
                  danger: connected,
                  onTap: model.loading
                      ? null
                      : () => connected
                          ? _disconnect(context)
                          : connectUjing(context, model)),
            if (penguin case final session?)
              _penguinRow(context, session)
            else
              _row(context, DormDevice.dryer, '企鹅共享、维码器',
                  '在支付宝付款。首次使用企鹅共享时，按提示登录胖乖生活'),
            if (water != null && water.ready)
              _row(context, DormDevice.water, '慧生活798',
                  bound == null ? '热水 · 还没绑定' : '热水 · 尾号 ${bound.phoneTail}',
                  action: bound == null ? '绑定' : '解绑',
                  danger: bound != null,
                  onTap: () => bound == null
                      ? bindWater(context, water)
                      : _unbindWater(context, water)),
          ]),
      if (connected)
        SettingsSection(title: '洗衣共享', children: [
          _sharingSwitch(context, '自动共享本楼查询结果', '共享机器码、是否可用和查询时间，两分钟后失效。',
              model.sharingStatus, model.setStatusSharing),
          _sharingSwitch(
              context,
              '自动共享在洗倒计时',
              '同楼同学可查看机器和预计结束时间。关闭后撤回已共享进度。',
              model.sharingProgress,
              model.savingLive ? null : model.setProgressSharing),
        ]),
      SettingsSection(title: '机器有问题', children: [
        if (washer == DormBrand.ujing)
          SettingsTile(
              title: '洗衣机',
              value: '联系 U净 客服',
              onTap: () => openUjing(context, link: ujingSupport))
        else
          phoneHelp('洗衣机'),
        if (water?.service.support == null)
          phoneHelp('饮水机')
        else
          SettingsTile(
              title: '饮水机',
              value: '联系慧生活798 客服',
              onTap: () => openUjing(context, link: water!.service.support!)),
        phoneHelp('吹风机'),
        if (model.api.enabled && washer == DormBrand.ujing)
          SettingsTile(
              title: 'U净 收不到验证码',
              value: '换个方式登录',
              onTap: () => showSmsHelp(context)),
      ]),
      if (admin && model.home != null)
        SettingsSection(title: '管理员', children: [
          SettingsTile(
              art: AppArt.admin,
              title: '管理楼栋和设备',
              badge: model.waiting?.length ?? 0,
              onTap: () => showLaundryAdmin(context, model)),
        ]),
    ]);
  }
}
