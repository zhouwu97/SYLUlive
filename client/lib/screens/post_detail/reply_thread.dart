part of '../post_detail_screen.dart';

extension _ReplyThread on _PostDetailScreenState {
  Future<void> _showReplyThreadSheet({
    required Reply parentReply,
    required Reply? anchorReply,
  }) async {
    _replyComposerController.close(reason: 'thread_sheet');

    final isDark = Theme.of(context).brightness == Brightness.dark;
    final threadComposerController = PostReplyComposerController();
    final initialTarget = anchorReply ?? parentReply;
    threadComposerController.setReplyTarget(
      parentReplyId: parentReply.id,
      replyToUserId: initialTarget.authorId,
      replyToReplyId: initialTarget.id,
      replyToName: initialTarget.author?.nickname,
    );
    var isSending = false;

    const childrenPageSize = 50;
    final previewChildren = _timeline.childrenOf(parentReply.id);
    final missingAnchor = anchorReply != null &&
        !previewChildren.any((reply) => reply.id == anchorReply.id);
    final pageAnchor = missingAnchor &&
            (parentReply.childReplyCount == 0 ||
                parentReply.childReplyCount > childrenPageSize)
        ? anchorReply
        : null;
    final sheetChildren = pageAnchor == null ? previewChildren : <Reply>[];
    var childrenTotal = parentReply.childReplyCount > 0
        ? parentReply.childReplyCount
        : sheetChildren.length;
    if (missingAnchor && childrenTotal == 0) childrenTotal = 1;
    String? sheetChildrenCursor;
    bool sheetChildrenLoading = false;
    bool sheetChildrenError = false;
    VoidCallback? sheetUpdater;
    ModalRoute<void>? threadRoute;
    final cancelToken = CancelToken();
    bool isCurrentThreadRequest() =>
        !cancelToken.isCancelled && _timeline.isCurrent;

    Future<void> loadMoreChildren() async {
      if (sheetChildrenLoading || !isCurrentThreadRequest()) return;
      sheetChildrenLoading = true;
      sheetChildrenError = false;
      sheetUpdater?.call();
      try {
        final read = _timeline.likes.startRead();
        final resp = await _dio.get(
          '/posts/${_screen.postId}/replies/${parentReply.id}/children',
          queryParameters: {
            'limit': childrenPageSize,
            if (sheetChildrenCursor != null)
              'cursor': sheetChildrenCursor
            else if (pageAnchor != null)
              'before_reply_id': pageAnchor.id,
          },
          cancelToken: cancelToken,
        );
        if (!isCurrentThreadRequest()) return;
        final data = resp.data;
        if (data is! Map<String, dynamic> || data['replies'] is! List) {
          throw const FormatException('评论响应格式异常');
        }
        final fetched = (data['replies'] as List)
            .map((e) => Reply.fromJson(e as Map<String, dynamic>))
            .toList();
        if (fetched.isNotEmpty) unawaited(_postReads?.refresh());
        final next = data['next_cursor'] as String?;
        _timeline.observeThread(fetched, read);
        final known = sheetChildren.map((r) => r.id).toSet();
        sheetChildren.addAll(fetched.where((r) => known.add(r.id)));
        sheetChildrenCursor = (next != null && next.isNotEmpty) ? next : null;
        if (sheetChildren.length > childrenTotal) {
          childrenTotal = sheetChildren.length;
        }
      } catch (_) {
        sheetChildrenError = isCurrentThreadRequest();
      } finally {
        sheetChildrenLoading = false;
        if (!cancelToken.isCancelled) sheetUpdater?.call();
      }
    }

    // 打开 sheet 前就开始补拉剩余子回复，避免打开后再闪 loading。
    if (missingAnchor || childrenTotal > sheetChildren.length) {
      unawaited(loadMoreChildren());
    }

    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      barrierColor: Colors.black.withValues(alpha: 0.08),
      builder: (sheetContext) {
        threadRoute = ModalRoute.of<void>(sheetContext);
        _threadRoute = threadRoute;
        final sheet = StatefulBuilder(
          builder: (sheetContentContext, setSheetState) {
            if (!isCurrentThreadRequest()) return const SizedBox.shrink();
            sheetUpdater = () {
              if (sheetContentContext.mounted) setSheetState(() {});
            };

            void selectReplyTarget(Reply target) {
              if (target.isDeleted) {
                AppFeedback.showSnackBar(
                  sheetContentContext,
                  '该评论已删除，无法回复',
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

            return PostReplyThreadFrame(
              controller: threadComposerController,
              parentReply: _buildSheetParentReply(
                sheetContext,
                parentReply,
                isDark,
                onReply: () => selectReplyTarget(parentReply),
              ),
              replyCount: childrenTotal,
              childrenSliver: _buildSheetChildrenList(
                sheetContext,
                sheetChildren,
                isDark,
                onReply: selectReplyTarget,
                loading: sheetChildrenLoading,
                error: sheetChildrenError,
                hasMore: sheetChildrenCursor != null,
                onLoadMore: loadMoreChildren,
                highlightReplyId: anchorReply?.id,
              ),
              composer: PostReplyComposer(
                embedded: true,
                controller: threadComposerController,
                sending: isSending,
                enabled: _timeline.auth.isLoggedIn,
                preserveReplyTargetOnSuccess: true,
                emojiPanelFallbackHeight: 230,
                emojiPanelMaxHeight: 280,
                mentionReplies: [parentReply, ...sheetChildren],
                onSubmit: (draft) async {
                  if (isSending || !isCurrentThreadRequest()) return false;
                  setSheetState(() => isSending = true);
                  try {
                    final created = await _createReplyFromDraft(draft);
                    if (created != null) {
                      if (sheetContentContext.mounted &&
                          isCurrentThreadRequest()) {
                        setSheetState(() {
                          if (!sheetChildren.any((c) => c.id == created.id)) {
                            sheetChildren.add(created);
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
                    if (sheetContentContext.mounted &&
                        isCurrentThreadRequest()) {
                      AppFeedback.showSnackBar(
                        sheetContentContext,
                        AppFeedback.dioErrorMessage(error, fallback: '回复发送失败'),
                        isError: true,
                      );
                    }
                    return false;
                  } catch (error) {
                    if (sheetContentContext.mounted &&
                        isCurrentThreadRequest()) {
                      AppFeedback.showSnackBar(
                        sheetContentContext,
                        '回复发送失败',
                        isError: true,
                      );
                    }
                    return false;
                  } finally {
                    if (sheetContentContext.mounted &&
                        isCurrentThreadRequest()) {
                      setSheetState(() => isSending = false);
                    }
                  }
                },
                onNeedLogin: _openReplyLogin,
              ),
            );
          },
        );
        return ChangeNotifierProvider<PostReplyReads?>.value(
            value: _postReads, child: sheet);
      },
    );

    cancelToken.cancel();
    if (identical(_threadRoute, threadRoute)) _threadRoute = null;
    // pop 返回时退出动画仍在运行，等弹层移出 Overlay 后再释放输入资源。
    await threadRoute?.completed;
    threadComposerController.dispose();
  }
}
