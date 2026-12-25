part of '../post_detail_screen.dart';

extension _PostModeration on _PostDetailScreenState {
  Future<void> _deletePost() async {
    final post = _post;
    if (post == null) return;
    final postProvider = context.read<PostProvider>();

    final confirmed = await AppFeedback.confirmDanger(
      context,
      title: '删除帖子',
      message: '确定要删除这条帖子吗？删除后普通用户不可见，此操作不可撤销。',
    );
    if (!confirmed) return;

    final result = await postProvider.deletePostDetailed(post.id);
    if (!mounted) return;
    if (result.success) {
      AppFeedback.showSnackBar(context, '帖子已删除');
      if (_screen.onDeleted != null) {
        _screen.onDeleted!();
      } else {
        Navigator.pop(context, true);
      }
    } else {
      AppFeedback.showSnackBar(
        context,
        result.errorMessage ?? '删除帖子失败',
        isError: true,
      );
    }
  }

  Future<void> _submitRectificationReview() async {
    try {
      await _dio.post('/posts/${_screen.postId}/rectification-review');
      if (!mounted) return;
      AppHaptics.success();
      AppFeedback.success('整改复审已提交，管理员审核通过后将恢复公开', context: context);
      await _loadPost();
    } on DioException catch (error) {
      if (!mounted) return;
      AppFeedback.showSnackBar(
        context,
        AppFeedback.dioErrorMessage(error, fallback: '提交整改复审失败'),
        isError: true,
      );
    }
  }

  Future<void> _adminRestorePost() async {
    final reason = await showAppDialog<String>(
      context: context,
      builder: (context) => const _PremiumInputDialog(
        title: '恢复帖子公开展示',
        hint: '请输入恢复原因（必填）',
        confirmText: '确认恢复',
      ),
    );
    if (reason == null || reason.trim().isEmpty || !mounted) return;
    try {
      await _dio.post('/admin/posts/${_screen.postId}/restore', data: {
        'reason': reason.trim(),
      });
      if (!mounted) return;
      AppFeedback.success('帖子已恢复公开展示', context: context);
      await _loadPost();
    } on DioException catch (error) {
      if (!mounted) return;
      AppFeedback.showSnackBar(
        context,
        AppFeedback.dioErrorMessage(error, fallback: '恢复帖子失败'),
        isError: true,
      );
    }
  }

  Future<void> _editPost() async {
    final post = _post;
    if (post == null) return;
    final updated = await Navigator.push<bool>(
      context,
      MaterialPageRoute(
        builder: (_) => CreatePostScreen(
          boardId: post.boardId,
          defaultPostType: post.postType,
          editingPost: post,
        ),
      ),
    );
    if (updated == true && mounted) {
      await _loadPost();
    }
  }

  Future<void> _unfeaturePost() async {
    final post = _post;
    if (post == null) return;
    final confirmed = await AppFeedback.confirmDanger(
      context,
      title: '取消精华',
      message: '确定取消该帖精华吗？取消后将从精华列表移除。',
    );
    if (!confirmed) return;
    try {
      await _dio.post('/admin/posts/${post.id}/unfeature');
      if (mounted) {
        AppFeedback.showSnackBar(context, '已取消精华');
        _loadPost(); // 刷新状态
      }
    } catch (e) {
      if (mounted) {
        AppFeedback.showSnackBar(context, '操作失败', isError: true);
      }
    }
  }

  Future<void> _pinPost() async {
    final post = _post;
    if (post == null) return;

    final isSuperAdmin =
        context.read<AuthProvider>().user?.isSuperAdmin ?? false;
    final dialogResult = await showAppDialog<_PinPostDialogResult>(
      context: context,
      builder: (_) => _PinPostDialog(isSuperAdmin: isSuperAdmin),
    );
    if (dialogResult == null || !mounted) return;

    final postProvider = context.read<PostProvider>();
    final result = await postProvider.pinPost(
      postId: post.id,
      pinnedUntil: dialogResult.until,
      pinnedWeight: dialogResult.weight,
      reason: dialogResult.reason,
    );
    if (!mounted) return;

    if (result.success) {
      final updated = result.post;
      if (updated != null) {
        _redraw(() => _post = updated);
      }
      await postProvider.refreshHomePinnedFeeds(
        refreshFeatured: updated?.isFeatured == true,
      );
      if (!mounted) return;
      AppFeedback.showSnackBar(context, '已置顶到首页');
    } else {
      AppFeedback.showSnackBar(
        context,
        result.errorMessage ?? '置顶失败',
        isError: true,
      );
    }
  }

