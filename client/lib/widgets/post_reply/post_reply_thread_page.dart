import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../controllers/post_reply_composer_controller.dart';
import '../../models/reply.dart';
import '../../providers/auth_provider.dart';
import '../../services/post_reply_reads.dart';
import '../../services/post_reply_service.dart';
import '../../utils/app_feedback.dart';
import '../motion/long_press_menu.dart';
import '../post_reply_composer.dart';
import 'post_reply_list.dart';
import 'post_reply_thread_frame.dart';

/// 查看完整讨论并复用详情页的发送逻辑；这里的草稿与帖子里的草稿分别保留。
class PostReplyThreadPage extends StatefulWidget {
  const PostReplyThreadPage({
    super.key,
    required this.parentReply,
    required this.initialReplies,
    required this.onSubmit,
    required this.onNeedLogin,
    this.initialTarget,
    this.onAuthorTap,
    this.menuOf,
    this.likes,
    this.postAuthorId,
  });

  final Reply parentReply;
  final Reply? initialTarget;
  final List<Reply> initialReplies;
  final Future<Reply?> Function(PostReplyDraft) onSubmit;
  final VoidCallback onNeedLogin;
  final ValueChanged<int>? onAuthorTap;
  final List<LongPressMenuItem> Function(Reply reply)? menuOf;
  final PostReplyLikes? likes;
  final int? postAuthorId;

  @override
  State<PostReplyThreadPage> createState() => _PostReplyThreadPageState();
}

class _PostReplyThreadPageState extends State<PostReplyThreadPage> {
  late final AuthProvider _auth;
  late final int? _accountId;
  late final int _accountEpoch;
  final _cancelToken = CancelToken();
  final _composer = PostReplyComposerController();
  late List<Reply> _replies;
  final _createdReplies = <int, Reply>{};
  bool _loading = false;
  bool _loaded = false;
  String? _error;
  String? _nextCursor;
  bool _sending = false;
  late int _total;
  int? _sentReplyId;

  bool get _isCurrentSession =>
      _auth.user?.id == _accountId &&
      _auth.accountSessionEpoch == _accountEpoch;

  @override
  void initState() {
    super.initState();
    _auth = context.read<AuthProvider>();
    _accountId = _auth.user?.id;
    _accountEpoch = _auth.accountSessionEpoch;
    _replies = List.of(widget.initialReplies);
    _total = widget.parentReply.childReplyCount > _replies.length
        ? widget.parentReply.childReplyCount
        : _replies.length;
    final initialTarget = widget.initialTarget ?? widget.parentReply;
    _composer.setReplyTarget(
      parentReplyId: widget.parentReply.id,
      replyToUserId: initialTarget.authorId,
      replyToReplyId: initialTarget.id,
      replyToName: initialTarget.author?.nickname,
    );
    _loadMore();
  }

  @override
  void dispose() {
    _cancelToken.cancel();
    _composer.dispose();
    super.dispose();
  }

