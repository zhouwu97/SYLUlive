import 'ujing_api.dart';

/// 设备类型和平台的 [name] 就是与服务端约定的取值。
enum DormDevice {
  washer('洗衣机', '洗衣', '扫码洗衣'),
  dryer('吹风机', '吹风', '扫码吹头发'),
  water('饮水机', '热水', '扫码接水');

  const DormDevice(this.label, this.tab, this.scan);
  final String label, tab, scan;
}

enum DormBrand {
  ujing('U净'),
  weimaqi('维码器'),
  life798('慧生活798'),
  penguin('企鹅共享');

  const DormBrand(this.label);
  final String label;
}

typedef DormCode = ({DormBrand brand, DormDevice device, String code});

// 8 号楼终端屏幕原码和官方跳转页。保留编号前导零，不转发扫码原文。
final _life798 = RegExp(
    r'^(?:https://i\.hnkzy\.com/q/1/([0-9]{15})|https://cloud\.hnkzy\.com/h5/\?atype=1&id=([0-9]{15})#/pages/app/index)$');

// NQT 是企鹅的设备标识，不能用它推算面板编号或判断设备品类。
final _penguinCode = RegExp(
    r'^https://h5\.qiekj\.com/skip\?Company=qiekj&CommunicateType=1&Ver=4&NQT='
    r'([0-9a-fA-F]{8}-(?:[0-9a-fA-F]{4}-){3}[0-9a-fA-F]{12})$');

Uri penguinMiniProgram(String nqt) {
  final query = Uri.encodeComponent('masterSwitch=0&keepUsing=1&NQT=$nqt');
  return Uri.parse('alipays://platformapi/startapp?appId=2018072460764274'
      '&page=pages/skipNew/skipNew&query=$query');
}

/// 从二维码内容认出平台、设备类型和编号，认不出返回空。
/// 接入新平台时在这里补一条规则，扫码、登记和展示都会跟着生效。
DormCode? recognizeDevice(String input) {
  final text = input.trim();
  final water = _life798.firstMatch(text);
  if (water != null) {
    return (
      brand: DormBrand.life798,
      device: DormDevice.water,
      code: water[1] ?? water[2]!
    );
  }
  if (washerCode(text) case final code?) {
    return (brand: DormBrand.ujing, device: DormDevice.washer, code: code);
  }
  if (_penguinCode.firstMatch(text)?.group(1) case final nqt?) {
    return (brand: DormBrand.penguin, device: DormDevice.dryer, code: nqt);
  }
  // 机身码形如 https://www.weimaqi.net/index_.aspx?device_name=4GF03692
  final uri = Uri.tryParse(text);
  if (uri != null &&
      (uri.scheme == 'https' || uri.scheme == 'http') &&
      (uri.host == 'weimaqi.net' || uri.host == 'www.weimaqi.net')) {
    try {
      final code = uri.queryParameters['device_name'] ?? '';
      if (RegExp(r'^[0-9A-Za-z]{4,32}$').hasMatch(code)) {
        return (
          brand: DormBrand.weimaqi,
          device: DormDevice.washer,
          code: code
        );
      }
    } on FormatException {
      return null;
    }
  }
  return null;
}

/// 平台自己的付款页。没有网页付款页的平台返回空。
Uri? brandPage(DormBrand brand, String code) => switch (brand) {
      DormBrand.ujing => washerLink(code),
      DormBrand.weimaqi =>
        Uri.https('www.weimaqi.net', '/index_.aspx', {'device_name': code}),
      _ => null,
    };

/// 让支付宝按扫到这个二维码来处理。
Uri alipayScan(String content) => Uri.parse(
    'alipays://platformapi/startapp?saId=10000007&qrcode=${Uri.encodeComponent(content)}');

String deviceTail(String code) =>
    code.length <= 4 ? code : code.substring(code.length - 4);

String _maskPart(String text) => String.fromCharCodes([
      for (final unit in text.codeUnits)
        if (unit >= 0x30 && unit <= 0x39)
          0x39
        else if ((unit >= 0x41 && unit <= 0x5A) ||
            (unit >= 0x61 && unit <= 0x7A))
          0x41
        else if (unit > 0x7F)
          0x3F
        else
          unit
    ]);

/// 只保留链接格式。非 http(s) 返回空，不上报。
String? maskedDeviceLink(String input) {
  final uri = Uri.tryParse(input.trim());
  if (uri == null ||
      (uri.scheme != 'http' && uri.scheme != 'https') ||
      uri.host.isEmpty) {
    return null;
  }
  final Map<String, List<String>> params;
  try {
    params = uri.queryParametersAll;
  } on FormatException {
    return null;
  }
  final query = [
    for (final entry in params.entries)
      for (final value in entry.value) '${entry.key}=${_maskPart(value)}'
  ].join('&');
  return Uri(
          scheme: uri.scheme,
          host: uri.host,
          port: uri.hasPort ? uri.port : null,
          path: _maskPart(uri.path),
          query: query.isEmpty ? null : query)
      .toString();
}
