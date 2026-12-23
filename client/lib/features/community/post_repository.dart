import 'package:dio/dio.dart';
import '../../config/api_constants.dart';
import '../../services/publish_session_scope.dart';

Map<String, dynamic> buildPostListParams({
  required int boardId,
  String? type,
  int? tagId,
  int? topicId,
  required String sort,
  required int page,
  required int loadedCount,
  String? sessionId,
  int limit = 20,
}) {
  final params = <String, dynamic>{
    'board': boardId,
    'type': type,
    'sort': sort,
    'limit': limit,
  };
  if (usesHomeFeedV2(
    boardId: boardId,
    sort: sort,
    type: type,
    tagId: tagId,
    topicId: topicId,
  )) {
    params['feed_version'] = 3;
  }
  params['capabilities'] = 'poll_v1';
  if (tagId != null) {
    params['tag_id'] = tagId;
  }
  if (topicId != null) {
    params['topic_id'] = topicId;
  }
  final usesSnapshot = sessionId != null && (sort == 'all' || sort == 'hot');
  if (usesSnapshot) {
    params.addAll({
      'scene': 'loadmore',
      'session_id': sessionId,
      'offset': loadedCount,
    });
  } else {
    params['page'] = page;
  }
  return params;
}

bool usesHomeFeedV2({
  required int boardId,
  required String sort,
  String? type,
  int? tagId,
  int? topicId,
}) {
  final normalizedType = type?.trim() ?? '';
  return boardId == 1 &&
      normalizedType.isEmpty &&
      tagId == null &&
      topicId == null &&
      (sort == 'all' || sort == 'time');
}

class PostRepository {
  const PostRepository(this._dio);
  final Dio _dio;

  String _postsEndpoint(String sort, {String? type}) {
    final hasSectionType = type != null && type.trim().isNotEmpty;
    return sort == 'featured' && !hasSectionType ? '/posts/featured' : '/posts';
  }

  /// 写请求选项。
  ///
  /// [session] 是点击提交时捕获的账号会话边界：带上它，认证拦截器会在发送前
  /// 确认「当前仍是发起操作的那个账号」，避免异步等待期间切号后以新身份写入。
  Options _writeOptions(String idempotencyKey, {PublishSessionScope? session}) {
    return Options(
      headers: <String, dynamic>{
        'Idempotency-Key': idempotencyKey,
      },
      extra: <String, dynamic>{
        if (session != null) ...session.requestExtra,
      },
    );
  }

  Future<Response> firstPage({
    required int boardId,
    required String sort,
    String? type,
    int? tagId,
    int? topicId,
    CancelToken? cancelToken,
    Duration? budget,
  }) {
    final params = <String, dynamic>{
      'board': boardId,
      'type': type,
      'sort': sort,
      'page': 1,
      'limit': 20,
      'scene': 'refresh',
    };
    if (usesHomeFeedV2(
        boardId: boardId,
        sort: sort,
        type: type,
        tagId: tagId,
        topicId: topicId)) {
      params['feed_version'] = 3;
    }
    params['capabilities'] = 'poll_v1';
    if (tagId != null) {
      params['tag_id'] = tagId;
    }
    if (topicId != null) {
      params['topic_id'] = topicId;
    }

    return _feed(sort, type, params, cancelToken, budget);
  }

  Future<Response> nextPage({
    required int boardId,
    required String sort,
    String? type,
    int? tagId,
    int? topicId,
    required int page,
    required int loadedCount,
    String? sessionId,
    required CancelToken cancelToken,
    required Duration budget,
  }) {
    final params = buildPostListParams(
      boardId: boardId,
      type: type,
      tagId: tagId,
      topicId: topicId,
      sort: sort,
      page: page,
      loadedCount: loadedCount,
      sessionId: sessionId,
    );

    return _feed(sort, type, params, cancelToken, budget);
  }

  Future<Response> _feed(String sort, String? type, Map<String, dynamic> params,
          CancelToken? cancelToken, Duration? budget) =>
      _dio.get(
        _postsEndpoint(sort, type: type),
        queryParameters: params,
        cancelToken: cancelToken,
        options: budget == null
            ? null
            : Options(
                extra: <String, dynamic>{
                  'request_budget_ms': budget.inMilliseconds,
                },
              ),
      );

  Future<Response> search(
          {required int boardId,
          required String? type,
          required String sort,
          required int limit,
          required String query}) =>
      _dio.get(
        '/posts',
        queryParameters: {
          'board': boardId,
          'type': type,
          'sort': sort,
          'page': 1,
          'limit': limit,
          'q': query,
          'capabilities': 'poll_v1',
        },
      );

  Future<Response> create(FormData formData, String idempotencyKey,
          PublishSessionScope? session) =>
      _dio.post(
        '/posts',
        data: formData,
        options: _writeOptions(idempotencyKey, session: session),
      );
  Future<Response> update(int postId, FormData formData, String idempotencyKey,
          PublishSessionScope? session) =>
      _dio.put(
        '/posts/$postId',
        data: formData,
        options: _writeOptions(idempotencyKey, session: session),
      );
  Future<Response> updateStatus(
          int postId, String status, String idempotencyKey) =>
      _dio.patch(
        '/posts/$postId/status',
        data: {'status': status},
        options: _writeOptions(idempotencyKey),
      );
  Future<Response> upload(MultipartFile file,
          {ProgressCallback? onProgress,
          CancelToken? cancelToken,
          PublishSessionScope? session}) =>
      _dio.post(
        '/upload',
        data: FormData.fromMap({'file': file}),
        onSendProgress: onProgress,
        cancelToken: cancelToken,
        options: Options(
          extra: <String, dynamic>{
            if (session != null) ...session.requestExtra,
          },
        ),
      );

  Future<Response> deletePost(int postId, String idempotencyKey) => _dio.delete(
        '/posts/$postId',
        options: _writeOptions(idempotencyKey),
      );
  Future<Response> deleteReply(int replyId, String idempotencyKey) =>
      _dio.delete(
        '/replies/$replyId',
        options: _writeOptions(idempotencyKey),
      );
  Future<Response> pin(
          int postId, DateTime pinnedUntil, int pinnedWeight, String reason) =>
      _dio.post(
        '/admin/posts/$postId/pin',
        data: {
          'pinned_until': pinnedUntil.toUtc().toIso8601String(),
          'pinned_weight': pinnedWeight,
          'reason': reason,
        },
      );

  Future<Response> unpin(int postId) => _dio.post('/admin/posts/$postId/unpin');
  Future<Response> setPostLike(int postId, {required bool like}) => like
      ? _dio.post('/posts/$postId/like')
      : _dio.delete('/posts/$postId/like');
  Future<Response> setReplyLike(int replyId, {required bool like}) => like
      ? _dio.post('/replies/$replyId/like')
      : _dio.delete('/replies/$replyId/like');
  Future<Response> reconcile(int postId) =>
      _dio.get('/posts/$postId', queryParameters: {'capabilities': 'poll_v1'});
  Future<Response> notInterested(int postId, String source) =>
      _dio.put(ApiConstants.feedNotInterestedPath(postId),
          queryParameters: {'source': source});
  Future<Response> hideAuthor(int authorId) =>
      _dio.put(ApiConstants.feedHiddenAuthorPath(authorId));
  Future<Response> undoHideAuthor(int authorId) =>
      _dio.delete(ApiConstants.feedHiddenAuthorPath(authorId));
  Future<Response> undoNotInterested(int postId) =>
      _dio.delete(ApiConstants.feedNotInterestedPath(postId));
}
