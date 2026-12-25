part of '../post_detail_screen.dart';

extension _ModerationBanner on _PostDetailScreenState {
  Widget _buildModerationBanner(bool isDark) {
    final post = _post;
    if (post == null || post.status != 'moderated_hidden') {
      return const SizedBox.shrink();
    }
    final primary = isDark ? const Color(0xFFFFC857) : const Color(0xFF9A6700);
    final permissions = post.viewerPermissions;
    final isOwner = _isCurrentUserPostOwner();
    final currentUser = context.watch<AuthProvider>().user;
    final isAdmin =
        currentUser?.isAdmin == true || (permissions?.canRestore == true);

    final hasPendingRectification =
        permissions?.hasPendingRectification == true;
    final hasEdited = post.revision > 1;

    return AppCardSurface(
      margin: const EdgeInsets.fromLTRB(16, 12, 16, 8),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: primary.withValues(alpha: isDark ? 0.14 : 0.08),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: primary.withValues(alpha: 0.35)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.visibility_off_outlined, color: primary, size: 20),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  '该帖子已被限制展示',
                  style: TextStyle(
                      color: primary,
                      fontWeight: FontWeight.w700,
                      fontSize: 15),
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: primary.withValues(alpha: 0.16),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Text(
                  '仅自己与管理员可见',
                  style: TextStyle(
                      color: primary,
                      fontSize: 11,
                      fontWeight: FontWeight.w600),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            '该内容因社区治理原因已停止公开展示，不会出现在首页、搜索及公开主页。',
            style: TextStyle(
                color: isDark ? Colors.white70 : Colors.black87,
                height: 1.45,
                fontSize: 13),
          ),
          if (post.moderationReason.isNotEmpty) ...[
            const SizedBox(height: 6),
            Text(
              '处理原因：${post.moderationReason}',
              style: TextStyle(
                  color: isDark ? Colors.white : Colors.black,
                  height: 1.4,
                  fontSize: 13,
                  fontWeight: FontWeight.w500),
            ),
          ],
          if (post.moderationRuleCode.isNotEmpty) ...[
            const SizedBox(height: 4),
            Text(
              '违规规则：${post.moderationRuleCode}',
              style: TextStyle(
                  color: isDark ? Colors.white54 : Colors.black54,
                  fontSize: 12),
            ),
          ],
          if (post.moderatedAt != null) ...[
            const SizedBox(height: 4),
            Text(
              '处理时间：${_formatModerationTime(post.moderatedAt!)}',
              style: TextStyle(
                  color: isDark ? Colors.white54 : Colors.black54,
                  fontSize: 12),
            ),
          ],
          if (hasPendingRectification) ...[
            const SizedBox(height: 10),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: Colors.blue.withValues(alpha: isDark ? 0.18 : 0.08),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: Colors.blue.withValues(alpha: 0.3)),
              ),
              child: Row(
                children: [
                  const Icon(Icons.pending_actions,
                      color: Colors.blue, size: 18),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      '整改复审审核中 (提交版本 v${permissions?.submittedRevision ?? post.revision})，请等待管理员审核。',
                      style: TextStyle(
                          color: isDark ? Colors.blue[200] : Colors.blue[900],
                          fontSize: 12,
                          height: 1.35),
                    ),
                  ),
                ],
              ),
            ),
          ] else if (hasEdited &&
              (permissions?.canSubmitRectification ?? isOwner)) ...[
            const SizedBox(height: 10),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: Colors.teal.withValues(alpha: isDark ? 0.18 : 0.08),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: Colors.teal.withValues(alpha: 0.3)),
              ),
              child: Row(
                children: [
                  const Icon(Icons.check_circle_outline,
                      color: Colors.teal, size: 18),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      '修改已保存 (版本 v${post.revision})。帖子不会自动恢复公开，如整改完成请提交复审。',
                      style: TextStyle(
                          color: isDark ? Colors.teal[200] : Colors.teal[900],
                          fontSize: 12,
                          height: 1.35),
                    ),
                  ),
                ],
              ),
            ),
          ],
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              if (permissions?.canEdit ?? isOwner)
                OutlinedButton.icon(
                  onPressed: _editPost,
                  icon: const Icon(Icons.edit_outlined, size: 18),
                  label: Text(hasEdited ? '继续编辑' : '编辑整改'),
                ),
              if ((permissions?.canSubmitRectification ?? isOwner) &&
                  !hasPendingRectification)
                FilledButton.tonalIcon(
                  style: AppThemeTokens.of(context).tonalButton,
                  onPressed: _submitRectificationReview,
                  icon: const Icon(Icons.fact_check_outlined, size: 18),
                  label: const Text('提交整改复审'),
                ),
              if (isAdmin)
                FilledButton.icon(
                  onPressed: _adminRestorePost,
                  style: FilledButton.styleFrom(
                      backgroundColor: const Color(0xFF2E7D32)),
                  icon: const Icon(Icons.restore_page_outlined, size: 18),
                  label: const Text('恢复公开展示'),
                ),
            ],
          ),
        ],
      ),
    );
  }

  String _formatModerationTime(DateTime value) {
    final local = value.toLocal();
    String two(int n) => n.toString().padLeft(2, '0');
    return '${local.year}-${two(local.month)}-${two(local.day)} ${two(local.hour)}:${two(local.minute)}';
  }
}
