import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';

import '../../platform/contracts/secure_store.dart';
import 'dorm_platform.dart';
import 'water_service.dart';

typedef _Json = Map<String, dynamic>;
typedef _Bill = ({String id, String device, int fen, DateTime at});

/// 已经发送过控制请求，不能将连接中断当成设备未启动。
class WaterUnconfirmed extends WaterFailure {
  const WaterUnconfirmed(super.message);
}

/// 设备控制会话独立于校园与 U净。仅在具备接入配置的构建中启用。
class Life798 implements WaterService {
  static String key(int account) => 'life798_session_$account';

  static Life798? configured(int account, bool Function() current) {
    const gateway = String.fromEnvironment('LIFE798_GATEWAY');
    const salt = String.fromEnvironment('LIFE798_APP_SIGN_SALT');
    final uri = Uri.tryParse(gateway);
    if (uri == null ||
        uri.scheme != 'https' ||
        !uri.host.endsWith('.hnkzy.com') ||
        uri.userInfo.isNotEmpty ||
        uri.hasQuery ||
        uri.hasFragment ||
        salt.isEmpty) {
      return null;
    }
    return Life798(account, current, gateway, salt);
  }

  Life798(this._account, this._current, String gateway, this._salt,
      {HttpClientAdapter? adapter, AppSecretStore? storage})
      : _storage = storage ?? AppSecretStore.current(),
        _dio = Dio(BaseOptions(
            baseUrl: gateway.endsWith('/') ? gateway : '$gateway/',
            followRedirects: false,
            connectTimeout: const Duration(seconds: 10),
            receiveTimeout: const Duration(seconds: 12),
            headers: {
              'ApplicationType': '1,1',
              'VersionCode': '3.1.9',
              'Accept-Language': 'zh-Hans-CN;q=1',
              'Cache-Control': 'no-store'
            },
            contentType: Headers.jsonContentType)) {
    if (adapter != null) _dio.httpClientAdapter = adapter;
  }

  final int _account;
  final bool Function() _current;
  final AppSecretStore _storage;
  final Dio _dio;
  final String _salt;
  String? _token;
  String _tail = '';
  bool _busy = false;
  String? _device;
  DateTime? _since;
  Set<String> _previous = {};
  bool _stopSent = false;
  bool _uncertain = false;
  bool get uncertain => _uncertain;
  bool _closed = false;
  String? get device => _device;
  bool get stopping => _stopSent;
  bool get active => !_closed && _current();
  void close() {
    _closed = true;
    _dio.close(force: true);
  }

  void _check() {
    if (!active) throw const WaterFailure('校园登录状态已变化');
  }

  Future<Object?> _request(String path,
      {_Json? body,
      _Json? query,
      bool login = false,
      bool command = false}) async {
    _check();
    final token = _token;
    if (!login && token == null) throw const WaterFailure('请先绑定慧生活798');
    Object? data;
    try {
      final response = await _dio.request<Object?>(path,
          data: body,
          queryParameters: query,
          options: Options(
              method: body == null ? 'GET' : 'POST',
              headers: {if (!login) 'Authorization': token}));
      data = response.data;
    } on DioException {
      if (command) throw const WaterUnconfirmed('未确认设备响应，请查看机器，必要时按退出结算');
      throw const WaterFailure('慧生活798 连接失败，请稍后重试');
    }
    _check();
    if (!login && token != _token) throw const WaterFailure('慧生活798 账号已切换');
    final code = data is _Json ? int.tryParse('${data['code']}') : null;
    if (code == null) {
      if (command) throw const WaterUnconfirmed('设备响应无法确认，请在机身上检查');
      throw const WaterFailure('慧生活798 返回数据不完整');
    }
    if (code == 0) return (data as _Json)['data'];
    if ((code == -99 || code == -21) && !login) {
      await _forget();
      throw const WaterSessionExpired();
    }
    throw WaterFailure(switch (code) {
      -88 || -87 => '请先在慧生活798 确认代扣协议',
      -52 => '账号欠费，请在慧生活798 充值',
      -20 => '请在慧生活798 绑定一卡通',
      -19 => '设备正在准备，请稍后查看',
      -82 => '请先在慧生活798 完成付款',
      _ => '慧生活798 未受理请求（$code）',
    });
  }

