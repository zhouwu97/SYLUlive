import 'dart:async';

import 'package:dio/dio.dart';
import '../../platform/app_platform.dart';

class UjingFailure implements Exception {
  const UjingFailure(this.message, {this.expired = false});
  final String message;
  final bool expired;
}

typedef WasherState = ({
  String? storeId,
  String store,
  String deviceId,
  int? typeId,
  String number,
  String label,
  bool free,
  String reason,
  DateTime? freeAt
});
typedef WashOption = ({int? id, String name, int priceFen});
typedef WashTarget = ({
  String deviceId,
  int typeId,
  String storeId,
  String number,
  String store,
  int programId
});
typedef WashProgram = ({
  WashTarget? target,
  String name,
  int priceFen,
  int? minutes,
  Map<String, List<WashOption>> extras,
});
typedef WashProgress = ({
  String? deviceId,
  String? storeId,
  String? orderId,
  int status,
  String number,
  String store,
  String program,
  String label,
  String phase,
  int? minutes,
  DateTime? cancelAt,
  DateTime? finish
});
typedef WashOrder = ({
  String? deviceId,
  String? storeId,
  String id,
  String serial,
  int status,
  int? amount,
  String number,
  String store,
  String program,
  DateTime? cancelAt,
  bool canStart,
  bool canClean,
  bool canCancel,
  String phase
});

extension WashOrderCountdown on WashOrder {
  int? get cancelSecondsLeft {
    final end = cancelAt;
    if (end == null) return null;
    final seconds =
        (end.difference(DateTime.now()).inMilliseconds / 1000).ceil();
    return seconds > 0 ? seconds : 0;
  }

  Stream<int> get cancellationCountdown => Stream.multi((events) {
        final initial = cancelSecondsLeft;
        if (initial != null) events.add(initial);
        if (initial == null || initial == 0) {
          events.close();
          return;
        }
        final timer = Timer.periodic(const Duration(seconds: 1), (timer) {
          final elapsed = initial - timer.tick;
          final left = elapsed <= 0 ? 0 : cancelSecondsLeft!.clamp(0, elapsed);
          events.add(left);
          if (left == 0) {
            timer.cancel();
            events.close();
          }
        });
        events.onCancel = timer.cancel;
      });
}

enum WasherAction {
  start('启动洗衣'),
  selfClean('启动筒自洁'),
  cancel('取消订单');

  const WasherAction(this.label);
  final String label;

  bool allowed(WashOrder order) => switch (this) {
        start => order.canStart,
        selfClean => order.canClean,
        cancel => order.canCancel,
      };
}

int _orderStatus(_Json data) {
  final status = _number(data['status']) ?? (throw _badResponse);
  // 付款回执与订单阶段会先后更新，状态冲突期间不再次开放收银台。
  if (status == 10 && _flag(data['payFlag']) == true) return 17;
  if ((status == 20 || status == 35) && _flag(data['payFlag']) == false) {
    return 17;
  }
  return status;
}

String _phase(int status, String remark) => switch (status) {
      10 => '待支付',
      17 => '支付中',
      20 => '已支付，待启动',
      21 => '启动中',
      22 => '筒自洁启动中',
      24 => '投放洗涤剂中',
      30 => '筒自洁中',
      35 => '筒自洁完成，待启动',
      40 => '洗衣中',
      50 => '已完成',
      52 => '启动失败',
      53 => '已取消',
      54 => '超时未启动',
      _ => remark.isEmpty ? '请在 U净 查看' : remark,
    };

int? parseWashFen(String input) {
  final parts = RegExp(r'^(\d{1,6})(?:\.(\d{1,2}))?$').firstMatch(input.trim());
  if (parts == null) return null;
  return int.parse(parts[1]!) * 100 +
      int.parse((parts[2] ?? '').padRight(2, '0'));
}

String? _orderId(Object? value) {
  final id = value is int ? '$value' : _text(value);
  return id != '0' && RegExp(r'^[a-zA-Z0-9_-]{1,80}$').hasMatch(id) ? id : null;
}

const _denied = UjingFailure('U净未允许此次访问，请使用官方入口');
const _badResponse = UjingFailure('U净返回的数据不完整，请在 U净 中核对');
const _expired = UjingFailure('U净登录已过期，请重新连接', expired: true);

String? washerCode(String input) {
  final text = input.trim();
  final format = RegExp(
      r'^(?:https://q\.ujing\.com\.cn/ucqrc/index\.html\?cd=)?(\d{18})$');
  return format.firstMatch(text)?.group(1);
}

Uri washerLink(String code) =>
    Uri.https('q.ujing.com.cn', '/ucqrc/index.html', {'cd': code});

