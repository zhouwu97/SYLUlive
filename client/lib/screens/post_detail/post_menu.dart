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
      backgroundColor: transparentBackground ||
              context.watch<ThemeProvider?>()?.hasSeeThroughBackground == true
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
          fontSize: 15,
          fontWeight: FontWeight.w700,
          color: isDark ? Colors.white : Colors.black87,
        ),
      ),
      actions: [
        if (_post != null)
          _buildPostMoreMenu(
            isDark: isDark,
            canEdit: canEdit,
            canDelete: canDelete,
            isOwn: isOwn,
            isAdmin: isAdmin,
          ),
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

  /// 水帖分类与操作栏沿用当前页面背景。
  PreferredSizeWidget _buildWaterAppBar(
    bool isDark, {
    required bool canEdit,
    required bool canDelete,
    required bool isOwn,
    required bool isAdmin,
    bool transparentBackground = false,
  }) {
    return AppBar(
      backgroundColor: transparentBackground ||
              context.watch<ThemeProvider?>()?.hasSeeThroughBackground == true
          ? Colors.transparent
          : AppThemeTokens.of(context).background,
      surfaceTintColor: Colors.transparent,
      scrolledUnderElevation: 0,
      elevation: 0,
      automaticallyImplyLeading: !_screen.hideBackButton,
      leadingWidth: _screen.hideBackButton ? null : 56,
      leading:
          _screen.hideBackButton ? null : BackButton(onPressed: _screen.onBack),
      titleSpacing: _screen.hideBackButton ? 16 : 0,
      title: _buildWaterAppBarCategoryChip(isDark),
      centerTitle: false,
      actions: [
        if (_post != null)
          _buildPostMoreMenu(
            isDark: isDark,
            canEdit: canEdit,
            canDelete: canDelete,
            isOwn: isOwn,
            isAdmin: isAdmin,
          ),
      ],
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
      icon: const Icon(Icons.more_horiz_rounded),
      accentColor: isDark ? const Color(0xFF7ED6C5) : const Color(0xFF147C72),
      dangerColor: const Color(0xFFE54848),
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
                ? Icons.push_pin_outlined
                : Icons.push_pin_rounded,
          ),
        );

        if (_post?.waterSectionFeatured == true) {
          if (_post?.homeFeaturedPending == false &&
              _post?.isFeatured != true) {
            entries.add(
              const AppPopupAction(
                value: 'section_retry_home_feature',
                label: '重试首页推荐',
                icon: Icons.campaign_outlined,
              ),
            );
          }
          entries.add(
            const AppPopupAction(
              value: 'section_unfeature',
              label: '取消版块精华',
              icon: Icons.star_border_rounded,
            ),
          );
        } else {
          entries.add(
            const AppPopupAction(
              value: 'section_feature',
              label: '设为版块精华',
              icon: Icons.auto_awesome_rounded,
            ),
          );
        }
      }

      if (perm.canDeletePost) {
        entries.add(
          const AppPopupAction(
            value: 'moderate_delete',
            label: '版主删除',
            icon: Icons.admin_panel_settings_outlined,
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
              icon: Icons.volume_off_outlined,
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
              ? Icons.vertical_align_top_outlined
              : Icons.home_filled,
        ),
      );
    }

    if (_post?.boardId == 1) {
      if (_post?.isFeatured == true) {
        if (isOwn) {
          entries.add(
            const AppPopupAction(
              value: 'creation_management',
              label: '创作管理',
              icon: Icons.manage_accounts_outlined,
            ),
          );
        } else {
          entries.add(
            const AppPopupAction(
              value: 'apply_collaboration',
              label: '申请共同创作',
              icon: Icons.group_add_outlined,
            ),
          );
          entries.add(
            const AppPopupAction(
              value: 'submit_revision',
              label: '提交修改版本',
              icon: Icons.edit_note_rounded,
            ),
          );
        }
      } else if (_hasPendingFeaturedApp) {
        entries.add(
          const AppPopupAction(
            value: 'pending_featured',
            label: '精华申请待审核',
            icon: Icons.hourglass_top_rounded,
            enabled: false,
          ),
        );
      } else {
        entries.add(
          const AppPopupAction(
            value: 'apply_featured',
            label: '申请精华',
            icon: Icons.star_outline_rounded,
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
          icon: Icons.copy_outlined,
        ),
      );
    }

    if (isOwn) {
      entries.add(
        const AppPopupAction(
          value: 'edit',
          label: '编辑帖子',
          icon: Icons.edit_outlined,
        ),
      );

      if (_canMarkSellPostSold()) {
        entries.add(
          const AppPopupAction(
            value: 'mark_sold',
            label: '标记已售出',
            icon: Icons.check_circle_outline_rounded,
          ),
        );
      }

      entries.add(
        const AppPopupAction(
          value: 'delete',
          label: '删除帖子',
          icon: Icons.delete_outline_rounded,
          danger: true,
        ),
      );
    } else {
      if (isAdmin) {
        entries.add(
          const AppPopupAction(
            value: 'delete',
            label: '删除帖子',
            icon: Icons.delete_outline_rounded,
            danger: true,
          ),
        );

        if (_post?.isFeatured == true) {
          entries.add(
            const AppPopupAction(
              value: 'unfeature',
              label: '取消首页精华',
              icon: Icons.star_border_rounded,
            ),
          );
        }
      }

      entries.add(
        const AppPopupAction(
          value: 'report',
          label: '举报帖子',
          icon: Icons.flag_outlined,
        ),
      );
    }

    while (entries.isNotEmpty && entries.last is Divider) {
      entries.removeLast();
    }

    return entries;
  }

  Widget _buildWaterAppBarCategoryChip(bool isDark) {
    final sectionSlug = _post?.postType ?? '';
    final sectionProvider = context.watch<WaterSectionProvider?>();
    final section =
        sectionSlug.isNotEmpty ? sectionProvider?.getBySlug(sectionSlug) : null;
    final label = section?.title ?? waterCategoryOf(sectionSlug)?.label ?? '水帖';
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: _openWaterCategoryFromDetail,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            label,
            style: TextStyle(
              fontSize: 15,
              fontWeight: FontWeight.w600,
              color:
                  isDark ? Colors.white.withValues(alpha: 0.8) : Colors.black87,
            ),
          ),
          const SizedBox(width: 2),
          Icon(
            Icons.chevron_right,
            size: 16,
            color:
                isDark ? Colors.white.withValues(alpha: 0.5) : Colors.black54,
          ),
        ],
      ),
    );
  }
}
