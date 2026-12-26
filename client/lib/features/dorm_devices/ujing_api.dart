import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';

class UjingFailure implements Exception {
  const UjingFailure(this.message, {this.expired = false});
  final String message;
  final bool expired;
}

typedef WasherState = ({
  String deviceId,
  String label,
  bool free,
  String reason
});
typedef WashProgram = ({String name, int priceFen, int? minutes});
typedef LaundryRoom = ({String id, String name, int? free, int? total});
typedef WasherType = ({String typeId, String name, int? free, int? total});
typedef WashProgress = ({String label, String phase, DateTime? finish});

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

String _label(_Json data) {
  final no = data['deviceNo'];
  return [
    _text(data['storeName']),
    if (no != null && '$no'.isNotEmpty) '$no 号机'
  ].where((s) => s.isNotEmpty).join(' · ');
}

(int?, int?) _counts(Object? available, Object? count) {
  final free = _number(available), total = _number(count);
  if (free == null || total == null || free < 0 || total < free) {
    return (null, null);
  }
  return (free, total);
}

/// 授权后由官方验证组件完成验证并返回会话。凭据管理与查询不依赖验证实现。
abstract interface class UjingVerification {
  Future<void> sendCode(String mobile);
  Future<String> login(String mobile, String captcha);
}

/// 独立客户端，绝不复用校园登录头、诊断拦截器或跨站重定向。
class UjingApi implements UjingVerification {
  UjingApi({HttpClientAdapter? adapter, bool enableQueries = true}) {
    // 测试可关闭查询。发布和性能分析构建始终不创建 U净 网络客户端。
    if (!kDebugMode || !enableQueries) return;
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

  void close() => _dio?.close(force: true);

  Future<Object?> _request(String path,
      {String? token,
      _Json? params,
      _Json? body,
      String service = 'BA'}) async {
    final dio = _dio;
    if (dio == null) throw const UjingFailure('请在 U净 官方应用中查询');
    const denied = UjingFailure('U净未允许此次访问，请使用官方入口');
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
      if (code == 403) throw denied;
      // 不展示第三方原始错误，避免回显手机号和会话信息。
      throw UjingFailure('U净未完成请求（$code），请在官方应用核对');
    } on DioException catch (e) {
      final status = e.response?.statusCode;
      if (status == 401 && token != null) throw _expired;
      if (status == 403) throw denied;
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
      deviceId: _id(device['deviceId']),
      label: _label(device),
      free: free,
      reason: free
          ? '空闲'
          : reason.isEmpty
              ? '暂不可用'
              : reason
    );
  }

  // 固定校区中心与校园猫地图一致。附近门店包含校外点位，不取用户定位。
  Future<List<LaundryRoom>> rooms(String token) async {
    final data = _object(
        await _request('stores/near', token: token, service: 'ZA', params: {
      'lat': 41.72732,
      'lont': 123.490978,
      'scope': 2000,
      'page': 1,
      'size': 100,
      'mode': 'BA'
    }));
    final result = <LaundryRoom>[];
    for (final room in _items(data['storeList'])) {
      final types =
          _items(room['storeInfo']).where((t) => _number(t['category']) == 1);
      if (types.isEmpty) continue;
      int? free = 0, total = 0;
      for (final type in types) {
        final (f, n) = _counts(type['access'], type['num']);
        if (f == null || n == null) {
          free = null;
          total = null;
          break;
        }
        free = free! + f;
        total = total! + n;
      }
      final name = _text(room['name']);
      if (name.isEmpty) throw _badResponse;
      result.add((id: _id(room['id']), name: name, free: free, total: total));
    }
    return result;
  }

  Future<List<WasherType>> types(String token, String storeId) async {
    final data = _object(await _request('app/washer/store/info',
        token: token, params: {'storeId': storeId}));
    return _items(data['deviceTags']).map((tag) {
      final (free, total) = _counts(tag['idleNum'], tag['totalNum']);
      return (
        typeId: _id(tag['deviceTypeId']),
        name: _text(tag['deviceTypeName']),
        free: free,
        total: total
      );
    }).toList();
  }

  Future<List<WashProgram>> programs(String token,
      {String? deviceId, String? storeId, String? typeId}) async {
    final data = _object(await _request('app/washer/devices/program/info',
        token: token,
        params: deviceId != null
            ? {'deviceId': deviceId}
            : {'storeId': storeId, 'deviceTypeId': typeId}));
    final list = <WashProgram>[];
    for (final item in _items(data['deviceWashModel'])) {
      if (_flag(item['hide']) == true) continue;
      final name = _text(item['workModelName']);
      final price = _number(item['basePrice']);
      final minutes = _number(item['time']);
      if (name.isEmpty || price == null || price < 0) throw _badResponse;
      list.add((name: name, priceFen: price, minutes: minutes));
    }
    return list;
  }

  // 只读取本人在洗订单，绝不由扫码响应中的订单号查询其他人。
  Future<List<WashProgress>> running(String token) async {
    final data = await _request('orders/running', token: token);
    final now = DateTime.now();
    return _items(data is _Json ? data['orders'] : data).map((order) {
      final status = _number(order['status']);
      if (status == null) throw _badResponse;
      final seconds = _number(order['remainTime']);
      final paused = _flag(order['isPauseStatus']) == true;
      final remark = _text(order['statusRemark']);
      final phase = paused
          ? '已暂停'
          : switch (status) {
              10 => '已预约',
              17 => '支付中',
              20 => '已支付',
              21 => '启动中',
              30 => '筒自洁中',
              40 => '洗衣中',
              _ => remark.isEmpty ? '请在 U净 查看' : remark,
            };
      // 筒自洁的剩余时间不代表洗完时间。
      final finish = status == 40 &&
              !paused &&
              seconds != null &&
              seconds > 0 &&
              seconds <= 86400
          ? now.add(Duration(seconds: seconds))
          : null;
      return (label: _label(order), phase: phase, finish: finish);
    }).toList();
  }
}