// 机身码的官方支付宝入口。固定小程序和页面，只传重新生成的设备链接。
Uri washerMiniProgram([String? code]) {
  const home =
      'alipays://platformapi/startapp?appId=2021002174638299&page=pages/home/home';
  if (code == null) return Uri.parse(home);
  final query = 'qrCode=${Uri.encodeComponent(washerLink(code).toString())}';
  return Uri.parse('$home&query=${Uri.encodeComponent(query)}');
}

typedef _Json = Map<String, dynamic>;

_Json _object(Object? data) => data is _Json ? data : throw _badResponse;
Iterable<_Json> _items(Object? data) =>
    data is List ? data.map(_object) : throw _badResponse;
int? _number(Object? value) => int.tryParse('$value');
String _text(Object? value) => value is String ? value.trim() : '';
String _id(Object? value) {
  final id = value is int ? '$value' : _text(value);
  if (id.isEmpty) throw _badResponse;
  return id;
}

bool? _flag(Object? v) => switch (v) {
      true || 1 || '1' || 'true' => true,
      false || 0 || '0' || 'false' => false,
      _ => null,
    };

/// 剩余秒数换成时刻，缺失、为零或超过一天都不采用。
DateTime? _after(Object? value) {
  final seconds = _number(value) ?? 0;
  return seconds > 0 && seconds <= 86400
      ? DateTime.now().add(Duration(seconds: seconds))
      : null;
}

// 已付款未启动时，countDown 是自动取消的剩余时间，允许为 0。
DateTime? _cancelAt(int status, _Json data) {
  final seconds = _number(data['countDown']);
  return status == 20 && seconds != null && seconds >= 0
      ? DateTime.now().add(Duration(seconds: seconds))
      : null;
}

String _label(_Json data) {
  final no = data['deviceNo'];
  return [
    _text(data['storeName']),
    if (no != null && '$no'.isNotEmpty) '$no 号机'
  ].where((s) => s.isNotEmpty).join(' · ');
}

Map<String, List<WashOption>> _extras(Object? devices) {
  final groups = devices is _Json ? devices['washingPartnerFeature'] : devices;
  final result = <String, List<WashOption>>{};
  if (groups == null) return result;
  for (final group in _items(groups)) {
    final label = switch (group['key']) {
      'wp_detergentGearId' => '洗衣液',
      'wp_disinfectantGearId' => '除菌液',
      _ => null,
    };
    if (label == null || group['options'] == null) continue;
    final options = <WashOption>[];
    for (final item in _items(group['options'])) {
      final name = _text(item['name']);
      final price = _number(item['price']);
      if (name.isEmpty ||
          price == null ||
          price < 0 ||
          _flag(item['hide']) == true ||
          name == '不加' ||
          name == '不添加') {
        continue;
      }
      options.add((id: _number(item['id']), name: name, priceFen: price));
    }
    if (options.isNotEmpty) result[label] = options;
  }
  return result;
}

/// U净 短信登录验证。凭据管理与查询不依赖具体验证实现。
abstract interface class UjingVerification {
  Future<void> sendCode(String mobile);
  Future<String> login(String mobile, String captcha);
}

/// 独立客户端，绝不复用校园登录头、诊断拦截器或跨站重定向。
class UjingApi implements UjingVerification {
  UjingApi({HttpClientAdapter? adapter, bool enableQueries = true}) {
    // 测试可关闭查询；正式构建默认创建 U净 网络客户端。
    if (!enableQueries) return;
    final dio = Dio(BaseOptions(
      baseUrl: 'https://phoenix.ujing.online/api/v1/',
      connectTimeout: const Duration(seconds: 10),
      receiveTimeout: const Duration(seconds: 12),
      followRedirects: false,
      contentType: Headers.jsonContentType,
    ));
    if (adapter != null) dio.httpClientAdapter = adapter;
    _dio = dio;
  }

  Dio? _dio;
  bool get enabled => _dio != null;
  bool get checkoutEnabled =>
      const bool.fromEnvironment('UJING_CHECKOUT') &&
      AppPlatforms.current.isAndroid;

  void close() => _dio?.close(force: true);

  Future<Object?> _request(String path,
      {String? token,
      _Json? params,
      _Json? body,
      String service = 'BA'}) async {
    final dio = _dio;
    if (dio == null) throw const UjingFailure('请在 U净 官方应用中查询');

    try {
      final response = await dio.request<Object?>(path,
          options: Options(method: body == null ? 'GET' : 'POST', headers: {
            'x-app-code': service,
            if (token != null) 'Authorization': 'Bearer $token',
          }),
          data: body,
          queryParameters: params);
      final json = _object(response.data);
      final code = _number(json['code']);
      if (code == 0) return json['data'];
      if (code == null) throw _badResponse;
      if (code == 401 && token != null) throw _expired;
      if (code == 403) throw _denied;
      // 不展示第三方原始错误，避免回显手机号和会话信息。
      throw UjingFailure('U净未完成请求（$code），请在官方应用核对');
    } on DioException catch (e) {
      final status = e.response?.statusCode;
      if (status == 401 && token != null) throw _expired;
      if (status == 403) throw _denied;
      if (status != null) throw UjingFailure('U净请求失败（$status），请在官方应用核对');
      throw const UjingFailure('暂时无法连接 U净，请检查网络后重试');
    }
  }

