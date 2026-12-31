import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';

import '../../platform/contracts/preferences_store.dart';
import '../../platform/contracts/reminder_notification_client.dart';
import '../../platform/contracts/secure_store.dart';
import 'dorm_platform.dart';
import 'laundry_repository.dart';
import 'laundry_timer.dart';
import 'ujing_api.dart';
import 'washer_watch.dart';
import 'life798.dart';
import 'penguin_session.dart';
import 'water_service.dart';

part 'laundry_live.dart';

typedef FavoriteWasher = ({String code, String room, String name});
typedef WashEntry = ({DateTime at, String program, int paidFen});

String washPrice(int fen) =>
    '¥${fen ~/ 100}.${(fen % 100).toString().padLeft(2, '0')}';

String clockTime(DateTime time) =>
    '${time.hour.toString().padLeft(2, '0')}:${time.minute.toString().padLeft(2, '0')}';

class LaundryController extends ChangeNotifier {
  LaundryController(this.account, this.isCurrent,
      {required this.repository,
      UjingApi? api,
      UjingVerification? verification,
      WaterService? water,
      AppSecretStore? secrets})
      : api = api ?? UjingApi(),
        water = water == null ? null : WaterModel(water),
        _secrets = secrets ?? AppSecretStore.current() {
    this.verification = this.api.enabled ? verification ?? this.api : this.api;
  }

  final int account;
  final bool Function() isCurrent;
  final UjingApi api;
  late final UjingVerification verification;
  final LaundryRepository repository;

  /// 保留原接水流程供测试注入，应用只展示 WaterWidget 下载入口。
  final WaterModel? water;
  LaundryHome? home;
  int? viewing;
  bool sharingStatus = true;
  bool sharingProgress = true;
  LaundryLive? live;
  bool get atHome =>
      home?.homeId != null && (viewing ?? home?.homeId) == home?.homeId;
  bool savingLive = false;
  int _liveEpoch = 0;
  String? liveError;
  String? directoryError;
  int _directoryEpoch = 0;
  bool loadingDirectory = false;
  bool get directoryCurrent =>
      home != null && home!.selected == (viewing ?? home!.selected);
  late PickupReminders _pickups;
  String? pickupError;
  Timer? _startCheck;
  final _starting = <String>{};
  final AppSecretStore _secrets;
  late AppPreferencesStore _prefs;
  static String _sessionKey(int id) => 'ujing_session_$id';
  String get _favoritesKey => 'laundry_favorites_$account';
  static String _freeKey(int id) => 'laundry_free_$id';
  static String _historyKey(int id) => 'laundry_history_$id';
  // 只约一台空闲提醒，编号避开取衣提醒使用的 1500000011 及以后。
  static const _freeId = 1500000001;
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
  List<FavoriteWasher> favorites = [];
  Map<String, WasherState> states = {};
  int _buildingRun = 0;
  ({String code, DateTime at})? _freeAlarm;
  List<WashProgress> orders = [];
  String? verifyingOrder;
  final Map<String, int> _awaitingWasherStatus = {};
  bool savingHistory = false;

  // 只在查看或修改记录时读取，不把手动记账与 U净 查询或登录绑定。
  late List<WashEntry> history =
      (_prefs.getStringList(_historyKey(account)) ?? []).map((line) {
    final entry = jsonDecode(line) as Map<String, dynamic>;
    return (
      at: DateTime.parse(entry['at'] as String),
      program: entry['program'] as String,
      paidFen: entry['paidFen'] as int
    );
  }).toList();

  static Future<void> eraseHistory(int id) async {
    final prefs = await AppPreferencesStore.getInstance();
    await _eraseHistory(prefs, id);
  }

  static Future<void> _eraseHistory(AppPreferencesStore prefs, int id) async {
    if (!await prefs.remove(_historyKey(id))) {
      throw const UjingFailure('未能清除本机记录');
    }
  }

