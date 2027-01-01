part of '../post_detail_screen.dart';

extension _PostMenu on _PostDetailScreenState {
  PreferredSizeWidget _buildMarketAppBar(
    bool isDark, {
    required bool canEdit,
    required bool canDelete,
    required bool isOwn,
    required bool isAdmin,
    bool transparentBackground = false,
  }) {
    return AppBar(
      flexibleSpace: const PhotoHeaderBackdrop(),
      backgroundColor: transparentBackground
          ? Colors.transparent
          : AppThemeTokens.of(context).background,
      surfaceTintColor: Colors.transparent,
      scrolledUnderElevation: 0,
      elevation: 0,
      automaticallyImplyLeading: !_screen.hideBackButton,
      leading:
          _screen.hideBackButton ? null : BackButton(onPressed: _screen.onBack),
      titleSpacing: _screen.hideBackButton ? 16 : 0,
      title: Text(
        _marketTypeTitle(_post?.postType ?? ''),
        style: TextStyle(
          fontSize: 17,
          fontWeight: FontWeight.w600,
          color: AppThemeTokens.of(context).textPrimary,
        ),
      ),
      actions: [
        if (_post != null)
          GlassCapsuleActions(children: [
            _buildPostMoreMenu(
              isDark: isDark,
              canEdit: canEdit,
              canDelete: canDelete,
              isOwn: isOwn,
              isAdmin: isAdmin,
            ),
          ]),
      ],
    );
  }

  String _marketTypeTitle(String type) {
    switch (type) {
      case 'sell':
        return '出售详情';
      case 'buy':
        return '求购详情';
      case 'lost':
        return '失物详情';
      case 'found':
        return '招领详情';
      case 'proxy':
        return '办事详情';
      case 'exposure':
        return '曝光详情';
      default:
        return '集市详情';
    }
  }

