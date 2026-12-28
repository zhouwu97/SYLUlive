import 'dart:convert';

import 'package:flutter/services.dart';

import 'penguin_protocol.dart';

enum PenguinFailureKind {
  rejected,
  binding,
  sessionExpired,
  busyOrder,
  cancelled,
  accountChanged,
  network,
  timeout,
  invalidResponse,
  captchaUnavailable,
}

class PenguinFailure implements Exception {
  const PenguinFailure(this.message,
      {this.kind = PenguinFailureKind.rejected, this.code});
  final String message;
  final PenguinFailureKind kind;
  final String? code;
}

typedef DryerTier = ({int minutes, int fen});
typedef DryerSide = ({String id, String name, List<DryerTier> tiers});
typedef DryerDevice = ({
  String id,
  String name,
  String shop,
  String org,
  String imei,
  String category,
  List<DryerSide> sides,
});
typedef DryerChoice = ({DryerDevice device, DryerSide side, DryerTier tier});
typedef _Json = Map<String, dynamic>;

const _bad = PenguinFailure('胖乖生活返回的设备或订单信息不完整',
    kind: PenguinFailureKind.invalidResponse);
const _mismatch = PenguinFailure('设备、机位或金额与订单不符，请在胖乖生活核对');
const _refused = PenguinFailure('支付宝付款单与订单不符，已停止付款');
const _changed =
    PenguinFailure('账号已切换，请重新扫码', kind: PenguinFailureKind.accountChanged);
const _amount = 'total_amount';
const _tradeNumber = 'out_trade_no';
final _amountPattern = RegExp(r'^\d{1,12}(?:\.\d{1,2}0*)?$');

_Json _object(Object? value) => value is _Json ? value : throw _bad;
Iterable<_Json> _rows(Object? value) =>
    value is List ? value.map(_object) : throw _bad;
String _text(Object? value) {
  if (value is num || value is String && value.trim().isNotEmpty) {
    return '$value';
  }
  throw _bad;
}

String _optionalText(Object? value, {String empty = ''}) =>
    value == null ? empty : _text(value).trim();

int? _whole(Object? value) {
  if (value is int) return value;
  if (value is num && value == value.truncateToDouble()) return value.toInt();
  if (value is String) return int.tryParse(value);
  return null;
}

int _fen(Object? value) {
  final match = RegExp(r'^(\d{1,12})(?:\.(\d{1,2})0*)?$').firstMatch('$value');
  if (match == null) throw _bad;
  return int.parse(match[1]!) * 100 +
      int.parse((match[2] ?? '').padRight(2, '0'));
}

/// 服务端提示只作为短文本展示，不写日志。
String? penguinNotice(Object? value) {
  if (value is! String) return null;
  final text = value.replaceAll(RegExp(r'\s+'), ' ').trim();
  if (text.isEmpty || text == '成功' || text.runes.length > 80) return null;
  return text;
}

DryerSide _side(_Json item) {
  final raw = item['extAttr'];
  final ext = raw == null || raw == ''
      ? const <String, dynamic>{}
      : _object(raw is String ? jsonDecode(raw) : raw);
  final available = item['scanAvailable'] ?? ext['scanAvailable'];
  final prices = <DryerTier>[];
  final enabled = (_whole(item['stockState']) ?? 1) == 1 &&
      available != false &&
      available != 'false';
  if (enabled) {
    for (final row in _rows(ext['perPrice'] ?? const [])) {
      if (row['status'] == false || row['status'] == 'false') continue;
      final minutes = _whole(row['time']);
      if (minutes == null || minutes <= 0) throw _bad;
      prices.add((minutes: minutes, fen: _fen(row['price'])));
    }
  }
  prices.sort((a, b) => a.minutes.compareTo(b.minutes));
  return (id: _text(item['skuId']), name: _text(item['name']), tiers: prices);
}

enum DryerState { unpaid, verifying, running, done, closed }

class DryerOrder {
  DryerOrder(this.choice, this.fen);
  final DryerChoice choice;
  final int fen;
  String? id, number;
  bool verifying = false;
}

class PenguinCall {
  const PenguinCall(this.path, this.fields, {this.risk});
  final String path;
  final Map<String, String> fields;
  final PenguinRisk? risk;
}

// 平台会话负责登录、签名和下单时的现场核验。业务层只接触结构化结果。
typedef PenguinRequest = Future<Object?> Function(PenguinCall call);
typedef PenguinLocate = Future<PenguinPosition?> Function();

