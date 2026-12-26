import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';

import '../../platform/contracts/preferences_store.dart';
import '../../platform/contracts/reminder_notification_client.dart';
import '../../platform/contracts/secure_store.dart';
import 'ujing_api.dart';
import 'laundry_repository.dart';

typedef FavoriteWasher = ({String code, String room, String name});

String clockTime(DateTime time) =>
    '${time.hour.toString().padLeft(2, '0')}:${time.minute.toString().padLeft(2, '0')}';

class LaundryController extends ChangeNotifier {
  LaundryController(this.account, this.isCurrent,
      {required this.repository,
      UjingApi? api,
      UjingVerification? verification,
      AppSecretStore? secrets})
      : api = api ?? UjingApi(),
        _secrets = secrets ?? AppSecretStore.current() {
    this.verification = this.api.enabled ? verification ?? this.api : this.api;
  }

  final int account;
  final bool Function() isCurrent;
  final UjingApi api;
  late final UjingVerification verification;
  final LaundryRepository repository;
  LaundryHome? home;
  String? directoryError;
  int _directoryEpoch = 0;
  bool loadingDirectory = false;
  String? alarmLabel;
  int alarmMinutes = 0;
  final AppSecretStore _secrets;
  late AppPreferencesStore _prefs;
  static String _sessionKey(int id) => 'ujing_session_$id';
  static String _reminderKey(int id) => 'laundry_alarm_$id';
  static String _timerKey(int id) => 'laundry_timer_$id';
  String get _favoritesKey => 'laundry_favorites_$account';
  // 与校历的 10 亿至 15 亿号段分开，只保留一个用户确认的取衣提醒。
  static const _alarmId = 1500000011;

  bool _disposed = false;
  int _generation = 0;
  bool get active => !_disposed && isCurrent();
  String? _token;
  bool get connected => _token != null;
  bool ready = false;
  bool loading = false;
  bool changingAlarm = false;
  bool cleanupFailed = false;
  String? error;
  DateTime? updated;
  DateTime? alarm;
  List<FavoriteWasher> favorites = [];
  Map<String, WasherState> states = {};
  List<WashProgress> orders = [];

  static Future<void> clearConnection(int account) async {
    final prefs = await AppPreferencesStore.getInstance();
    await Future.wait([
      if (kDebugMode) AppSecretStore.current().delete(_sessionKey(account)),
      if (prefs.containsKey(_reminderKey(account))) ...[
        ReminderNotificationClient.instance.cancelCalendarReminder(_alarmId),
        prefs.remove(_reminderKey(account)),
        prefs.remove(_timerKey(account)),
      ]
    ]);
  }

  Future<void> init() async {
    error = null;
    loading = true;
    notifyListeners();
    try {
      _prefs = await AppPreferencesStore.getInstance();
      final records = _prefs.getStringList(_favoritesKey) ?? [];
      favorites = records.map((value) {
        final data = jsonDecode(value) as Map<String, dynamic>;
        return (
          code: data['code'] as String,
          room: data['room'] as String,
          name: data['name'] as String
        );
      }).toList();
      final stored = _prefs.getInt(_reminderKey(account));
      if (stored != null) {
        alarm = DateTime.fromMillisecondsSinceEpoch(stored);
        final timer = _prefs.getStringList(_timerKey(account));
        alarmLabel = timer?.last;
        alarmMinutes = timer == null
            ? alarm!.difference(DateTime.now()).inMinutes.clamp(1, 180)
            : int.parse(timer.first);
      }
      if (api.enabled) _token = await _secrets.read(_sessionKey(account));
      ready = true;
    } catch (_) {
      error = '无法读取本机洗衣资料，请解锁设备后重试';
    }
    if (!active) return;
    loading = false;
    if (ready) unawaited(reloadBuilding());
    if (connected) {
      await refresh();
    } else {
      notifyListeners();
    }
  }

  Future<void> reloadBuilding() async {
    final epoch = ++_directoryEpoch;
    loadingDirectory = true;
    directoryError = null;
    notifyListeners();
    try {
      final next = await repository.home();
      if (active && epoch == _directoryEpoch) home = next;
    } on LaundryFailure catch (e) {
      if (active && epoch == _directoryEpoch) directoryError = e.message;
    } finally {
      if (active && epoch == _directoryEpoch) {
        loadingDirectory = false;
        notifyListeners();
      }
    }
  }

