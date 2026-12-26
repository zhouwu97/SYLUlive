part of '../post_detail_screen.dart';

extension _ReplyActions on _PostDetailScreenState {
  Future<Reply?> _createReplyFromDraft(PostReplyDraft draft) async {
    if (!_timeline.isCurrent || draft.isEmpty) return null;
    final auth = context.read<AuthProvider>();
    if (!auth.isLoggedIn) {
      _openReplyLogin();
      return null;
    }
    final user = auth.user!;
    int? temporaryId;
    if (_post != null &&
        draft.localImage == null &&
        draft.favoriteImage == null) {
      temporaryId = -DateTime.now().microsecondsSinceEpoch;
      _timeline.insertDraft(
          Reply(
            id: temporaryId,
            postId: _screen.postId,
            authorId: user.id,
            content: draft.text,
            stickerId: draft.sticker?.id,
            createdAt: DateTime.now(),
            author: user,
            parentReplyId: draft.parentReplyId,
            replyToUserId: draft.replyToUserId,
            replyToName: draft.replyToName ?? '',
          ),
          _post!.replyCount);
      context.read<PostProvider>().updatePostInCache(_post!);
    }
    Reply? created;
    try {
      created = await _replyService.submit(
        _screen.postId,
        draft,
        confirmResend: () async =>
            mounted &&
            _timeline.isCurrent &&
            await PostReplyComposer.confirmResend(context) &&
            mounted &&
            _timeline.isCurrent,
        session: PublishSessionScope(
            accountId: user.id, accountSessionEpoch: _timeline.session.$2),
      );
    } on ReplyReviewRequired {
      return null;
    } finally {
      if (mounted && _timeline.isCurrent && temporaryId != null) {
        _timeline.finishDraft(temporaryId, created);
        context.read<PostProvider>().updatePostInCache(_post!);
      }
    }
    if (!_timeline.isCurrent) return null;
    _showReplyRewardFeedback(created);
    await _loadReplies();
    return _timeline.isCurrent ? created : null;
  }

  Future<bool> _sendReplyDraft(PostReplyDraft draft) async {
    if (_isSending || draft.isEmpty) return false;

    _redraw(() => _isSending = true);
    try {
      final created = await _createReplyFromDraft(draft);
      if (created != null) {
        AppHaptics.success();
        _scheduleScrollToTarget(created.id, 3);
      }
      return created != null;
    } on DioException catch (error) {
      if (mounted && _timeline.isCurrent) {
        AppHaptics.error();
        AppFeedback.showSnackBar(
          context,
          AppFeedback.dioErrorMessage(error, fallback: '回复发送失败'),
          isError: true,
        );
      }
      return false;
    } catch (error) {
      if (mounted && _timeline.isCurrent) {
        AppFeedback.showSnackBar(
            context, error is FormatException ? '回复结果待核对，请刷新后查看' : '回复发送失败',
            isError: true);
      }

      return false;
    } finally {
      if (mounted) _redraw(() => _isSending = false);
    }
  }

  void _openReplyLogin() {
    Navigator.of(context).pushNamed('/login');
  }

  ExpAward? _firstAwardWhere(
    List<ExpAward> awards,
    bool Function(ExpAward award) test,
  ) {
    for (final award in awards) {
      if (test(award)) return award;
    }
    return null;
  }

