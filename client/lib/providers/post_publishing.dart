part of 'post_provider.dart';

mixin _PostPublishing on _PostState {
  final AsyncActionGuard _actionGuard = AsyncActionGuard();
  final Map<String, String> _idempotencyKeys = <String, String>{};
  Future<CreatePostResult> createPost({
    required int boardId,
    required String content,
    String? title,
    String? postType,
    String? contentKind,
    String? contentBlocksJson,
    int? waterTagId,
    double? price,
    String? contactType,
    String? contact,
    List<int>? fileIds,
    List<String>? marketTags,
    int? teamNeededCount,
    List<String>? teamRoles,
    DateTime? teamDeadline,
    List<TopicSelection>? topics,
    PublishSessionScope? session,
  }) async {
    final isArticle = contentKind == 'article';
    final actionKey =
        'post-create:$boardId:$contentKind:$contentBlocksJson:$content:$title:$postType:$waterTagId:$price:'
        '$contactType:$contact:$fileIds:$marketTags:$teamNeededCount:'
        '$teamRoles:$teamDeadline:$topics';
    final idempotencyKey =
        _idempotencyKeys[actionKey] ??= newIdempotencyKey('post-create');
    try {
      final formData = FormData.fromMap({
        'board_id': boardId,
        if (!isArticle) 'content': content,
        if (isArticle) 'content_kind': 'article',
        if (isArticle && contentBlocksJson != null)
          'content_blocks_json': contentBlocksJson,
        if (title != null && title.isNotEmpty) 'title': title,
        if (postType != null) 'post_type': postType,
        if (waterTagId != null && waterTagId > 0) 'water_tag_id': waterTagId,
        if (price != null) 'price': price,
        if (contactType != null && contactType.isNotEmpty)
          'contact_type': contactType,
        if (contact != null && contact.isNotEmpty) 'contact': contact,
        if (!isArticle && fileIds != null && fileIds.isNotEmpty)
          'file_ids': fileIds.join(','),
        if (marketTags != null && marketTags.isNotEmpty)
          'market_tags': marketTags.join(','),
        if (!isArticle && teamNeededCount != null)
          'team_needed_count': teamNeededCount,
        if (!isArticle && teamRoles != null)
          'team_roles_json': jsonEncode(teamRoles),
        if (!isArticle && teamDeadline != null)
          'team_deadline': teamDeadline.toUtc().toIso8601String(),
        if (topics != null)
          'topics_json':
              jsonEncode(topics.map((topic) => topic.toJson()).toList()),
      });

      final response = await _actionGuard.run<Response<dynamic>>(
        actionKey,
        () => _repository.create(formData, idempotencyKey, session),
      );
      if (response.statusCode == 201) {
        Post? created;
        try {
          created = response.data is Map<String, dynamic>
              ? Post.fromJson(response.data as Map<String, dynamic>)
              : null;
        } catch (_) {
          // HTTP 已成功但正文无法解析，服务端可能已落库，必须按待核对处理。
          return const CreatePostResult(
            success: false,
            errorMessage: '服务器已接收内容但返回数据无法解析，请先到个人主页核对，避免重复发帖',
            outcomeUncertain: true,
          );
        }
        if (created == null || created.id <= 0) {
          // 响应已 201 但缺少有效帖子 ID，保留幂等键并标记待核对，避免重复发帖。
          return const CreatePostResult(
            success: false,
            errorMessage: '服务器已接收内容但未返回有效帖子编号，请先到个人主页核对，避免重复发帖',
            outcomeUncertain: true,
          );
        }
        _upsertPostInBoards(created);
        _idempotencyKeys.remove(actionKey);
        return CreatePostResult(success: true, post: created);
      }
      return CreatePostResult(
        success: false,
        errorMessage: '发布失败 (${response.statusCode})',
      );
    } on DioException catch (e) {
      final status = e.response?.statusCode;
      final uncertain = status == null || status >= 500;
      final msg = AppFeedback.dioErrorMessage(e, fallback: '发布失败');
      return CreatePostResult(
        success: false,
        errorMessage: msg,
        outcomeUncertain: uncertain,
      );
    } catch (e) {
      return CreatePostResult(success: false, errorMessage: '创建帖子失败: $e');
    }
  }

  Future<CreatePostResult> updatePost({
    required int postId,
    required int boardId,
    required String content,
    String? title,
    String? postType,
    String? contentBlocksJson,
    int? expectedRevision,
    int? waterTagId,
    double? price,
    String? contactType,
    String? contact,
    List<int>? fileIds,
    List<String>? marketTags,
    int? teamNeededCount,
    List<String>? teamRoles,
    DateTime? teamDeadline,
    bool sendTeamFields = false,
    bool sendWaterTagField = false,
    List<TopicSelection>? topics,
    PublishSessionScope? session,
  }) async {
    final isArticle = contentBlocksJson != null;
    final cacheEpoch = PostCacheService.activeSessionEpoch;
    final actionKey =
        'post-update:${session?.accountId}:${session?.accountSessionEpoch}:'
        '$postId:$boardId:$contentBlocksJson:$expectedRevision:$content:$title:$postType:$waterTagId:'
        '$price:$contactType:$contact:$fileIds:$marketTags:$teamNeededCount:'
        '$teamRoles:$teamDeadline:$sendTeamFields:$sendWaterTagField:$topics';
    final idempotencyKey =
        _idempotencyKeys[actionKey] ??= newIdempotencyKey('post-update');
    try {
      final formData = FormData.fromMap({
        'board_id': boardId,
        if (!isArticle) 'content': content,
        if (isArticle) 'content_blocks_json': contentBlocksJson,
        if (isArticle && expectedRevision != null)
          'expected_revision': expectedRevision,
        'title': title ?? '',
        'post_type': postType ?? '',
        'price': price ?? 0,
        'contact_type': contactType ?? '',
        'contact': contact ?? '',
        if (sendWaterTagField) 'water_tag_id': waterTagId ?? 0,
        if (!sendWaterTagField && waterTagId != null && waterTagId > 0)
          'water_tag_id': waterTagId,
        if (!isArticle) 'file_ids': fileIds?.join(',') ?? '',
        'market_tags': marketTags?.join(',') ?? '',
        if (!isArticle && sendTeamFields)
          'team_needed_count': teamNeededCount ?? 0,
        if (!isArticle && sendTeamFields)
          'team_roles_json': jsonEncode(teamRoles ?? const <String>[]),
        if (!isArticle && sendTeamFields)
          'team_deadline': teamDeadline?.toUtc().toIso8601String() ?? '',
        if (topics != null)
          'topics_json':
              jsonEncode(topics.map((topic) => topic.toJson()).toList()),
      });

      final response = await _actionGuard.run<Response<dynamic>>(
        actionKey,
        () => _repository.update(postId, formData, idempotencyKey, session),
      );
      if (response.statusCode == 200) {
        late final Post updated;
        try {
          updated = Post.fromJson(response.data as Map<String, dynamic>);
          if (updated.id != postId) {
            throw const FormatException('更新结果与原帖编号不符');
          }
        } catch (_) {
          return const CreatePostResult(
            success: false,
            errorMessage: '服务器已接收修改但返回数据无法解析，请先刷新文章核对，避免重复提交',
            outcomeUncertain: true,
          );
        }
        if (cacheEpoch == PostCacheService.activeSessionEpoch) {
          _replacePostInBoards(updated);
          notifyListeners();
        }
        _idempotencyKeys.remove(actionKey);
        return CreatePostResult(success: true, post: updated);
      }
      return CreatePostResult(
        success: false,
        errorMessage: '更新失败 (${response.statusCode})',
      );
    } on DioException catch (e) {
      final status = e.response?.statusCode;
      final uncertain = status == null || status >= 500;
      final msg = AppFeedback.dioErrorMessage(e, fallback: '更新失败');
      final data = e.response?.data;
      return CreatePostResult(
        success: false,
        errorMessage: msg,
        outcomeUncertain: uncertain,
        revisionConflict: isArticle &&
            status == 409 &&
            data is Map &&
            data['code'] == 'revision_conflict',
      );
    } catch (e) {
      return CreatePostResult(success: false, errorMessage: '更新帖子失败: $e');
    }
  }

  String? _lastStatusError;
  String? get lastStatusError => _lastStatusError;

  Future<Post?> updatePostStatus({
    required int postId,
    required String status,
  }) async {
    _lastStatusError = null;
    final actionKey = 'post-status:$postId:$status';
    final idempotencyKey =
        _idempotencyKeys[actionKey] ??= newIdempotencyKey('post-status');
    try {
      final response = await _actionGuard.run<Response<dynamic>>(
        actionKey,
        () => _repository.updateStatus(postId, status, idempotencyKey),
      );
      if (response.statusCode == 200 && response.data != null) {
        final updated = Post.fromJson(response.data as Map<String, dynamic>);
        _replacePostInBoards(updated);
        notifyListeners();
        _idempotencyKeys.remove(actionKey);
        return updated;
      }
    } on DioException catch (e) {
      _lastStatusError = AppFeedback.dioErrorMessage(e, fallback: '更新帖子状态失败');
      debugPrint('更新帖子状态失败: $_lastStatusError');
    } catch (e) {
      _lastStatusError = '更新帖子状态失败';
      debugPrint('更新帖子状态失败: $e');
    }
    return null;
  }

  Future<DeletePostResult> deletePostDetailed(int postId) async {
    final actionKey = 'post-delete:$postId';
    final idempotencyKey =
        _idempotencyKeys[actionKey] ??= newIdempotencyKey('post-delete');
    try {
      final response = await _actionGuard.run<Response<dynamic>>(
        actionKey,
        () => _repository.deletePost(postId, idempotencyKey),
      );
      if (response.statusCode == 200) {
        bool changedAny = false;
        for (final board in _boards.values) {
          final beforeLen = board.posts.length;
          board.posts.removeWhere((p) => p.id == postId);
          if (board.posts.length != beforeLen) {
            board.revision++;
            changedAny = true;
          }
        }
        if (changedAny) {
          notifyListeners();
        }
        _idempotencyKeys.remove(actionKey);
        return const DeletePostResult(success: true);
      }
      return DeletePostResult(
        success: false,
        errorMessage: '删除失败 (${response.statusCode})',
      );
    } on DioException catch (e) {
      final msg = AppFeedback.dioErrorMessage(e, fallback: '删除帖子失败');
      return DeletePostResult(success: false, errorMessage: msg);
    } catch (e) {
      final msg = '删除帖子失败: $e';
      return DeletePostResult(success: false, errorMessage: msg);
    }
  }

  Future<bool> deletePost(int postId) async {
    final result = await deletePostDetailed(postId);
    return result.success;
  }

  Future<DeletePostResult> deleteReplyDetailed(int replyId) async {
    _replyCache.invalidate();
    final actionKey = 'reply-delete:$replyId';
    final idempotencyKey =
        _idempotencyKeys[actionKey] ??= newIdempotencyKey('reply-delete');
    try {
      final response = await _actionGuard.run<Response<dynamic>>(
        actionKey,
        () => _repository.deleteReply(replyId, idempotencyKey),
      );
      if (response.statusCode == 200) {
        _idempotencyKeys.remove(actionKey);
        return const DeletePostResult(success: true);
      }
      return DeletePostResult(
        success: false,
        errorMessage: '删除失败 (${response.statusCode})',
      );
    } on DioException catch (e) {
      final msg = AppFeedback.dioErrorMessage(e, fallback: '删除评论失败');
      return DeletePostResult(success: false, errorMessage: msg);
    } catch (e) {
      final msg = '删除评论失败: $e';
      return DeletePostResult(success: false, errorMessage: msg);
    }
  }

  Future<bool> deleteReply(int replyId) async {
    final result = await deleteReplyDetailed(replyId);
    return result.success;
  }

  Future<PinPostResult> pinPost({
    required int postId,
    required DateTime pinnedUntil,
    int pinnedWeight = 50,
    String reason = '',
  }) async {
    try {
      final response =
          await _repository.pin(postId, pinnedUntil, pinnedWeight, reason);

      if (response.statusCode == 200) {
        final updated = _mergeMutationPost(
          Post.fromJson(response.data as Map<String, dynamic>),
          postId,
        );
        _replacePostInBoards(updated);
        notifyListeners();
        return PinPostResult(success: true, post: updated);
      }
      return PinPostResult(
        success: false,
        errorMessage: '置顶失败 (${response.statusCode})',
      );
    } on DioException catch (e) {
      return PinPostResult(
        success: false,
        errorMessage: AppFeedback.dioErrorMessage(e, fallback: '置顶失败'),
      );
    } catch (e) {
      return PinPostResult(success: false, errorMessage: '置顶失败: $e');
    }
  }

  Future<PinPostResult> unpinPost(int postId) async {
    try {
      final response = await _repository.unpin(postId);

      if (response.statusCode == 200) {
        final updated = _mergeMutationPost(
          Post.fromJson(response.data as Map<String, dynamic>),
          postId,
        );
        _replacePostInBoards(updated);
        notifyListeners();
        return PinPostResult(success: true, post: updated);
      }
      return PinPostResult(
        success: false,
        errorMessage: '取消置顶失败 (${response.statusCode})',
      );
    } on DioException catch (e) {
      return PinPostResult(
        success: false,
        errorMessage: AppFeedback.dioErrorMessage(e, fallback: '取消置顶失败'),
      );
    } catch (e) {
      return PinPostResult(success: false, errorMessage: '取消置顶失败: $e');
    }
  }
}
