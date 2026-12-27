import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../platform/contracts/external_navigator.dart';
import '../../utils/app_feedback.dart';
import 'device_art.dart';
import 'dorm_platform.dart';
import 'laundry_controller.dart';
import 'laundry_locations.dart';
import 'laundry_programs.dart';
import 'laundry_repository.dart';
import 'laundry_scan.dart';
import 'laundry_widgets.dart';
import 'penguin_api.dart';
import 'penguin_checkout.dart';
import 'penguin_session.dart';
import 'life798.dart';
import 'water_section.dart';

/// 一个扫码入口认所有机器，认出后直接进入对应平台的下一步。
Future<void> scanDorm(BuildContext context, LaundryController model,
    {String title = '扫一扫', bool waterOnly = false}) async {
  final found = await scanDevice(context,
      model: model,
      title: title,
      waterOnly: waterOnly,
      liveOnly: waterOnly && model.water?.service is Life798);
  if (found == null || !context.mounted || !model.active) return;
  if (found.brand == DormBrand.penguin) {
    return showPenguinDevice(context, found.code);
  }
  if (found.brand == DormBrand.ujing) {
    return model.connected
        ? showPrograms(context, model, code: found.code)
        : await showWasher(context, model, found.code);
  }
  final home = model.home;
  var place = home?.washers
      .where((w) => w.code == found.code && w.brand == found.brand)
      .firstOrNull;
  if (found.device == DormDevice.water) {
    return showDevice(context, model, found, place: place, scanned: waterOnly);
  }
  if (home != null && place == null) {
    final result = await placeWasher(context, model, found, use: true);
    if (result == null || !context.mounted || !model.active) return;
    if (result is Washer) {
      if (result.code != found.code) {
        return openWasher(context, model, result.code, place: result);
      }
      place = result;
    } else if (result == true) {
      return payDevice(context, found);
    }
  }
  await showDevice(context, model, found, place: place, scanned: true);
}

Future<bool> _open(Uri link) async {
  try {
    return await ExternalNavigator.current().open(link);
  } on Exception {
    return false;
  }
}

Future<void> showPenguinDevice(BuildContext context, String nqt) async {
  final injected = context.read<PenguinApi?>();
  if (injected != null && injected.isCurrent()) {
    return showDryerCheckout(context, injected, nqt);
  }
  final session = context.read<PenguinSession?>();
  final api = session?.api;
  if (api != null && api.isCurrent()) {
    return showDryerCheckout(context, api, nqt);
  }
  final proceed = await laundryPanel<bool>(
      context, _PenguinDevice(nqt, session),
      name: 'penguin');
  if (proceed != true || !context.mounted) return;
  final current = session?.api;
  if (current != null && current.isCurrent()) {
    await showDryerCheckout(context, current, nqt);
  } else if (context.mounted) {
    AppFeedback.info('请重新登录胖乖生活', context: context);
  }
}

class _PenguinDevice extends StatefulWidget {
  const _PenguinDevice(this.nqt, this.session);
  final String nqt;
  final PenguinSession? session;

  @override
  State<_PenguinDevice> createState() => _PenguinDeviceState();
}

class _PenguinDeviceState extends State<_PenguinDevice> {
  bool _opening = false, _failed = false, _loggingIn = false;

  PenguinSession? get session => widget.session;

  Future<void> _login() async {
    final session = widget.session;
    if (session == null || _loggingIn) return;
    setState(() => _loggingIn = true);
    try {
      await showPenguinLogin(context, session);
      if (mounted && session.signedIn) {
        Navigator.pop(context, true);
        return;
      }
    } finally {
      if (mounted) setState(() => _loggingIn = false);
    }
  }

  Future<void> _pay() async {
    if (_opening) return;
    setState(() {
      _opening = true;
      _failed = false;
    });
    final opened = await _open(penguinMiniProgram(widget.nqt));
    if (!mounted || ModalRoute.of(context)?.isCurrent != true) return;
    if (opened) {
      Navigator.pop(context);
      return;
    }
    setState(() {
      _opening = false;
      _failed = true;
    });
  }

