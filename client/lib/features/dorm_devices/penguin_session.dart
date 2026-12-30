import 'dart:convert';

import 'package:flutter/foundation.dart';

import '../../platform/contracts/secure_store.dart';
import 'penguin_api.dart';
import 'penguin_captcha.dart';
import 'penguin_gateway.dart';
import 'penguin_location.dart';
import 'penguin_protocol.dart';

class PenguinProfile {
  const PenguinProfile({required this.maskedPhone, required this.name});
  final String maskedPhone;
  final String name;
}

/// 胖乖账号与当前校园账号、会话代次绑定。令牌只存系统安全存储。
class PenguinSession extends ChangeNotifier {
  PenguinSession({
    required this.account,
    required this.isCurrent,
    PenguinGateway? gateway,
    AppSecretStore? secrets,
    PenguinCaptchaVerifier? captcha,
    PenguinLocator? locate,
  })  : _gateway = gateway ?? PenguinGateway(),
        _secrets = secrets ?? AppSecretStore.current(),
        _captcha = captcha ?? verifyPenguinCaptcha,
        _locate = locate ?? currentPenguinPosition;

  static String key(int account) => 'penguin_session_$account';

  final int account;
  final bool Function() isCurrent;
  final PenguinGateway _gateway;
  final AppSecretStore _secrets;
  final PenguinCaptchaVerifier _captcha;
  final PenguinLocator _locate;

  String? _token;
  PenguinProfile? _profile;
  PenguinApi? _api;
  DryerOrder? _pending;
  bool _disposed = false;
  bool _loading = true;
  bool _loaded = false;
  String? _loadError;
  Future<void>? _loadingFuture;

  bool get active => !_disposed && isCurrent();

  // 平台返回的显示名有可能回显凭据，调用者不需要获取令牌。
  String redactCredential(String text) {
    final token = _token;
    if (token == null || token.isEmpty) return text;
    return text.replaceAll(
        RegExp(RegExp.escape(token), caseSensitive: false), '…');
  }

  bool get loading => _loading;
  bool get ready => _loaded || _loadError != null;
  bool get signedIn => _api != null;
  PenguinProfile? get profile => _profile;
  PenguinApi? get api => _api;
  String? get loadError => _loadError;

  Future<void> init() => _loadingFuture ??= _load();

  Future<void> retryLoad() {
    _loaded = false;
    _loadError = null;
    _loadingFuture = null;
    return init();
  }

  Future<void> _load() async {
    if (!active) {
      _loading = false;
      return;
    }
    _loading = true;
    _loadError = null;
    if (active) notifyListeners();
    try {
      final raw = await _secrets.read(key(account));
      if (!active) return;
      if (raw != null) {
        final record = _decode(raw);
        if (record == null) {
          await _secrets.delete(key(account));
          if (!active) return;
        } else {
          _install(record.token, record.profile);
        }
      }
      _loaded = true;
    } catch (_) {
      _loaded = false;
      _loadError = '无法读取本机胖乖登录信息，请重试';
    } finally {
      _loading = false;
      if (active) notifyListeners();
    }
  }

  ({String token, PenguinProfile profile})? _decode(String raw) {
    try {
      final json = jsonDecode(raw);
      if (json is! Map) return null;
      final token = json['token'];
      final masked = json['masked'];
      final name = json['name'];
      if (token is! String ||
          token.isEmpty ||
          token.length > 512 ||
          masked is! String ||
          !RegExp(r'^1\d{2}\*{4}\d{4}$').hasMatch(masked) ||
          name is! String ||
          name.length > 80) {
        return null;
      }
      return (
        token: token,
        profile: PenguinProfile(maskedPhone: masked, name: name.trim())
      );
    } on FormatException {
      return null;
    }
  }

  void _install(String token, PenguinProfile profile) {
    _token = token;
    _profile = profile;
    _api = _makeApi(token);
  }

  PenguinApi _makeApi(String token) {
    final api = PenguinApi(
      request: (call) => _gateway.post(
        call.path,
        call.fields,
        token: token,
        risk: call.risk,
      ),
      isCurrent: () => active && _token == token,
      locate: _locate,
      onSessionExpired: () => _expire(token),
    );
    api.pending = _pending;
    _pending = null;
    return api;
  }

  void _requireActive() {
    if (!active) {
      throw const PenguinFailure('校园账号已切换，请退出后重新进入',
          kind: PenguinFailureKind.accountChanged);
    }
  }

  Object? _data(Map<String, dynamic> reply) {
    final code = reply['code'];
    if (code == 0) return reply['data'];
    if (code == 2 || code == '2') {
      throw const PenguinFailure('登录状态已过期，请重新登录胖乖生活',
          kind: PenguinFailureKind.sessionExpired, code: '2');
    }
    throw PenguinFailure(
      penguinNotice(reply['msg']) ?? '胖乖生活未完成请求，请稍后再试',
      code: code == null ? null : '$code',
    );
  }

