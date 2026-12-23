import 'package:dio/dio.dart';

final class PostDetailRepository {
  const PostDetailRepository(this._dio);
  final Dio _dio;
  Future<Response> applyCollaboration(int id, String reason) => _dio
      .post('/posts/$id/collaboration-applications', data: {'reason': reason});
  Future<List<Response>> receivedCreationRequests() => Future.wait([
        _dio.get('/user/collaboration-applications/received'),
        _dio.get('/user/revision-proposals/received')
      ]);
  Future<Response> createRevisionProposal(int id, Map<String, dynamic> data) =>
      _dio.post('/posts/$id/revision-proposals', data: data);
  Future<Response> reviewCollaboration(Object? id, bool approve) => _dio.post(
      '/collaboration-applications/$id/${approve ? 'approve' : 'reject'}',
      data: {'reply': approve ? '同意共同创作' : '暂不接受'});
  Future<Response> reviewRevision(Object? id, bool approve) =>
      _dio.post('/revision-proposals/$id/${approve ? 'approve' : 'reject'}',
          data: {'reply': approve ? '发布修改版本' : '暂不发布'});
  Future<Response> submitRectificationReview(int id) =>
      _dio.post('/posts/$id/rectification-review');
  Future<Response> restorePost(int id, String reason) =>
      _dio.post('/admin/posts/$id/restore', data: {'reason': reason});
  Future<Response> unfeaturePost(int id) =>
      _dio.post('/admin/posts/$id/unfeature');
  Future<Response> applyFeatured(int id, String reason) =>
      _dio.post('/posts/$id/featured-applications', data: {'reason': reason});
  Future<Response> deleteReply(int id) => _dio.delete('/replies/$id');
  Future<Response> replyContext(int postId, int id) =>
      _dio.get('/posts/$postId/replies/$id/context');
  Future<Response> replyChildren(int postId, int id,
          {required int limit,
          String? cursor,
          int? beforeReplyId,
          required CancelToken cancelToken}) =>
      _dio.get('/posts/$postId/replies/$id/children',
          queryParameters: {
            'limit': limit,
            if (cursor != null) 'cursor': cursor,
            if (cursor == null && beforeReplyId != null)
              'before_reply_id': beforeReplyId
          },
          cancelToken: cancelToken);
}
