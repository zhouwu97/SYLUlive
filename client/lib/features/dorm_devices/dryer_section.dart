import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../platform/app_platform.dart';
import '../../theme/app_theme_tokens.dart';
import '../../utils/app_feedback.dart';
import '../../widgets/settings/settings_section.dart';
import 'dorm_found.dart';
import 'dorm_platform.dart';
import 'laundry_scan.dart';
import 'laundry_widgets.dart';
import 'penguin_api.dart';
import 'penguin_checkout.dart';
import 'penguin_session.dart';

Future<void> connectPenguin(
    BuildContext context, PenguinSession session) async {
  await showPenguinLogin(context, session);
  if (context.mounted && session.active && session.signedIn) {
    AppFeedback.success('已登录胖乖生活，可在「吹风」扫码选机位', context: context);
  }
}

Future<void> disconnectPenguin(
    BuildContext context, PenguinSession session) async {
  final ok = await AppFeedback.confirmDanger(
    context,
    routeSettings: const RouteSettings(name: 'dorm/penguin-logout'),
    title: '退出胖乖账号？',
    message: '本机会删除胖乖登录令牌，之后需要重新用短信验证码登录。已下的订单请在胖乖生活核对。',
    confirmText: '退出账号',
  );
  if (!ok || !context.mounted || !session.active) return;
  try {
    await session.signOut();
    if (context.mounted && session.active) {
      AppFeedback.success('已退出胖乖账号', context: context);
    }
  } on PenguinFailure catch (error) {
    if (context.mounted && session.active) {
      AppFeedback.error(error.message, context: context);
    }
  }
}

class DryerSection extends StatelessWidget {
  const DryerSection({this.brands = const [], super.key});
  final List<DormBrand> brands;

  static const _steps = [
    ('扫面板上的二维码', '确认设备空闲，也可以从相册选照片'),
    ('核对位置，选对吹风机', '两台共用一个码时，看清左边还是右边'),
    ('确认时长和费用再付款', '付款后按面板启动，没出风请保留订单'),
  ];

  Future<void> _scan(BuildContext context) async {
    final found = await scanDevice(context, title: '扫码吹头发');
    if (found == null || !context.mounted) return;
    await showPenguinDevice(context, found.code);
  }

  @override
  Widget build(BuildContext context) {
    final tokens = AppThemeTokens.of(context);
    final platform = AppPlatforms.current;
    final session = context.watch<PenguinSession?>();
    final profile = session?.profile;
    final connected = session?.signedIn == true;
    final loading = session != null && !session.ready;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      LaundryHero(
          title: '扫码吹头发',
          note: connected
              ? '已连接胖乖账号\n在这里选机位，用支付宝付款'
              : session == null
                  ? '在这里扫码，\n用支付宝付款'
                  : '登录胖乖账号后\n在这里选机位并付款',
          device: DormDevice.dryer,
          brands: brands,
          children: [
            if (platform.isAndroid || platform.isIOS) ...[
              const SizedBox(height: 16),
              LaundryButton('扫码吹头发', () => _scan(context),
                  icon: Icons.qr_code_scanner_rounded),
              if (session != null) ...[
                const SizedBox(height: 10),
                if (connected)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(4, 2, 4, 2),
                    child: Row(children: [
                      Expanded(
                          child: Text(
                              profile == null || profile.name.isEmpty
                                  ? profile?.maskedPhone ?? '已登录胖乖生活'
                                  : '${profile.name} · ${profile.maskedPhone}',
                              style: laundryNote(context, size: 13))),
                      LaundryLink(
                          '退出账号', () => disconnectPenguin(context, session))
                    ]),
                  )
                else if (loading)
                  Text('正在读取胖乖登录状态…',
                      textAlign: TextAlign.center,
                      style: laundryNote(context, size: 13))
                else
                  LaundryButton(
                    session.loadError == null ? '登录胖乖账号' : '重试读取登录状态',
                    () => session.loadError == null
                        ? connectPenguin(context, session)
                        : session.retryLoad(),
                    soft: true,
                  ),
                if (session.loadError != null && !loading) ...[
                  const SizedBox(height: 8),
                  Text(session.loadError!,
                      textAlign: TextAlign.center,
                      style: laundryNote(context, size: 13)
                          .copyWith(color: AppThemeTokens.of(context).error)),
                ],
              ],
            ],
          ]),
      const LaundryTitle('三步就好'),
      SettingsSection(children: [
        for (final (index, step) in _steps.indexed)
          Padding(
              padding: const EdgeInsets.fromLTRB(16, 13, 16, 13),
              child: Row(children: [
                CircleAvatar(
                    radius: 14,
                    backgroundColor: tokens.primaryContainer,
                    child: Text('${index + 1}',
                        textScaler: TextScaler.noScaling,
                        style: TextStyle(
                            fontSize: 14,
                            color: tokens.onPrimaryContainer,
                            fontWeight: FontWeight.bold))),
                const SizedBox(width: 14),
                Expanded(
                    child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                      Text(step.$1,
                          style: TextStyle(
                              fontSize: 16,
                              height: 1.4,
                              color: tokens.textPrimary)),
                      Text(step.$2, style: laundryNote(context, size: 13)),
                    ])),
              ]))
      ]),
    ]);
  }
}
