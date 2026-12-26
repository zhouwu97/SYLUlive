import 'package:flutter/material.dart';

import '../../platform/app_platform.dart';
import '../../platform/contracts/external_navigator.dart';
import '../../theme/app_theme_tokens.dart';
import '../../widgets/settings/settings_section.dart';
import 'dorm_platform.dart';
import 'laundry_widgets.dart';

class DryerSection extends StatefulWidget {
  const DryerSection({this.brands = const [], super.key});
  final List<DormBrand> brands;

  @override
  State<DryerSection> createState() => _DryerSectionState();
}

class _DryerSectionState extends State<DryerSection> {
  static const _steps = [
    ('扫面板上的二维码', '先看看有没有人在用'),
    ('核对编号和费用', '二维码下方的编号要和页面一致'),
    ('付款后按面板启动', '没出风就留好订单，打机身上的电话'),
  ];

  bool _opening = false;
  bool _failed = false;

  Future<void> _openScanner() async {
    if (_opening) return;
    setState(() {
      _opening = true;
      _failed = false;
    });
    // 只打开扫码器，机身码由本人在现场交给支付宝识别。
    bool opened;
    try {
      opened = await ExternalNavigator.current().open(
        Uri.parse(
            'alipays://platformapi/startApp?appId=10000007&showOthers=YES'),
      );
    } on Exception {
      opened = false;
    }
    if (!mounted) return;
    setState(() {
      _opening = false;
      _failed = !opened;
    });
  }

  @override
  Widget build(BuildContext context) {
    final tokens = AppThemeTokens.of(context);
    final platform = AppPlatforms.current;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      LaundryHero(
          title: '扫码吹头发',
          note: '只能用支付宝付款，\n点一下直接打开扫一扫',
          device: DormDevice.dryer,
          brands: widget.brands,
          children: [
            if (platform.isAndroid || platform.isIOS) ...[
              const SizedBox(height: 16),
              LaundryButton(_opening ? '正在打开支付宝…' : '扫码吹头发',
                  _opening ? null : _openScanner),
              if (_failed)
                Padding(
                    padding: const EdgeInsets.only(top: 10),
                    child: Semantics(
                        liveRegion: true,
                        child: Text('未能打开支付宝，请在支付宝首页点「扫一扫」。',
                            style: TextStyle(color: tokens.error),
                            textAlign: TextAlign.center)))
            ]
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
