import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:dio/dio.dart';
import 'package:image_picker/image_picker.dart';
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

import '../features/community/post_repository.dart';
export '../features/community/post_repository.dart'
    show buildPostListParams, usesHomeFeedV2;

part 'post_contracts.dart';
part 'post_feed_loading.dart';
part 'post_freshness.dart';
part 'post_publishing.dart';
part 'post_image_upload.dart';
part 'post_likes.dart';
part 'post_visibility.dart';

class PostProvider extends _PostState
    with
        _FeedLoading,
        _FeedFreshness,
        _PostPublishing,
        _PostImageUpload,
        _PostLikes,
        _FeedVisibility {
  PostProvider(super.dio, {super.enableCache, super.feedRequestBudget});
}

abstract class _PostState extends ChangeNotifier {
  final PostRepository _repository;
  final PostReplyCache _replyCache;
  final bool _enableCache;
  final Duration _feedRequestBudget;

  final Map<FeedKey, _BoardState> _boards = {};
  final Map<String, Future<void>> _inflightRequests = {};
  final Map<int, Post> _canonicalPosts = {};
  final int _activeBoardId = 1;
  _PostState(
    Dio dio, {
    bool enableCache = true,
    Duration feedRequestBudget = const Duration(seconds: 10),
  })  : _repository = PostRepository(dio),
        _replyCache = PostReplyCache.forClient(dio),
        _enableCache = enableCache,
        _feedRequestBudget = feedRequestBudget;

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

  /// [refreshFeed] 为 false 时列表不重建，由卡片自己跟随这条帖子（点赞等原位变化）。
  void _replacePostInBoards(Post updated, {bool refreshFeed = true}) {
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
        if (refreshFeed || !stillMatches) board.revision++;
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
}