  Future<void> _human(String phone, {required bool dark}) async {
    _requireActive();
    final need =
        _data(await _gateway.post('/common/isNeedCaptcha', {'phone': phone}));
    _requireActive();
    if (need != true) return;
    final validate = await _captcha(dark: dark);
    _requireActive();
    if (validate == null || validate.isEmpty) {
      throw const PenguinFailure('没有完成人机验证',
          kind: PenguinFailureKind.cancelled);
    }
    _data(await _gateway.post('/captcha/checkCaptcha', {
      'suitScene': '3',
      'userPhone': phone,
      'validate': validate,
    }));
    _requireActive();
  }

  Future<void> sendCode(String phone, {required bool dark}) async {
    _requireActive();
    await _human(phone, dark: dark);
    _data(await _gateway
        .post('/common/sms/sendCode', {'phone': phone, 'template': 'reg'}));
    _requireActive();
  }

  Future<void> signIn(String phone, String code, {required bool dark}) async {
    _requireActive();
    await _human(phone, dark: dark);
    final reply = await _gateway.post('/user/reg', {
      'channel': penguinChannel,
      'phone': phone,
      'verify': code,
    });
    _requireActive();
    final login = _data(reply);
    if (login is! Map) {
      throw const PenguinFailure('胖乖生活返回的登录信息不完整',
          kind: PenguinFailureKind.invalidResponse);
    }
    // 平台要求关联时，即使同时返回令牌也不能作为已绑定账号登录。
    const unlinked = PenguinFailure(
      '仅支持已绑定微信或支付宝的胖乖生活账号，请换用已绑定账号的手机号。',
      kind: PenguinFailureKind.binding,
      code: 'bindRequired',
    );
    if (login['forcedBind'] == true) throw unlinked;
    final token = login['token'];
    if (token is! String || token.trim().isEmpty || token.length > 512) {
      throw const PenguinFailure('胖乖生活返回的登录信息不完整',
          kind: PenguinFailureKind.invalidResponse);
    }
    final infoReply = await _gateway.post('/user/info', const {}, token: token);
    _requireActive();
    final info = _data(infoReply);
    if (info is! Map) {
      throw const PenguinFailure('胖乖生活返回的账号信息不完整',
          kind: PenguinFailureKind.invalidResponse);
    }
    if (info['forcedBind'] == true) throw unlinked;
    if (login['forcedBind'] != false && info['forcedBind'] != false) {
      throw const PenguinFailure(
        '无法确认胖乖生活账号的绑定状态，请核对手机号后重试。',
        kind: PenguinFailureKind.binding,
        code: 'bindUnknown',
      );
    }
    final maskedPhone = '${phone.substring(0, 3)}****${phone.substring(7)}';
    final boundPhone = info['phone']?.toString().trim();
    if (boundPhone != null) {
      final number = boundPhone
          .replaceAll(RegExp(r'[ -]'), '')
          .replaceFirst(RegExp(r'^\+86'), '');
      if (number != phone && number != maskedPhone) {
        throw const PenguinFailure('胖乖生活返回的手机号不一致，请核对号码后重试',
            kind: PenguinFailureKind.binding, code: 'phoneMismatch');
      }
    }
    final rawName = info['userName'];
    final name = rawName is String ? rawName.trim() : '';
    final profile = PenguinProfile(
      maskedPhone: maskedPhone,
      name: name.length > 80 ? '' : name,
    );
    try {
      await _secrets.write(
        key(account),
        jsonEncode({
          'token': token,
          'masked': profile.maskedPhone,
          'name': profile.name,
        }),
      );
    } catch (_) {
      throw const PenguinFailure('登录成功，但没能保存登录状态，请重试');
    }
    if (!active) {
      try {
        final stored = await _secrets.read(key(account));
        if (stored != null && _decode(stored)?.token == token) {
          await _secrets.delete(key(account));
        }
      } catch (_) {}
      throw const PenguinFailure('校园账号已切换，请退出后重新进入',
          kind: PenguinFailureKind.accountChanged);
    }
    _install(token, profile);
    _loaded = true;
    _loading = false;
    _loadError = null;
    notifyListeners();
  }

  Future<void> signOut() async {
    try {
      await _secrets.delete(key(account));
    } catch (_) {
      throw const PenguinFailure('没能退出胖乖账号，请稍后重试');
    }
    if (!active) return;
    _token = null;
    _profile = null;
    _api = null;
    _pending = null;
    notifyListeners();
  }

  Future<void> _expire(String token) async {
    if (_token != token) return;
    _pending = _api?.pending ?? _pending;
    _token = null;
    _profile = null;
    _api = null;
    if (active) notifyListeners();
    try {
      await _secrets.delete(key(account));
    } catch (_) {}
  }

  @override
  void dispose() {
    _disposed = true;
    _gateway.close();
    super.dispose();
  }
}
