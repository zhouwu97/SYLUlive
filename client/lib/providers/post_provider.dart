import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:dio/dio.dart';
import 'package:image_picker/image_picker.dart';
import '../config/api_constants.dart';
import '../models/post.dart';
import '../models/publish_image_item.dart';
import '../models/topic.dart';
import '../services/async_action_guard.dart';
import '../services/post_cache_service.dart';
import '../services/post_reply_cache.dart';
import '../services/idempotency_key.dart';
import '../services/publish_session_scope.dart';
import '../utils/app_feedback.dart';
import '../utils/public_image_compressor.dart';

/// 唯一描述一条 Feed 的状态、分页与缓存边界。
///
/// `type` 会统一归一为空值，避免过去字符串拼接时 `null`/空串语义不一致；
/// Topic 也是一等维度，任何状态同步都不能再通过拆字符串丢失它。
@immutable
class FeedKey {
  factory FeedKey({
    required int boardId,
    required String sort,
    String? type,
    int? tagId,
    int? topicId,
  }) {
    final normalizedType = type?.trim();
    return FeedKey._(
      boardId: boardId,
      sort: sort,
      type: normalizedType == null || normalizedType.isEmpty
          ? null
          : normalizedType,
      tagId: tagId,
      topicId: topicId,
    );
  }

  const FeedKey._({
    required this.boardId,
    required this.sort,
    required this.type,
    required this.tagId,
    required this.topicId,
  });

  final int boardId;
  final String sort;
  final String? type;
  final int? tagId;
  final int? topicId;

  @override
  bool operator ==(Object other) {
    return other is FeedKey &&
        other.boardId == boardId &&
        other.sort == sort &&
        other.type == type &&
        other.tagId == tagId &&
        other.topicId == topicId;
  }

  @override
  int get hashCode => Object.hash(boardId, sort, type, tagId, topicId);

  @override
  String toString() {
    return 'FeedKey(board=$boardId, sort=$sort, type=$type, '
        'tag=$tagId, topic=$topicId)';
  }
}

/// 判断服务端返回的最新帖子是否仍属于指定 Feed。
@visibleForTesting
bool matchesFeed(Post post, FeedKey key) {
  if (post.boardId != key.boardId) return false;
  if (key.type != null && post.postType != key.type) {
    final groupedMarket = key.boardId == 2 && switch (key.type) {
      'trade' => const {'sell', 'buy', 'proxy'}.contains(post.postType),
      'lost_found' => const {'lost', 'found'}.contains(post.postType),
      _ => false,
    };
    if (!groupedMarket) return false;
  }
  if (key.tagId != null && post.waterTagId != key.tagId) return false;
  if (key.topicId != null &&
      !post.topics.any((topic) => topic.id == key.topicId)) {
    return false;
  }
  if (key.sort == 'featured') {
    return key.type == null ? post.isFeatured : post.waterSectionFeatured;
  }
  return true;
}

/// 每个板块的帖子状态
class _BoardState {
  List<Post> posts = [];
  List<Post> pinnedPosts = [];
  String algorithmVersion = '';
  bool isLoading = false;
  String? error;
  int currentPage = 1;
  bool hasMore = true;
  bool hasLoaded = false;
  bool hasCacheLoaded = false;
  String currentSort = 'time';
  String? sessionId;
  int requestVersion = 0;
  int? loadingOwnerVersion;
  int revision = 0;
  DateTime? lastSuccessfulRefreshAt;
  bool isRecoveringExpiredSession = false;
  CancelToken? cancelToken;
  // 状态创建时绑定当前账号世代，后台写缓存不能回退到后来切入的账号。
  final int sessionEpoch = PostCacheService.activeSessionEpoch;
}

/// 一次可见性变更中被移除的帖子快照（FEED-3 撤销用）。
class _FeedRemovedEntry {
  _FeedRemovedEntry({
    required this.boardKey,
    required this.post,
    required this.originalIndex,
    required this.revisionAtMutation,
  });

  final FeedKey boardKey;
  final Post post;
  final int originalIndex;
  // 记录变更提交后该 board 的 revision，用于撤销时的 revision 安全检查。
  int revisionAtMutation;
}

/// 可见性变更（不感兴趣 / 不看TA）的撤销记录，用于 Snackbar「撤销」。
class FeedVisibilityUndo {
  const FeedVisibilityUndo._({
    required this.isAuthorHide,
    required this.postId,
    required this.authorId,
    required List<_FeedRemovedEntry> removed,
  }) : _removed = removed;

  final bool isAuthorHide;
  final int postId;
  final int authorId;
  final List<_FeedRemovedEntry> _removed;
}

/// 创建帖子的返回结果
class CreatePostResult {
  final bool success;
  final String? errorMessage;
  final Post? post;

  const CreatePostResult({
    required this.success,
    this.errorMessage,
    this.post,
  });
}

class DeletePostResult {
  final bool success;
  final String? errorMessage;
  const DeletePostResult({required this.success, this.errorMessage});
}

class PinPostResult {
  final bool success;
  final String? errorMessage;
  final Post? post;

  const PinPostResult({
    required this.success,
    this.errorMessage,
    this.post,
  });
}

@visibleForTesting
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

@visibleForTesting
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

/// 乐观点赞变更的结果。
enum LikeMutationStatus {
  /// 服务端确认成功，乐观状态已生效。
  success,

  /// 网络失败，已回滚到变更前快照。
  failed,

  /// 服务端返回明确状态冲突，已按服务端 reconcile 结果收敛。
  conflict,

  /// 同一帖子已有变更在途，本次调用未发起任何请求。
  pending,
}