  Future<void> _openWaterCategoryFromDetail() async {
    final sectionSlug = _post?.postType ?? '';
    if (sectionSlug.isEmpty) return;
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => WaterCategoryFeedRoute(sectionSlug: sectionSlug),
      ),
    );
  }

  Widget _buildPostMoreMenu({
    required bool isDark,
    required bool canEdit,
    required bool canDelete,
    required bool isOwn,
    required bool isAdmin,
  }) {
    final entries = _buildPostMenuEntries(
      isOwn: isOwn,
      isAdmin: isAdmin,
    );

    return AppActionPopupMenu(
      width: 188,
      offset: const Offset(0, 8),
      icon: const Icon(AppIcons.more),
      dangerColor: const Color(0xFFC93434),
      entries: entries,
      onSelected: _handlePostMenuAction,
    );
  }

  void _handlePostMenuAction(String value) {
    switch (value) {
      case 'copy_content':
        _copyPostContent();
        break;
      case 'edit':
        _editPost();
        break;
      case 'mark_sold':
        _markAsSold();
        break;
      case 'delete':
        _deletePost();
        break;
      case 'pin':
        _pinPost();
        break;
      case 'unpin':
        _unpinPost();
        break;
      case 'report':
        showReportSheet(
          context,
          targetId: _screen.postId,
          targetType: 'post',
        );
        break;
      case 'apply_featured':
        _applyFeatured();
        break;
      case 'apply_collaboration':
        _applyCollaboration();
        break;
      case 'submit_revision':
        _submitRevisionProposal();
        break;
      case 'creation_management':
        _openCreationManagement();
        break;
      case 'unfeature':
        _unfeaturePost();
        break;
      case 'section_pin':
        _sectionPinPost();
        break;
      case 'section_unpin':
        _sectionUnpinPost();
        break;
      case 'section_feature':
      case 'section_retry_home_feature':
        _sectionFeaturePost();
        break;
      case 'section_unfeature':
        _sectionUnfeaturePost();
        break;
      case 'moderate_delete':
        _moderateDeletePost();
        break;
      case 'mute_author':
        _muteAuthor();
        break;
    }
  }

  Future<void> _copyPostContent() async {
    final post = _post;
    if (post == null) return;
    final copied = await PostClipboard.copy(post);
    if (!mounted || !copied) return;
    AppFeedback.success('帖子正文已复制', context: context);
  }

  List<Object> _buildPostMenuEntries({
    required bool isOwn,
    required bool isAdmin,
  }) {
    final entries = <Object>[];
    final sectionSlug = _post?.postType ?? '';
    final isWaterPost = _post?.boardId == 1;

    final perm = (isWaterPost && sectionSlug.isNotEmpty)
        ? context.read<WaterModeratorProvider>().permissionOf(sectionSlug)
        : null;

    final hasModeration = isWaterPost &&
        sectionSlug.isNotEmpty &&
        perm != null &&
        (perm.isGlobalAdmin || perm.isModerator);

    if (hasModeration) {
      if (perm.canPinPost) {
        entries.add(
          AppPopupAction(
            value: _post?.waterSectionPinned == true
                ? 'section_unpin'
                : 'section_pin',
            label: _post?.waterSectionPinned == true ? '取消版块置顶' : '设为版块置顶',
            icon: _post?.waterSectionPinned == true
                ? AppIcons.pin
                : AppIcons.pinFill,
          ),
        );

        if (_post?.waterSectionFeatured == true) {
          if (_post?.homeFeaturedPending == false &&
              _post?.isFeatured != true) {
            entries.add(
              const AppPopupAction(
                value: 'section_retry_home_feature',
                label: '重试首页推荐',
                icon: AppIcons.horn,
              ),
            );
          }
          entries.add(
            const AppPopupAction(
              value: 'section_unfeature',
              label: '取消版块精华',
              icon: AppIcons.star,
            ),
          );
        } else {
          entries.add(
            const AppPopupAction(
              value: 'section_feature',
              label: '设为版块精华',
              icon: AppIcons.spark,
            ),
          );
        }
      }

      if (perm.canDeletePost) {
        entries.add(
          const AppPopupAction(
            value: 'moderate_delete',
            label: '版主删除',
            icon: AppIcons.gear,
            danger: true,
          ),
        );
      }

      if (perm.canMuteUser && _post?.authorId != null) {
        final currentUserId = context.read<AuthProvider>().user?.id;
        if (currentUserId != _post!.authorId) {
          entries.add(
            const AppPopupAction(
              value: 'mute_author',
              label: '禁言作者',
              icon: AppIcons.mute,
            ),
          );
        }
      }

      entries.add(const AppCardDivider());
    }

    if (isAdmin && _post?.boardId == 1) {
      entries.add(
        AppPopupAction(
          value: _post!.isActivePinned ? 'unpin' : 'pin',
          label: _post!.isActivePinned ? '取消首页置顶' : '置顶到首页',
          icon: _post!.isActivePinned
              ? AppIcons.toTop
              : AppIcons.homeFill,
        ),
      );
    }

    if (_post?.boardId == 1) {
      if (_post?.isFeatured == true) {
        if (_post?.isArticle == true) {
          // 图文文章暂不开放共同创作。
        } else if (isOwn) {
          entries.add(
            const AppPopupAction(
              value: 'creation_management',
              label: '创作管理',
              icon: AppIcons.gear,
            ),
          );
        } else {
          entries.add(
            const AppPopupAction(
              value: 'apply_collaboration',
              label: '申请共同创作',
              icon: AppIcons.userAdd,
            ),
          );
          entries.add(
            const AppPopupAction(
              value: 'submit_revision',
              label: '提交修改版本',
              icon: AppIcons.edit,
            ),
          );
        }
      } else if (_hasPendingFeaturedApp) {
        entries.add(
          const AppPopupAction(
            value: 'pending_featured',
            label: '精华申请待审核',
            icon: AppIcons.hourglass,
            enabled: false,
          ),
        );
      } else {
        entries.add(
          const AppPopupAction(
            value: 'apply_featured',
            label: '申请精华',
            icon: AppIcons.star,
          ),
        );
      }
    }

    entries.add(const AppCardDivider());

    if (_post != null &&
        (_post!.content.trim().isNotEmpty || _post!.title.trim().isNotEmpty)) {
      entries.add(
        const AppPopupAction(
          value: 'copy_content',
          label: '复制正文',
          icon: AppIcons.copy,
        ),
      );
    }

    if (isOwn) {
      if (_post?.isArticle != true ||
          (_post?.viewerPermissions?.canEdit != false &&
              (_post?.articleBlocks == null || _post!.hasSupportedArticleBlocks))) {
        entries.add(
          const AppPopupAction(
            value: 'edit',
            label: '编辑帖子',
            icon: AppIcons.edit,
          ),
        );
      }

      if (_canMarkSellPostSold()) {
        entries.add(
          const AppPopupAction(
            value: 'mark_sold',
            label: '标记已售出',
            icon: AppIcons.ok,
          ),
        );
      }

      entries.add(
        const AppPopupAction(
          value: 'delete',
          label: '删除帖子',
          icon: AppIcons.trash,
          danger: true,
        ),
      );
    } else {
      if (isAdmin) {
        entries.add(
          const AppPopupAction(
            value: 'delete',
            label: '删除帖子',
            icon: AppIcons.trash,
            danger: true,
          ),
        );

        if (_post?.isFeatured == true) {
          entries.add(
            const AppPopupAction(
              value: 'unfeature',
              label: '取消首页精华',
              icon: AppIcons.star,
            ),
          );
        }
      }

      entries.add(
        const AppPopupAction(
          value: 'report',
          label: '举报帖子',
          icon: AppIcons.flag,
        ),
      );
    }

    while (entries.isNotEmpty && entries.last is Divider) {
      entries.removeLast();
    }

    return entries;
  }
}