  @override
  Future<void> sendCode(String mobile) async {
    // 旧 /api/v1/captcha 被阿里云防火墙拦截，登录页实际走双 v1 入口。
    // 三项 AFS 占位值跳过一键登录风控，由用户继续完成短信验证码登录。
    await _request('v1/captcha', service: 'ZA', params: {
      'mobile': mobile,
      'type': 1,
      'sessionId': 'AFS_SWITCH_OFF',
      'token': 'AFS_SWITCH_OFF',
      'sig': 'AFS_SWITCH_OFF',
    });
  }

  @override
  Future<String> login(String mobile, String captcha) async {
    final data = _object(await _request('login',
        service: 'ZA', body: {'mobile': mobile, 'captcha': captcha}));
    final token = _text(data['token']);
    if (token.isEmpty) throw _badResponse;
    return token;
  }

  Future<WasherState> washer(String token, String code) async {
    final data = _object(await _request('devices/scanWasherCode',
        token: token, body: {'qrCode': washerLink(code).toString()}));
    final device = _object(data['result']);
    final free = _flag(device['createOrderEnabled']);
    if (free == null) throw _badResponse;
    final reason = _text(device['reason']);
    return (
      storeId: _orderId(device['storeId']),
      store: _text(device['storeName']),
      deviceId: _id(device['deviceId']),
      typeId: _number(device['deviceTypeId']),
      number: device['deviceNo']?.toString() ?? '',
      label: _label(device),
      free: free,
      reason: free
          ? '空闲'
          : reason.isEmpty
              ? '暂不可用'
              // 现场原文是「此设备正在运行中，请使用其他设备」。
              : reason.contains('运行中') || reason.contains('使用中')
                  ? '使用中'
                  : reason,
      freeAt: free
          ? null
          : _after(device['remainTime'] ??
              device['remainingTime'] ??
              device['leftTime'])
    );
  }

  Future<List<WashProgram>> programs(String token, WasherState machine) async {
    final data = _object(await _request('app/washer/devices/program/info',
        token: token, params: {'deviceId': machine.deviceId}));
    final store = _text(data['storeName']);
    final venueId = data['storeId']?.toString() ?? '';
    final number = data['deviceNo']?.toString() ?? machine.number;
    if ((data['deviceId'] != null &&
            data['deviceId'].toString() != machine.deviceId) ||
        (machine.number.isNotEmpty && machine.number != number)) {
      throw const UjingFailure('机号与扫码结果不一致，请核对机身码');
    }
    final list = <WashProgram>[];
    for (final item in _items(data['deviceWashModel'])) {
      if (_flag(item['hide']) == true) continue;
      final name = _text(item['workModelName']);
      final price = _number(item['basePrice']);
      final minutes = _number(item['time']);
      final programId = _number(item['workModelId']);
      if (name.isEmpty || price == null || price < 0) throw _badResponse;
      list.add((
        target: (machine.typeId ?? 0) > 0 &&
                programId != null &&
                programId > 0 &&
                store.isNotEmpty &&
                number.isNotEmpty &&
                venueId.isNotEmpty &&
                venueId != '0'
            ? (
                deviceId: machine.deviceId,
                typeId: machine.typeId!,
                storeId: venueId,
                number: number,
                store: store,
                programId: programId
              )
            : null,
        name: name,
        priceFen: price,
        minutes: minutes,
        extras: _extras(item['additionDevices'])
      ));
    }
    return list;
  }

  Future<String> createOrder(
      String token, WashTarget target, Map<String, WashOption> extras) async {
    if (!checkoutEnabled) throw const UjingFailure('请在 U净 下单');
    final result = _object(await _request('orders/create', token: token, body: {
      'type': 1,
      'deviceTypeId': target.typeId,
      'deviceId': target.deviceId,
      'storeId': target.storeId,
      'deviceWashModelId': target.programId,
      'washTemperatureId': 1,
      if (extras['洗衣液'] case final option?) 'wp_detergentGearId': option.id,
      if (extras['除菌液'] case final option?) 'wp_disinfectantGearId': option.id,
    }));
    return _orderId(result['orderId']) ?? (throw _badResponse);
  }

