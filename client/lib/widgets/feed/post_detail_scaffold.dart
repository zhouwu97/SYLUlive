import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../controllers/post_reply_composer_controller.dart';
import '../../theme/app_theme_tokens.dart';
import '../app_card.dart';
import '../glass_capsule.dart';

/// 帖子、投票和单条回复的详情页：顶栏、正文、评论和输入栏铺在同一层底上，
/// 与首页列表一样是实色，不再分成顶栏和白板两截。
class PostDetailScaffold extends StatefulWidget {
  const PostDetailScaffold({
    super.key,
    required this.title,
    required this.body,
    this.composer,
    this.composerController,
    this.menu,
    this.onBack,
    this.hideBackButton = false,
    this.surfaceKey,
  });

  final String title;
  final Widget body;
  final Widget? composer;
  final PostReplyComposerController? composerController;
  final Widget? menu;
  final VoidCallback? onBack;
  final bool hideBackButton;
  final Key? surfaceKey;

  @override
  State<PostDetailScaffold> createState() => _PostDetailScaffoldState();
}

class _PostDetailScaffoldState extends State<PostDetailScaffold> {
  /// 内容滚到顶栏下面时才画分隔线。
  bool _scrolled = false;

  bool _onScroll(ScrollNotification notification) {
    if (notification.depth == 0 && notification.metrics.axis == Axis.vertical) {
      final scrolled = notification.metrics.extentBefore > 0;
      if (scrolled != _scrolled) setState(() => _scrolled = scrolled);
    }
    return false;
  }

  @override
  Widget build(BuildContext context) {
    final tokens = AppThemeTokens.of(context);
    final composer = widget.composer;
    return AppCardSurface(
      key: widget.surfaceKey,
      applyCardStyle: false,
      themeArt: false,
      followCardOpacity: false,
      blur: 0,
      decoration: BoxDecoration(color: tokens.card),
      child: Scaffold(
        backgroundColor: Colors.transparent,
        resizeToAvoidBottomInset: false,
        appBar: AppBar(
          backgroundColor: Colors.transparent,
          surfaceTintColor: Colors.transparent,
          scrolledUnderElevation: 0,
          elevation: 0,
          toolbarHeight: 56,
          // 两侧圆按钮的阴影比顶栏高，裁掉会露出一条直边。
          clipBehavior: Clip.none,
          systemOverlayStyle: (tokens.isDark
                  ? SystemUiOverlayStyle.light
                  : SystemUiOverlayStyle.dark)
              .copyWith(
            statusBarColor: Colors.transparent,
            systemNavigationBarColor: Colors.transparent,
          ),
          automaticallyImplyLeading: false,
          centerTitle: true,
          leadingWidth: 60,
          leading: widget.hideBackButton
              ? null
              : Padding(
                  padding: const EdgeInsets.only(left: 16),
                  child: Center(
                    child: GlassBackButton(onPressed: widget.onBack),
                  ),
                ),
          title: Text(
            widget.title,
            style: TextStyle(
              fontSize: 17,
              fontWeight: FontWeight.w700,
              color: tokens.textPrimary,
            ),
          ),
          actions: [
            if (widget.menu != null)
              Padding(
                padding: const EdgeInsets.only(right: 16),
                child: Center(
                  child: GlassCapsule(
                    child: SizedBox.square(dimension: 44, child: widget.menu),
                  ),
                ),
              ),
          ],
        ),
        body: DecoratedBox(
          position: DecorationPosition.foreground,
          decoration: BoxDecoration(
            border: _scrolled
                ? Border(top: BorderSide(color: tokens.divider, width: .5))
                : null,
          ),
          child: NotificationListener<ScrollNotification>(
            onNotification: _onScroll,
            child: widget.body,
          ),
        ),
        // 放在底栏，发送失败等提示会显示在输入栏上方，不挡住发送键。
        bottomNavigationBar: composer == null
            ? null
            : PostReplyKeyboardInset(
                controller: widget.composerController!,
                child: composer,
              ),
      ),
    );
  }
}

/// Scaffold 不随 IME resize 时，由详情页自己为输入栏预留键盘的位置。
///
/// 表情面板已经是输入栏自己的底部面板，此时不能再叠加系统 viewInsets；
/// 从表情切回键盘时，由 controller 在 IME 稳定后接管。
class PostReplyKeyboardInset extends StatelessWidget {
  const PostReplyKeyboardInset(
      {super.key, required this.controller, required this.child});

  final PostReplyComposerController controller;
  final Widget child;

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
        animation: controller,
        child: child,
        builder: (context, child) {
          final media = MediaQuery.viewInsetsOf(context).bottom;
          final inset = media > controller.keyboardInset
              ? media
              : controller.keyboardInset;
          return Padding(
            padding:
                EdgeInsets.only(bottom: controller.showEmojiPanel ? 0 : inset),
            child: child,
          );
        },
      );
}