class PenguinApi {
  PenguinApi({
    required this.request,
    required this.isCurrent,
    this.simulatePayment,
    this.locate,
    this.onSessionExpired,
  });
  final PenguinRequest request;
  final bool Function() isCurrent;
  final Future<String?> Function()? simulatePayment;
  final PenguinLocate? locate;
  final Future<void> Function()? onSessionExpired;
  bool get demo => simulatePayment != null;

  // 待核对订单跟随当前授权会话，关闭面板后再进入仍查原单。
  DryerOrder? pending;

  void _current() {
    if (!isCurrent()) throw _changed;
  }

  Future<Object?> _post(String path, Map<String, String> fields,
      {PenguinRisk? risk, void Function()? beforeSend}) async {
    _current();
    beforeSend?.call();
    Object? raw;
    try {
      raw = await request(PenguinCall(path, fields, risk: risk));
    } on PenguinFailure catch (error) {
      if (path == '/trade/create' &&
          (error.kind == PenguinFailureKind.sessionExpired ||
              error.code == '2128')) {
        pending = null;
      }
      if (error.kind == PenguinFailureKind.sessionExpired) {
        await onSessionExpired?.call();
      }
      rethrow;
    }
    _current();
    final result = _object(raw);
    final code = result['code'];
    if (code == 0) return result['data'];
    final expired = code == 2 || code == '2';
    final busy = code == 2128 || code == '2128';
    // 只有明确拒绝创建时才释放占位。断网、无订单号等情况仍需核对。
    if (path == '/trade/create' && (expired || busy)) pending = null;
    if (expired) {
      await onSessionExpired?.call();
      throw const PenguinFailure('登录状态已过期，请重新登录胖乖生活',
          kind: PenguinFailureKind.sessionExpired, code: '2');
    }
    if (busy) {
      throw const PenguinFailure('已有待付订单，请先到胖乖生活核对',
          kind: PenguinFailureKind.busyOrder, code: '2128');
    }
    throw PenguinFailure(
      penguinNotice(result['msg']) ?? '胖乖生活未完成请求，请稍后再试',
      code: code == null ? null : '$code',
    );
  }

  Future<DryerDevice> scan(String nqt) async {
    final id =
        _text(_object(await _post('/goods/scan/v2', {'NQT': nqt}))['id']);
    final d = _object(await _post('/goods/normal/details', {'goodsId': id}));
    final errorCode = d['deviceErrorCode'];
    if (errorCode != null && '$errorCode'.trim().isNotEmpty) {
      final reason = d['deviceErrorMsg'];
      throw PenguinFailure(reason is String && reason.trim().isNotEmpty
          ? reason.trim()
          : '这台吹风机当前不可用，请换一台或稍后重试');
    }
    if (_text(d['goodsId']) != id ||
        d['categoryCode'] != '03' ||
        d['payment'] != 'before') {
      throw const PenguinFailure('仅支持先付款的吹风机，请检查设备');
    }
    final rows = _rows(await _post('/goods/normal/skus', {'goodsId': id}));
    try {
      final sides = rows.map(_side).toList();
      if (sides.map((s) => s.id).toSet().length != sides.length) throw _bad;
      return (
        id: id,
        name: _text(d['name']),
        shop: _optionalText(d['orgName']),
        org: _text(d['orgId']),
        imei: _optionalText(d['imei']),
        category: _text(d['categoryCode']),
        sides: sides
      );
    } on FormatException {
      throw _bad;
    }
  }

  Map<String, String> _purchase(DryerChoice c) => {
        'items': jsonEncode([
          {
            'goodsId': c.device.id,
            'skuId': c.side.id,
            'amount': '${c.tier.minutes}',
            'soldType': '1',
            'num': '${c.tier.minutes}'
          }
        ]),
        'promotions': '[]',
      };

  Future<int> quote(DryerChoice c) async {
    final data = _object(await _post(
        '/trade/preview/v4', {..._purchase(c), 'isAutoSelectPromotion': '0'}));
    final fen = _fen(data['realPrice']);
    if (fen == 0) throw const PenguinFailure('零元订单请在胖乖生活确认');
    return fen;
  }

  Future<DryerOrder> create(DryerChoice c, int fen) async {
    _current();
    if (pending != null) throw const PenguinFailure('请先核对上一笔订单');
    PenguinPosition? position;
    if (simulatePayment == null) position = await locate?.call();
    _current();
    final risk = (
      category: c.device.category,
      imei: c.device.imei,
      latitude: position?.latitude.toStringAsFixed(6) ?? '',
      longitude: position?.longitude.toStringAsFixed(6) ?? '',
    );
    final order = DryerOrder(c, fen);
    // 请求发出后结果不明时保留现场，禁止复用创建动作重试付款。
    final data = _object(await _post('/trade/create', _purchase(c),
        risk: risk, beforeSend: () => pending = order));
    order.id = _text(data['orderId']);
    return order;
  }