class LikeMutationResult {
  const LikeMutationResult.success({
    required this.originalPost,
    required this.optimisticPost,
  })  : status = LikeMutationStatus.success,
        reconciledPost = null;

  const LikeMutationResult.failed({
    required this.originalPost,
    required this.optimisticPost,
  })  : status = LikeMutationStatus.failed,
        reconciledPost = null;

  const LikeMutationResult.conflict({
    required this.originalPost,
    required this.optimisticPost,
    required this.reconciledPost,
  }) : status = LikeMutationStatus.conflict;

  const LikeMutationResult.pending()
      : status = LikeMutationStatus.pending,
        originalPost = null,
        optimisticPost = null,
        reconciledPost = null;

  final LikeMutationStatus status;

  /// 调用时传入的帖子快照（失败时用于恢复视图）。
  final Post? originalPost;

  /// 乐观应用后的副本（成功时用于同步视图）。
  final Post? optimisticPost;

  /// 冲突 reconcile 得到的服务端状态（冲突时优先使用）。
  final Post? reconciledPost;
}

/// 评论点赞请求结果（低层网络封装返回值）。
class ReplyLikeRequestResult {
  const ReplyLikeRequestResult({
    required this.success,
    required this.conflict,
    this.errorMessage,
  });

  /// 请求是否成功（2xx）。
  final bool success;

  /// 服务端是否返回明确业务冲突（4xx），如评论/帖子已删除。
  final bool conflict;

  final String? errorMessage;
}

/// 后台新鲜度探测结果：只暂存，不覆写可见列表。
class FreshnessProbeResult {
  const FreshnessProbeResult({
    required this.posts,
    required this.pinnedPosts,
    required this.algorithmVersion,
    required this.newPostCount,
    required this.fetchedAt,
  });

  final List<Post> posts;
  final List<Post> pinnedPosts;
  final String algorithmVersion;

  /// 相对当前可见列表，第一页新增的帖子数量（仅“最新”信息流可信）。
  final int newPostCount;
  final DateTime fetchedAt;
}

class PostProvider extends ChangeNotifier {
  final Dio _dio;
  final bool _enableCache;
  final Duration _feedRequestBudget;

  final Map<FeedKey, _BoardState> _boards = {};
  final Map<String, Future<void>> _inflightRequests = {};
  final Map<int, Post> _canonicalPosts = {};
  final int _activeBoardId = 1;
  final AsyncActionGuard _actionGuard = AsyncActionGuard();
  final Map<String, String> _idempotencyKeys = <String, String>{};
  final PublicImageCompressor _publicImageCompressor = PublicImageCompressor();

  PostProvider(
    this._dio, {
    bool enableCache = true,
    Duration feedRequestBudget = const Duration(seconds: 10),
  })  : _enableCache = enableCache,
        _feedRequestBudget = feedRequestBudget;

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

  FeedKey _stateKey(
    int boardId,
    String sort,
    String? type, {
    int? tagId,
    int? topicId,
  }) {
    return FeedKey(
      boardId: boardId,
      sort: sort,
      type: type,
      tagId: tagId,
      topicId: topicId,
    );
  }

  String _postsEndpoint(String sort, {String? type}) {
    final hasSectionType = type != null && type.trim().isNotEmpty;
    return sort == 'featured' && !hasSectionType ? '/posts/featured' : '/posts';
  }

  _BoardState _ensureBoard(int boardId,
      {String sort = 'time', String? type, int? tagId, int? topicId}) {
    final key = _stateKey(boardId, sort, type, tagId: tagId, topicId: topicId);
    return _boards.putIfAbsent(key, () {
      final state = _BoardState();
      state.currentSort = sort;
      return state;
    });
  }

  // ---- 当前活跃板块 ----
  List<Post> get posts => _board.posts;
  bool get isLoading => _board.isLoading;
  String? get error => _board.error;
  bool get hasMore => _board.hasMore;
  bool get hasLoaded => _board.hasLoaded;

  _BoardState get _board => _ensureBoard(_activeBoardId);

  List<Post> postsFor(int boardId,
      {String sort = 'time', String? type, int? tagId, int? topicId}) {
    final posts = _ensureBoard(
      boardId,
      sort: sort,
      type: type,
      tagId: tagId,
      topicId: topicId,
    ).posts;
    for (final post in posts) {
      _canonicalPosts[post.id] = post;
    }
    return posts;
  }

  List<Post> pinnedPostsFor(int boardId,
      {String sort = 'time', String? type, int? tagId, int? topicId}) {
    final posts = _ensureBoard(
      boardId,
      sort: sort,
      type: type,
      tagId: tagId,
      topicId: topicId,
    ).pinnedPosts;
    for (final post in posts) {
      _canonicalPosts[post.id] = post;
    }
    return posts;
  }

  /// 返回当前已加载帖子状态，供卡片避免维护第二份点赞快照。
  Post? postFor(int postId) => _canonicalPosts[postId];
  bool isLoadingFor(int boardId,
          {String sort = 'time', String? type, int? tagId, int? topicId}) =>
      _ensureBoard(boardId,
              sort: sort, type: type, tagId: tagId, topicId: topicId)
          .isLoading;
  bool hasLoadedFor(int boardId,
          {String sort = 'time', String? type, int? tagId, int? topicId}) =>
      _ensureBoard(boardId,
              sort: sort, type: type, tagId: tagId, topicId: topicId)
          .hasLoaded;
  bool hasMoreFor(int boardId,
          {String sort = 'time', String? type, int? tagId, int? topicId}) =>
      _ensureBoard(boardId,
              sort: sort, type: type, tagId: tagId, topicId: topicId)
          .hasMore;

