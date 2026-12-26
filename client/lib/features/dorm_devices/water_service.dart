import 'dart:async';

import 'package:flutter/foundation.dart';

typedef WaterAccount = ({
  String phoneTail,
  int balanceFen,
  int todayCount,
  int todayFen
});

/// 一次接水的结算。水量平台不给就留空，界面不自己推算。
typedef WaterReceipt = ({int paidFen, int? milliliters, int balanceFen});
typedef WaterRecord = ({DateTime at, String place, int paidFen});

class WaterFailure implements Exception {
  const WaterFailure(this.message);
  final String message;
}

/// 热水平台要实现的全部动作，失败统一抛 [WaterFailure]。
/// 接入时把实现传给 LaundryController 的 water 参数，没传时热水页显示未开放。
abstract interface class WaterService {
  /// 没绑定时返回空。
  Future<WaterAccount?> account();
  Future<void> sendCode(String phone);
  Future<void> bind(String phone, String code);
  Future<void> unbind();

  /// 返回即表示机器已经出水。
  Future<void> start(String code);

  /// 还在接水时返回空，机器上手动停了也由这里给出结算。
  Future<WaterReceipt?> progress(String code);
  Future<WaterReceipt> stop(String code);
  Future<List<WaterRecord>> records();

  /// 返回能唤起支付宝的付款链接。
  Future<Uri> topUp(int fen);

  /// 官方客服入口。
  Uri get support;
}

/// 首页、账号页和充值共用的热水账号状态。
class WaterModel extends ChangeNotifier {
  WaterModel(this.service);
  final WaterService service;
  WaterAccount? account;
  bool loading = false, ready = false;
  String? error;
  bool _disposed = false;

  Future<void> load() async {
    loading = true;
    error = null;
    notifyListeners();
    try {
      account = await service.account();
      ready = true;
    } on WaterFailure catch (e) {
      error = e.message;
    }
    loading = false;
    notifyListeners();
  }

  Future<void> bind(String phone, String code) async {
    await service.bind(phone, code);
    await load();
  }

  Future<void> unbind() async {
    await service.unbind();
    await load();
  }

  @override
  void notifyListeners() {
    if (!_disposed) super.notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}
