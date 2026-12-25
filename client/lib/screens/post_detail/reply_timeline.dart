import 'package:flutter/foundation.dart';

import '../../models/reply.dart';
import '../../providers/auth_provider.dart';
import '../../providers/post_provider.dart';
import '../../services/post_reply_cache.dart';
import '../../services/reply_like_state.dart';
import '../../services/reply_notification_session.dart';

/// 一个帖子在一次登录期间的评论。只有当前排序最后发出的请求能提交游标和总数。
final class ReplyTimeline extends ChangeNotifier {
  ReplyTimeline(this.auth, this.postId)
      : session = sessionOf(auth),
        _cache = PostReplyCache.forClient(auth.dio);

  static (int?, int) sessionOf(AuthProvider auth) {
    final session = ReplyNotificationSession.capture(auth);
    return (session.accountId, session.accountEpoch);
  }

  final AuthProvider auth;
  final int postId;
  final (int?, int) session;
  final PostReplyCache _cache;
  final likes = ReplyLikeState();
  final _optimistic = <int, Reply>{};

  /// 这次打开帖子后自己发出的回复，排在最前面，不随热度重排跑掉。
  final _sent = <int, Reply>{};
  int _version = 0;
  bool _closed = false;
  String? _cursor;
  String sort = 'hot';
  bool loading = false;
  bool loadingMore = false;
  bool failed = false;
  bool failedMore = false;
  int? _serverTotal;
  List<Reply> replies = [];
  final _children = <int, List<Reply>>{};
  final _parents = <int, int>{};
  List<Reply> roots = [];

  bool get hasTotal => _serverTotal != null;
  int get total => (_serverTotal ?? 0) + _optimistic.length;
  bool get hasMore => _cursor != null;
  bool isSent(Reply reply) => reply.id < 0 || _sent.containsKey(reply.id);
  void forgetSent(int id) => _sent.remove(id);
  bool get isCurrent => !_closed && sessionOf(auth) == session;
  void observeThread(Iterable<Reply> replies, int version) {
    likes.observe(replies, version);
    notifyListeners();
  }

  int? get cachedCount =>
      (_scopedCache.peek(postId, sort)?.data['total'] as num?)?.toInt();

  PostReplyCache get _scopedCache =>
      _cache..useScope('${session.$1}|${session.$2}');

  @override
  void dispose() {
    _closed = true;
    super.dispose();
  }

  Future<bool> load(
      {String? order, bool more = false, bool force = true}) async {
    if (!isCurrent || (more && (!hasMore || loading || loadingMore))) {
      return false;
    }
    final cache = _scopedCache;
    final version = ++_version;
    bool current() => isCurrent && version == _version;
    if (order != null && order != sort) {
      sort = order;
      _cursor = null;
      _sent.clear();
      _replace([]);
    }
    failed = false;
    loading = !more;
    loadingMore = more;
    if (force && !more) {
      cache.invalidate();
    }
    try {
      final cached = more ? null : cache.peek(postId, sort);
      if (cached != null) _apply(cached.data, more: false);
      notifyListeners();
      final read = likes.startRead();
      final data = await cache.load(postId, sort,
          cursor: more ? _cursor : null, force: force);
      if (!current()) return false;
      if (!identical(data, cached?.data)) _apply(data, more: more, read: read);
      return true;
    } catch (_) {
      if (current()) {
        failed = true;
        failedMore = more;
      }
      return false;
    } finally {
      if (current()) {
        loading = false;
        loadingMore = false;
        notifyListeners();
      }
    }
  }

  void _apply(Map<String, dynamic> data, {required bool more, int read = 0}) {
    final known = more ? replies.map((r) => r.id).toSet() : <int>{};
    final page = (data['replies'] as List)
        .map((e) => Reply.fromJson(e as Map<String, dynamic>))
        .where((r) => known.add(r.id))
        .toList();
    final next = data['next_cursor'] as String?;
    final joined = [if (more) ...replies, ...page];
    _serverTotal = (data['total'] as num?)?.toInt() ??
        joined.where((r) => r.id > 0).length;
    _cursor = next != null && next.isNotEmpty && (!more || next != _cursor)
        ? next
        : null;
    likes.observe(page, read);
    _replace(joined);
  }

  void _replace(List<Reply> items) {
    final latest = {for (final r in items) r.id: r};
    replies = [
      ..._optimistic.values,
      for (final r in _sent.values.toList().reversed) latest[r.id] ?? r,
      ...items.where(
          (r) => !_optimistic.containsKey(r.id) && !_sent.containsKey(r.id))
    ];
    roots = [];
    _children.clear();
    _parents.clear();
    for (final r in replies) {
      final parent = r.parentReplyId;
      if (parent == null) {
        roots.add(r);
      } else {
        _parents[r.id] = parent;
        (_children[parent] ??= []).add(r);
      }
    }
    for (final group in _children.values) {
      group.sort((a, b) => a.createdAt.compareTo(b.createdAt));
    }
  }

  int rootId(Reply reply) {
    var id = reply.id;
    while (_parents.containsKey(id)) {
      id = _parents[id]!;
    }
    return id;
  }

  List<Reply> childrenOf(int root) => [
        for (final child in _children[root] ?? const <Reply>[]) ...[
          child,
          ...childrenOf(child.id)
        ]
      ];

  void insertDraft(Reply draft, int count) {
    _serverTotal ??= count;
    _optimistic[draft.id] = draft;
    _replace(replies);
    notifyListeners();
  }

  void finishDraft(int temporaryId, Reply? saved) {
    _optimistic.remove(temporaryId);
    final remaining = replies.where((r) => r.id != temporaryId).toList();
    if (saved != null) {
      if (!remaining.any((r) => r.id == saved.id)) {
        remaining.insert(0, saved);
        _serverTotal = (_serverTotal ?? 0) + 1;
      }
      _sent[saved.id] = saved;
    }
    _replace(remaining);
    notifyListeners();
  }

  Future<ReplyLikeRequestResult?> toggleLike(
      Reply reply, PostProvider posts) async {
    if (!isCurrent) return null;
    final previous = likes.begin(reply);
    if (previous == null) return null;
    notifyListeners();
    final result = !previous.isLiked
        ? await posts.likeReply(reply.id)
        : await posts.unlikeReply(reply.id);
    if (!isCurrent) return null;
    likes.finish(previous, success: result.success);
    notifyListeners();
    return result;
  }
}