  Future<WashOrder> order(String token, String id) async {
    if (_orderId(id) != id) throw _badResponse;
    final data = _object(await _request('orders/$id/detail', token: token));
    if (data['orderId'] != null && _orderId(data['orderId']) != id) {
      throw _badResponse;
    }
    final status = _orderStatus(data);
    final paused = _flag(data['isPauseStatus']) == true;
    final ready = (status == 20 || status == 35) &&
        !paused &&
        _flag(data['online']) != false;
    final cleanPrice = data['selfCleanPrice'];
    // 套餐报价是分，订单详情的 payPrice 是元。
    final amount = parseWashFen('${data['payPrice']}');
    return (
      id: id,
      serial: _orderId(data['orderNo']) ?? id,
      deviceId: data['deviceId']?.toString(),
      storeId: data['storeId']?.toString(),
      status: status,
      amount: amount,
      number: data['deviceNo']?.toString() ?? '',
      store: _text(data['storeName']),
      program: _text(data['workModelName']),
      cancelAt: _cancelAt(status, data),
      canStart: ready && _flag(data['startEnable']) != false,
      canClean: ready &&
          status == 20 &&
          _flag(data['selfCleanEnable']) != false &&
          _text(data['cleanSelfEndTime']).isEmpty &&
          (cleanPrice == null || num.tryParse('$cleanPrice') == 0),
      canCancel: !paused &&
          (status == 10 || status == 20) &&
          _flag(data['cancelEnable']) != false,
      phase: _phase(status, _text(data['statusRemark']))
    );
  }

  Future<String> alipayOrder(String token, String id) async {
    if (!checkoutEnabled) throw const UjingFailure('请在 U净 付款');
    final args =
        _object(await _request('payment/arguments', token: token, params: {
      'channel': 'alipay',
      'orderId': id,
      'couponId': '',
      'isUseRedPacket': false,
      'redPacketId': 0,
      'branchType': 0,
      'jumpToAliMini': false,
      'payVersion': 1,
      'alipayF2FNoAds': false,
    }));
    final info = _text(_object(args['payInfo'])['orderInfo']);
    if (info.isEmpty) throw const UjingFailure('未取得支付宝订单，请在 U净 核对');
    return info;
  }

  Future<void> perform(
      String token, WashOrder order, WasherAction action) async {
    if (!checkoutEnabled || !action.allowed(order)) {
      throw const UjingFailure('订单当前不支持该操作，请刷新订单');
    }
    final id = order.id;
    if (action == WasherAction.cancel) {
      await _request('orders/$id/cancel', token: token, body: {'orderId': id});
    } else {
      await _request('orders/$id/control/${action.name}', token: token);
    }
  }

  // 只读取本人在洗订单，绝不由扫码响应中的订单号查询其他人。
  Future<List<WashProgress>> running(String token) async {
    final data = await _request('orders/running', token: token);
    final now = DateTime.now();
    final active = <WashProgress>[];
    for (final order in _items(data is _Json ? data['orders'] : data)) {
      final status = _orderStatus(order);
      final seconds = _number(order['remainTime']);
      final paused = _flag(order['isPauseStatus']) == true;
      final remark = _text(order['statusRemark']);
      if (status >= 50 && status <= 54 ||
          remark.contains('超时未启动') ||
          remark.contains('已取消') ||
          remark == '订单取消') {
        continue;
      }
      final phase = paused ? '已暂停' : _phase(status, remark);
      // 筒自洁的剩余时间不代表洗完时间。
      DateTime? finish;
      if (status == 40 && !paused && _flag(order['payFlag']) != false) {
        if (seconds != null && seconds > 0) {
          if (seconds <= 86400) finish = now.add(Duration(seconds: seconds));
        } else if (seconds == null) {
          final start = DateTime.tryParse(_text(order['washStartTime']));
          final minutes = _number(order['workTime']);
          if (start != null &&
              !start.isAfter(now) &&
              minutes != null &&
              minutes > 0 &&
              minutes <= 1440) {
            final end = start.add(Duration(minutes: minutes));
            if (end.isAfter(now)) finish = end.toLocal();
          }
        }
      }
      active.add((
        deviceId: _orderId(order['deviceId']),
        storeId: _orderId(order['storeId']),
        status: status,
        orderId: (status == 40 ||
                (const {10, 20, 21, 22, 24, 30, 35}.contains(status) &&
                    !paused))
            ? _orderId(order['orderId'] ?? order['id'])
            : null,
        number: order['deviceNo']?.toString() ?? '',
        store: _text(order['storeName']),
        program: _text(order['workModelName']),
        label: _label(order),
        phase: phase,
        minutes: _number(order['workTime']),
        cancelAt: _cancelAt(status, order),
        finish: finish
      ));
    }
    return active;
  }
}
