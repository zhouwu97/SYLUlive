import 'package:dio/dio.dart';

class CommunityRepository {
  const CommunityRepository(this._dio);
  final Dio _dio;

  Future<Response> replyTarget(int postId) => _dio.get('/posts/$postId');
  Future<Response> checkInStatus() => _dio.get('/user/checkin/status');
}