  Future<void> saveHistory(List<WashEntry> next) async {
    if (!active || savingHistory) return;
    savingHistory = true;
    notifyListeners();
    try {
      if (next.isEmpty) {
        await _eraseHistory(_prefs, account);
      } else {
        final saved = await _prefs.setStringList(_historyKey(account), [
          for (final entry in next)
            jsonEncode({
              'at': entry.at.toIso8601String(),
              'program': entry.program,
              'paidFen': entry.paidFen
            })
        ]);
        if (!saved) throw const UjingFailure('未能保存本机记录');
      }
      if (active) history = next;
    } finally {
      savingHistory = false;
      if (active) notifyListeners();
    }
  }

  /// 这台机器约好的空闲提醒时间，没约或已过时返回空。
  DateTime? freeAlarm(String code) {
    final alarm = _freeAlarm;
    return alarm?.code == code && alarm!.at.isAfter(DateTime.now())
        ? alarm.at
        : null;
  }

  // 没有剩余时间的机器由系统服务反复查询，这里只记正在等哪一台。
  String? _watching;
  bool freeBooked(String code) => freeAlarm(code) != null || _watching == code;

  Future<void> _syncWatch() async {
    final code = await WasherWatch.current();
    if (!active || code == _watching) return;
    _watching = code;
    notifyListeners();
  }

  static Future<void> _clearFreeAlarm(
      AppPreferencesStore prefs, int account) async {
    await WasherWatch.stop();
    if (!prefs.containsKey(_freeKey(account))) return;
    await ReminderNotificationClient.instance.cancelCalendarReminder(_freeId);
    await prefs.remove(_freeKey(account));
  }

  static Future<void> clearConnection(int account,
      {bool keepSession = false}) async {
    final prefs = await AppPreferencesStore.getInstance();
    await Future.wait([
      if (!keepSession) AppSecretStore.current().delete(_sessionKey(account)),
      PickupReminders(prefs, account).clear(),
      if (!keepSession) AppSecretStore.current().delete(Life798.key(account)),
      if (!keepSession)
        AppSecretStore.current().delete(PenguinSession.key(account)),
      if (!keepSession) prefs.remove('laundry_shared_$account'),
      _clearFreeAlarm(prefs, account),
    ]);
  }

  Future<void> init() async {
    error = null;
    loading = true;
    notifyListeners();
    try {
      _prefs = await AppPreferencesStore.getInstance();
      sharingStatus = _prefs.getBool('laundry_status_$account') ?? true;
      sharingProgress = _prefs.getBool('laundry_progress_$account') ?? true;
      final records = _prefs.getStringList(_favoritesKey) ?? [];
      favorites = records.map((value) {
        final data = jsonDecode(value) as Map<String, dynamic>;
        return (
          code: data['code'] as String,
          room: data['room'] as String,
          name: data['name'] as String
        );
      }).toList();
      _pickups = PickupReminders(_prefs, account);
      await _pickups.removeLegacyTimer();
      final free = _prefs.getStringList(_freeKey(account));
      _freeAlarm = free == null
          ? null
          : (
              code: free.first,
              at: DateTime.fromMillisecondsSinceEpoch(int.parse(free.last))
            );
      if (api.enabled) _token = await _secrets.read(_sessionKey(account));
      ready = true;
    } catch (_) {
      error = '无法读取本机洗衣资料，请解锁设备后重试';
    }
    if (!active) return;
    loading = false;
    if (ready) unawaited(reloadBuilding());
    unawaited(water?.load());
    if (connected) {
      await refresh();
    } else {
      notifyListeners();
    }
  }

  // 管理员的待审登记，首页红点和审核页共用。
  bool _reviewer = false;
  List<WasherRegistration>? waiting;

  void watchReviews(bool admin) {
    if (_reviewer == admin) return;
    _reviewer = admin;
    if (admin) {
      unawaited(_checkReviews());
    } else {
      waiting = null;
    }
  }

  Future<void> _checkReviews() async {
    try {
      await loadReviews();
    } on LaundryFailure catch (_) {
      // 只影响红点，进入审核页会再读取并报错。
    }
  }

