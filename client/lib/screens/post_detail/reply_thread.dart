part of '../post_detail_screen.dart';

extension _ReplyThread on _PostDetailScreenState {
  /// 点开一条回复：整页显示它和全部子回复。
  Future<void> _openReplyThread({
    required Reply parentReply,
    required Reply? anchorReply,
  }) async {
    _replyComposerController.close(reason: 'thread');

    final threadComposerController = PostReplyComposerController();
    final initialTarget = anchorReply ?? parentReply;
    threadComposerController.setReplyTarget(
      parentReplyId: parentReply.id,
      replyToUserId: initialTarget.authorId,
      replyToReplyId: initialTarget.id,
      replyToName: initialTarget.author?.nickname,
    );
    var isSending = false;
    int? sentId;

    const childrenPageSize = 50;
    final previewChildren = _timeline.childrenOf(parentReply.id);
    final missingAnchor = anchorReply != null &&
        !previewChildren.any((reply) => reply.id == anchorReply.id);
    final pageAnchor = missingAnchor &&
            (parentReply.childReplyCount == 0 ||
                parentReply.childReplyCount > childrenPageSize)
        ? anchorReply
        : null;
    final children = pageAnchor == null ? previewChildren : <Reply>[];
    var childrenTotal = parentReply.childReplyCount > 0
        ? parentReply.childReplyCount
        : children.length;
    if (missingAnchor && childrenTotal == 0) childrenTotal = 1;
    String? childrenCursor;
    bool childrenLoading = false;
    bool childrenError = false;
    VoidCallback? refresh;
    final cancelToken = CancelToken();
    bool isCurrentThreadRequest() =>
        !cancelToken.isCancelled && _timeline.isCurrent;

    Future<void> loadMoreChildren() async {
      if (childrenLoading || !isCurrentThreadRequest()) return;
      childrenLoading = true;
      childrenError = false;
      refresh?.call();
      try {
        final read = _timeline.likes.startRead();
        final resp = await _dio.get(
          '/posts/${_screen.postId}/replies/${parentReply.id}/children',
          queryParameters: {
            'limit': childrenPageSize,
            if (childrenCursor != null)
              'cursor': childrenCursor
            else if (pageAnchor != null)
              'before_reply_id': pageAnchor.id,
          },
          cancelToken: cancelToken,
        );
        if (!isCurrentThreadRequest()) return;
        final data = resp.data;
        if (data is! Map<String, dynamic> || data['replies'] is! List) {
          throw const FormatException('回复响应格式异常');
        }
        final fetched = (data['replies'] as List)
            .map((e) => Reply.fromJson(e as Map<String, dynamic>))
            .toList();
        if (fetched.isNotEmpty) unawaited(_postReads?.refresh());
        final next = data['next_cursor'] as String?;
        _timeline.observeThread(fetched, read);
        final known = children.map((r) => r.id).toSet();
        children.addAll(fetched.where((r) => known.add(r.id)));
        childrenCursor = (next != null && next.isNotEmpty) ? next : null;
        if (children.length > childrenTotal) {
          childrenTotal = children.length;
        }
      } catch (_) {
        childrenError = isCurrentThreadRequest();
      } finally {
        childrenLoading = false;
        if (!cancelToken.isCancelled) refresh?.call();
      }
    }

    // 打开前就开始补拉剩余子回复，避免打开后再闪 loading。
    if (missingAnchor || childrenTotal > children.length) {
      unawaited(loadMoreChildren());
    }

    final route = MaterialPageRoute<void>(
      builder: (_) => ChangeNotifierProvider<PostReplyReads?>.value(
        value: _postReads,
        child: StatefulBuilder(
          builder: (threadContext, setThreadState) {
            if (!isCurrentThreadRequest()) return const SizedBox.shrink();
            refresh = () {
              if (threadContext.mounted) setThreadState(() {});
            };

            void selectReplyTarget(Reply target) {
              if (target.isDeleted) {
                AppFeedback.showSnackBar(
                  threadContext,
                  '该回复已删除，无法回复',
                  isError: true,
                );
                return;
              }
              final nickname = target.author?.nickname.trim() ?? '';
              threadComposerController.openReply(
                parentReplyId: parentReply.id,
                replyToUserId: target.authorId,
                replyToReplyId: target.id,
                replyToName: nickname,
              );
            }

            // 点赞状态跟随帖子里的同一份数据。
            Widget item(Reply reply, VoidCallback onDeleted) =>
                ListenableBuilder(
                  listenable: _timeline,
                  builder: (_, __) => _buildReplyItem(
                    reply,
                    threadAuthorId: parentReply.authorId,
                    onReply: () => selectReplyTarget(reply),
                    onAuthorTap: () {
                      // 分栏时个人主页在帖子所在的那一栏打开，先回到帖子。
                      if (_screen.onAuthorTap != null) {
                        Navigator.pop(threadContext);
                      }
                      _openAuthorHome(reply.authorId);
                    },
                    onDeleted: onDeleted,
                  ),
                );

            return PostReplyThreadFrame(
              controller: threadComposerController,
              sentReplyId: sentId,
              parentReply: PostReplyThread(
                root: item(parentReply, () {
                  if (threadContext.mounted) Navigator.pop(threadContext);
                }),
              ),
              replyCount: childrenTotal,
              childrenSliver: SliverList.list(children: [
                for (final child in children)
                  ReplyFlash(
                    key: ValueKey(child.id),
                    active: child.id == anchorReply?.id || child.id == sentId,
                    child: PostReplyThread(
                      root: item(child, () {
                        children.removeWhere((r) => r.id == child.id);
                        childrenTotal--;
                        refresh?.call();
                      }),
                    ),
                  ),
                if (childrenLoading)
                  const Padding(
                    padding: EdgeInsets.symmetric(vertical: 20),
                    child: Center(
                      child: SizedBox.square(
                        dimension: 18,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      ),
                    ),
                  )
                else if (childrenError || childrenCursor != null)
                  TextButton(
                    onPressed: loadMoreChildren,
                    child: Text(childrenError ? '加载失败，点击重试' : '加载更多回复'),
                  ),
              ]),
              composer: PostReplyComposer(
                embedded: true,
                controller: threadComposerController,
                sending: isSending,
                enabled: _timeline.auth.isLoggedIn,
                preserveReplyTargetOnSuccess: true,
                mentionReplies: [parentReply, ...children],
                onSubmit: (draft) async {
                  if (isSending || !isCurrentThreadRequest()) return false;
                  setThreadState(() => isSending = true);
                  try {
                    final created = await _createReplyFromDraft(draft);
                    if (created != null) {
                      if (threadContext.mounted && isCurrentThreadRequest()) {
                        setThreadState(() {
                          sentId = created.id;
                          if (!children.any((c) => c.id == created.id)) {
                            children.add(created);
                            childrenTotal++;
                          }
                        });
                        threadComposerController.setReplyTarget(
                          parentReplyId: parentReply.id,
                          replyToUserId: parentReply.authorId,
                          replyToReplyId: parentReply.id,
                          replyToName: parentReply.author?.nickname,
                        );
                      }
                      return true;
                    }
                    return false;
                  } on DioException catch (error) {
                    if (threadContext.mounted && isCurrentThreadRequest()) {
                      AppFeedback.showSnackBar(
                        threadContext,
                        AppFeedback.dioErrorMessage(error, fallback: '回复发送失败'),
                        isError: true,
                      );
                    }
                    return false;
                  } catch (error) {
                    if (threadContext.mounted && isCurrentThreadRequest()) {
                      AppFeedback.showSnackBar(
                        threadContext,
                        '回复发送失败',
                        isError: true,
                      );
                    }
                    return false;
                  } finally {
                    if (threadContext.mounted && isCurrentThreadRequest()) {
                      setThreadState(() => isSending = false);
                    }
                  }
                },
                onNeedLogin: _openReplyLogin,
              ),
            );
          },
        ),
      ),
    );
    _threadRoute = route;
    await Navigator.of(context).push(route);

    cancelToken.cancel();
    if (identical(_threadRoute, route)) _threadRoute = null;
    // pop 返回时退出动画仍在运行，等页面移出 Overlay 后再释放输入资源。
    await route.completed;
    threadComposerController.dispose();
  }
}
