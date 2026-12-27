import 'dart:async';

import 'package:flutter/foundation.dart';

typedef WaterAccount = ({
  String phoneTail,
  int? balanceFen,
  int todayCount,
  int todayFen
});

/// 一次接水的结算。水量平台不给就留空，界面不自己推算。
typedef WaterReceipt = ({int paidFen, int? milliliters, int? balanceFen});
typedef WaterRecord = ({DateTime at, String place, int paidFen});

class WaterFailure implements Exception {
  const WaterFailure(this.message);
  final String message;
}

class WaterSessionExpired extends WaterFailure {
  const WaterSessionExpired() : super('慧生活798 登录已过期，请重新绑定');
}

/// 热水平台要实现的全部动作，失败统一抛 [WaterFailure]。
/// 未配置平台时保留扫码登记。
abstract interface class WaterService {
  /// 没绑定时返回空。
  Future<WaterAccount?> account();
  Future<void> sendCode(String phone);
  Future<void> bind(String phone, String code);
  Future<void> unbind();

  /// 请求获平台受理，实际出水以现场为准。
  Future<void> start(String code);

  /// 还在接水时返回空，机器上手动停了也由这里给出结算。
  Future<WaterReceipt?> progress(String code);

  /// 空值表示停止请求已受理，等待结算。
  Future<WaterReceipt?> stop(String code);
  Future<List<WaterRecord>> records();

  /// 返回能唤起支付宝的付款链接。
  Future<Uri> topUp(int fen);

  /// 官方客服入口。
  Uri? get support;
}

/// 首页、账号页和充值共用的热水账号状态。
class WaterModel extends ChangeNotifier {
  WaterModel(this.service);
  final WaterService service;
  WaterAccount? account;
  bool loading = false, ready = false;
  String? error;
  bool _disposed = false;

  int _epoch = 0;
  Future<void> load() async {
    final epoch = ++_epoch;
    loading = true;
    error = null;
    notifyListeners();
    try {
      final next = await service.account();
      if (epoch != _epoch) return;
      account = next;
      ready = true;
    } on WaterFailure catch (e) {
      if (epoch != _epoch) return;
      if (e is WaterSessionExpired) {
        account = null;
        ready = true;
      }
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
