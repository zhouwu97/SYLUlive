import 'dart:convert';

import '../../platform/contracts/preferences_store.dart';
import '../../platform/contracts/reminder_notification_client.dart';
import 'ujing_api.dart';

typedef _Pickup = ({int id, int? at, bool muted});

class PickupReminders {
  PickupReminders(this._prefs, this.account) {
    for (final line in _prefs.getStringList(_key) ?? const <String>[]) {
      final row = jsonDecode(line) as List;
      _items[row[0] as String] =
          (id: row[1] as int, at: row[2] as int?, muted: row[3] as bool);
    }
  }

  final AppPreferencesStore _prefs;
  final int account;
  final _items = <String, _Pickup>{};
  String get _key => 'laundry_pickups_$account';
  ReminderNotificationClient get _client => ReminderNotificationClient.instance;

  bool scheduled(String orderId) => _items[orderId]?.at != null;

  Future<void> removeLegacyTimer() async {
    if (!_prefs.containsKey('laundry_alarm_$account')) return;
    await _client.cancelCalendarReminder(1500000011);
    await _prefs.remove('laundry_timer_$account');
    await _prefs.remove('laundry_alarm_$account');
  }

  Future<void> clear() async {
    await removeLegacyTimer();
    for (final item in _items.values) {
      if (item.at != null) await _client.cancelCalendarReminder(item.id);
    }
    _items.clear();
    await _prefs.remove(_key);
  }

  Future<void> _save() async {
    final ok = await _prefs.setStringList(_key, [
      for (final e in _items.entries)
        jsonEncode([e.key, e.value.id, e.value.at, e.value.muted])
    ]);
    if (!ok) throw const UjingFailure('未能保存取衣提醒');
  }

  // 只在本人订单列表成功返回后对账。缺少时间或暂停时保留该订单的静音选择。
  Future<void> sync(List<WashProgress> orders, bool Function() current,
      {({String id, bool enabled})? toggle}) async {
    final active = {
      for (final o in orders)
        if (o.orderId != null) o.orderId!: o
    };
    for (final id in _items.keys.toList()) {
      if (!current()) return;
      final item = _items[id]!;
      final mute = toggle?.id == id ? !toggle!.enabled : item.muted;
      if (active.containsKey(id) && mute && item.muted) continue;
      if (active[id]?.finish != null && !mute) continue;
      if (item.at != null) await _client.cancelCalendarReminder(item.id);
      if (!current()) return;
      if (mute && active.containsKey(id)) {
        _items[id] = (id: item.id, at: null, muted: true);
      } else {
        _items.remove(id);
      }
      await _save();
    }
    bool authorized = false;
    for (final entry in active.entries) {
      final key = entry.key;
      final time = entry.value.finish;
      if (time == null || !time.isAfter(DateTime.now())) continue;
      final old = _items[key];
      if (toggle?.id == key ? !toggle!.enabled : old?.muted == true) continue;
      final at = time.millisecondsSinceEpoch;
      if (old?.at != null && (old!.at! - at).abs() < 1000) continue;
      if (!current()) return;
      if (!authorized) {
        await _client.initializeCourseReminders();
        if (!current()) return;
        authorized = await _client.requestCourseReminderPermissions();
        if (!authorized) throw const UjingFailure('请在系统设置中允许通知和定时提醒');
      }
      if (!current() || !time.isAfter(DateTime.now())) return;
      // 使用校历号段之外的独立通知，时间变化时覆盖原通知。
      var id = old?.id ?? 1500000012;
      while (old == null && _items.values.any((item) => item.id == id)) {
        id++;
      }
      final ok = await _client.scheduleCalendarReminder(
          id: id,
          title: '取衣提醒',
          body: '预计洗衣时间已到，请核对机器状态并取衣。',
          scheduledTime: time,
          payload: 'laundry');
      if (!ok) throw const UjingFailure('系统未能设置取衣提醒，请检查通知权限');
      if (!current()) {
        await _client.cancelCalendarReminder(id);
        return;
      }
      _items[key] = (id: id, at: at, muted: false);
      try {
        await _save();
      } catch (_) {
        _items.remove(key);
        await _client.cancelCalendarReminder(id);
        rethrow;
      }
    }
  }
}
