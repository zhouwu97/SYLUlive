import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../controllers/post_reply_composer_controller.dart';
import '../../providers/theme_provider.dart';
import '../../theme/app_motion.dart';
import '../../theme/app_theme_tokens.dart';
import '../feed/post_detail_scaffold.dart';
import '../global_background_wrapper.dart';

/// 点开一条回复后的整页：上面是这条回复，下面是它的全部子回复。帖子和投票共用。
class PostReplyThreadFrame extends StatefulWidget {
  const PostReplyThreadFrame({
    super.key,
    required this.controller,
    required this.parentReply,
    required this.replyCount,
    required this.childrenSliver,
    required this.composer,
    this.sentReplyId,
  });

  final PostReplyComposerController controller;
  final Widget parentReply;
  final int replyCount;
  final Widget childrenSliver;
  final Widget composer;

  /// 刚发出去的回复，排在最后；变化时滚到底让人看到它。
  final int? sentReplyId;

  @override
  State<PostReplyThreadFrame> createState() => _PostReplyThreadFrameState();
}

class _PostReplyThreadFrameState extends State<PostReplyThreadFrame> {
  final _scroll = ScrollController();

  @override
  void didUpdateWidget(PostReplyThreadFrame oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.sentReplyId == null ||
        widget.sentReplyId == oldWidget.sentReplyId) {
      return;
    }
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!_scroll.hasClients) return;
      await _scroll.animateTo(_scroll.position.maxScrollExtent,
          duration: AppMotion.page, curve: AppMotion.incoming);
      // 列表按需构建，滚到时才知道真正的底部。
      if (_scroll.hasClients) {
        _scroll.jumpTo(_scroll.position.maxScrollExtent);
      }
    });
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final page = PostDetailScaffold(
      title: '回复',
      surfaceKey: const ValueKey('reply-thread-surface'),
      composerController: widget.controller,
      composer: widget.composer,
      body: CustomScrollView(
        controller: _scroll,
        keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
        slivers: [
          SliverToBoxAdapter(
            child: DecoratedBox(
              decoration: BoxDecoration(
                border: Border(
                  bottom: BorderSide(
                      color: AppThemeTokens.of(context).divider, width: .5),
                ),
              ),
              child: Padding(
                padding: const EdgeInsets.only(bottom: 4),
                child: widget.parentReply,
              ),
            ),
          ),
          if (widget.replyCount > 0)
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 2),
                child: Text(
                  '${widget.replyCount} 条回复',
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                    color: AppThemeTokens.of(context).textSecondary,
                  ),
                ),
              ),
            ),
          widget.childrenSliver,
          const SliverToBoxAdapter(child: SizedBox(height: 16)),
        ],
      ),
    );
    return context.watch<ThemeProvider?>() == null
        ? page
        : GlobalBackgroundWrapper(child: page);
  }
}