  Future<void> loadReviews() async {
    final next = await repository.registrations(admin: true);
    if (!active || !_reviewer) return;
    waiting = next;
    notifyListeners();
  }

  /// 处理完先从列表移走，本楼格子由调用方最后统一刷新。
  Future<void> review(WasherRegistration row, bool approve) async {
    await repository.reviewRegistration(row.id,
        approve: approve, dorm: row.dorm);
    if (!active) return;
    waiting =
        waiting?.where((r) => r.dorm != row.dorm || r.id != row.id).toList();
    notifyListeners();
  }

  Future<void> reloadBuilding() async {
    final epoch = ++_directoryEpoch;
    loadingDirectory = true;
    directoryError = null;
    notifyListeners();
    try {
      final next = await repository.home(buildingId: viewing);
      if (active && epoch == _directoryEpoch) {
        home = next;
        viewing ??= next.homeId;
        live = null;
        _liveEpoch++;
        if (!loading) unawaited(_refreshBuilding());
        if (_reviewer) unawaited(_checkReviews());
      }
    } on LaundryFailure catch (e) {
      if (active && epoch == _directoryEpoch) directoryError = e.message;
    } finally {
      if (active && epoch == _directoryEpoch) {
        loadingDirectory = false;
        notifyListeners();
      }
    }
  }

  Future<void> viewBuilding(int id) async {
    viewing = id;
    await reloadBuilding();
  }

