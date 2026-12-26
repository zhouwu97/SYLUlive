import 'package:flutter/material.dart';
import '../../features/article_editor/article_editor_screen.dart';
import '../../models/post.dart';
import 'market_publish_form.dart';
import 'water_post_composer.dart';

/// Entry coordinator for post creation / editing.
///
/// Keeps the original constructor signature so existing call sites need no
/// changes.  Dispatches to [ArticleEditorScreen] when editing an article,
/// [WaterPostComposer] for boardId == 1, and [MarketPublishForm] for boardId == 2.
class CreatePostScreen extends StatelessWidget {
  final int boardId;
  final String? defaultPostType;
  final Post? editingPost;
  final List<String>? allowedPostTypes;

  const CreatePostScreen({
    super.key,
    required this.boardId,
    this.defaultPostType,
    this.editingPost,
    this.allowedPostTypes,
  });

  @override
  Widget build(BuildContext context) {
    if (boardId == 1) {
      if (editingPost?.isArticle == true) {
        if (!editingPost!.hasSupportedArticleBlocks) {
          return Scaffold(
            appBar: AppBar(title: const Text('暂不支持编辑')),
            body: const Center(
              child: Padding(
                padding: EdgeInsets.all(24),
                child: Text(
                  '该文章使用了当前客户端暂不支持的协议版本或结构已损坏。\n你可以返回继续阅读，请升级客户端后再编辑。',
                  textAlign: TextAlign.center,
                ),
              ),
            ),
          );
        }
        return ArticleEditorScreen(
          editingPost: editingPost,
          initialPostType: defaultPostType,
        );
      }
      return WaterPostComposer(
        editingPost: editingPost,
        initialPostType: defaultPostType,
      );
    }
    return MarketPublishForm(
      defaultPostType: defaultPostType,
      editingPost: editingPost,
      allowedPostTypes: allowedPostTypes,
    );
  }
}
