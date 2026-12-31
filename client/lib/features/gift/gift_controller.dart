import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';

import '../../platform/contracts/preferences_store.dart';
import '../../utils/app_feedback.dart';
import 'gift_models.dart';
import 'gift_repository.dart';

class GiftController extends ChangeNotifier {
  GiftController(this._repository,
      {bool Function()? isCurrent, DateTime Function()? now})
      : _isCurrent = isCurrent,
        _now = now ?? DateTime.now;

  final GiftRepository _repository;
  final bool Function()? _isCurrent;
  final DateTime Function() _now;
  bool _disposed = false;
  bool get _current => !_disposed && (_isCurrent?.call() ?? true);

  GiftCampaign? _campaign;
  GiftCampaign get campaign => _campaign!;
  GiftEntry? entry;
  bool verified = false;
  bool joined = false;
  bool busy = false;
  String? error;
  bool available = false;
  bool skinFailed = false;
  bool refreshFailed = false;

  /// 首次下载礼盒图片可能要十几秒，首页据此显示加载提示。
  bool loadingSkin = false;
  DateTime? _checked;
  Map<String, Uint8List> skin = const {};

  Future<bool> _request<T>(
      Future<T> Function() send, void Function(T) apply, String failure,
      {bool refreshHome = false}) async {
    if (!_current || busy) return false;
    busy = true;
    error = null;
    notifyListeners();
    try {
      final response = await send();
      if (!_current) return false;
      apply(response);
      return true;
    } on DioException catch (e) {
      if (!_current) return false;
      final data = e.response?.data;
      if (data is Map && data['code'] == 'academic_required') {
        verified = false;
      }
      error = AppFeedback.dioErrorMessage(e, fallback: failure);
      return false;
    } catch (_) {
      if (_current) error = failure;
      return false;
    } finally {
      if (_current) {
        if (refreshHome) {
          refreshFailed = error != null;
          if (!refreshFailed) _checked = _now();
        }
        busy = false;
        notifyListeners();
      }
    }
  }

  bool shouldRefreshHome({required bool entered, required bool resumed}) {
    if (busy) return false;
    if (refreshFailed) return entered || resumed;
    final last = _checked;
    final now = _now();
    if (last == null ||
        last.year != now.year ||
        last.month != now.month ||
        last.day != now.day) {
      return true;
    }
    return resumed &&
        !available &&
        now.difference(last) > const Duration(minutes: 10);
  }

  Future<bool> prepareOpen() async {
    if (refreshFailed ||
        (joined && campaign.mode == 'timed' && entry?.result == null)) {
      if (!await refresh()) return false;
    }
    return available;
  }

  Future<bool> refresh() => _request(() async {
        final state = await _repository.fetch();
        final next = state.campaign;
        var files = skin;
        if (_current && next != null && _campaign?.skin.id != next.skin.id) {
          skinFailed = true;
          loadingSkin = true;
          notifyListeners();
          try {
            files = await _repository.loadSkin(next.skin);
          } finally {
            loadingSkin = false;
          }
        }
        return (state, files);
      }, (response) {
        final (state, files) = response;
        skinFailed = false;
        available = state.campaign != null;
        if (!available) {
          _campaign = null;
          entry = null;
          skin = const {};
          verified = joined = false;
          return;
        }
        _campaign = state.campaign;
        entry = state.entry;
        joined = campaign.lottery?.joined == true;
        verified = state.verified;
        skin = files;
      }, '礼盒加载失败，请重试', refreshHome: true);

  Future<bool> open() => _request(() => _repository.open(campaign.id),
      (value) => entry = value, '礼盒打开失败，请重试');

  Future<bool> reply(
          {int? score, required List<String> topics, required String text}) =>
      _request(
          () => _repository.reply(campaign.id,
              score: score, topics: topics, text: text),
          (value) => entry = value,
          '回信没有寄出，请重试');

  Future<bool> draw({String? prize}) async {
    if (!verified || campaign.mode != 'instant') return false;
    if (!campaign.test && entry?.result != null) return true;
    return _request(
        () =>
            _repository.draw(campaign.id, prize: campaign.test ? prize : null),
        (value) => entry = value,
        '开奖失败，请重试');
  }

  Future<bool> join() async {
    final lottery = campaign.lottery;
    if (!verified || campaign.mode != 'timed' || lottery == null) return false;
    if (joined) return true;
    return _request(
        () => _repository.join(lottery.id), (_) => joined = true, '参与失败，请重试');
  }

  Future<Uint8List> media(String url) => _repository.media(url);

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}

/// 只记录真正展示的本地日期。等待首页恢复、检查更新或撤下弹窗时不消耗当天的次数。
class GiftPrompt {
  GiftPrompt(this.store, this.userId);
  final AppPreferencesStore store;
  final int userId;

  String _key(int id) => 'gift_shown_${userId}_$id';
  String _day(DateTime at) => at.toIso8601String().split('T').first;

  bool canShow({
    required int campaignId,
    required DateTime now,
    required bool homeVisible,
    required bool feedReady,
    required bool updatesDone,
    required bool noticesDone,
    required bool skinReady,
  }) =>
      homeVisible &&
      feedReady &&
      updatesDone &&
      noticesDone &&
      skinReady &&
      store.getString(_key(campaignId)) != _day(now);

  Future<bool> markShown(int campaignId, DateTime now) =>
      store.setString(_key(campaignId), _day(now));
}