  String? _challenge;
  String? answer;
  Future<Uint8List> captcha() async {
    _check();
    const chars =
        'abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789';
    final rng = Random.secure();
    final id =
        List.generate(10, (_) => chars[rng.nextInt(chars.length)]).join();
    _challenge = null;
    answer = null;
    try {
      final response = await _dio.get<List<int>>('captcha/',
          queryParameters: {
            's': id,
            'r': DateTime.now().millisecondsSinceEpoch
          },
          options: Options(responseType: ResponseType.bytes));
      _check();
      if (response.data?.isNotEmpty != true) {
        throw const WaterFailure('图形验证码为空');
      }
      _challenge = id;
      return Uint8List.fromList(response.data!);
    } on DioException {
      throw const WaterFailure('无法加载图形验证码');
    }
  }

  @override
  Future<void> sendCode(String phone) async {
    if (_challenge == null || (answer ?? '').trim().isEmpty) {
      throw const WaterFailure('请填写图形验证码');
    }
    await _request('acc/login/code',
        body: {'un': phone, 'authCode': answer!.trim(), 's': _challenge},
        login: true);
    _challenge = null;
    answer = null;
  }

  @override
  Future<void> bind(String phone, String code) async {
    if (_device != null) throw const WaterFailure('请先核对上次接水结果');
    final sign =
        md5.convert(utf8.encode('authCode=$code&un=$phone$_salt')).toString();
    final data = await _request('acc/login',
        body: {'un': phone, 'authCode': code},
        query: {'sign': sign},
        login: true);
    final al = data is _Json ? data['al'] : null;
    final token = al is _Json ? al['token'] : null;
    if (token is! String || token.isEmpty) {
      throw const WaterFailure('慧生活798 未返回会话');
    }
    final tail = phone.substring(phone.length - 4);
    await _save(tail, token);
    _token = token;
    _tail = tail;
  }

  Future<void> _save(String tail, String token) async {
    _check();
    final value = jsonEncode({
      'tail': tail,
      'token': token,
      if (_device != null) ...{
        'device': _device,
        'since': _since!.millisecondsSinceEpoch,
        'previous': _previous.toList(),
        'stop': _stopSent,
      }
    });
    try {
      await _storage.write(key(_account), value);
      if (!_current() && await _storage.read(key(_account)) == value) {
        await _storage.delete(key(_account));
      }
    } catch (_) {
      throw const WaterFailure('无法安全保存慧生活798 会话');
    }
    _check();
  }

  Future<void> _forget() async {
    _token = null;
    _device = null;
    _stopSent = false;
    try {
      await _storage.delete(key(_account));
    } catch (_) {
      throw const WaterFailure('清除慧生活798 登录失败');
    }
  }

  @override
  Future<void> unbind() async {
    if (_busy || _device != null) throw const WaterFailure('接水还没结算，请先核对机器');
    await _forget();
  }

  @override
  Future<WaterAccount?> account() async {
    if (_token == null) {
      try {
        final value = await _storage.read(key(_account));
        if (value == null) return null;
        final session = jsonDecode(value) as _Json;
        _tail = session['tail'] as String;
        _device = session['device'] as String?;
        if (_device != null) {
          _since = DateTime.fromMillisecondsSinceEpoch(session['since'] as int);
          _previous = (session['previous'] as List).cast<String>().toSet();
          _stopSent = session['stop'] as bool;
          _uncertain = true;
        }
        _token = session['token'] as String;
      } catch (_) {
        throw const WaterFailure('无法读取慧生活798 登录信息');
      }
    }
    final data = await _request('acc/wallet/owner');
    final wallets = <_Json>[
      if (data is _Json && data['aw'] is _Json) data['aw'] as _Json,
      if (data is _Json && data['eps'] is List)
        ...(data['eps'] as List).whereType<_Json>(),
    ];
    final wallet = wallets.singleOrNull;
    final amount = wallet?['total'] ?? wallet?['olCash'] ?? wallet?['balance'];
    final balance = double.tryParse('$amount');
    return (
      phoneTail: _tail,
      balanceFen:
          balance != null && balance.isFinite ? (balance * 100).round() : null,
      todayCount: 0,
      todayFen: 0
    );
  }

  Future<List<_Json>> _bills() async {
    final data =
        await _request('bill/lst-owner', query: {'page': 0, 'size': 20});
    final items = data is _Json
        ? data['records'] ?? data['items'] ?? data['list'] ?? data['content']
        : data;
    if (items is! List) throw const WaterFailure('无法核对慧生活798 账单');
    return items
        .whereType<_Json>()
        .where((r) => '${r['type']}' == '91')
        .toList();
  }