  Future<void> _loadMore() async {
    if (_loading || !_isCurrentSession || (_loaded && _nextCursor == null)) {
      return;
    }
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final read = widget.likes?.startRead() ?? 0;
      final data = await fetchReplyChildren(_auth.dio, widget.parentReply,
          cursor: _nextCursor, cancelToken: _cancelToken);
      if (!mounted || !_isCurrentSession) return;
      final fetched = (data['replies'] as List)
          .map((raw) => Reply.fromJson(Map<String, dynamic>.from(raw as Map)))
          .where((reply) =>
              reply.postId == widget.parentReply.postId &&
              reply.parentReplyId == widget.parentReply.id)
          .toList();
      widget.likes?.observe(fetched, read);
      if (fetched.isNotEmpty) {
        unawaited(context.read<PostReplyReads?>()?.refresh());
      }
      setState(() {
        // 首次请求从头开始，以真实分页结果替换最多两条的预览。
        final byId = <int, Reply>{
          if (_loaded)
            for (final reply in _replies) reply.id: reply,
          for (final reply in fetched) reply.id: reply,
          ..._createdReplies,
        };
        _replies = byId.values.toList();
        final next = data['next_cursor']?.toString() ?? '';
        _nextCursor = next.isEmpty ? null : next;
        _loaded = true;
      });
    } catch (error) {
      if (!mounted || !_isCurrentSession || _cancelToken.isCancelled) return;
      setState(() {
        _error = error is DioException
            ? AppFeedback.dioErrorMessage(error, fallback: '加载回复失败')
            : '加载回复失败';
        if (error is DioException &&
            [401, 403, 404].contains(error.response?.statusCode)) {
          _replies = [];
          _createdReplies.clear();
        }
      });
    } finally {
      if (mounted && _isCurrentSession) {
        setState(() => _loading = false);
      }
    }
  }

  void _selectReply(Reply reply) {
    if (!_isCurrentSession) return;
    if (reply.isDeleted) {
      AppFeedback.showSnackBar(context, '该回复已删除，无法回复', isError: true);
      return;
    }
    if (!_auth.isLoggedIn) {
      widget.onNeedLogin();
      return;
    }
    _composer.openReply(
      parentReplyId: widget.parentReply.id,
      replyToUserId: reply.authorId,
      replyToReplyId: reply.id,
      replyToName: reply.author?.nickname,
    );
  }

  Future<bool> _sendReply(PostReplyDraft draft) async {
    if (_sending || !_isCurrentSession) return false;
    setState(() => _sending = true);
    try {
      final created = await widget.onSubmit(draft);
      if (!mounted || !_isCurrentSession || created == null) return false;
      setState(() {
        if (!_replies.any((reply) => reply.id == created.id)) {
          _replies.add(created);
          _total++;
        }
        _createdReplies[created.id] = created;
        _sentReplyId = created.id;
      });
      return true;
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  Widget _item(Reply reply) => ReplyFlash(
        key: ValueKey(reply.id),
        active:
            reply.id == widget.initialTarget?.id || reply.id == _sentReplyId,
        child: PostReplyThread(
          root: ListenableBuilder(
            listenable: Listenable.merge([widget.likes]),
            builder: (_, __) => PostReplyItem(
              reply: widget.likes?.current(reply) ?? reply,
              threadAuthorId: widget.parentReply.authorId,
              authorTag: reply.authorId == widget.postAuthorId ? '楼主' : null,
              onReply: () => _selectReply(reply),
              onAuthorTap: widget.onAuthorTap == null
                  ? null
                  : () => widget.onAuthorTap!(reply.authorId),
              menu: widget.menuOf == null ? null : () => widget.menuOf!(reply),
              onLike: widget.likes == null
                  ? null
                  : () => widget.likes!.toggle(reply),
              likePending: widget.likes?.pending(reply.id) ?? false,
            ),
          ),
        ),
      );

  @override
  Widget build(BuildContext context) {
    context.watch<AuthProvider>();
    final current = _isCurrentSession;
    return PostReplyThreadFrame(
      controller: _composer,
      sentReplyId: _sentReplyId,
      parentReply: current
          ? _item(widget.parentReply)
          : const Padding(
              padding: EdgeInsets.all(16),
              child: Text('登录状态已变更，请重新打开回复'),
            ),
      replyCount: current ? _total : 0,
      childrenSliver: SliverList.list(children: [
        if (current) ...[
          for (final reply in _replies) _item(reply),
          if (_loading)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 20),
              child: Center(
                child: SizedBox.square(
                  dimension: 18,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
              ),
            )
          else if (_error != null) ...[
            const SizedBox(height: 16),
            Text(_error!,
                textAlign: TextAlign.center,
                style: TextStyle(color: Theme.of(context).colorScheme.error)),
            TextButton(onPressed: _loadMore, child: const Text('重试')),
          ] else if (_nextCursor != null)
            TextButton(onPressed: _loadMore, child: const Text('加载更多回复'))
          else if (_replies.isEmpty)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 24),
              child: Center(child: Text('暂无回复')),
            ),
        ],
      ]),
      composer: current
          ? PostReplyComposer(
              embedded: true,
              controller: _composer,
              sending: _sending,
              enabled: _auth.isLoggedIn,
              preserveReplyTargetOnSuccess: true,
              onSubmit: _sendReply,
              onNeedLogin: widget.onNeedLogin,
              mentionReplies: [widget.parentReply, ..._replies],
            )
          : const SizedBox.shrink(),
    );
  }
}