  @override
  Widget build(BuildContext context) {
    final session = widget.session;
    if (session == null) return _body(context);
    return ListenableBuilder(
        listenable: session, builder: (context, _) => _body(context));
  }

  Widget _body(BuildContext context) {
    final session = widget.session;
    final connected = session?.signedIn == true;
    final loading = session != null && !session.ready;
    final note = connected
        ? '已连接胖乖账号，将在这里核对机位、时长和费用并用支付宝付款。'
        : session == null
            ? '继续后将设备码交给支付宝里的「胖乖生活」。请核对设备位置，选对左右机位，确认时长和费用后再付款。'
            : '登录胖乖生活后，可在这里核对机位、时长和费用，再用支付宝付款。也可以继续使用支付宝小程序。';
    return LaundryPanelBody('已识别企鹅共享设备', note, [
      if (_failed)
        Semantics(
          liveRegion: true,
          child: Text('未能打开支付宝，请确认已安装后重试。',
              style: laundryNote(context)
                  .copyWith(color: Theme.of(context).colorScheme.error)),
        ),
      if (session != null && session.loadError != null) ...[
        Text(session.loadError!,
            style: laundryNote(context)
                .copyWith(color: Theme.of(context).colorScheme.error)),
        LaundryLink('重试读取登录状态', () => session.retryLoad()),
      ],
      const SizedBox(height: 12),
      if (session != null) ...[
        if (loading)
          Text('正在读取胖乖登录状态…', style: laundryNote(context))
        else
          LaundryButton(
              _loggingIn
                  ? '正在登录…'
                  : connected
                      ? '继续选择机位'
                      : '登录胖乖账号并继续',
              _loggingIn || _opening || session.loadError != null
                  ? null
                  : connected
                      ? () => Navigator.pop(context, true)
                      : _login),
        const SizedBox(height: 10),
      ],
      LaundryButton(
          _opening
              ? '正在打开支付宝…'
              : _failed
                  ? '重试'
                  : '去支付宝核对并付款',
          _opening || _loggingIn ? null : _pay),
      LaundryLink(
          '取消', _opening || _loggingIn ? null : () => Navigator.pop(context)),
    ]);
  }
}

Future<void> openInAlipay(BuildContext context, String content) async {
  if (!await _open(alipayScan(content)) && context.mounted) {
    AppFeedback.info('未能打开支付宝，请在支付宝首页点「扫一扫」', context: context);
  }
}

Future<void> payDevice(BuildContext context, DormCode found) async {
  final page = brandPage(found.brand, found.code);
  if (page == null) {
    AppFeedback.info('请用支付宝扫机身码付款', context: context);
    return;
  }
  await openInAlipay(context, page.toString());
}

/// 非 U净 机器的面板。饮水机直接进入接水。
Future<void> showDevice(
    BuildContext context, LaundryController model, DormCode found,
    {Washer? place, bool scanned = false}) async {
  if (found.device == DormDevice.water) {
    if (model.water == null) {
      return laundryPanel<void>(
          context, const SingleChildScrollView(child: WaterWidgetDownload()),
          name: 'water-download');
    }
    if (!scanned && model.water?.service is Life798) {
      final actual = await scanDevice(context,
          model: model, title: '核对饮水机', waterOnly: true, liveOnly: true);
      if (actual == null || !context.mounted || !model.active) return;
      if (actual != found) {
        AppFeedback.error('扫码结果与所选饮水机不一致', context: context);
        return;
      }
    }
    return takeWater(context, model, found,
        place == null ? found.device.label : deviceSpot(place));
  }
  final next = await laundryPanel<String>(
      context,
      Builder(
          builder: (context) => LaundryPanelBody(
                  scanned || place == null ? '认出来了' : deviceSpot(place), null, [
                DeviceCard(
                    found.device,
                    found.brand,
                    place == null
                        ? '编号 ${found.code}'
                        : '${buildingName(model.home!, place.building)}${deviceSpot(place)}'),
                LaundryButton('去付款', () => Navigator.pop(context, 'pay')),
                const SizedBox(height: 10),
                Text('会打开${found.brand.label}的付款页，付完回来按面板启动',
                    textAlign: TextAlign.center,
                    style: laundryNote(context, size: 13)),
                if (place != null)
                  LaundryLink(
                      '位置不对？改一下', () => Navigator.pop(context, 'place')),
              ])),
      name: 'device');
  if (!context.mounted || !model.active) return;
  switch (next) {
    case 'pay':
      await payDevice(context, found);
    case 'place':
      await placeWasher(context, model, found, known: place);
  }
}