  Future<void> connect(String mobile, String code) async {
    final token = await verification.login(mobile, code);
    if (!active) return;
    try {
      await _secrets.write(_sessionKey(account), token);
    } catch (_) {
      throw const UjingFailure('无法安全保存登录信息，请检查本机安全存储');
    }
    if (!isCurrent()) {
      if (await _secrets.read(_sessionKey(account)) == token) {
        await _secrets.delete(_sessionKey(account));
      }
      return;
    }
    if (!active) return;
    _token = token;
    unawaited(refresh());
  }

  void _clearResults() {
    updated = null;
    states = {};
    orders = [];
  }

  Future<void> disconnect({String? message}) async {
    _generation++;
    _token = null;
    _clearResults();
    loading = true;
    error = message;
    notifyListeners();
    try {
      await _secrets.delete(_sessionKey(account));
      if (alarm != null) await setAlarm(null);
      cleanupFailed = false;
    } catch (_) {
      error = '本机连接或提醒未能清除，请重试断开';
      cleanupFailed = true;
    }
    if (!active) return;
    loading = false;
    notifyListeners();
  }

  // 详情页和首页共享登录失效处理。旧请求不能退出新会话。
  Future<T> read<T>(Future<T> Function(String token) query) async {
    final token = _token;
    if (token == null || !active) throw const UjingFailure('请先连接 U净');
    try {
      final value = await query(token);
      if (!active || token != _token) throw const UjingFailure('登录状态已改变');
      return value;
    } on UjingFailure catch (e) {
      if (active && e.expired && token == _token) {
        await disconnect(message: e.message);
      }
      rethrow;
    }
  }

  Future<void> refresh() async {
    if (!active || loading || changingAlarm) return;
    if (!ready) return init();
    if (!connected) return;
    final run = ++_generation;
    bool current() => active && run == _generation;
    loading = true;
    error = null;
    _clearResults();
    notifyListeners();
    try {
      orders = await read(api.running);
    } on UjingFailure catch (e) {
      if (!current()) return;
      error = e.message;
    }
    if (!current()) return;
    notifyListeners();
    for (final item in favorites) {
      try {
        final state = await read((token) => api.washer(token, item.code));
        if (!current()) return;
        states[item.code] = state;
      } on UjingFailure catch (e) {
        if (!current()) return;
        error ??= e.message;
      }
    }
    if (!current()) return;
    loading = false;
    updated = DateTime.now();
    notifyListeners();
  }

  Future<void> saveFavorites(List<FavoriteWasher> next) async {
    if (!active || loading) return;
    final records = next
        .map((item) => jsonEncode(
            {'code': item.code, 'room': item.room, 'name': item.name}))
        .toList();
    final saved = await _prefs.setStringList(_favoritesKey, records);
    if (!saved) throw const UjingFailure('收藏未保存，请检查本机存储后重试');
    if (!active) return;
    favorites = next;
    notifyListeners();
    if (connected) unawaited(refresh());
  }

  Future<void> setAlarm(DateTime? time, {String? label}) async {
    if (changingAlarm || !active) return;
    final token = _token;
    changingAlarm = true;
    notifyListeners();
    final client = ReminderNotificationClient.instance;
    try {
      if (time == null) {
        await client.cancelCalendarReminder(_alarmId);
        await _prefs.remove(_reminderKey(account));
        await _prefs.remove(_timerKey(account));
      } else {
        await client.initializeCourseReminders();
        if (!active || token != _token) return;
        if (!await client.requestCourseReminderPermissions()) {
          throw const UjingFailure('请在系统设置中允许通知和定时提醒');
        }
        if (!active || token != _token) return;
        if (!time.isAfter(DateTime.now())) {
          throw const UjingFailure('预计时间已到，请刷新进度');
        }
        final ok = await client.scheduleCalendarReminder(
            id: _alarmId,
            title: '取衣提醒',
            body: '预计洗衣时间已到，请在 U净 核对是否洗完。',
            scheduledTime: time,
            payload: 'laundry');
        if (!ok) throw const UjingFailure('系统未能设置提醒，请检查通知权限');
        if (!isCurrent() || token != _token) {
          await client.cancelCalendarReminder(_alarmId);
          return;
        }
        alarmMinutes = (time.difference(DateTime.now()).inMilliseconds / 60000)
            .ceil()
            .clamp(1, 180);
        await Future.wait([
          _prefs.setStringList(
              _timerKey(account), ['$alarmMinutes', label ?? '取衣提醒']),
          _prefs.setInt(_reminderKey(account), time.millisecondsSinceEpoch),
        ]);
      }
      alarm = time;
      alarmLabel = label;
    } finally {
      changingAlarm = false;
      if (active) notifyListeners();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    repository.dispose();
    api.close();
    super.dispose();
  }
}