  Future<void> _unpinPost() async {
    final post = _post;
    if (post == null) return;

    final confirmed = await AppFeedback.confirmDanger(
      context,
      title: '取消置顶',
      message: '确定取消这条帖子的首页置顶吗？',
      confirmText: '取消置顶',
    );
    if (!confirmed || !mounted) return;

    final postProvider = context.read<PostProvider>();
    final result = await postProvider.unpinPost(post.id);
    if (!mounted) return;

    if (result.success) {
      final updated = result.post ??
          post.copyWith(
            isPinned: false,
            pinnedBy: 0,
            pinnedWeight: 0,
            pinnedReason: '',
            clearPinnedAt: true,
            clearPinnedUntil: true,
          );
      _redraw(() => _post = updated);
      await postProvider.refreshHomePinnedFeeds(
        refreshFeatured: updated.isFeatured,
      );
      if (!mounted) return;
      AppFeedback.showSnackBar(context, '已取消置顶');
    } else {
      AppFeedback.showSnackBar(
        context,
        result.errorMessage ?? '取消置顶失败',
        isError: true,
      );
    }
  }

  Future<String?> _askReason({
    required String title,
    String hint = '请输入原因',
    String confirmText = '确认',
  }) async {
    final result = await showAppDialog<String>(
      context: context,
      builder: (ctx) => _PremiumInputDialog(
        title: title,
        hint: hint,
        confirmText: confirmText,
      ),
    );
    if (result == null || result.isEmpty) return null;
    return result;
  }

  // ── 版块置顶 ──

  Future<void> _sectionPinPost() async {
    final post = _post;
    if (post == null) return;
    final sectionSlug = post.postType;
    if (sectionSlug.isEmpty) return;

    final daysResult = await showAppDialog<int>(
      context: context,
      builder: (ctx) => _PremiumOptionsDialog<int>(
        title: '版块置顶时长',
        options: const [1, 3, 7],
        labelBuilder: (d) => '$d 天',
      ),
    );
    if (daysResult == null) return;
    final reason = await _askReason(title: '置顶原因', hint: '为什么置顶这篇帖子');
    if (reason == null) return;
    if (reason.length < 2) {
      if (mounted) {
        AppFeedback.showSnackBar(context, '置顶原因至少 2 个字', isError: true);
      }
      return;
    }

    if (!mounted) return;
    final confirmed = await AppFeedback.confirmDanger(
      context,
      title: '版块置顶',
      message: '该帖子会在当前版块内优先展示 $daysResult 天。确认继续吗？',
      confirmText: '确认置顶',
    );
    if (!confirmed) return;

    if (!mounted) return;
    final provider = context.read<WaterModerationProvider>();
    final ok = await provider.pinPost(
      sectionSlug: sectionSlug,
      postId: post.id,
      reason: reason,
      pinnedUntil: DateTime.now().add(Duration(days: daysResult)),
    );
    if (!mounted) return;
    if (ok) {
      AppFeedback.showSnackBar(context, '已置顶到该版块（仅影响当前版块，不影响首页）');
      _redraw(() => _post = _post?.copyWith(
            waterSectionPinned: true,
          ));
      await context.read<PostProvider>().refreshWaterSectionFeeds(sectionSlug);
      if (mounted) await _loadPost();
    } else {
      AppFeedback.showSnackBar(context, provider.error ?? '置顶失败',
          isError: true);
    }
  }

