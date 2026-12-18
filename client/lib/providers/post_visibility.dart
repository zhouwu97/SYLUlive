part of 'post_provider.dart';

mixin _FeedVisibility on _PostState {
  // ── FEED-3 乐观可见性 ─────────────────────────────────────────────

  /// 是否属于首页主 Tab（sort ∈ all/time/featured/following 且无版块 type）。
  bool _isMainFeedBoard(FeedKey key) {
    if (key.boardId != 1 ||
        key.type != null ||
        key.tagId != null ||
        key.topicId != null) {
      return false;
    }
    return key.sort == 'all' ||
        key.sort == 'time' ||
        key.sort == 'featured' ||
        key.sort == 'following';
  }

  void _syncBoardCacheAfterMutation(FeedKey key, _BoardState board) {
    if (!_enableCache) return;
    _savePostsToCache(
      key.boardId,
      key.sort,
      board.posts,
      type: key.type,
      tagId: key.tagId,
      topicId: key.topicId,
    );
  }

  void _restoreRemoved(List<_FeedRemovedEntry> removed) {
    for (final entry in removed) {
      final board = _boards[entry.boardKey];
      if (board == null) continue;
      final index = entry.originalIndex.clamp(0, board.posts.length);
      board.posts.insert(index, entry.post);
      _canonicalPosts[entry.post.id] = entry.post;
      board.revision++;
    }
  }

  /// 乐观「不感兴趣」：本地立即从 all 信息流移除该帖，成功后返回撤销记录；
  /// 服务端失败则回滚。source 为用户点击时所在 Tab（仅用于分析）。
  Future<FeedVisibilityUndo?> markPostNotInterestedOptimistic(
    Post post, {
    required String source,
  }) async {
    final removed = <_FeedRemovedEntry>[];
    for (final entry in _boards.entries) {
      if (!_isMainFeedBoard(entry.key) || entry.key.sort != 'all') {
        continue;
      }
      final board = entry.value;
      final index = board.posts.indexWhere((p) => p.id == post.id);
      if (index < 0) continue;
      final removedPost = board.posts[index];
      board.posts.removeAt(index);
      board.revision++;
      removed.add(_FeedRemovedEntry(
        boardKey: entry.key,
        post: removedPost,
        originalIndex: index,
        revisionAtMutation: board.revision,
      ));
      _syncBoardCacheAfterMutation(entry.key, board);
    }
    if (removed.isNotEmpty) notifyListeners();

    try {
      await _repository.notInterested(post.id, source);
    } catch (_) {
      _restoreRemoved(removed);
      if (removed.isNotEmpty) notifyListeners();
      return null;
    }
    return FeedVisibilityUndo._(
      isAuthorHide: false,
      postId: post.id,
      authorId: 0,
      removed: removed,
    );
  }

  /// 乐观「不看 TA」：本地立即从 all/time/featured/following 移除该作者全部帖子。
  Future<FeedVisibilityUndo?> hideAuthorOptimistic(int authorId) async {
    final removed = <_FeedRemovedEntry>[];
    for (final entry in _boards.entries) {
      if (!_isMainFeedBoard(entry.key)) continue;
      final board = entry.value;
      final boardRemoved = <_FeedRemovedEntry>[];
      for (var i = board.posts.length - 1; i >= 0; i--) {
        if (board.posts[i].authorId == authorId) {
          boardRemoved.add(_FeedRemovedEntry(
            boardKey: entry.key,
            post: board.posts[i],
            originalIndex: i,
            revisionAtMutation: board.revision,
          ));
          board.posts.removeAt(i);
        }
      }
      if (boardRemoved.isNotEmpty) {
        board.revision++;
        // 撤销的 revision 基准取变更提交后的 board revision。
        for (final e in boardRemoved) {
          e.revisionAtMutation = board.revision;
        }
        removed.addAll(boardRemoved);
        _syncBoardCacheAfterMutation(entry.key, board);
      }
    }
    if (removed.isNotEmpty) notifyListeners();

    try {
      await _repository.hideAuthor(authorId);
    } catch (_) {
      _restoreRemoved(removed);
      if (removed.isNotEmpty) notifyListeners();
      return null;
    }
    return FeedVisibilityUndo._(
      isAuthorHide: true,
      postId: 0,
      authorId: authorId,
      removed: removed,
    );
  }

  /// 撤销一次可见性变更（Snackbar「撤销」）。
  ///
  /// Revision 安全：仅当相关 board 的 revision 与变更时一致才原位插回；
  /// 若期间 Feed 已刷新（revision 变化），只调 API 撤销、不插回旧数据，
  /// 由下一次刷新与服务端对齐。
  Future<bool> undoFeedVisibility(FeedVisibilityUndo undo) async {
    try {
      if (undo.isAuthorHide) {
        await _repository.undoHideAuthor(undo.authorId);
      } else {
        await _repository.undoNotInterested(undo.postId);
      }
    } catch (_) {
      // API 撤销失败时保持当前隐藏状态，避免 UI 与服务端语义相反。
      return false;
    }

    final allSame = undo._removed.every((entry) {
      final board = _boards[entry.boardKey];
      return board != null && board.revision == entry.revisionAtMutation;
    });
    if (!allSame) return true;

    _restoreRemoved(undo._removed);
    for (final entry in undo._removed) {
      final board = _boards[entry.boardKey];
      if (board != null) _syncBoardCacheAfterMutation(entry.boardKey, board);
    }
    notifyListeners();
    return true;
  }
}
