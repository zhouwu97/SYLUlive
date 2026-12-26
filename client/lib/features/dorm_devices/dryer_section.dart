import 'package:flutter/material.dart';

import '../../platform/app_platform.dart';
import '../../platform/contracts/external_navigator.dart';
import '../../theme/app_theme_tokens.dart';
import 'laundry_widgets.dart';

class DryerSection extends StatefulWidget {
  const DryerSection({super.key});

  @override
  State<DryerSection> createState() => _DryerSectionState();
}

class _DryerSectionState extends State<DryerSection> {
  static const _steps = [
    ('扫面板上的二维码', '先确认吹风机没人在用'),
    ('核对编号和费用', '二维码下方的编号要和页面一致'),
    ('付款后按面板启动', '没出风时留好订单，打机身上的客服电话'),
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
      LaundryCard([
        const DeviceHeader('用支付宝扫码', '宿舍吹风机由企鹅共享提供', dryer: true),
        if (platform.isAndroid || platform.isIOS) ...[
          const SizedBox(height: 16),
          LaundryButton(_opening ? '正在打开支付宝…' : '打开支付宝扫一扫',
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
      ], hero: true),
      const LaundryTitle('怎么用'),
      LaundryCard([
        for (final (index, step) in _steps.indexed)
          LaundryRow(step.$1,
              note: step.$2, step: index + 1, divider: index > 0)
      ]),
    ]);
  }
}
