import 'package:flutter/material.dart';

import '../../theme/app_theme_tokens.dart';
import '../../utils/app_feedback.dart';
import '../../widgets/app_art_icon.dart';
import '../../widgets/settings/settings_page_scaffold.dart';
import '../../widgets/settings/settings_section.dart';
import '../../widgets/settings/settings_tile.dart';
import 'device_art.dart';
import 'dorm_platform.dart';
import 'laundry_admin.dart';
import 'laundry_controller.dart';
import 'laundry_forms.dart';
import 'laundry_repository.dart';
import 'water_section.dart';
import 'water_service.dart';

/// 绑定、客服和官方入口都收在这里，平时洗衣用不到。
void showLaundryAccount(BuildContext context, LaundryController model,
        {bool admin = false}) =>
    Navigator.push(
        context,
        MaterialPageRoute<void>(
            settings: const RouteSettings(name: 'dorm/account'),
            builder: (_) => ListenableBuilder(
                listenable: model,
                builder: (context, _) => _AccountPage(model, admin))));

class _AccountPage extends StatelessWidget {
  const _AccountPage(this.model, this.admin);
  final LaundryController model;
  final bool admin;

  Future<void> _disconnect(BuildContext context) async {
    final ok = await AppFeedback.confirmDanger(context,
        title: '解绑 U净 账号？',
        message: '会清除这台手机上的登录凭据和提醒，收藏和洗衣记录保留。U净 里的订单不受影响。',
        confirmText: '解绑');
    if (ok && model.active) await model.disconnect();
  }

  @override
  Widget build(BuildContext context) {
    if (!model.active) return const SizedBox.shrink();
    final water = model.water;
    if (water == null) return _page(context, null);
    return ListenableBuilder(
        listenable: water, builder: (context, _) => _page(context, water));
  }

  Future<void> _unbindWater(BuildContext context, WaterModel water) async {
    final ok = await AppFeedback.confirmDanger(context,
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

  // 已绑定显示红色解绑，没绑定显示主题色绑定，点整行都行。
  Widget _row(BuildContext context, DormDevice device, String name, String note,
      {bool? bound, VoidCallback? onTap}) {
    final t = AppThemeTokens.of(context);
    return SettingsTile(
        customIcon:
            SizedBox.square(dimension: 36, child: DeviceArt(device: device)),
        title: name,
        subtitle: note,
        value: bound == null
            ? null
            : bound
                ? '解绑'
                : '绑定',
        valueColor: bound == true ? t.error : t.primary,
        showChevron: false,
        onTap: onTap);
  }

  Widget _page(BuildContext context, WaterModel? water) {
    final connected = model.connected;
    final home = model.home;
    final washer =
        home?.brand(home.homeId ?? home.selected, DormDevice.washer) ??
            DormBrand.ujing;
    final bound = water?.account;
    return SettingsPageScaffold(title: '账号与帮助', children: [
      SettingsSection(title: '我的账号', children: [
        if (model.api.enabled)
          _row(context, DormDevice.washer, 'U净',
              connected ? '洗衣 · 登录凭据只存在本机' : '洗衣 · 绑定后可查空闲、价格和进度',
              bound: connected,
              onTap: model.loading
                  ? null
                  : () => connected
                      ? _disconnect(context)
                      : connectUjing(context, model)),
        if (water != null && water.ready)
          _row(context, DormDevice.water, '慧生活798',
              bound == null ? '热水 · 还没绑定' : '热水 · 尾号 ${bound.phoneTail}',
              bound: bound != null,
              onTap: () => bound == null
                  ? bindWater(context, water)
                  : _unbindWater(context, water)),
        _row(context, DormDevice.dryer, '企鹅共享、维码器', '在支付宝里付款，不用绑定'),
      ]),
      SettingsSection(title: '机器有问题', children: [
        if (washer == DormBrand.ujing)
          SettingsTile(
              title: '洗衣机',
              value: '联系 U净 客服',
              onTap: () => openUjing(context, link: ujingSupport))
        else
          const SettingsTile(title: '洗衣机', value: '拨打机身上的电话'),
        if (water != null)
          SettingsTile(
              title: '饮水机',
              value: '联系慧生活798 客服',
              onTap: () => openUjing(context, link: water.service.support)),
        const SettingsTile(title: '吹风机', value: '拨打机身上的电话'),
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