  /// 读取指定信息流的错误，不与当前活跃 sort 混用。
  String? errorFor(int boardId,
          {String sort = 'time', String? type, int? tagId, int? topicId}) =>
      _ensureBoard(boardId,
              sort: sort, type: type, tagId: tagId, topicId: topicId)
          .error;

  int requestVersionFor(int boardId,
          {String sort = 'time', String? type, int? tagId, int? topicId}) =>
      _ensureBoard(boardId,
              sort: sort, type: type, tagId: tagId, topicId: topicId)
          .requestVersion;

  int revisionFor(int boardId,
          {String sort = 'time', String? type, int? tagId, int? topicId}) =>
      _ensureBoard(boardId,
              sort: sort, type: type, tagId: tagId, topicId: topicId)
          .revision;

  DateTime? lastSuccessfulRefreshAtFor(
    int boardId, {
    String sort = 'time',
    String? type,
    int? tagId,
    int? topicId,
  }) =>
      _ensureBoard(boardId,
              sort: sort, type: type, tagId: tagId, topicId: topicId)
          .lastSuccessfulRefreshAt;

  /// 清除关注信息流缓存，在登录/退出/切换账号/关注/取消关注后调用
  void invalidateFollowingFeed() {
    final keys = _boards.keys.where((key) => key.sort == 'following').toList();

    for (final key in keys) {
      _boards[key]?.requestVersion++;
      _boards.remove(key);
    }

    notifyListeners();
  }

  /// 清除首页 Feed 缓存与状态（H1.5：账号隔离）。
  ///
  /// 首页（board 1）内容可能受 UserHiddenAuthor / not_interested 个性化影响，
  /// 因此登录 / 退出 / 切换账号 / 隐藏或恢复作者后必须整体失效，避免账号 A 的
  /// 个性化缓存被账号 B 读到。同时 bump requestVersion，丢弃在途旧请求的写入。
  Future<void> invalidateHomeFeedCaches() async {
    final keys = _boards.keys.where((key) => key.boardId == 1).toList();
    for (final key in keys) {
      _boards[key]?.cancelToken?.cancel('Home feed invalidated');
      _boards[key]?.requestVersion++;
      _boards.remove(key);
    }
    // 清掉首页的首屏、刷新和翻页在途索引；旧 board 已取消，不能被新会话复用。
    _inflightRequests.removeWhere((k, _) =>
        k.startsWith('feed_initial_1_') ||
        k.startsWith('refresh_1_') ||
        k.startsWith('load_1_'));
    resetInitialFeedSignal(force: true);
    PostCacheService.incrementSessionEpoch();
    if (_enableCache) {
      try {
        await PostCacheService.clearBoard(1);
      } catch (e) {
        debugPrint('清除首页 Feed 缓存失败: $e');
      }
    }
    notifyListeners();
  }

  Completer<void>? _initialFeedCompleter;
  bool _initialFeedCompleted = false;
  int _initialFeedSignalEpoch = 0;
  Future<void> get initialFeedFuture {
    if (_initialFeedCompleted) return Future<void>.value();
    _initialFeedCompleter ??= Completer<void>();
    return _initialFeedCompleter!.future;
  }

  void markInitialFeedDone() {
    _initialFeedCompleted = true;
    if (_initialFeedCompleter != null && !_initialFeedCompleter!.isCompleted) {
      _initialFeedCompleter!.complete();
    }
  }