  Future<void> chooseBuilding(int? id) async {
    final previousHome = home?.homeId;
    await repository.bind(id);
    if (id == null && viewing == previousHome) viewing = null;
    if (id != null && previousHome == null) viewing = id;
    if (active) await reloadBuilding();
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
    verifyingOrder = null;
    _liveEpoch++;

    live = null;
    _awaitingWasherStatus.clear();
    _stopStartCheck();
    pickupError = null;
    _generation++;
    _token = null;
    _clearResults();
    _freeAlarm = null;
    _watching = null;
    loading = true;
    error = message;
    notifyListeners();
    try {
      await Future.wait([
        _secrets.delete(_sessionKey(account)),
        _pickups.clear(),
        _prefs.remove(_sharedKey),
        _clearFreeAlarm(_prefs, account),
      ]);
      cleanupFailed = false;
    } catch (_) {
      error = '本机连接或提醒未能清除，请重试断开';
      cleanupFailed = true;
    }
    if (!active) return;
    loading = false;
    notifyListeners();
    unawaited(_refreshBuilding());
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

  void _liveChanged() {
    if (active) notifyListeners();
  }

  DateTime? washerFreeAt(WasherState machine) {
    if (machine.free || machine.freeAt != null) return machine.freeAt;
    if (machine.reason != '使用中') return null;
    // 门店之间会重复使用机号，优先按设备 ID 关联本人订单。
    final matches = orders.where(
        (order) => order.finish != null && _matchesMachine(order, machine));
    return matches.singleOrNull?.finish;
  }

  Future<void> refresh() => _refresh(ordersOnly: false);

  Future<void> _refresh({required bool ordersOnly}) async {
    if (!active || loading || changingAlarm) return;
    if (!ready) return init();
    if (!connected) return ordersOnly ? null : _refreshBuilding();
    if (!ordersOnly) unawaited(_syncWatch());
    final run = ++_generation;
    bool current() => active && run == _generation;
    loading = true;
    error = null;
    notifyListeners();
    var started = false;
    try {
      final next = await read(api.running);
      if (!current()) return;
      orders = next;
      final waiting = _starting.length;
      _starting.removeWhere((id) => orders
          .any((o) => o.orderId == id && o.status == 40 && o.finish != null));
      started = _starting.length < waiting;
      if (_starting.isEmpty && _startCheck != null) _stopStartCheck();
      await _syncPickups(current);
      if (current() && !ordersOnly) await _syncSharedOrders();
    } on UjingFailure catch (e) {
      if (!current()) return;
      error = e.message;
    }
    if (!current()) return;
    if (ordersOnly) {
      loading = false;
      notifyListeners();
      // 刚拿到洗完时间。机器状态还是启动前查的，全部刷新一次才能共享。
      if (started) unawaited(refresh());
      return;
    }
    notifyListeners();
    final fresh = <Map<String, Object>>[];
    for (final item in favorites) {
      try {
        final state = await read((token) => api.washer(token, item.code));
        if (!current()) return;
        states[item.code] = state;
        collectObservation(fresh, item.code, state);
      } on UjingFailure catch (e) {
        if (!current()) return;
        error ??= e.message;
      }
    }
    if (!current()) return;
    loading = false;
    updated = DateTime.now();
    notifyListeners();
    unawaited(sendObservations(fresh));
    unawaited(_refreshBuilding());
  }

  // 本楼机器每批查 4 台。单台失败只是不标状态，不影响收藏和订单。
  // 没绑定 U净 时只取同楼共享。
  Future<void> _refreshBuilding() async {
    if (!active) return;
    if (!connected) {
      if (atHome) await refreshLive();
      return;
    }
    final run = ++_buildingRun;
    bool current() => active && connected && run == _buildingRun;
    if (!current()) return;
    final snapshot = atHome ? refreshLive() : null;
    final saved = favorites.map((item) => item.code).toSet();
    final codes = [
      for (final washer in home?.washers ?? const <Washer>[])
        if (washer.brand == DormBrand.ujing && !saved.contains(washer.code))
          washer.code
    ];
    final fresh = <Map<String, Object>>[];
    for (var i = 0; i < codes.length && current(); i += 4) {
      await Future.wait(codes.skip(i).take(4).map((code) async {
        WasherState? state;
        try {
          state = await read((token) => api.washer(token, code));
        } on UjingFailure {
          state = null;
        }
        if (!current()) return;
        if (state == null) {
          states.remove(code);
        } else {
          states[code] = state;
          collectObservation(fresh, code, state);
        }
      }));
      if (current()) notifyListeners();
    }
    if (current()) await sendObservations(fresh);
    await snapshot;
    if (current() && atHome && liveError == null && error == null) {
      await autoShareOrders();
    }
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

  void _stopStartCheck() {
    _startCheck?.cancel();
    _startCheck = null;
    _starting.clear();
  }

  // 启动回执先于洗衣剩余时间。仅在等待开洗的首分钟查本人订单，不重发指令。
  void _watchStart(String id) {
    _starting.add(id);
    _startCheck?.cancel();
    _startCheck = Timer.periodic(const Duration(seconds: 5), (timer) {
      if (timer.tick >= 12 || !active) _stopStartCheck();
      if (active) unawaited(_refresh(ordersOnly: true));
    });
  }

  bool pickupScheduled(String orderId) => ready && _pickups.scheduled(orderId);

  Future<void> setPickupReminder(String orderId, bool enabled) async {
    if (!active || loading || changingAlarm || !connected) return;
    if (!orders.any((o) => o.orderId == orderId && o.finish != null)) {
      throw const UjingFailure('请刷新本人在洗订单');
    }
    final run = _generation;
    await _syncPickups(() => active && run == _generation,
        toggle: (id: orderId, enabled: enabled));
  }

  Future<void> _syncPickups(bool Function() current,
      {({String id, bool enabled})? toggle}) async {
    changingAlarm = true;
    pickupError = null;
    notifyListeners();
    try {
      await _pickups.sync(orders, current, toggle: toggle);
    } catch (e) {
      if (current()) {
        pickupError = e is UjingFailure ? e.message : '无法更新取衣提醒，请检查通知权限';
      }
    } finally {
      changingAlarm = false;
      if (current()) notifyListeners();
    }
  }

  /// 只约一台。有剩余时间时到点提醒一次，没有时由系统服务等到空闲。
  Future<void> bookFree(String code, {DateTime? at, String label = ''}) =>
      _changeFree(code, at, label, cancel: false);

  Future<void> cancelFree(String code) =>
      _changeFree(code, null, '', cancel: true);

  Future<void> _changeFree(String code, DateTime? at, String label,
      {required bool cancel}) async {
    if (!active || changingAlarm) return;
    final token = _token;
    bool current() => active && token == _token;
    changingAlarm = true;
    notifyListeners();
    try {
      if (cancel) {
        await _clearFreeAlarm(_prefs, account);
        _freeAlarm = null;
        _watching = null;
        return;
      }
      final client = ReminderNotificationClient.instance;
      await client.initializeCourseReminders();
      if (!current()) return;
      if (!await client.requestCourseReminderPermissions()) {
        throw const UjingFailure('请在系统设置中允许通知和定时提醒');
      }
      if (!current()) return;
      await _clearFreeAlarm(_prefs, account);
      _freeAlarm = null;
      _watching = null;
      if (!current()) return;
      if (at == null) {
        await WasherWatch.start(token!, code, label);
        if (!current()) {
          await WasherWatch.stop();
          return;
        }
        _watching = code;
        return;
      }
      final ok = await client.scheduleCalendarReminder(
          id: _freeId,
          title: '洗衣机快空出来了',
          body: '$label预计已洗完，去之前先看一眼状态。',
          scheduledTime: at,
          payload: 'laundry');
      if (!ok) throw const UjingFailure('系统未能设置提醒，请检查通知权限');
      if (!current()) {
        await client.cancelCalendarReminder(_freeId);
        return;
      }
      await _prefs.setStringList(
          _freeKey(account), [code, '${at.millisecondsSinceEpoch}']);
      _freeAlarm = (code: code, at: at);
    } finally {
      changingAlarm = false;
      if (active) notifyListeners();
    }
  }

  bool isAwaitingWasherStatus(String id) =>
      _awaitingWasherStatus.containsKey(id);

  Future<WashOrder> orderDetail(String id) async {
    final order = await read((token) => api.order(token, id));
    if (_awaitingWasherStatus[id] != order.status) {
      _awaitingWasherStatus.remove(id);
    }
    if (verifyingOrder == id && order.status >= 20) verifyingOrder = null;
    return order;
  }

  Future<WashOrder> performWasherAction(WashOrder before, WasherAction action,
      {bool Function()? isCurrent}) async {
    final session = _token;
    final current = await orderDetail(before.id);
    if (!active ||
        session != _token ||
        isCurrent?.call() == false ||
        current.status != before.status ||
        !action.allowed(before) ||
        !action.allowed(current) ||
        isAwaitingWasherStatus(current.id) ||
        verifyingOrder == current.id) {
      return current;
    }
    if (current.number.isEmpty ||
        current.serial != before.serial ||
        current.program != before.program ||
        (current.amount ?? 0) <= 0 ||
        current.amount != before.amount ||
        current.number != before.number ||
        current.deviceId != before.deviceId ||
        current.storeId != before.storeId ||
        current.store != before.store) {
      throw const UjingFailure('设备或金额已变化，请重新核对订单');
    }
    if (current.cancelSecondsLeft == 0 || before.cancelSecondsLeft == 0) {
      throw const UjingFailure('启动时限已到，请刷新订单');
    }
    // 设备指令返回后，订单状态仍可能滞后。状态变化前不重复发指令。
    _awaitingWasherStatus[current.id] = current.status;
    await read((token) => api.perform(token, current, action));
    if (action == WasherAction.start && active) _watchStart(current.id);
    final result = await orderDetail(current.id);
    if (action != WasherAction.selfClean) {
      await _refresh(ordersOnly: true);
    }
    return result;
  }

  @override
  void dispose() {
    _disposed = true;
    _stopStartCheck();
    repository.dispose();
    if (water?.service case final Life798 service) service.close();
    water?.dispose();
    api.close();
    super.dispose();
  }
}