  Future<void> _sectionUnpinPost() async {
    final post = _post;
    if (post == null) return;
    final sectionSlug = post.postType;
    if (sectionSlug.isEmpty) return;

    if (!mounted) return;
    final confirmed = await AppFeedback.confirmDanger(
      context,
      title: '取消版块置顶',
      message: '确定要取消该帖子在当前版块的置顶吗？',
      confirmText: '取消置顶',
    );
    if (!confirmed) return;

    if (!mounted) return;
    final provider = context.read<WaterModerationProvider>();
    final ok = await provider.unpinPost(
      sectionSlug: sectionSlug,
      postId: post.id,
    );
    if (!mounted) return;
    if (ok) {
      AppFeedback.showSnackBar(context, '已取消版块置顶');
      _redraw(() => _post = _post?.copyWith(
            waterSectionPinned: false,
          ));
      await context.read<PostProvider>().refreshWaterSectionFeeds(sectionSlug);
      if (mounted) await _loadPost();
    } else {
      AppFeedback.showSnackBar(context, provider.error ?? '取消置顶失败',
          isError: true);
    }
  }

  // ── 版块精华 ──

  Future<void> _sectionFeaturePost() async {
    final post = _post;
    if (post == null) return;
    final sectionSlug = post.postType;
    if (sectionSlug.isEmpty) return;

    final reason = await _askReason(title: '加精原因', hint: '为什么设为精华');
    if (reason == null) return;
    if (reason.length < 2) {
      if (mounted) {
        AppFeedback.showSnackBar(context, '原因至少 2 个字', isError: true);
      }
      return;
    }

    if (!mounted) return;
    final confirmed = await AppFeedback.confirmDanger(
      context,
      title: '版块精华',
      message: '设为精华后将在版块的精华区展示，并会自动提交首页精华审核。确认继续吗？',
      confirmText: '设为精华',
    );
    if (!confirmed) return;

    if (!mounted) return;
    final provider = context.read<WaterModerationProvider>();
    final outcome = await provider.featurePost(
      sectionSlug: sectionSlug,
      postId: post.id,
      reason: reason,
    );
    if (!mounted) return;
    if (outcome.ok) {
      final msg = outcome.warning ??
          (outcome.homePending ? '已入版块精华 · 首页推荐待审核' : '已设为版块精华');
      AppFeedback.showSnackBar(
        context,
        msg,
        isError: outcome.warning != null,
      );
      _redraw(() => _post = _post?.copyWith(
            waterSectionFeatured: true,
            homeFeaturedPending: outcome.homePending,
          ));
      await context.read<PostProvider>().refreshWaterSectionFeeds(sectionSlug);
      if (mounted) await _loadPost();
    } else {
      AppFeedback.showSnackBar(context, outcome.error ?? '设为精华失败',
          isError: true);
    }
  }

  Future<void> _sectionUnfeaturePost() async {
    final post = _post;
    if (post == null) return;
    final sectionSlug = post.postType;
    if (sectionSlug.isEmpty) return;

    if (!mounted) return;
    final confirmed = await AppFeedback.confirmDanger(
      context,
      title: '取消版块精华',
      message: '确定要取消该帖子的版块精华吗？',
      confirmText: '取消精华',
    );
    if (!confirmed) return;

    if (!mounted) return;
    final provider = context.read<WaterModerationProvider>();
    final ok = await provider.unfeaturePost(
      sectionSlug: sectionSlug,
      postId: post.id,
    );
    if (!mounted) return;
    if (ok) {
      AppFeedback.showSnackBar(context, '已取消版块精华');
      _redraw(() => _post = _post?.copyWith(
            waterSectionFeatured: false,
          ));
      await context.read<PostProvider>().refreshWaterSectionFeeds(sectionSlug);
      if (mounted) await _loadPost();
    } else {
      AppFeedback.showSnackBar(context, provider.error ?? '取消精华失败',
          isError: true);
    }
  }

  // ── 版主删除 ──