  void resetInitialFeedSignal({bool force = false}) {
    if (force ||
        _initialFeedCompleter == null ||
        _initialFeedCompleter!.isCompleted) {
      _initialFeedCompleted = false;
      _initialFeedCompleter = Completer<void>();
      _initialFeedSignalEpoch++;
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
      final params = <String, dynamic>{
        'board': boardId,
        'type': type,
        'sort': sort,
        'page': 1,
        'limit': 20,
        'scene': 'refresh',
      };
      if (useHomeFeedV2) {
        params['feed_version'] = 3;
      }
      params['capabilities'] = 'poll_v1';
      if (tagId != null) {
        params['tag_id'] = tagId;
      }
      if (topicId != null) {
        params['topic_id'] = topicId;
      }

      final response = await _dio.get(
        _postsEndpoint(sort, type: type),
        queryParameters: params,
        cancelToken: cancelToken,
        options: Options(
          extra: <String, dynamic>{
            'request_budget_ms': _feedRequestBudget.inMilliseconds,
          },
        ),
      );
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

  Future<void> _savePostsToCache(
    int boardId,
    String sort,
    List<Post> posts, {
    String? type,
    int? tagId,
    int? topicId,
    List<Post>? pinnedPosts,
    String? algorithmVersion,
    int? sessionEpoch,
  }) async {
    if (!_enableCache || sort == 'following' || topicId != null) return;
    try {
      final board = _boards[
          _stateKey(boardId, sort, type, tagId: tagId, topicId: topicId)];
      // 没有仍在当前状态表中的 board 时，说明账号世代已经被关闭；
      // 禁止把旧请求的结果按当前世代重新写入缓存。
      final ownerEpoch = sessionEpoch ?? board?.sessionEpoch;
      if (ownerEpoch == null) return;
      final algoVersion = algorithmVersion ??
          (board != null && board.algorithmVersion.isNotEmpty
              ? board.algorithmVersion
              : PostCacheService.expectedAlgorithmVersion(
                  boardId: boardId, sort: sort, type: type, tagId: tagId));
      final feed = CachedPostFeed(
        posts: List<Post>.from(posts),
        pinnedPosts: pinnedPosts != null
            ? List<Post>.from(pinnedPosts)
            : List<Post>.from(board?.pinnedPosts ?? const []),
        algorithmVersion: algoVersion,
      );
      await PostCacheService.savePosts(
        boardId,
        feed,
        sort: sort,
        type: type,
        tagId: tagId,
        sessionEpoch: ownerEpoch,
      );
    } catch (e) {
      debugPrint('保存帖子缓存失败(board=$boardId, sort=$sort): $e');
    }
  }

  void _upsertPostInBoards(Post post) {
    var touched = false;
    for (final entry in _boards.entries) {
      final feedKey = entry.key;
      if (!matchesFeed(post, feedKey)) continue;

      final board = entry.value;
      final index = board.posts.indexWhere((p) => p.id == post.id);
      if (index >= 0) {
        board.posts[index] = post;
      } else if (feedKey.sort == 'time') {
        board.posts = [post, ...board.posts];
      } else {
        continue;
      }
      board.revision++;
      _savePostsToCache(
        feedKey.boardId,
        feedKey.sort,
        board.posts,
        type: feedKey.type,
        tagId: feedKey.tagId,
        topicId: feedKey.topicId,
      );
      touched = true;
    }
    if (touched) {
      notifyListeners();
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

      final response = await _dio.get(
        _postsEndpoint(sort, type: type),
        queryParameters: params,
        cancelToken: cancelToken,
        options: Options(
          extra: <String, dynamic>{
            'request_budget_ms': _feedRequestBudget.inMilliseconds,
          },
        ),
      );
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
      final params = buildPostListParams(
        boardId: boardId,
        type: type,
        tagId: tagId,
        topicId: topicId,
        sort: sort,
        page: requestedPage,
        loadedCount: board.posts.length,
        sessionId: board.sessionId,
      );

      final response = await _dio.get(
        _postsEndpoint(sort, type: type),
        queryParameters: params,
        cancelToken: cancelToken,
        options: Options(
          extra: <String, dynamic>{
            'request_budget_ms': _feedRequestBudget.inMilliseconds,
          },
        ),
      );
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
      final params = <String, dynamic>{
        'board': boardId,
        'type': type,
        'sort': sort,
        'page': 1,
        'limit': 20,
        'scene': 'refresh',
      };
      if (useHomeFeedV2) {
        params['feed_version'] = 3;
      }
      params['capabilities'] = 'poll_v1';
      if (tagId != null) {
        params['tag_id'] = tagId;
      }
      if (topicId != null) {
        params['topic_id'] = topicId;
      }

      final response = await _dio.get(
        _postsEndpoint(sort, type: type),
        queryParameters: params,
        cancelToken: cancelToken,
        options: Options(
          extra: <String, dynamic>{
            'request_budget_ms': _feedRequestBudget.inMilliseconds,
          },
        ),
      );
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

  Future<({List<Post> posts, bool hasMore})> searchPosts({
    int boardId = 1,
    String? type,
    String sort = 'time',
    required String query,
    required int page,
  }) async {
    const limit = 20;
    final response = await _dio.get(
      '/posts',
      queryParameters: {
        'board': boardId,
        'type': type,
        'sort': sort,
        'page': page,
        'limit': limit,
        'q': query,
        'capabilities': 'poll_v1',
      },
    );
    final data = response.data;
    final posts = (data['posts'] as List).map((e) => Post.fromJson(e)).toList();
    final total = (data['total'] as num?)?.toInt();
    final hasMore = data['has_more'] as bool? ??
        (total == null ? posts.length == limit : page * limit < total);
    return (posts: posts, hasMore: hasMore);
  }

  // ---- 以下为原有方法，保持不变 ----

  Future<CreatePostResult> createPost({
    required int boardId,
    required String content,
    String? title,
    String? postType,
    int? waterTagId,
    double? price,
    String? contactType,
    String? contact,
    List<int>? fileIds,
    List<String>? marketTags,
    int? marketDurationHours,
    ({DateTime at, String place, String area})? lostFound,
    int? teamNeededCount,
    List<String>? teamRoles,
    DateTime? teamDeadline,
    List<TopicSelection>? topics,
    PublishSessionScope? session,
  }) async {
    final actionKey =
        'post-create:$boardId:$content:$title:$postType:$waterTagId:$price:'
        '$contactType:$contact:$fileIds:$marketTags:$marketDurationHours:$teamNeededCount:'
        '$teamRoles:$teamDeadline:$topics:$lostFound';
    final idempotencyKey =
        _idempotencyKeys[actionKey] ??= newIdempotencyKey('post-create');
    try {
      final formData = FormData.fromMap({
        'board_id': boardId,
        'content': content,
        if (title != null && title.isNotEmpty) 'title': title,
        if (postType != null) 'post_type': postType,
        if (waterTagId != null && waterTagId > 0) 'water_tag_id': waterTagId,
        if (price != null) 'price': price,
        if (contactType != null && contactType.isNotEmpty)
          'contact_type': contactType,
        if (contact != null && contact.isNotEmpty) 'contact': contact,
        if (fileIds != null && fileIds.isNotEmpty)
          'file_ids': fileIds.join(','),
        if (marketTags != null && marketTags.isNotEmpty)
          'market_tags': marketTags.join(','),
        if (marketDurationHours != null)
          'market_duration_hours': marketDurationHours,
        if (lostFound != null) ...{
          'lost_found_at': lostFound.at.toUtc().toIso8601String(),
          'lost_found_place': lostFound.place,
          'lost_found_area': lostFound.area,
        },
        if (teamNeededCount != null) 'team_needed_count': teamNeededCount,
        if (teamRoles != null) 'team_roles_json': jsonEncode(teamRoles),
        if (teamDeadline != null)
          'team_deadline': teamDeadline.toUtc().toIso8601String(),
        if (topics != null)
          'topics_json':
              jsonEncode(topics.map((topic) => topic.toJson()).toList()),
      });

      final response = await _actionGuard.run<Response<dynamic>>(
        actionKey,
        () => _dio.post(
          '/posts',
          data: formData,
          options: _writeOptions(idempotencyKey, session: session),
        ),
      );
      if (response.statusCode == 201) {
        final created = response.data is Map<String, dynamic>
            ? Post.fromJson(response.data as Map<String, dynamic>)
            : null;
        if (created != null) {
          _upsertPostInBoards(created);
        }
        _idempotencyKeys.remove(actionKey);
        return CreatePostResult(success: true, post: created);
      }
      return CreatePostResult(
        success: false,
        errorMessage: '发布失败 (${response.statusCode})',
      );
    } on DioException catch (e) {
      final msg = AppFeedback.dioErrorMessage(e, fallback: '发布失败');
      return CreatePostResult(success: false, errorMessage: msg);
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
    int? waterTagId,
    double? price,
    String? contactType,
    String? contact,
    List<int>? fileIds,
    List<String>? marketTags,
    ({DateTime at, String place, String area})? lostFound,
    int? teamNeededCount,
    List<String>? teamRoles,
    DateTime? teamDeadline,
    bool sendTeamFields = false,
    bool sendWaterTagField = false,
    List<TopicSelection>? topics,
    PublishSessionScope? session,
  }) async {
    final actionKey =
        'post-update:$postId:$boardId:$content:$title:$postType:$waterTagId:'
        '$price:$contactType:$contact:$fileIds:$marketTags:$teamNeededCount:'
        '$teamRoles:$teamDeadline:$sendTeamFields:$sendWaterTagField:$topics:$lostFound';
    final idempotencyKey =
        _idempotencyKeys[actionKey] ??= newIdempotencyKey('post-update');
    try {
      final formData = FormData.fromMap({
        'board_id': boardId,
        'content': content,
        'title': title ?? '',
        'post_type': postType ?? '',
        'price': price ?? 0,
        'contact_type': contactType ?? '',
        'contact': contact ?? '',
        if (sendWaterTagField) 'water_tag_id': waterTagId ?? 0,
        if (!sendWaterTagField && waterTagId != null && waterTagId > 0)
          'water_tag_id': waterTagId,
        'file_ids': fileIds?.join(',') ?? '',
        'market_tags': marketTags?.join(',') ?? '',
        if (lostFound != null) ...{
          'lost_found_at': lostFound.at.toUtc().toIso8601String(),
          'lost_found_place': lostFound.place,
          'lost_found_area': lostFound.area,
        },
        if (sendTeamFields) 'team_needed_count': teamNeededCount ?? 0,
        if (sendTeamFields)
          'team_roles_json': jsonEncode(teamRoles ?? const <String>[]),
        if (sendTeamFields)
          'team_deadline': teamDeadline?.toUtc().toIso8601String() ?? '',
        if (topics != null)
          'topics_json':
              jsonEncode(topics.map((topic) => topic.toJson()).toList()),
      });

      final response = await _actionGuard.run<Response<dynamic>>(
        actionKey,
        () => _dio.put(
          '/posts/$postId',
          data: formData,
          options: _writeOptions(idempotencyKey, session: session),
        ),
      );
      if (response.statusCode == 200) {
        final updated = Post.fromJson(response.data as Map<String, dynamic>);
        _replacePostInBoards(updated);
        notifyListeners();
        _idempotencyKeys.remove(actionKey);
        return CreatePostResult(success: true, post: updated);
      }
      return CreatePostResult(
        success: false,
        errorMessage: '更新失败 (${response.statusCode})',
      );
    } on DioException catch (e) {
      final msg = AppFeedback.dioErrorMessage(e, fallback: '更新失败');
      return CreatePostResult(success: false, errorMessage: msg);
    } catch (e) {
      return CreatePostResult(success: false, errorMessage: '更新帖子失败: $e');
    }
  }

  Future<Post?> updatePostStatus({
    required int postId,
    required String status,
    int? marketDurationHours,
    PublishSessionScope? session,
  }) async {
    final actionKey = 'post-status:$postId:$status:$marketDurationHours:${session?.accountSessionEpoch}';
    final idempotencyKey =
        _idempotencyKeys[actionKey] ??= newIdempotencyKey('post-status');
    try {
      final response = await _actionGuard.run<Response<dynamic>>(
        actionKey,
        () => _dio.patch(
          '/posts/$postId/status',
          data: {
            'status': status,
            if (marketDurationHours != null)
              'market_duration_hours': marketDurationHours,
          },
          options: _writeOptions(idempotencyKey, session: session),
        ),
      );
      if (response.statusCode == 200 && response.data != null) {
        final updated = Post.fromJson(response.data as Map<String, dynamic>);
        _replacePostInBoards(updated);
        notifyListeners();
        _idempotencyKeys.remove(actionKey);
        return updated;
      }
    } on DioException catch (e) {
      debugPrint('更新帖子状态失败: ${AppFeedback.dioErrorMessage(e)}');
    } catch (e) {
      debugPrint('更新帖子状态失败: $e');
    }
    return null;
  }

  /// 上传图片，返回结构化结果（fileId / 状态码 / 错误码 / 用户提示）。
  ///
  /// [onProgress] 提供 (sent, total)。优先用 `MultipartFile.fromFile` 流式上传，
  /// 避免整文件 `readAsBytes` 占用内存；Web/无路径时回退 bytes。
  Future<UploadImageResult> uploadImage(
    XFile file, {
    void Function(int sent, int total)? onProgress,
    PublishSessionScope? session,
    CancelToken? cancelToken,
  }) async {
    const cancelled = UploadImageResult.failure(
      message: '图片上传已取消',
      errorCode: 'upload_cancelled',
    );
    if (cancelToken?.isCancelled == true) return cancelled;
    final PreparedPublicImage prepared;
    try {
      prepared = await _publicImageCompressor.prepare(
        file,
        shouldContinue: () => cancelToken?.isCancelled != true,
      );
    } on PublicImagePreparationException catch (e) {
      if (cancelToken?.isCancelled == true) return cancelled;
      return UploadImageResult.failure(message: e.message);
    } catch (e) {
      if (cancelToken?.isCancelled == true) return cancelled;
      debugPrint('上传前图片处理失败: $e');
      return const UploadImageResult.failure(message: '图片处理失败，请重试或更换图片');
    }
    try {
      if (cancelToken?.isCancelled == true) return cancelled;
      final uploadFile = prepared.file;
      final rawName = uploadFile.name.trim().isNotEmpty
          ? uploadFile.name.trim()
          : uploadFile.path.split('/').last;
      final filename = _safeUploadFilename(rawName);

      final MultipartFile multipartFile;
      final path = uploadFile.path;
      final pathUsable = path.isNotEmpty &&
          !path.startsWith('blob:') &&
          await File(path).exists();
      if (cancelToken?.isCancelled == true) return cancelled;
      if (pathUsable) {
        multipartFile = await MultipartFile.fromFile(path, filename: filename);
      } else {
        final bytes = await uploadFile.readAsBytes();
        multipartFile = MultipartFile.fromBytes(bytes, filename: filename);
      }
      if (cancelToken?.isCancelled == true) return cancelled;

      final formData = FormData.fromMap({'file': multipartFile});

      final response = await _dio.post(
        '/upload',
        data: formData,
        onSendProgress: onProgress,
        cancelToken: cancelToken,
        options: Options(
          extra: <String, dynamic>{
            if (session != null) ...session.requestExtra,
          },
        ),
      );
      final data = response.data;
      final fileId = data is Map ? data['file_id'] : null;
      if (response.statusCode == 200 && fileId is int) {
        return UploadImageResult.success(fileId);
      }
      return const UploadImageResult.failure(message: '上传失败，请稍后重试');
    } on DioException catch (e) {
      if (cancelToken?.isCancelled == true ||
          e.type == DioExceptionType.cancel) {
        return cancelled;
      }
      final result = _uploadFailureFromDio(e);
      debugPrint(
        '上传图片失败: status=${result.statusCode} code=${result.errorCode} message=${result.message}',
      );
      return result;
    } catch (e) {
      debugPrint('上传图片失败: $e');
      return const UploadImageResult.failure(message: '图片上传失败，请检查网络后重试');
    } finally {
      await prepared.dispose();
    }
  }

  /// 把上传失败的 DioException 映射为结构化结果与准确提示。
  /// 429 额度用尽、507 存储紧张、403 被限制等不能提示"重试"，避免用户连点造成重试风暴。
  UploadImageResult _uploadFailureFromDio(DioException e) {
    final status = e.response?.statusCode;
    final data = e.response?.data;
    String? code;
    String? serverMessage;
    if (data is Map) {
      code = data['code']?.toString();
      final raw = (data['error'] ?? data['message'])?.toString().trim();
      serverMessage = (raw == null || raw.isEmpty) ? null : raw;
    }
    switch (status) {
      case 400:
        return UploadImageResult.failure(
          message: serverMessage ?? '图片不符合上传要求，请更换图片后重试',
          statusCode: status,
          errorCode: code,
        );
      case 401:
        return UploadImageResult.failure(
          message: '登录已过期，请重新登录后再上传',
          statusCode: status,
          errorCode: code,
        );
      case 403:
        return UploadImageResult.failure(
          message: '当前网络被限制上传，请切换网络后重试',
          statusCode: status,
          errorCode: code,
        );
      case 413:
        return UploadImageResult.failure(
          message: '图片体积过大，请压缩后重试',
          statusCode: status,
          errorCode: code,
        );
      case 429:
        return UploadImageResult.failure(
          message: code == 'upload_quota_exceeded'
              ? '上传过于频繁或临时空间已满，请稍后再试'
              : '操作过于频繁，请稍后再试',
          statusCode: status,
          errorCode: code,
        );
      case 500:
      case 502:
      case 504:
        return UploadImageResult.failure(
          message: '服务器暂时不可用，请稍后再试',
          statusCode: status,
          errorCode: code,
        );
      case 503:
        return UploadImageResult.failure(
          message: serverMessage ?? '服务暂时不可用，请稍后再试',
          statusCode: status,
          errorCode: code,
        );
      case 507:
        return UploadImageResult.failure(
          message: serverMessage ?? '服务器存储空间不足，请稍后再试',
          statusCode: status,
          errorCode: code,
        );
    }
    return UploadImageResult.failure(
      message: AppFeedback.dioErrorMessage(e, fallback: '图片上传失败，请检查网络后重试'),
      statusCode: status,
      errorCode: code,
    );
  }

  String _safeUploadFilename(String name) {
    final lower = name.toLowerCase();
    if (lower.endsWith('.jpg') ||
        lower.endsWith('.jpeg') ||
        lower.endsWith('.png') ||
        lower.endsWith('.gif')) {
      return name;
    }
    return 'upload_${DateTime.now().millisecondsSinceEpoch}.jpg';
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

  Future<DeletePostResult> deletePostDetailed(int postId) async {
    final actionKey = 'post-delete:$postId';
    final idempotencyKey =
        _idempotencyKeys[actionKey] ??= newIdempotencyKey('post-delete');
    try {
      final response = await _actionGuard.run<Response<dynamic>>(
        actionKey,
        () => _dio.delete(
          '/posts/$postId',
          options: _writeOptions(idempotencyKey),
        ),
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
    PostReplyCache.forClient(_dio).invalidate();
    final actionKey = 'reply-delete:$replyId';
    final idempotencyKey =
        _idempotencyKeys[actionKey] ??= newIdempotencyKey('reply-delete');
    try {
      final response = await _actionGuard.run<Response<dynamic>>(
        actionKey,
        () => _dio.delete(
          '/replies/$replyId',
          options: _writeOptions(idempotencyKey),
        ),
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
      final response = await _dio.post(
        '/admin/posts/$postId/pin',
        data: {
          'pinned_until': pinnedUntil.toUtc().toIso8601String(),
          'pinned_weight': pinnedWeight,
          'reason': reason,
        },
      );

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
      final response = await _dio.post('/admin/posts/$postId/unpin');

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

  Future<bool> likePost(int postId) async {
    try {
      await _dio.post('/posts/$postId/like');
      return true;
    } catch (e) {
      debugPrint('点赞失败: $e');
      return false;
    }
  }

  Future<bool> unlikePost(int postId) async {
    try {
      await _dio.delete('/posts/$postId/like');
      return true;
    } catch (e) {
      debugPrint('取消点赞失败: $e');
      return false;
    }
  }

  // ---- 评论点赞网络层 ----
  // 只做低层网络封装；乐观更新 / pending / rollback 由 PostDetailScreen 负责。

  /// 点赞评论。返回 (success, conflict)。
  /// conflict=true 表示服务端明确拒绝（4xx 业务错误，如评论已删除）。
  Future<ReplyLikeRequestResult> likeReply(int replyId) async {
    return _sendReplyLike('/replies/$replyId/like', like: true);
  }

  /// 取消点赞评论。返回 (success, conflict)。
  Future<ReplyLikeRequestResult> unlikeReply(int replyId) async {
    return _sendReplyLike('/replies/$replyId/like', like: false);
  }

  Future<ReplyLikeRequestResult> _sendReplyLike(
    String path, {
    required bool like,
  }) async {
    try {
      final response = like ? await _dio.post(path) : await _dio.delete(path);
      PostReplyCache.forClient(_dio).invalidate();
      if (response.statusCode != null &&
          response.statusCode! >= 200 &&
          response.statusCode! < 300) {
        return const ReplyLikeRequestResult(success: true, conflict: false);
      }
      return const ReplyLikeRequestResult(success: false, conflict: true);
    } on DioException catch (e) {
      final statusCode = e.response?.statusCode;
      final isConflict =
          statusCode != null && statusCode >= 400 && statusCode < 500;
      return ReplyLikeRequestResult(
        success: false,
        conflict: isConflict,
        errorMessage: AppFeedback.dioErrorMessage(e, fallback: '评论点赞失败'),
      );
    } catch (e) {
      debugPrint('评论点赞请求异常: $e');
      return const ReplyLikeRequestResult(
        success: false,
        conflict: false,
        errorMessage: '评论点赞失败',
      );
    }
  }

  // ---- 统一乐观点赞状态机 ----
  // Feed 卡片、详情页共用同一套 mutation，禁止各 Widget 各自维护第二份点赞状态。

  final Set<int> _pendingLikePostIds = {};

  /// 该帖子是否已有一次点赞变更在途（防连点）。
  bool isLikePending(int postId) => _pendingLikePostIds.contains(postId);

  /// 对帖子执行一次乐观点赞/取消点赞。
  ///
  /// 立即翻转 [post] 的点赞状态并同步到所有已加载信息流，然后请求服务端；
  /// 网络失败回滚旧快照；服务端明确状态冲突时通过单次 GET 做 reconcile，
  /// 以服务端状态为准（不做整页重新拉取）。
  Future<LikeMutationResult> toggleLikeOptimistic(Post post) async {
    final postId = post.id;
    if (_pendingLikePostIds.contains(postId)) {
      return const LikeMutationResult.pending();
    }
    _pendingLikePostIds.add(postId);

    final targetLiked = !post.isLiked;
    final optimistic = post.copyWith(
      isLiked: targetLiked,
      likeCount: (post.likeCount + (targetLiked ? 1 : -1)).clamp(0, 1 << 30),
    );
    _replacePostInBoards(optimistic);
    notifyListeners();

    try {
      if (targetLiked) {
        await _dio.post('/posts/$postId/like');
      } else {
        await _dio.delete('/posts/$postId/like');
      }
      return LikeMutationResult.success(
        originalPost: post,
        optimisticPost: optimistic,
      );
    } on DioException catch (e) {
      final statusCode = e.response?.statusCode;
      final data = e.response?.data;
      final isExplicitConflict = statusCode != null &&
          statusCode >= 400 &&
          statusCode < 500 &&
          data is Map &&
          data['message'] != null;
      if (isExplicitConflict) {
        // 服务端明确拒绝（例如“已经点赞/未点赞”）：单次 REST reconcile，
        // 用服务端状态覆盖，而不是盲目回滚成本地旧快照。
        final reconciled = await _reconcilePost(postId);
        if (reconciled != null) {
          _replacePostInBoards(reconciled);
          notifyListeners();
          return LikeMutationResult.conflict(
            originalPost: post,
            optimisticPost: optimistic,
            reconciledPost: reconciled,
          );
        }
      }
      // 网络错误或 reconcile 失败：回滚旧快照。
      _replacePostInBoards(post);
      notifyListeners();
      return LikeMutationResult.failed(
        originalPost: post,
        optimisticPost: optimistic,
      );
    } catch (e) {
      _replacePostInBoards(post);
      notifyListeners();
      return LikeMutationResult.failed(
        originalPost: post,
        optimisticPost: optimistic,
      );
    } finally {
      _pendingLikePostIds.remove(postId);
    }
  }

  Future<Post?> _reconcilePost(int postId) async {
    try {
      final response = await _dio.get('/posts/$postId',
          queryParameters: {'capabilities': 'poll_v1'});
      if (response.statusCode != 200 || response.data is! Map) return null;
      return _mergeMutationPost(
          Post.fromJson(response.data as Map<String, dynamic>), postId);
    } catch (e) {
      debugPrint('点赞冲突 reconcile 失败: $e');
      return null;
    }
  }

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
      final params = <String, dynamic>{
        'board': boardId,
        'type': type,
        'sort': sort,
        'page': 1,
        'limit': 20,
        'scene': 'refresh',
        'capabilities': 'poll_v1',
      };
      if (usesHomeFeedV2(
          boardId: boardId, sort: sort, type: type, tagId: tagId)) {
        params['feed_version'] = 3;
      }
      if (tagId != null) {
        params['tag_id'] = tagId;
      }
      final response = await _dio.get(
        _postsEndpoint(sort, type: type),
        queryParameters: params,
      );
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

  /// 供外部在获取到最新帖子数据（如浏览量增加）时更新本地缓存，保持内外一致
  void updatePostInCache(Post updated) {
    applyExternalPostUpdate(updated);
  }

  /// 接收投票等独立业务返回的最新 Post，只替换已有项而不改变列表排序。
  void applyExternalPostUpdate(Post updated) {
    _replacePostInBoards(updated);
    notifyListeners();
  }

  /// 从全部已加载列表和置顶区移除帖子，并同步持久化缓存。
  void removeExternalPost(int postId) {
    _canonicalPosts.remove(postId);
    var changed = false;
    for (final entry in _boards.entries) {
      final feedKey = entry.key;
      final board = entry.value;
      final beforePosts = board.posts.length;
      final beforePinned = board.pinnedPosts.length;
      board.posts.removeWhere((post) => post.id == postId);
      board.pinnedPosts.removeWhere((post) => post.id == postId);
      if (beforePosts != board.posts.length ||
          beforePinned != board.pinnedPosts.length) {
        board.revision++;
        changed = true;
        _savePostsToCache(
          feedKey.boardId,
          feedKey.sort,
          board.posts,
          type: feedKey.type,
          tagId: feedKey.tagId,
          topicId: feedKey.topicId,
        );
      }
    }
    if (changed) notifyListeners();
  }

  void _replacePostInBoards(Post updated) {
    _canonicalPosts[updated.id] = updated;
    for (final entry in _boards.entries) {
      final feedKey = entry.key;
      final board = entry.value;
      final stillMatches = matchesFeed(updated, feedKey);
      var changed = false;
      final index = board.posts.indexWhere((p) => p.id == updated.id);
      if (index >= 0) {
        if (stillMatches) {
          board.posts[index] = updated;
        } else {
          board.posts.removeAt(index);
        }
        changed = true;
      }
      final pinnedIndex =
          board.pinnedPosts.indexWhere((p) => p.id == updated.id);
      if (pinnedIndex >= 0) {
        if (stillMatches && updated.isActivePinned) {
          board.pinnedPosts[pinnedIndex] = updated;
        } else {
          board.pinnedPosts.removeAt(pinnedIndex);
        }
        changed = true;
      }
      if (changed) {
        board.revision++;
        // 同步持久化到本地缓存，防止杀后台后数据倒退；Topic Feed 明确不落盘。
        _savePostsToCache(
          feedKey.boardId,
          feedKey.sort,
          board.posts,
          type: feedKey.type,
          tagId: feedKey.tagId,
          topicId: feedKey.topicId,
        );
      }
    }
  }

  /// 兼容旧版置顶接口只返回帖子基础字段的情况，避免投票元数据被覆盖丢失。
  Post _mergeMutationPost(Post updated, int postId) {
    if (updated.pollMeta != null) return updated;
    Post? previous = _canonicalPosts[postId];
    if (previous == null) {
      for (final board in _boards.values) {
        for (final candidate in [...board.posts, ...board.pinnedPosts]) {
          if (candidate.id == postId) {
            previous = candidate;
            break;
          }
        }
        if (previous != null) break;
      }
    }
    if (previous?.pollMeta == null ||
        (updated.contentKind != 'poll' && previous!.contentKind != 'poll')) {
      return updated;
    }
    return updated.copyWith(
      contentKind: previous!.contentKind,
      pollMeta: previous.pollMeta,
    );
  }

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
      await _dio.put(
        ApiConstants.feedNotInterestedPath(post.id),
        queryParameters: {'source': source},
      );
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
      await _dio.put(ApiConstants.feedHiddenAuthorPath(authorId));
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
        await _dio.delete(ApiConstants.feedHiddenAuthorPath(undo.authorId));
      } else {
        await _dio.delete(ApiConstants.feedNotInterestedPath(undo.postId));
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
