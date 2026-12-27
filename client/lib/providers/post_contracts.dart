part of 'post_provider.dart';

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
  if (key.type != null && post.postType != key.type) return false;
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
  /// 网络中断、超时或 5xx 导致无法确认服务端是否已落库。
  final bool outcomeUncertain;
  final bool revisionConflict;

  const CreatePostResult({
    required this.success,
    this.errorMessage,
    this.post,
    this.outcomeUncertain = false,
    this.revisionConflict = false,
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