  Future<DryerState> check(DryerOrder order) async {
    final id = order.id;
    if (id == null) {
      throw const PenguinFailure('下单结果未知，请先到胖乖生活核对，切勿重复下单');
    }
    final data = _object(await _post('/order/detail', {'orderId': id}));
    final c = order.choice;
    final number = _text(data['orderNo']);
    if (_text(data['id']) != id ||
        order.number != null && order.number != number ||
        _fen(data['payPrice']) != order.fen ||
        _text(data['shopAutoId']) != c.device.org ||
        _text(data['machineName']) != c.device.name ||
        _text(data['machineFunctionName']) != c.side.name ||
        data['goodsId'] != null && _text(data['goodsId']) != c.device.id ||
        data['skuId'] != null && _text(data['skuId']) != c.side.id) {
      throw _mismatch;
    }
    order.number = number;
    final paid =
        data['payTime'] != null && '${data['payTime']}'.trim().isNotEmpty;
    final state = switch ('${data['orderStatus']}') {
      '0' when !order.verifying && !paid => DryerState.unpaid,
      '1' => DryerState.closed,
      '2' => DryerState.running,
      '3' => DryerState.done,
      _ => DryerState.verifying,
    };
    if (state != DryerState.unpaid &&
        state != DryerState.verifying &&
        pending == order) {
      pending = null;
    }
    return state;
  }

  Future<String> _payment(DryerOrder order) async {
    final number = order.number!;
    final channels = _rows(await _post('/payChannelRoute/againPay', {
      'orderNo': number,
      'shopId': order.choice.device.org,
      'confirmSelectedStatus': 'true'
    }));
    if (!channels
        .any((row) => row['method'] == 13 && row['useStatus'] == true)) {
      throw const PenguinFailure('这笔订单暂不支持支付宝付款');
    }
    final data = _object(await _post('/pay/unify/prePay',
        {'orderNo': number, 'payType': '13', 'againFlag': '1'}));
    return _acceptedPayment(data['prepayParam'], order.fen);
  }

  Future<DryerState> pay(DryerOrder order, bool Function() onPage) async {
    final state = await check(order);
    if (state != DryerState.unpaid || !onPage()) return state;
    final raw = await _payment(order);
    if (!onPage() || !isCurrent() || pending != order || order.verifying) {
      throw _mismatch;
    }
    order.verifying = true;
    try {
      final result = simulatePayment != null
          ? await simulatePayment!()
          : await const MethodChannel('shenliyuan/laundry_pay')
              .invokeMethod<String>('pay', raw);
      if (result == '6001') order.verifying = false;
    } on MissingPluginException {
      throw const PenguinFailure('当前版本不含支付宝支付组件，请在胖乖生活核对订单');
    } on PlatformException {
      // 支付通道退出异常时仍须向服务方确认交易结果。
    }
    return check(order);
  }
}

/// 只接受支付宝 App 支付单。支付串原样交给 SDK，签名覆盖的原串不能重新编码。
String _acceptedPayment(Object? value, int fen) {
  if (value is! String || value.isEmpty || value.length > 8192 || fen <= 0) {
    throw _refused;
  }
  try {
    final params = <String, String>{};
    final keyPattern = RegExp(r'^[a-zA-Z0-9_]+$');
    for (final part in value.split('&')) {
      final split = part.indexOf('=');
      if (split <= 0) throw _refused;
      final key = part.substring(0, split);
      if (!keyPattern.hasMatch(key) || params.containsKey(key)) throw _refused;
      params[key] = Uri.decodeQueryComponent(part.substring(split + 1));
    }
    final raw = params['biz_content'];
    if (params['method'] != 'alipay.trade.app.pay' ||
        raw == null ||
        (params['sign']?.isEmpty ?? true)) {
      throw _refused;
    }
    final seen = <String>{};
    final biz = jsonDecode(raw, reviver: (key, value) {
      if (key is String &&
          (key == _amount || key == _tradeNumber) &&
          !seen.add(key)) {
        throw _refused;
      }
      return value;
    });
    if (biz is! Map) throw _refused;
    final amount = biz[_amount];
    if (amount is! String ||
        !_amountPattern.hasMatch(amount) ||
        _fen(amount) != fen) {
      throw _refused;
    }
    return value;
  } on FormatException {
    throw _refused;
  } on ArgumentError {
    throw _refused;
  }
}