  void _showReplyRewardFeedback(Reply? reply) {
    final awards = reply?.expAwards ?? const <ExpAward>[];
    if (awards.isEmpty) return;
    final globalAward = _firstAwardWhere(awards, (a) => a.scope == 'global');
    final sectionAward =
        _firstAwardWhere(awards, (a) => a.scope == 'water_section');
    final lines = <String>['回复成功'];
    final expParts = <String>[];

    if (globalAward != null && globalAward.exp > 0) {
      expParts.add('全站经验 +${globalAward.exp}');
    }
    if (sectionAward != null && sectionAward.exp > 0) {
      final sectionName = sectionAward.sectionTitle.isNotEmpty
          ? sectionAward.sectionTitle
          : waterCategoryLabelOf(_post?.postType ?? '');
      expParts.add('$sectionName经验 +${sectionAward.exp}');
    }
    if (expParts.isNotEmpty) {
      lines.add(expParts.join(' · '));
    }
    if (sectionAward != null && sectionAward.levelUp) {
      final sectionName = sectionAward.sectionTitle.isNotEmpty
          ? sectionAward.sectionTitle
          : waterCategoryLabelOf(_post?.postType ?? '');
      final title = sectionAward.titleAfter.isNotEmpty
          ? '「${sectionAward.titleAfter}」'
          : '';
      lines.add('$sectionName升级到 Lv.${sectionAward.levelAfter}$title');
    } else if (globalAward != null && globalAward.levelUp) {
      lines.add('全站等级升级到 Lv.${globalAward.levelAfter}');
    }

    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        behavior: SnackBarBehavior.floating,
        duration: const Duration(seconds: 3),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              lines.first,
              style: const TextStyle(fontWeight: FontWeight.w700),
            ),
            for (final line in lines.skip(1)) ...[
              const SizedBox(height: 2),
              Text(line),
            ],
          ],
        ),
      ),
    );
  }

  Future<void> _loadReplies(
      {String? sort, bool loadMore = false, bool forceRefresh = true}) async {
    final success =
        await _timeline.load(order: sort, more: loadMore, force: forceRefresh);
    if (!mounted || !success || _post?.isPoll == true) return;
    if (_timeline.replies.isNotEmpty || _activeTargetReplyId != null) {
      unawaited(_postReads?.refresh());
    }
  }

  void _changeReplySort(String order) {
    if (order != _timeline.sort) {
      unawaited(_loadReplies(sort: order, forceRefresh: false));
    }
  }

  Future<void> _toggleReplyLike(Reply reply) async {
    if (!context.read<AuthProvider>().isLoggedIn) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('请先登录')));
      return;
    }

    final result =
        await _timeline.toggleLike(reply, context.read<PostProvider>());
    if (!mounted || result == null || result.success) return;
    AppFeedback.showSnackBar(context,
        result.errorMessage ?? (result.conflict ? '操作失败，请稍后重试' : '点赞失败，请稍后重试'),
        isError: true);
    if (result.conflict) unawaited(_loadReplies());
  }

  void _openReplyComposer({
    int? parentReplyId,
    String? replyToName,
    int? replyToUserId,
    int? replyToReplyId,
  }) {
    if (_post?.status == 'moderated_hidden' ||
        _post?.viewerPermissions?.canComment == false) {
      AppFeedback.showSnackBar(context, '该帖子已被限制展示，暂不可回复', isError: true);
      return;
    }
    if (!context.read<AuthProvider>().isLoggedIn) {
      _openReplyLogin();
      return;
    }
    if (parentReplyId != null) {
      _replyComposerController.openReply(
        parentReplyId: parentReplyId,
        replyToName: replyToName,
        replyToUserId: replyToUserId,
        replyToReplyId: replyToReplyId ?? parentReplyId,
      );
      return;
    }
    _replyComposerController.openRoot();
  }

  List<LongPressMenuItem> _replyMenu(Reply r, {VoidCallback? onDeleted}) {
    final user = context.read<AuthProvider>().user;
    final isOwn = user != null && user.id == r.authorId;
    return [
      LongPressMenuItem(
        label: '复制',
        icon: Icons.copy_outlined,
        onTap: () {
          Clipboard.setData(ClipboardData(text: r.content));
          AppFeedback.showSnackBar(context, '已复制');
        },
      ),
      if (!isOwn)
        LongPressMenuItem(
          label: '举报',
          icon: Icons.flag_outlined,
          onTap: () =>
              showReportSheet(context, targetId: r.id, targetType: 'reply'),
        ),
      if (isOwn || user?.isAdmin == true)
        LongPressMenuItem(
          label: '删除',
          icon: Icons.delete_outline,
          danger: true,
          onTap: () => _deleteReply(r, onDeleted: onDeleted),
        ),
    ];
  }

  Future<void> _showStickerFavoriteAction(AppSticker sticker) async {
    final service = EmojiFavoriteService.instance;
    final isFavorite = await service.containsSticker(sticker.id);
    if (!mounted) return;
    final shouldToggle = await showAppModalBottomSheet<bool>(
      context: context,
      showDragHandle: true,
      builder: (context) => SafeArea(
        child: ListTile(
          leading: Icon(
            isFavorite ? Icons.favorite_rounded : Icons.favorite_border_rounded,
          ),
          title: Text(isFavorite ? '取消收藏' : '收藏'),
          onTap: () => Navigator.pop(context, true),
        ),
      ),
    );
    if (shouldToggle != true) return;
    final added = await service.toggleSticker(sticker.id);
    if (mounted) {
      AppFeedback.showSnackBar(
        context,
        added ? '已添加到收藏' : '已取消收藏',
      );
    }
  }

  Future<void> _showImageFavoriteAction(String imageUrl) async {
    final normalizedUrl = imageUrl.trim();
    if (normalizedUrl.isEmpty) return;
    final service = EmojiFavoriteService.instance;
    final isFavorite = await service.containsImage(normalizedUrl);
    if (!mounted) return;
    final shouldToggle = await showAppModalBottomSheet<bool>(
      context: context,
      showDragHandle: true,
      builder: (context) => SafeArea(
        child: ListTile(
          leading: Icon(
            isFavorite ? Icons.favorite_rounded : Icons.favorite_border_rounded,
          ),
          title: Text(isFavorite ? '取消收藏' : '收藏'),
          onTap: () => Navigator.pop(context, true),
        ),
      ),
    );
    if (shouldToggle != true) return;
    try {
      final added = await service.toggleImage(normalizedUrl);
      if (mounted) {
        AppFeedback.showSnackBar(
          context,
          added ? '已添加到收藏' : '已取消收藏',
        );
      }
    } catch (e) {
      if (mounted) {
        AppFeedback.showSnackBar(context, '收藏操作失败，请检查网络后重试', isError: true);
      }
    }
  }

  Future<void> _deleteReply(Reply r, {VoidCallback? onDeleted}) async {
    final confirmed = await AppFeedback.confirmDanger(
      context,
      title: '删除回复',
      message: '确定要删除这条回复吗？',
    );

    if (!mounted || !_timeline.isCurrent || !confirmed) return;

    try {
      await _detailRepository.deleteReply(r.id);
      if (mounted) {
        AppFeedback.showSnackBar(context, '已删除');
        onDeleted?.call();
        _timeline.forgetSent(r.id);
        // 还有回复的评论会留下占位行，不收起。
        if (r.childReplyCount == 0) {
          _redraw(() => _removingReplyIds.add(r.id));
          await Future<void>.delayed(CollapseRemoval.duration);
          if (!mounted) return;
        }
        // 重新拉取：删除根评论可能变成 tombstone，计数以服务端为准。
        _loadReplies();
      }
    } on DioException catch (e) {
      final msg = AppFeedback.dioErrorMessage(e, fallback: '删除失败');
      if (mounted) {
        AppFeedback.showSnackBar(context, msg, isError: true);
      }
    }
  }
}
