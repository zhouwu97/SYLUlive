import 'dart:async';

import 'package:dio/dio.dart';

import '../../services/publish_session_scope.dart';
import '../../utils/competition_batch_action_payload.dart';

class CompetitionRepository {
  const CompetitionRepository(this._dio, {this.accessSession});
  final Dio _dio;
  final PublishSessionScope? accessSession;
  bool sharesClient(CompetitionRepository other) =>
      identical(_dio, other._dio) &&
      accessSession?.accountId == other.accessSession?.accountId &&
      accessSession?.accountSessionEpoch ==
          other.accessSession?.accountSessionEpoch;

  Options get _accountOptions => Options(extra: accessSession?.requestExtra);

  Future<Response> dashboard() =>
      _dio.get('/user/competitions/dashboard', options: _accountOptions);
  Future<Response> categories() => _dio.get('/competitions/categories');
  Future<Response> overview() => _dio.get('/competitions/overview');
  Future<Response> userState() => _dio.get('/user/competitions/state');
  Future<Response> events(
          {required bool isFit,
          required Map<String, dynamic> filters,
          required int page,
          required int pageSize}) =>
      _dio.get(isFit ? '/user/competitions/candidates' : '/competitions/events',
          options: _accountOptions,
          queryParameters: {...filters, 'page': page, 'page_size': pageSize});
  Future<Response> event(int id) => _dio.get('/competitions/events/$id');
  Future<Response> copyToCalendar(int id) =>
      _dio.post('/user/competition-calendar/items/copy-from-official/$id');
  Future<Response> calendar() => _dio.get('/user/competition-calendar');
  Future<Response> shareCalendar() =>
      _dio.post('/user/competition-calendar/share');
  Future<Response> deleteItem(Object? id) =>
      _dio.delete('/user/competition-calendar/items/$id');
  Future<Response> updateItem(Object? id, Map<String, dynamic> data) =>
      _dio.put('/user/competition-calendar/items/$id', data: data);
  Future<Response> createItem(Map<String, dynamic> data) =>
      _dio.post('/user/competition-calendar/items', data: data);
  Future<Response> batch(List<int> ids, String action) => _dio.post(
      '/user/competition-calendar/items/batch-action',
      data:
          buildCompetitionCalendarBatchActionPayload(ids: ids, action: action));
  Future<Response> previewShare(String code) =>
      _dio.post('/user/competition-calendar/import-share/preview',
          data: {'share_code': code.trim()});
  Future<Response> commitShare(String code, String strategy) =>
      _dio.post('/user/competition-calendar/import-share/commit',
          data: {'share_code': code.trim(), 'strategy': strategy});
  Future<Response> previewJson(Map<String, dynamic> data) =>
      _dio.post('/user/competition-calendar/import-json/preview', data: data);
  Future<Response> commitJson(Object? events, String strategy) =>
      _dio.post('/user/competition-calendar/import-json/commit',
          data: {'strategy': strategy, 'events': events});

  Future<Response> profile() => _dio.get('/user/competition-capability-profile',
      options: _accountOptions);
  // 同一客户端里，档案与画像可在 PUT 返回前互相切换。仅等本次登录的写入，
  // 完成后仍向服务端查询，不共享授权值或将失败当成关闭。
  static final _accessWrites = Expando<Map<(int?, int?), Future<void>>>();
  (int?, int?) get _accessOwner =>
      (accessSession?.accountId, accessSession?.accountSessionEpoch);
  static const _accessPath = '/user/competition-capability-profile/ai-access';

  Future<Response> aiAccess() async {
    final pending = _accessWrites[_dio]?[_accessOwner];
    if (pending != null) await pending;
    return _dio.get(_accessPath, options: _accountOptions);
  }

  Future<Response> setAiAccess(bool enabled) async {
    final writes = _accessWrites[_dio] ??= {};
    final owner = _accessOwner;
    final previous = writes[owner];
    final done = Completer<void>();
    writes[owner] = done.future;
    try {
      if (previous != null) await previous;
      return await _dio.put(_accessPath,
          data: {'enabled': enabled}, options: _accountOptions);
    } finally {
      if (identical(writes[owner], done.future)) writes.remove(owner);
      done.complete();
    }
  }

  Future<Response> preference() =>
      _dio.get('/user/competition-preference', options: _accountOptions);
  Future<Response> savePreference(Map<String, dynamic> data) =>
      _dio.put('/user/competition-preference',
          data: data, options: _accountOptions);
  Future<Response> awards() =>
      _dio.get('/user/competition-awards', options: _accountOptions);
  Future<Response> deleteAward(int id) =>
      _dio.delete('/user/competition-awards/$id', options: _accountOptions);
  Future<Response> awardAction(int id, String action) => _dio
      .post('/user/competition-awards/$id/$action', options: _accountOptions);
  Future<Response> evidence(int awardId, int fileId) =>
      _dio.get('/user/competition-awards/$awardId/evidence/$fileId',
          options: Options(
              responseType: ResponseType.bytes,
              extra: accessSession?.requestExtra));
  Future<Response> uploadEvidence(List<int> bytes, String name,
          {required String endpoint}) =>
      _dio.post(endpoint,
          options: _accountOptions,
          data: FormData.fromMap(
              {'file': MultipartFile.fromBytes(bytes, filename: name)}));
  Future<Response> createAward(Map<String, dynamic> data) => _dio
      .post('/user/competition-awards', data: data, options: _accountOptions);
  Future<Response> updateAward(int? id, Map<String, dynamic> data) =>
      _dio.put('/user/competition-awards/$id',
          data: data, options: _accountOptions);
}
