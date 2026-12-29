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

  Future<Response> dashboard() => _dio.get('/user/competitions/dashboard');
  Future<Response> categories() => _dio.get('/competitions/categories');
  Future<Response> overview() => _dio.get('/competitions/overview');
  Future<Response> userState() => _dio.get('/user/competitions/state');
  Future<Response> events(
          {required bool isFit,
          required Map<String, dynamic> filters,
          required int page,
          required int pageSize}) =>
      _dio.get(isFit ? '/user/competitions/candidates' : '/competitions/events',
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

  Future<Response> profile() =>
      _dio.get('/user/competition-capability-profile');
  Future<Response> aiAccess() =>
      _dio.get('/user/competition-capability-profile/ai-access',
          options: Options(extra: accessSession?.requestExtra));
  Future<Response> setAiAccess(bool enabled) =>
      _dio.put('/user/competition-capability-profile/ai-access',
          data: {'enabled': enabled},
          options: Options(extra: accessSession?.requestExtra));
  Future<Response> preference() => _dio.get('/user/competition-preference');
  Future<Response> savePreference(Map<String, dynamic> data) =>
      _dio.put('/user/competition-preference', data: data);
  Future<Response> awards() => _dio.get('/user/competition-awards');
  Future<Response> deleteAward(int id) =>
      _dio.delete('/user/competition-awards/$id');
  Future<Response> awardAction(int id, String action) =>
      _dio.post('/user/competition-awards/$id/$action');
  Future<Response> evidence(int awardId, int fileId) =>
      _dio.get('/user/competition-awards/$awardId/evidence/$fileId',
          options: Options(responseType: ResponseType.bytes));
  Future<Response> uploadEvidence(List<int> bytes, String name,
          {required String endpoint}) =>
      _dio.post(endpoint,
          data: FormData.fromMap(
              {'file': MultipartFile.fromBytes(bytes, filename: name)}));
  Future<Response> createAward(Map<String, dynamic> data) =>
      _dio.post('/user/competition-awards', data: data);
  Future<Response> updateAward(int? id, Map<String, dynamic> data) =>
      _dio.put('/user/competition-awards/$id', data: data);
}
