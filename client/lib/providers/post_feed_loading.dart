part of 'post_provider.dart';

mixin _FeedLoading on _PostState {
  void _claimLoading(_BoardState board, int requestVersion,
      {required bool showLoading}) {
    if (showLoading) {
      board.isLoading = true;
    }
    // 刷新通常保留已有列表并不显示全屏 loading；如果它接管了仍在
    // 进行中的翻页，也要成为唯一能在 finally 中复位 loading 的请求。
    if (board.isLoading) {
      board.loadingOwnerVersion = requestVersion;
    }
  }

  bool _releaseLoading(_BoardState board, int requestVersion) {
    if (board.loadingOwnerVersion != requestVersion) return false;
    board.loadingOwnerVersion = null;
    if (!board.isLoading) return false;
    board.isLoading = false;
    return true;
  }

  void _releaseCancelToken(_BoardState board, CancelToken cancelToken) {
    if (identical(board.cancelToken, cancelToken)) {
      board.cancelToken = null;
    }
  }

  Future<void> ensureInitialFeed({
    int boardId = 1,
    String? type,
    int? tagId,
    int? topicId,
    String sort = 'time',
  }) {
    final board = _ensureBoard(
      boardId,
      sort: sort,
      type: type,
      tagId: tagId,
      topicId: topicId,
    );
    if (board.hasLoaded) {
      markInitialFeedDone();
      return Future<void>.value();
    }

    if (_initialFeedCompleter != null && _initialFeedCompleter!.isCompleted) {
      resetInitialFeedSignal(force: true);
    } else {
      resetInitialFeedSignal();
    }

    final key = 'feed_initial_${boardId}_${sort}_${type}_${tagId}_$topicId';
    if (_inflightRequests.containsKey(key)) {
      return _inflightRequests[key]!;
    }
    final refreshKey = 'refresh_${boardId}_${sort}_${type}_${tagId}_$topicId';
    if (_inflightRequests.containsKey(refreshKey)) {
      final signalEpoch = _initialFeedSignalEpoch;
      return _inflightRequests[refreshKey]!.whenComplete(() {
        if (_initialFeedSignalEpoch == signalEpoch) {
          markInitialFeedDone();
        }
      });
    }

    final signalEpoch = _initialFeedSignalEpoch;
    late final Future<void> future;
    future = _loadInitialFeedInternal(
      boardId: boardId,
      type: type,
      tagId: tagId,
      topicId: topicId,
      sort: sort,
    ).whenComplete(() {
      if (_inflightRequests[key] == future) {
        _inflightRequests.remove(key);
        if (_initialFeedSignalEpoch == signalEpoch) {
          markInitialFeedDone();
        }
      }
    });
    _inflightRequests[key] = future;
    return future;
  }

  Future<void> _loadInitialFeedInternal({
    int boardId = 1,
    String? type,
    int? tagId,
    int? topicId,
    String sort = 'time',
  }) async {
    final board = _ensureBoard(
      boardId,
      sort: sort,
      type: type,
      tagId: tagId,
      topicId: topicId,
    );
    board.currentSort = sort;
    final requestVersion = ++board.requestVersion;
    board.cancelToken?.cancel();
    final cancelToken = CancelToken();
    board.cancelToken = cancelToken;
    // 预算从初始化任务开始计时，包含本地缓存读取与后续网络请求。
    final budgetTimer = Timer(_feedRequestBudget, () {
      cancelToken.cancel('Initial feed cumulative budget exceeded (10s)');
    });

    CachedPostFeed? cachedFeed;

    // 缓存读取和网络请求共用同一逻辑请求作用域，任何 stale return 都必须
    // 经过 finally，避免旧 timer 或 loading 状态留在 board 上。
    try {
      // 步骤 1：读取本地合规缓存并先上屏（SWR）
      if (_enableCache && sort != 'following' && topicId == null) {
        try {
          cachedFeed = await PostCacheService.loadPosts(
            boardId,
            sort: sort,
            type: type,
            tagId: tagId,
            expectedSessionEpoch: PostCacheService.activeSessionEpoch,
          ).timeout(_feedRequestBudget, onTimeout: () => null);
          if (requestVersion == board.requestVersion &&
              cachedFeed != null &&
              cachedFeed.freshness == PostFeedCacheFreshness.fresh &&
              cachedFeed.posts.isNotEmpty) {
            board.posts = cachedFeed.posts;
            if (usesHomeFeedV2(
              boardId: boardId,
              sort: sort,
              type: type,
              tagId: tagId,
              topicId: topicId,
            )) {
              board.pinnedPosts = cachedFeed.pinnedPosts;
              board.algorithmVersion = cachedFeed.algorithmVersion;
            }
            board.hasCacheLoaded = true;
            board.revision++;
            notifyListeners();
          }
        } catch (e) {
          debugPrint('读取首屏帖子缓存失败: $e');
        }
      }

      if (requestVersion != board.requestVersion) return;
      _claimLoading(board, requestVersion, showLoading: board.posts.isEmpty);
      if (board.posts.isEmpty) {
        board.error = null;
        board.revision++;
        notifyListeners();
      }

      // 步骤 2：发起网络请求获取第一页，继续使用同一累计预算。
      board.sessionId = null;
      final useHomeFeedV2 = usesHomeFeedV2(
        boardId: boardId,
        sort: sort,
        type: type,
        tagId: tagId,
        topicId: topicId,
      );
      final response = await _repository.firstPage(
          boardId: boardId,
          sort: sort,
          type: type,
          tagId: tagId,
          topicId: topicId,
          cancelToken: cancelToken,
          budget: _feedRequestBudget);
      if (requestVersion != board.requestVersion) return;
      if (response.statusCode == 200) {
        board.sessionId = response.data['session_id']?.toString();
        final newPosts = ((response.data['posts'] as List?) ?? [])
            .map((e) => Post.fromJson(e))
            .toList();

        if (useHomeFeedV2) {
          final pinned = ((response.data['pinned_posts'] as List?) ?? [])
              .map((e) => Post.fromJson(e))
              .toList();
          board.pinnedPosts = pinned;
          board.algorithmVersion =
              response.data['algorithm_version']?.toString() ?? '';
        }

        board.posts = newPosts;
        // 首屏响应已经消费第一页，下一次 loadPosts 必须从第二页开始。
        board.currentPage = 2;
        board.hasLoaded = true;
        board.hasCacheLoaded = true;
        final total = (response.data['total'] as num?)?.toInt();
        final serverHasMore = response.data['has_more'];
        board.hasMore = serverHasMore is bool
            ? serverHasMore
            : total != null
                ? newPosts.length < total
                : newPosts.length >= 20;
        board.error = null;

        unawaited(_savePostsToCache(
          boardId,
          sort,
          List<Post>.from(board.posts),
          type: type,
          tagId: tagId,
          topicId: topicId,
          pinnedPosts:
              useHomeFeedV2 ? List<Post>.from(board.pinnedPosts) : null,
          algorithmVersion: useHomeFeedV2 ? board.algorithmVersion : null,
          sessionEpoch: board.sessionEpoch,
        ));
      }
    } on DioException catch (e) {
      if (requestVersion == board.requestVersion) {
        if (board.posts.isEmpty &&
            cachedFeed != null &&
            cachedFeed.freshness == PostFeedCacheFreshness.stale &&
            cachedFeed.posts.isNotEmpty) {
          board.posts = cachedFeed.posts;
          if (usesHomeFeedV2(
            boardId: boardId,
            sort: sort,
            type: type,
            tagId: tagId,
            topicId: topicId,
          )) {
            board.pinnedPosts = cachedFeed.pinnedPosts;
            board.algorithmVersion = cachedFeed.algorithmVersion;
          }
          board.currentPage = 2;
          board.hasLoaded = true;
          board.hasCacheLoaded = true;
          board.hasMore = cachedFeed.posts.length >= 20;
        }
        if (board.posts.isEmpty) {
          board.error = AppFeedback.dioErrorMessage(e);
        }
      }
    } catch (e) {
      if (requestVersion == board.requestVersion && board.posts.isEmpty) {
        if (cachedFeed != null &&
            cachedFeed.freshness == PostFeedCacheFreshness.stale &&
            cachedFeed.posts.isNotEmpty) {
          board.posts = cachedFeed.posts;
          if (usesHomeFeedV2(
            boardId: boardId,
            sort: sort,
            type: type,
            tagId: tagId,
            topicId: topicId,
          )) {
            board.pinnedPosts = cachedFeed.pinnedPosts;
            board.algorithmVersion = cachedFeed.algorithmVersion;
          }
          board.currentPage = 2;
          board.hasLoaded = true;
          board.hasCacheLoaded = true;
          board.hasMore = cachedFeed.posts.length >= 20;
        } else {
          board.error = e.toString();
        }
      }
    } finally {
      budgetTimer.cancel();
      _releaseCancelToken(board, cancelToken);
      if (requestVersion == board.requestVersion) {
        _releaseLoading(board, requestVersion);
        board.revision++;
        notifyListeners();
      }
    }
  }

  /// SWR 模式：先读缓存秒开 → 后台增量拉取
  Future<void> _loadCachedThenRefresh(
    int boardId, {
    String? type,
    int? tagId,
    int? topicId,
    String sort = 'time',
  }) async {
    final board = _ensureBoard(
      boardId,
      sort: sort,
      type: type,
      tagId: tagId,
      topicId: topicId,
    );
    if (board.hasCacheLoaded) return;
    board.hasCacheLoaded = true;
    board.currentSort = sort;
    final requestVersion = ++board.requestVersion;
    board.cancelToken?.cancel();
    final cancelToken = CancelToken();
    board.cancelToken = cancelToken;
    final budgetTimer = Timer(_feedRequestBudget, () {
      cancelToken
          .cancel('Cached feed refresh cumulative budget exceeded (10s)');
    });

    _claimLoading(board, requestVersion, showLoading: board.posts.isEmpty);
    if (board.posts.isEmpty) {
      board.error = null;
      board.revision++;
      notifyListeners();
    }

    CachedPostFeed? cachedFeed;
    bool succeeded = false;

    try {
      // 第一步：极速上屏 — 仅允许 fresh 缓存直接展示；stale 只作为
      // 网络失败且没有其他正文可用时的降级内容。
      if (_enableCache && sort != 'following' && topicId == null) {
        try {
          cachedFeed = await PostCacheService.loadPosts(
            boardId,
            sort: sort,
            type: type,
            tagId: tagId,
            expectedSessionEpoch: board.sessionEpoch,
          ).timeout(_feedRequestBudget, onTimeout: () => null);
          if (requestVersion != board.requestVersion) return;
          if (cachedFeed != null &&
              cachedFeed.posts.isNotEmpty &&
              cachedFeed.freshness == PostFeedCacheFreshness.fresh) {
            board.posts = cachedFeed.posts;
            if (usesHomeFeedV2(
                boardId: boardId,
                sort: sort,
                type: type,
                tagId: tagId,
                topicId: topicId)) {
              board.pinnedPosts = cachedFeed.pinnedPosts;
              board.algorithmVersion = cachedFeed.algorithmVersion;
            }
            board.revision++;
            notifyListeners();
          }
        } catch (_) {}
      }

      // 第二步：重新拉取最新第一页，刷新作者头像、图片、统计等完整数据。
      // 只按 since 增量拉取会让旧缓存里的作者资料长期停留在过期状态，
      // 杀后台重启后就容易看到文字头像或旧头像。
      if (requestVersion != board.requestVersion) return;
      board.sessionId = null; // 清除老的会话快照
      final response = await _repository.firstPage(
          boardId: boardId,
          sort: sort,
          type: type,
          tagId: tagId,
          topicId: topicId,
          cancelToken: cancelToken,
          budget: _feedRequestBudget);
      if (requestVersion != board.requestVersion) return;
      if (response.statusCode == 200) {
        succeeded = true;
        final data = response.data;
        if (data['session_id'] != null) {
          board.sessionId = data['session_id'];
        }
        final newPosts = ((data['posts'] as List?) ?? [])
            .map((e) => Post.fromJson(e))
            .toList();
        final pinned = ((data['pinned_posts'] as List?) ?? [])
            .map((e) => Post.fromJson(e))
            .toList();
        final isHomeV2 = usesHomeFeedV2(
          boardId: boardId,
          sort: sort,
          type: type,
          tagId: tagId,
          topicId: topicId,
        );
        if (isHomeV2) {
          board.pinnedPosts = pinned;
          board.algorithmVersion = data['algorithm_version']?.toString() ?? '';
        }

        board.posts = newPosts;
        if (isHomeV2) {
          board.pinnedPosts = pinned;
        }
        unawaited(_savePostsToCache(
          boardId,
          sort,
          List<Post>.from(board.posts),
          type: type,
          tagId: tagId,
          topicId: topicId,
          pinnedPosts: isHomeV2 ? List<Post>.from(pinned) : null,
          algorithmVersion: isHomeV2 ? board.algorithmVersion : null,
        ));

        final total = (data['total'] as num?)?.toInt();
        final serverHasMore = data['has_more'];
        board.hasMore = serverHasMore is bool
            ? serverHasMore
            : total != null
                ? board.posts.length < total
                : newPosts.length >= 20;
        board.currentPage = 2;
      }
    } on DioException catch (e) {
      if (requestVersion == board.requestVersion) {
        if (board.posts.isEmpty &&
            cachedFeed != null &&
            cachedFeed.posts.isNotEmpty &&
            cachedFeed.freshness == PostFeedCacheFreshness.stale) {
          board.posts = cachedFeed.posts;
          if (usesHomeFeedV2(
              boardId: boardId, sort: sort, type: type, tagId: tagId)) {
            board.pinnedPosts = cachedFeed.pinnedPosts;
            board.algorithmVersion = cachedFeed.algorithmVersion;
          }
          board.currentPage = 2;
          board.hasMore = cachedFeed.posts.length >= 20;
        }
        board.error = AppFeedback.dioErrorMessage(e);
        debugPrint('增量拉取失败(board=$boardId): ${e.type}');
      }
    } catch (e) {
      if (requestVersion == board.requestVersion) {
        if (board.posts.isEmpty &&
            cachedFeed != null &&
            cachedFeed.posts.isNotEmpty &&
            cachedFeed.freshness == PostFeedCacheFreshness.stale) {
          board.posts = cachedFeed.posts;
          if (usesHomeFeedV2(
              boardId: boardId, sort: sort, type: type, tagId: tagId)) {
            board.pinnedPosts = cachedFeed.pinnedPosts;
            board.algorithmVersion = cachedFeed.algorithmVersion;
          }
          board.currentPage = 2;
          board.hasMore = cachedFeed.posts.length >= 20;
        }
        board.error = e.toString();
        debugPrint('增量拉取异常(board=$boardId)');
      }
    } finally {
      budgetTimer.cancel();
      _releaseCancelToken(board, cancelToken);
      if (requestVersion == board.requestVersion) {
        board.hasLoaded = true;
        _releaseLoading(board, requestVersion);
        if (succeeded) {
          board.lastSuccessfulRefreshAt = DateTime.now();
        }
        board.revision++;
        notifyListeners();
      }
    }
  }

  /// 加载更多（翻页）
  Future<void> loadPosts({
    int boardId = 1,
    String? type,
    int? tagId,
    int? topicId,
    String sort = 'time',
  }) {
    final board = _ensureBoard(
      boardId,
      sort: sort,
      type: type,
      tagId: tagId,
      topicId: topicId,
    );
    final page = board.currentPage;
    final isInitialPage1 = page == 1;
    final key = isInitialPage1
        ? 'feed_initial_${boardId}_${sort}_${type}_${tagId}_$topicId'
        : 'load_${boardId}_${sort}_${type}_${tagId}_${topicId}_$page';

    if (_inflightRequests.containsKey(key)) return _inflightRequests[key]!;

    late final Future<void> future;
    future = _loadPostsInternal(
            boardId: boardId,
            type: type,
            tagId: tagId,
            topicId: topicId,
            sort: sort)
        .whenComplete(() {
      if (_inflightRequests[key] == future) {
        _inflightRequests.remove(key);
      }
    });
    _inflightRequests[key] = future;
    return future;
  }

  Future<void> _loadPostsInternal({
    int boardId = 1,
    String? type,
    int? tagId,
    int? topicId,
    String sort = 'time',
  }) async {
    final board = _ensureBoard(
      boardId,
      sort: sort,
      type: type,
      tagId: tagId,
      topicId: topicId,
    );

    // 首次加载走 SWR
    if (!board.hasCacheLoaded) {
      await _loadCachedThenRefresh(boardId,
          type: type, tagId: tagId, topicId: topicId, sort: sort);
      return;
    }

    if (board.hasLoaded && board.currentSort != sort) {
      await refresh(
        boardId: boardId,
        type: type,
        tagId: tagId,
        topicId: topicId,
        sort: sort,
      );
      return;
    }

    if (board.isLoading || !board.hasMore) return;
    // 必须自增版本号：列表非空时的刷新不会置 isLoading（见 _refreshInternal），
    // 只读版本号会让在途刷新的版本号与本次翻页相同，翻页响应不被丢弃，
    // 与刷新结果互相踩踏后整页被跳过。
    final requestVersion = ++board.requestVersion;
    // 覆盖还是合并必须按"发起请求时"的页码判定，不能事后读 board.currentPage：
    // 刷新会把 currentPage 重排为 1，事后读会把翻页响应错当成第一页整列覆盖。
    final requestedPage = board.currentPage;
    board.cancelToken?.cancel();
    final cancelToken = CancelToken();
    board.cancelToken = cancelToken;
    _claimLoading(board, requestVersion, showLoading: true);
    board.error = null;
    board.revision++;
    notifyListeners();
    final budgetTimer = Timer(_feedRequestBudget, () {
      cancelToken.cancel('Feed page cumulative budget exceeded (10s)');
    });

    try {
      final usesSnapshot =
          board.sessionId != null && (sort == 'all' || sort == 'hot');
      final response = await _repository.nextPage(
          boardId: boardId,
          sort: sort,
          type: type,
          tagId: tagId,
          topicId: topicId,
          page: requestedPage,
          loadedCount: board.posts.length,
          sessionId: board.sessionId,
          cancelToken: cancelToken,
          budget: _feedRequestBudget);
      if (requestVersion != board.requestVersion) return;
      if (response.statusCode == 200) {
        final data = response.data;
        if (data['session_id'] != null) {
          board.sessionId = data['session_id'];
        }
        final newPosts = ((data['posts'] as List?) ?? [])
            .map((e) => Post.fromJson(e))
            .toList();

        if (requestedPage == 1) {
          board.posts = newPosts;
          board.currentPage = 2;
        } else {
          final existingIndexMap = {
            for (var i = 0; i < board.posts.length; i++) board.posts[i].id: i,
          };
          for (final np in newPosts) {
            final idx = existingIndexMap[np.id];
            if (idx != null) {
              board.posts[idx] = np; // 更新已存在的帖子（比如有评论数更新）
            } else {
              board.posts.add(np); // 尾部追加新帖子
            }
          }
        }

        final total = (data['total'] as num?)?.toInt();
        final serverHasMore = data['has_more'];
        board.hasMore = serverHasMore is bool
            ? serverHasMore
            : total != null
                ? board.posts.length < total
                : newPosts.length >= 20;
        // 期间若发生过刷新（currentPage 已被重排），不要再把页码往前推，
        // 否则下一页会被跳过。
        if (!usesSnapshot && board.currentPage == requestedPage) {
          board.currentPage = requestedPage + 1;
        }
      }
    } on DioException catch (e) {
      if (requestVersion != board.requestVersion) return;
      final data = e.response?.data;
      final isFeedSessionExpired = e.response?.statusCode == 409 &&
          data is Map &&
          data['code']?.toString() == 'feed_session_expired';

      if (isFeedSessionExpired &&
          usesHomeFeedV2(
              boardId: boardId,
              sort: sort,
              type: type,
              tagId: tagId,
              topicId: topicId)) {
        if (!board.isRecoveringExpiredSession) {
          board.isRecoveringExpiredSession = true;
          board.sessionId = null;
          board.error = null;
          board.isLoading = false;
          board.loadingOwnerVersion = null;
          try {
            await _refreshInternal(
              boardId: boardId,
              type: type,
              tagId: tagId,
              topicId: topicId,
              sort: sort,
            );
          } finally {
            board.isRecoveringExpiredSession = false;
          }
          return;
        }
      }
      board.error = AppFeedback.dioErrorMessage(e);
    } catch (e) {
      if (requestVersion == board.requestVersion) {
        board.error = e.toString();
      }
    } finally {
      budgetTimer.cancel();
      _releaseCancelToken(board, cancelToken);
      if (requestVersion == board.requestVersion) {
        _releaseLoading(board, requestVersion);
        board.hasLoaded = true;
        board.revision++;
        notifyListeners();
      }
    }
  }

  Future<void> refresh({
    int boardId = 1,
    String? type,
    int? tagId,
    int? topicId,
    String sort = 'time',
  }) {
    final initialKey =
        'feed_initial_${boardId}_${sort}_${type}_${tagId}_$topicId';
    if (_inflightRequests.containsKey(initialKey)) {
      return _inflightRequests[initialKey]!;
    }

    final key = 'refresh_${boardId}_${sort}_${type}_${tagId}_$topicId';

    if (_inflightRequests.containsKey(key)) return _inflightRequests[key]!;

    late final Future<void> future;
    future = _refreshInternal(
      boardId: boardId,
      type: type,
      tagId: tagId,
      topicId: topicId,
      sort: sort,
    ).whenComplete(() {
      if (_inflightRequests[key] == future) {
        _inflightRequests.remove(key);
      }
    });
    _inflightRequests[key] = future;
    return future;
  }

  Future<void> _refreshInternal({
    int boardId = 1,
    String? type,
    int? tagId,
    int? topicId,
    String sort = 'time',
  }) async {
    final board = _ensureBoard(
      boardId,
      sort: sort,
      type: type,
      tagId: tagId,
      topicId: topicId,
    );
    final requestVersion = ++board.requestVersion;
    board.cancelToken?.cancel();
    final cancelToken = CancelToken();
    board.cancelToken = cancelToken;
    board.currentSort = sort;
    board.currentPage = 1;
    board.hasMore = true;
    board.error = null;

    _claimLoading(board, requestVersion, showLoading: board.posts.isEmpty);
    if (board.posts.isEmpty) {
      board.revision++;
      notifyListeners();
    }

    final budgetTimer = Timer(_feedRequestBudget, () {
      cancelToken.cancel('Refresh cumulative budget exceeded (10s)');
    });

    bool succeeded = false;

    try {
      board.sessionId = null; // 清除老的会话快照
      final useHomeFeedV2 = usesHomeFeedV2(
        boardId: boardId,
        sort: sort,
        type: type,
        tagId: tagId,
        topicId: topicId,
      );
      final response = await _repository.firstPage(
          boardId: boardId,
          sort: sort,
          type: type,
          tagId: tagId,
          topicId: topicId,
          cancelToken: cancelToken,
          budget: _feedRequestBudget);
      if (requestVersion != board.requestVersion) return;
      if (response.statusCode == 200) {
        board.sessionId = response.data['session_id']?.toString();
        final newPosts = ((response.data['posts'] as List?) ?? [])
            .map((e) => Post.fromJson(e))
            .toList();

        if (useHomeFeedV2) {
          final pinned = ((response.data['pinned_posts'] as List?) ?? [])
              .map((e) => Post.fromJson(e))
              .toList();
          board.pinnedPosts = pinned;
          board.algorithmVersion =
              response.data['algorithm_version']?.toString() ?? '';
        }

        // 当用户主动刷新或切换排序时，由于后端返回的是全新的一页完整数据，
        // 我们必须完全覆写当前列表，绝不能执行在原地更新旧帖的合并逻辑，
        // 否则将导致已存在的帖子依然呆在旧的索引位置，造成视觉上排序无效。
        board.posts = newPosts;
        board.hasCacheLoaded = true;
        unawaited(_savePostsToCache(
          boardId,
          sort,
          List<Post>.from(board.posts),
          type: type,
          tagId: tagId,
          topicId: topicId,
          pinnedPosts:
              useHomeFeedV2 ? List<Post>.from(board.pinnedPosts) : null,
          algorithmVersion: useHomeFeedV2 ? board.algorithmVersion : null,
          sessionEpoch: board.sessionEpoch,
        ));

        final total = (response.data['total'] as num?)?.toInt();
        final serverHasMore = response.data['has_more'];
        board.hasMore = serverHasMore is bool
            ? serverHasMore
            : total != null
                ? newPosts.length < total
                : newPosts.length >= 20;
        board.currentPage = 2;
        succeeded = true;
      }
    } on DioException catch (e) {
      if (requestVersion == board.requestVersion) {
        board.error = AppFeedback.dioErrorMessage(e);
        debugPrint('刷新失败(board=$boardId): ${e.message}');
      }
    } catch (e) {
      if (requestVersion == board.requestVersion) {
        board.error = e.toString();
        debugPrint('刷新异常(board=$boardId): $e');
      }
    } finally {
      budgetTimer.cancel();
      _releaseCancelToken(board, cancelToken);
      if (requestVersion == board.requestVersion) {
        _releaseLoading(board, requestVersion);
        board.hasLoaded = true;
        if (succeeded) {
          board.lastSuccessfulRefreshAt = DateTime.now();
        }
        board.revision++;
        notifyListeners();
      }
    }
  }

  Future<List<Post>> searchPosts({
    int boardId = 1,
    String? type,
    String sort = 'time',
    required String query,
    int limit = 50,
  }) async {
    final trimmed = query.trim();
    if (trimmed.isEmpty) return [];

    try {
      final response = await _repository.search(
          boardId: boardId,
          type: type,
          sort: sort,
          limit: limit,
          query: trimmed);

      if (response.statusCode == 200) {
        final data = response.data;
        return ((data['posts'] as List?) ?? [])
            .map((e) => Post.fromJson(e))
            .toList();
      }
    } on DioException catch (e) {
      debugPrint('搜索帖子失败: ${AppFeedback.dioErrorMessage(e)}');
    } catch (e) {
      debugPrint('搜索帖子失败: $e');
    }
    return [];
  }

  Future<void> refreshHomePinnedFeeds({bool refreshFeatured = false}) async {
    final futures = <Future<void>>[
      refresh(boardId: 1, sort: 'all'),
      refresh(boardId: 1, sort: 'time'),
    ];
    if (refreshFeatured) {
      futures.add(refresh(boardId: 1, sort: 'featured'));
    }
    await Future.wait(futures);
  }

  Future<void> refreshWaterSectionFeeds(String sectionSlug) async {
    if (sectionSlug.trim().isEmpty) return;
    await Future.wait([
      refresh(boardId: 1, type: sectionSlug, sort: 'all'),
      refresh(boardId: 1, type: sectionSlug, sort: 'time'),
      refresh(boardId: 1, type: sectionSlug, sort: 'featured'),
    ]);
  }

  /// 刷新指定标签的组队信息流，用于状态变化后重新排序。
  Future<void> refreshTeamTagFeeds({
    required int tagId,
    required String postType,
  }) async {
    await refresh(
      boardId: 1,
      type: postType,
      tagId: tagId,
      sort: 'all',
    );
  }
}