  Future<void> _moderateDeletePost() async {
    final post = _post;
    if (post == null) return;
    final sectionSlug = post.postType;
    if (sectionSlug.isEmpty) return;

    final reason = await _askReason(title: '删除原因', hint: '请填写删除原因（至少 2 个字）');
    if (reason == null || reason.length < 2) {
      if (mounted) {
        AppFeedback.showSnackBar(context, '删除原因至少 2 个字', isError: true);
      }
      return;
    }

    if (!mounted) return;
    final confirmed = await AppFeedback.confirmDanger(
      context,
      title: '版主删除',
      message: '删除后该帖子将从列表隐藏，并记录管理日志。确认继续吗？',
      confirmText: '确认删除',
    );
    if (!confirmed) return;

    if (!mounted) return;
    final provider = context.read<WaterModerationProvider>();
    final ok = await provider.deletePostByModerator(
      sectionSlug: sectionSlug,
      postId: post.id,
      reason: reason,
    );
    if (!mounted) return;
    if (ok) {
      AppFeedback.showSnackBar(context, '帖子已删除');
      await context.read<PostProvider>().refreshWaterSectionFeeds(sectionSlug);
      if (!mounted) return;
      Navigator.pop(context, true);
    } else {
      AppFeedback.showSnackBar(context, provider.error ?? '删除失败',
          isError: true);
    }
  }

  // ── 禁言作者 ──

  Future<void> _muteAuthor() async {
    final post = _post;
    if (post == null) return;
    final sectionSlug = post.postType;
    if (sectionSlug.isEmpty) return;
    if (post.authorId == 0) return;

    final daysResult = await showAppDialog<int>(
      context: context,
      builder: (ctx) => _PremiumOptionsDialog<int>(
        title: '禁言时长',
        options: const [1, 3, 7],
        labelBuilder: (d) => '$d 天',
      ),
    );
    if (daysResult == null) return;
    final reason = await _askReason(title: '禁言原因', hint: '请填写禁言原因（至少 2 个字）');
    if (reason == null || reason.length < 2) {
      if (mounted) {
        AppFeedback.showSnackBar(context, '禁言原因至少 2 个字', isError: true);
      }
      return;
    }

    if (!mounted) return;
    final confirmed = await AppFeedback.confirmDanger(
      context,
      title: '禁言作者',
      message: '禁言仅在该版块生效。被禁言期间该用户暂时不能在本版块发帖或编辑内容。确认禁言 $daysResult 天吗？',
      confirmText: '确认禁言',
    );
    if (!confirmed) return;

    if (!mounted) return;
    final provider = context.read<WaterModerationProvider>();
    final ok = await provider.muteUser(
      sectionSlug: sectionSlug,
      userId: post.authorId,
      reason: reason,
      until: DateTime.now().add(Duration(days: daysResult)),
    );
    if (!mounted) return;
    if (ok) {
      AppFeedback.showSnackBar(context, '已禁言该用户。如需隐藏内容请另行删除帖子');
      await context.read<WaterModerationProvider>().loadMutes(sectionSlug);
    } else {
      AppFeedback.showSnackBar(context, provider.error ?? '禁言失败',
          isError: true);
    }
  }

  Future<void> _applyFeatured() async {
    if (!context.read<AuthProvider>().isLoggedIn) {
      AppFeedback.showSnackBar(context, '请先登录', isError: true);
      return;
    }
    final reason = await _askReason(
      title: '申请精华',
      hint: '说明这篇帖子为什么值得成为精华。恶意或低质量申请可能被管理员扣诚信分。',
    );
    if (reason == null) return;
    try {
      await _dio.post(
        '/posts/${_screen.postId}/featured-applications',
        data: {'reason': reason},
      );
      if (!mounted) return;
      _redraw(() {
        _hasPendingFeaturedApp = true;
      });
      AppHaptics.success();
      AppFeedback.showSnackBar(context, '精华申请已提交');
    } on DioException catch (e) {
      if (!mounted) return;
      AppFeedback.showSnackBar(
        context,
        AppFeedback.dioErrorMessage(e, fallback: '提交失败'),
        isError: true,
      );
    }
  }
}
