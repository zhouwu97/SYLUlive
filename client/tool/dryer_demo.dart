import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:provider/provider.dart';
import 'package:shenliyuan/features/dorm_devices/dorm_found.dart';
import 'package:shenliyuan/features/dorm_devices/dorm_platform.dart';
import 'package:shenliyuan/features/dorm_devices/laundry_scan.dart';
import 'package:shenliyuan/features/dorm_devices/laundry_widgets.dart';
import 'package:shenliyuan/features/dorm_devices/penguin_api.dart';
import 'package:shenliyuan/theme/app_icons.dart';
import 'package:shenliyuan/theme/app_theme.dart';
import 'package:shenliyuan/widgets/settings/settings_page_scaffold.dart';

void main() => runApp(dryerDemoApp());

Widget dryerDemoApp() {
  final demo = DryerDemo();
  return Provider<PenguinApi>.value(
      value: demo.api,
      child: MaterialApp(
        navigatorKey: demo.navigator,
        debugShowCheckedModeBanner: false,
        theme: AppTheme.lightTheme,
        darkTheme: AppTheme.darkTheme,
        locale: const Locale('zh', 'CN'),
        supportedLocales: const [Locale('zh', 'CN')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        home: const DryerDemoHome(),
      ));
}

class DryerDemoHome extends StatelessWidget {
  const DryerDemoHome({super.key});

  @override
  Widget build(BuildContext context) =>
      SettingsPageScaffold(title: '吹风演示', children: [
        LaundryHero(
            title: '试用双机面板',
            device: DormDevice.dryer,
            note: '全程模拟，不扣款\n不启动真实设备',
            children: [
              const SizedBox(height: 16),
              LaundryButton(
                  '直接体验选机位', () => showPenguinDevice(context, 'demo')),
              const SizedBox(height: 10),
              LaundryButton('扫码或从相册选图', () async {
                final found = await scanDevice(context,
                    title: '扫码吹头发', deviceOnly: DormDevice.dryer);
                if (found != null && context.mounted) {
                  await showPenguinDevice(context, found.code);
                }
              }, soft: true, icon: AppIcons.scan),
            ]),
        const LaundryTitle('体验说明'),
        LaundryCard([
          Text('扫描企鹅共享二维码后也会进入同一台模拟设备。机位、时长和价格均为示例。',
              style: laundryNote(context)),
          const SizedBox(height: 12),
          Text('取消付款后可以继续付原单。模拟延迟到账时，返回后点「刷新订单」查看结果。',
              style: laundryNote(context)),
        ])
      ]);
}

// 只在独立演示入口和测试中使用。忽略真实设备标识，所有响应均在内存生成。
class DryerDemo {
  final navigator = GlobalKey<NavigatorState>();
  late final api = PenguinApi(
      request: request, isCurrent: () => true, simulatePayment: checkout);
  static const sides = {'left': '左边1号', 'right': '右边2号'};
  static const rates = {'3': '1.00', '6': '2.00'};
  String side = 'left', minutes = '3';
  int status = 0, serial = 0;
  bool _delayed = false;

  Future<Map<String, dynamic>> request(PenguinCall call) async {
    final path = call.path;
    final fields = call.fields;
    Object? data;
    switch (path) {
      case '/goods/scan/v2':
        data = {'id': 'demo'};
      case '/goods/normal/details':
        data = {
          'goodsId': 'demo',
          'categoryCode': '03',
          'payment': 'before',
          'imei': 'demo-imei',
          'name': '双机面板',
          'orgName': '演示楼',
          'orgId': '123'
        };
      case '/goods/normal/skus':
        data = [
          for (final s in sides.entries)
            {
              'skuId': s.key,
              'name': s.value,
              'stockState': 1,
              'extAttr': jsonEncode({
                'perPrice': [
                  for (final rate in rates.entries)
                    {
                      'time': int.parse(rate.key),
                      'price': rate.value,
                      'status': true
                    }
                ]
              })
            }
        ];
      case '/trade/preview/v4':
      case '/trade/create':
        final item = (jsonDecode(fields['items']!) as List).single;
        if (path == '/trade/create') {
          serial++;
          side = item['skuId'];
          minutes = item['amount'];
          status = 0;
          data = {'orderId': '$serial'};
        } else {
          data = {'realPrice': rates[item['amount']]};
        }
      case '/order/detail':
        data = {
          'id': '$serial',
          'orderNo': 'demo-$serial',
          'payPrice': rates[minutes],
          'shopAutoId': '123',
          'machineName': '双机面板',
          'machineFunctionName': sides[side],
          'skuId': side,
          'goodsId': 'demo',
          'orderStatus': status
        };
        if (_delayed) {
          status = 2;
          _delayed = false;
        }
      case '/payChannelRoute/againPay':
        data = [
          {'method': 13, 'useStatus': true}
        ];
      case '/pay/unify/prePay':
        data = {
          'prepayParam': Uri(queryParameters: {
            'method': 'alipay.trade.app.pay',
            'biz_content': jsonEncode({
              'total_amount': rates[minutes],
              'out_trade_no': 'demo-$serial'
            }),
            'sign': 'offline-sample'
          }).query
        };
      default:
        throw UnsupportedError(path);
    }
    return {'code': 0, 'data': data};
  }

  Future<String?> checkout() async {
    final result = await navigator.currentState!.push<String>(MaterialPageRoute(
        builder: (context) => SettingsPageScaffold(title: '模拟收银台', children: [
              LaundryCard([
                Text('${sides[side]} · $minutes 分钟',
                    style: laundryNote(context)),
                const SizedBox(height: 8),
                Text('¥${rates[minutes]}',
                    style: laundryHeading(context, size: 32)),
                const SizedBox(height: 8),
                Text('仅演示付款后返回应用的流程，不会打开支付宝或扣款。', style: laundryNote(context)),
                const SizedBox(height: 24),
                LaundryButton('模拟支付成功', () => Navigator.pop(context, '9000')),
                const SizedBox(height: 10),
                LaundryButton('模拟延迟到账', () => Navigator.pop(context, '8000'),
                    soft: true),
                const SizedBox(height: 10),
                TextButton(
                    onPressed: () => Navigator.pop(context, '6001'),
                    child: const Text('取消付款')),
              ])
            ])));
    if (result == '9000') status = 2;
    _delayed = result == '8000';
    return result ?? '6001';
  }
}
