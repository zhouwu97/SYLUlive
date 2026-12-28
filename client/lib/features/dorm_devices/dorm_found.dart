import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../platform/app_platform.dart';
import '../../platform/contracts/external_navigator.dart';
import '../../providers/auth_provider.dart';
import '../../screens/login_screen.dart';
import '../../utils/app_feedback.dart';
import '../../widgets/required_legal_consent_dialog.dart';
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

Future<void> scanDorm(BuildContext context, LaundryController? model,
    {String title = '扫一扫', bool waterOnly = false}) async {
  final found = await scanDevice(context,
      model: model,
      title: title,
      deviceOnly: waterOnly ? DormDevice.water : null,
      liveOnly: waterOnly && model?.water?.service is Life798);
  if (found == null || !context.mounted || model?.active == false) return;
  await openScannedDevice(context, model, found, waterOnly: waterOnly);
}

Future<void> openScannedDevice(
    BuildContext context, LaundryController? model, DormCode found,
    {bool waterOnly = false}) async {
  if (found.brand == DormBrand.penguin) {
    return showPenguinDevice(context, found.code);
  }
  if (model == null) {
    AppFeedback.info('请先登录沈理校园，再扫码洗衣', context: context);
    return;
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
  if (session?.signedIn != true) {
    await laundryPanel<void>(context, _PenguinDevice(nqt, session),
        name: 'penguin');
    if (!context.mounted || ModalRoute.of(context)?.isCurrent != true) return;
  }
  final api = session?.api;
  if (api != null && api.isCurrent()) {
    await showDryerCheckout(context, api, nqt);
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
  bool _opening = false, _failed = false, _miniProgram = false;

  @override
  void initState() {
    super.initState();
    final session = widget.session;
    if (session != null) _restore(session.init());
  }

  Future<void> _restore(Future<void> read) async {
    await read;
    if (mounted &&
        widget.session!.signedIn &&
        ModalRoute.of(context)?.isCurrent == true) {
      Navigator.pop(context);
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
    if (session == null || _miniProgram) return _external(context);
    return ListenableBuilder(
        listenable: session,
        builder: (context, _) {
          if (session.ready && session.loadError == null && !session.signedIn) {
            return PenguinLogin(session,
                onMiniProgram: () => setState(() => _miniProgram = true));
          }
          return LaundryPanelBody('选择吹风机', session.loadError ?? '正在读取胖乖登录状态…', [
            if (session.loadError == null)
              const LinearProgressIndicator()
            else
              LaundryButton('重试读取登录状态', () => _restore(session.retryLoad())),
            LaundryLink('取消', () => Navigator.pop(context)),
          ]);
        });
  }

  Widget _external(BuildContext context) {
    final auth = AppPlatforms.current.isAndroid && widget.session == null
        ? context.read<AuthProvider?>()
        : null;
    final note = auth == null
        ? '继续后将设备码交给支付宝里的「胖乖生活」。请核对设备位置，选对左右机位，确认时长和费用后再付款。'
        : '请先${auth.isLoggedIn ? '确认最新协议' : '登录沈理校园'}，再用已绑定微信或支付宝的胖乖生活账号登录。也可将设备码交给支付宝小程序。';
    return LaundryPanelBody('已识别企鹅共享设备', note, [
      if (_failed)
        Semantics(
          liveRegion: true,
          child: Text('未能打开支付宝，请确认已安装后重试。',
              style: laundryNote(context)
                  .copyWith(color: Theme.of(context).colorScheme.error)),
        ),
      const SizedBox(height: 12),
      if (auth != null) ...[
        LaundryButton(
            auth.isLoggedIn ? '查看协议' : '登录沈理校园',
            _opening
                ? null
                : () {
                    Navigator.pop(context);
                    if (auth.isLoggedIn) {
                      showRequiredLegalConsentDialog(context,
                          requiresEduDataConsent:
                              auth.user?.eduAuthorized ?? false);
                    } else {
                      Navigator.push(
                          context,
                          MaterialPageRoute<void>(
                              builder: (_) => const LoginScreen()));
                    }
                  }),
        const SizedBox(height: 10),
      ],
      LaundryButton(
          _opening
              ? '正在打开支付宝…'
              : _failed
                  ? '重试'
                  : '打开支付宝小程序',
          _opening ? null : _pay,
          soft: auth != null),
      LaundryLink('取消', _opening ? null : () => Navigator.pop(context)),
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
          model: model,
          title: '核对饮水机',
          deviceOnly: DormDevice.water,
          liveOnly: true);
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