/// 设备卡：插画、设备名、位置，右上角小字是平台。
class DeviceCard extends StatelessWidget {
  const DeviceCard(this.device, this.brand, this.note, {super.key});
  final DormDevice device;
  final DormBrand brand;
  final String note;

  @override
  Widget build(BuildContext context) => LaundryCard([
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          SizedBox.square(dimension: 58, child: DeviceArt(device: device)),
          const SizedBox(width: 14),
          Expanded(
              child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                Text(device.label, style: laundryHeading(context, size: 20)),
                Text(note, style: laundryNote(context)),
              ])),
          const SizedBox(width: 8),
          BrandTag(brand),
        ])
      ], padding: const EdgeInsets.all(16));
}

/// 不认识的二维码。返回后继续停在扫码页。
Future<void> showUnknownCode(
        BuildContext context, LaundryController model, String content) =>
    laundryPanel<void>(context, _UnknownCode(model, content), name: 'unknown');

class _UnknownCode extends StatefulWidget {
  const _UnknownCode(this.model, this.content);
  final LaundryController model;
  final String content;
  @override
  State<_UnknownCode> createState() => _UnknownCodeState();
}

class _UnknownCodeState extends State<_UnknownCode> {
  bool _busy = false;

  Future<void> _report(String masked) async {
    setState(() => _busy = true);
    try {
      final home = widget.model.home;
      final id = widget.model.viewing ?? home?.selected;
      final name = home?.buildings.where((b) => b.id == id).firstOrNull?.name;
      await widget.model.repository.reportCode(masked, name);
      if (!mounted) return;
      AppFeedback.success('已发给管理员', context: context);
      Navigator.pop(context);
    } on LaundryFailure catch (e) {
      if (!mounted) return;
      setState(() => _busy = false);
      AppFeedback.error(e.message, context: context);
    }
  }

  @override
  Widget build(BuildContext context) {
    final masked = maskedDeviceLink(widget.content);
    if (masked == null) {
      return LaundryPanelBody('这不是机器上的码', null, [
        LaundryButton('继续扫码', () => Navigator.pop(context)),
      ]);
    }
    return LaundryPanelBody('还不认识这个码', null, [
      LaundryCard([
        Text('可能是新的机器品牌', style: laundryHeading(context, size: 16)),
        const SizedBox(height: 2),
        Text(masked, style: laundryNote(context)),
      ], padding: const EdgeInsets.all(16)),
      LaundryButton(
          _busy ? '正在发送…' : '发给管理员', _busy ? null : () => _report(masked)),
      const SizedBox(height: 10),
      LaundryButtons([
        LaundryButton('继续扫码', () => Navigator.pop(context), soft: true),
        LaundryButton('用支付宝打开', () async {
          if (!await _open(Uri.parse(
                  'alipays://platformapi/startApp?appId=10000007&showOthers=YES')) &&
              context.mounted) {
            AppFeedback.info('未能打开支付宝，请在支付宝首页点「扫一扫」', context: context);
          }
        }, soft: true),
      ]),
      const SizedBox(height: 12),
      Text('只发上面这段格式和楼号',
          textAlign: TextAlign.center, style: laundryNote(context, size: 13)),
    ]);
  }
}
