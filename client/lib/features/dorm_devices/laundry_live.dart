part of 'laundry_controller.dart';

bool _matchesMachine(WashProgress order, WasherState machine) {
  if (order.deviceId != null) return order.deviceId == machine.deviceId;
  if (machine.number.isEmpty || machine.number != order.number) return false;
  if (machine.storeId != null && order.storeId != null) {
    return machine.storeId == order.storeId;
  }
  return machine.store.isNotEmpty && machine.store == order.store;
}

extension LaundrySharing on LaundryController {
  String get _sharedKey => 'laundry_shared_$account';

  Future<void> _saveSharingPreference(String key, bool enabled) async {
    bool saved;
    try {
      saved = await _prefs.setBool(key, enabled);
    } on Exception {
      saved = false;
    }
    if (!saved) {
      throw const LaundryFailure('共享设置未保存，请检查本机存储后重试');
    }
  }

  Future<void> setStatusSharing(bool enabled) async {
    await _saveSharingPreference('laundry_status_$account', enabled);
    if (!active) return;
    sharingStatus = enabled;
    _liveChanged();
    if (enabled) unawaited(refresh());
  }

  Future<void> setProgressSharing(bool enabled) async {
    if (savingLive) return;
    await _saveLive(() async {
      await _saveSharingPreference('laundry_progress_$account', enabled);
      if (!active) return;
      // 本机关闭后即停止新共享，断网时可单独重试撤回。
      sharingProgress = enabled;
      if (enabled) return;
      _liveChanged();
      final rows = await repository.live();
      for (final row in rows.own) {
        if (!active) return;
        await repository.stopSharing(row.id);
      }
      if (active) await _prefs.remove(_sharedKey);
    }, refreshAfter: !enabled);
    if (active && enabled) await refresh();
  }

  Future<void> autoShareOrders() async {
    if (!sharingProgress || !active || !connected || !atHome || live == null) {
      return;
    }
    for (final order in orders) {
      if (!active || !sharingProgress || !connected) return;
      final code = shareCode(order);
      if (code == null ||
          ownShare(code) != null ||
          order.status != 40 ||
          !order.finish!.isAfter(DateTime.now())) {
        continue;
      }
      try {
        await shareOrder(order);
      } on LaundryFailure {
        return;
      }
    }
  }

  void collectObservation(
      List<Map<String, Object>> items, String code, WasherState state) {
    if (!active ||
        !connected ||
        !sharingStatus ||
        !atHome ||
        home?.washers
                .any((w) => !w.pending && w.code == code && w.brand == DormBrand.ujing) !=
            true) {
      return;
    }
    items.add({
      'code': code,
      'free': state.free,
      'observed_at': DateTime.now().toUtc().toIso8601String()
    });
  }

  Future<void> sendObservations(List<Map<String, Object>> items) async {
    if (!active || !connected || !sharingStatus || !atHome || items.isEmpty) {
      return;
    }
    try {
      await repository.report(items);
    } on LaundryFailure catch (e) {
      if (active) {
        liveError = e.message;
        _liveChanged();
      }
    }
  }

  Future<void> refreshLive() async {
    final epoch = ++_liveEpoch;
    try {
      final result = await repository.live();
      if (!active || epoch != _liveEpoch) return;
      live = result;
      liveError = null;
      _liveChanged();
    } on LaundryFailure catch (e) {
      if (active && epoch == _liveEpoch) {
        liveError = e.message;
        _liveChanged();
      }
    }
  }

  /// 同楼同学两分钟内的反馈，true 为空闲。
  bool? reportedFree(String code) {
    final row = atHome ? live?.observations[code] : null;
    return row != null &&
            DateTime.now().difference(row.at) < const Duration(minutes: 2)
        ? row.free
        : null;
  }

  /// 同学共享的预计结束时间。本机没查到 U净 状态时，以近期反馈排除已空出的机器。
  DateTime? sharedEnd(String code) {
    final end = live?.estimates[code];
    final state = states[code];
    final running = state == null
        ? atHome && reportedFree(code) != true
        : !state.free && state.reason == '使用中';
    return running && end != null && end.isAfter(DateTime.now()) ? end : null;
  }

  String? shareCode(WashProgress order) {
    if (order.orderId == null || order.finish == null) return null;
    return home?.washers
        .where((w) {
          final machine = states[w.code];
          return !w.pending && w.brand == DormBrand.ujing && machine != null &&
              !machine.free &&
              machine.reason == '使用中' &&
              _matchesMachine(order, machine);
        })
        .singleOrNull
        ?.code;
  }

  WashShare? ownShare(String code) =>
      live?.own.where((s) => s.code == code).firstOrNull;

  Future<void> _saveLive(Future<void> Function() write,
      {bool refreshAfter = true}) async {
    if (!active || savingLive) return;
    savingLive = true;
    liveError = null;
    _liveEpoch++;
    _liveChanged();
    try {
      await write();
      if (active && refreshAfter) await refreshLive();
    } on LaundryFailure catch (e) {
      liveError = e.message;
      rethrow;
    } finally {
      savingLive = false;
      if (active) _liveChanged();
    }
  }

  // 订单号仅保存在本机，用于防止下一笔订单继承上一次的共享授权。
  Map<String, dynamic> _links() =>
      jsonDecode(_prefs.getString(_sharedKey) ?? '{}') as Map<String, dynamic>;
  Future<void> _saveLinks(Map<String, dynamic> links) async {
    if (links.isEmpty) {
      await _prefs.remove(_sharedKey);
    } else {
      await _prefs.setString(_sharedKey, jsonEncode(links));
    }
  }

  Future<void> shareOrder(WashProgress order) => _saveLive(() async {
        final code = shareCode(order);
        if (code == null || !orders.contains(order)) {
          throw const LaundryFailure('请刷新订单并确认已登记的机器');
        }
        final row = await repository.share(code, order.finish!);
        if (!active || !connected) return;
        final links = _links();
        links[row.id.toString()] = order.orderId;
        await _saveLinks(links);
      });

  Future<void> withdrawShare(int id) => _saveLive(() async {
        await repository.stopSharing(id);
        await _saveLinks(_links()..remove(id.toString()));
      });

  Future<void> _syncSharedOrders() async {
    if (savingLive || !_prefs.containsKey(_sharedKey)) return;
    final links = _links();
    try {
      await _saveLive(() async {
        final rows = await repository.live();
        if (!active || !connected) return;
        for (final key in links.keys.toList()) {
          if (!active || !connected) return;
          final row = rows.own.where((s) => s.id.toString() == key).firstOrNull;
          final end =
              orders.where((o) => o.orderId == links[key]).firstOrNull?.finish;
          if (row == null) {
            links.remove(key);
            continue;
          }
          if (!sharingProgress || end == null || !end.isAfter(DateTime.now())) {
            await repository.stopSharing(row.id);
            links.remove(key);
          } else if (row.endsAt.difference(end).inSeconds.abs() >= 5) {
            await repository.share(row.code, end, id: row.id);
          }
        }
        if (active && connected) await _saveLinks(links);
      }, refreshAfter: false);
    } on LaundryFailure {
      // 独立于本人订单和本机通知，失败信息保留在 liveError。
    }
  }

  Future<void> subscribeFree(int building, {int? floor, String? code}) =>
      _saveLive(() async {
        await repository.subscribe(building, floor: floor, code: code);
      });
  Future<void> unsubscribeFree() => _saveLive(repository.unsubscribe);
}