  Iterable<_Bill> _completed(List<_Json> rows) sync* {
    for (final r in rows) {
      if ('${r['status']}' != '3' || '${r['cata']}' != '6') continue;
      final dev = r['dev'], detail = r['data'];
      final did = (dev is _Json ? dev['id'] : null) ??
          r['did'] ??
          r['deviceId'] ??
          r['device_id'] ??
          (detail is _Json
              ? detail['did'] ?? detail['deviceId'] ?? detail['device_id']
              : null);
      final id = r['id'];
      final time = int.tryParse('${r['ctime'] ?? r['utime']}');
      final payment = double.tryParse('${r['payment']}');
      if (id == null ||
          id.toString().isEmpty ||
          did == null ||
          time == null ||
          time <= 0 ||
          time > 8640000000000000 ||
          payment == null ||
          !payment.isFinite ||
          payment < 0) {
        continue;
      }
      yield (
        id: '$id',
        device: '$did',
        at: DateTime.fromMillisecondsSinceEpoch(
            time < 10000000000 ? time * 1000 : time),
        fen: (payment * 100).round()
      );
    }
  }

  @override
  Future<List<WaterRecord>> records() async => [
        for (final row in _completed(await _bills()))
          (
            at: row.at,
            place: '慧生活798 · 尾号 ${deviceTail(row.device)}',
            paidFen: row.fen
          )
      ];

  @override
  Future<void> start(String code, {bool Function()? present}) async {
    if (_busy || _device != null) throw const WaterFailure('有未核对的接水请求，不能重复启动');
    if (!RegExp(r'^[0-9]{15}$').hasMatch(code)) {
      throw const WaterFailure('请扫描饮水机屏幕码');
    }
    _busy = true;
    try {
      final baseline = await _bills();
      _previous = {
        for (final row in baseline)
          if (row['id'] != null) '${row['id']}'
      };
      _since = DateTime.now();
      _uncertain = false;
      _device = code;
      try {
        // 先落盘，应用在控制请求发出后退出也不能重复启动。
        await _save(_tail, _token!);
        if (present?.call() == false) {
          throw const WaterFailure('已离开接水页面，未发送启动请求');
        }
        await _request('dev/start',
            query: {'did': code, 'upgrade': true, 'ptype': 91, 'rcp': false},
            command: true);
      } on WaterUnconfirmed {
        _uncertain = true;
        rethrow;
      } on WaterFailure {
        _device = null;
        if (active && _token != null) await _save(_tail, _token!);
        rethrow;
      }
    } finally {
      _busy = false;
    }
  }

  @override
  Future<WaterReceipt?> stop(String code) async {
    if (_busy || _device != code || _stopSent) {
      throw const WaterFailure('请在机器上核对并退出结算');
    }
    _busy = true;
    try {
      WaterUnconfirmed? failure;
      try {
        await _request('dev/end',
            query: {'did': code, 'rcp': false}, command: true);
      } on WaterUnconfirmed catch (e) {
        failure = e;
      }
      _stopSent = true;
      if (_token case final token?) await _save(_tail, token);
      if (failure != null) throw failure;
      return null;
    } finally {
      _busy = false;
    }
  }

  @override
  Future<WaterReceipt?> progress(String code) async {
    if (_token == null) throw const WaterSessionExpired();
    if (_device != code) throw const WaterFailure('未找到这台机器的接水请求');
    final bills = await _bills();
    if (_device != code || _busy) return null;
    for (final row in _completed(bills)) {
      if (row.device == code &&
          !_previous.contains(row.id) &&
          !row.at.isBefore(_since!.subtract(const Duration(seconds: 1)))) {
        await confirmStopped();
        return (paidFen: row.fen, milliliters: null, balanceFen: null);
      }
    }
    return null;
  }

  /// 仅在用户现场确认已结束或账单匹配后清除本机待核对状态。
  Future<void> confirmStopped() async {
    if (_busy) throw const WaterFailure('正在处理设备请求');
    if (_device == null) return;
    _busy = true;
    final code = _device;
    _device = null;
    try {
      await _save(_tail, _token!);
      _stopSent = false;
    } on WaterFailure {
      _device = code;
      rethrow;
    } finally {
      _busy = false;
    }
  }

  @override
  Future<Uri> topUp(int fen) => throw const WaterFailure('请在慧生活798 充值');
  @override
  Uri? get support => null;
}
