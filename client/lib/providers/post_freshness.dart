part of 'post_provider.dart';

mixin _FeedFreshness on _PostState {
  // ---- 后台新鲜度探测 ----
  // 自动刷新只做“探测 + 暂存”，绝不直接覆写用户正在阅读的可见列表；
  // 是否应用由页面（顶部温和更新 / “内容有更新”浮条）决定。

  final Map<FeedKey, FreshnessProbeResult> _pendingFreshSnapshots = {};
  final Map<String, Future<FreshnessProbeResult?>> _probeInflight = {};

  /// 是否有尚未应用的探测快照（供页面显示“内容有更新”浮条）。
  bool hasPendingFreshSnapshot(int boardId,
          {String sort = 'time', String? type, int? tagId}) =>
      _pendingFreshSnapshots.containsKey(
        _stateKey(boardId, sort, type, tagId: tagId),
      );

  /// 拉取第一页做新鲜度探测：列表内容不变时返回 null，变化时暂存快照并返回。
  ///
  /// 探测受 [requestVersion] 保护：期间用户手动刷新或切换了信息流，
  /// 过期响应会被丢弃，不会污染新列表。
  Future<FreshnessProbeResult?> probeFreshness({
    int boardId = 1,
    String sort = 'time',
    String? type,
    int? tagId,
  }) {
    final key = _stateKey(boardId, sort, type, tagId: tagId);
    final reqKey = 'probe_$key';
    final inflight = _probeInflight[reqKey];
    if (inflight != null) return inflight;

    final future = _probeInternal(
      boardId: boardId,
      sort: sort,
      type: type,
      tagId: tagId,
    );
    _probeInflight[reqKey] = future;
    return future.whenComplete(() {
      if (_probeInflight[reqKey] == future) {
        _probeInflight.remove(reqKey);
      }
    });
  }

  Future<FreshnessProbeResult?> _probeInternal({
    required int boardId,
    required String sort,
    String? type,
    int? tagId,
  }) async {
    final board = _ensureBoard(boardId, sort: sort, type: type, tagId: tagId);
    final requestVersion = board.requestVersion;
    try {
      final response = await _repository.firstPage(
          boardId: boardId, sort: sort, type: type, tagId: tagId);
      if (requestVersion != board.requestVersion) return null;
      if (response.statusCode != 200) return null;

      final posts = ((response.data['posts'] as List?) ?? [])
          .map((e) => Post.fromJson(e))
          .toList();
      final pinned = ((response.data['pinned_posts'] as List?) ?? [])
          .map((e) => Post.fromJson(e))
          .toList();
      final algorithmVersion =
          response.data['algorithm_version']?.toString() ?? '';

      final currentIds = board.posts.take(20).map((p) => p.id).toSet();
      final newIds = posts.take(20).map((p) => p.id).toSet();
      final pinnedChanged = !setEquals(
        board.pinnedPosts.map((p) => p.id).toSet(),
        pinned.map((p) => p.id).toSet(),
      );
      final hasChanges = !setEquals(currentIds, newIds) || pinnedChanged;
      if (!hasChanges) return null;

      final result = FreshnessProbeResult(
        posts: posts,
        pinnedPosts: pinned,
        algorithmVersion: algorithmVersion,
        newPostCount: newIds.difference(currentIds).length,
        fetchedAt: DateTime.now(),
      );
      _pendingFreshSnapshots[_stateKey(boardId, sort, type, tagId: tagId)] =
          result;
      return result;
    } catch (e) {
      debugPrint('新鲜度探测失败(board=$boardId, sort=$sort): $e');
      return null;
    }
  }

  /// 应用暂存的新快照（用户点击“内容有更新”后调用）。
  ///
  /// 覆盖列表并同步持久化缓存；滚动回顶由调用方负责。
  Future<bool> applyPendingFreshSnapshot({
    int boardId = 1,
    String sort = 'time',
    String? type,
    int? tagId,
  }) async {
    final key = _stateKey(boardId, sort, type, tagId: tagId);
    final pending = _pendingFreshSnapshots.remove(key);
    if (pending == null) return false;

    final board = _ensureBoard(boardId, sort: sort, type: type, tagId: tagId);
    board.posts = pending.posts;
    board.pinnedPosts = pending.pinnedPosts;
    board.algorithmVersion = pending.algorithmVersion;
    board.sessionId = null;
    board.currentPage = 2;
    board.hasMore = pending.posts.length >= 20;
    board.lastSuccessfulRefreshAt = pending.fetchedAt;
    board.revision++;
    await _savePostsToCache(
      boardId,
      sort,
      board.posts,
      type: type,
      tagId: tagId,
    );
    notifyListeners();
    return true;
  }

  /// 丢弃暂存快照（切换信息流或页面销毁时调用，避免陈旧快照被误应用）。
  void clearPendingFreshSnapshot({
    int boardId = 1,
    String sort = 'time',
    String? type,
    int? tagId,
  }) {
    _pendingFreshSnapshots.remove(_stateKey(boardId, sort, type, tagId: tagId));
  }
}
