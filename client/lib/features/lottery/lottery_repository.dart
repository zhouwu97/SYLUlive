import 'package:dio/dio.dart';

import '../../services/publish_session_scope.dart';

class LotteryRepository {
  const LotteryRepository(this._dio);

  final Dio _dio;

  Future<Response<dynamic>> current() => _dio.get('/lottery/current');

  Future<Response<dynamic>> history() => _dio.get(
        '/lottery/history',
        queryParameters: const {'page': 1, 'page_size': 10},
      );

  Future<Response<dynamic>> join(
          int eventId, PublishSessionScope session, String key) =>
      _dio.post(
        '/lottery/$eventId/join',
        options: Options(headers: <String, dynamic>{
          'Idempotency-Key': key,
        }, extra: session.requestExtra),
      );

  Future<Response<Map<String, dynamic>>> boost(
          int eventId, int target, PublishSessionScope session) =>
      _dio.post<Map<String, dynamic>>(
        '/lottery/$eventId/boost',
        data: {'target_boost': target},
        options: Options(extra: session.requestExtra),
      );

  Future<Response<dynamic>> draw(
          int eventId, PublishSessionScope session, String key) =>
      _dio.post(
        '/admin/lottery/$eventId/draw',
        options: Options(headers: <String, dynamic>{
          'Idempotency-Key': key,
        }, extra: session.requestExtra),
      );
}
