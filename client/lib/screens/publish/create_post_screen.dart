import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../features/article_editor/article_editor_screen.dart';
import '../../features/community/post_repository.dart';
import '../../models/post.dart';
import '../../providers/auth_provider.dart';
import '../../services/publish_session_scope.dart';
import '../../utils/app_feedback.dart';
import '../../widgets/state_placeholder.dart';
import 'market_publish_form.dart';
import 'water_post_composer.dart';
import 'package:shenliyuan/theme/app_icons.dart';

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
        return _PublishedArticleEditor(
            key: ValueKey(editingPost!.id), post: editingPost!);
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

class _PublishedArticleEditor extends StatefulWidget {
  const _PublishedArticleEditor({super.key, required this.post});

  final Post post;

  @override
  State<_PublishedArticleEditor> createState() =>
      _PublishedArticleEditorState();
}

enum _ArticleError {
  unavailable('文章不存在或已删除'),
  denied('当前账号不能编辑这篇文章'),
  unsupported('暂不支持编辑'),
  read('读取文章失败'),
  session('登录状态已变化，请重新打开文章');

  const _ArticleError(this.title);
  final String title;
}

class _PublishedArticleEditorState extends State<_PublishedArticleEditor> {
  late final PublishSessionScope _session;
  Post? _article;
  _ArticleError? _error;

  bool _owns(AuthProvider auth) => _session.owns(
        userId: auth.user?.id,
        sessionEpoch: auth.accountSessionEpoch,
      );

  @override
  void initState() {
    super.initState();
    final auth = context.read<AuthProvider>();
    _session = PublishSessionScope(
      accountId: auth.user?.id ?? 0,
      accountSessionEpoch: auth.accountSessionEpoch,
    );
    // 列表只含摘要，不能用它初始化正文或确定保存时的版本。
    if (widget.post.viewerPermissions?.canEdit == false ||
        widget.post.articleBlocks != null &&
            widget.post.viewerPermissions != null) {
      _accept(widget.post);
    } else {
      _load();
    }
  }

  void _accept(Post post) {
    if (post.id != widget.post.id || post.status == 'deleted') {
      _error = _ArticleError.unavailable;
    } else if (post.viewerPermissions?.canEdit != true) {
      _error = _ArticleError.denied;
    } else if (!post.hasSupportedArticleBlocks) {
      _error = _ArticleError.unsupported;
    } else {
      _article = post;
    }
  }

  Future<void> _load() async {
    final auth = context.read<AuthProvider>();
    if (!_owns(auth)) return;
    if (_error != null) setState(() => _error = null);
    try {
      final response = await PostRepository(auth.dio).reconcile(widget.post.id);
      if (!mounted || !_owns(context.read<AuthProvider>())) return;
      final post = Post.fromJson(response.data as Map<String, dynamic>);
      setState(() => _accept(post));
    } catch (e) {
      if (!mounted || !_owns(context.read<AuthProvider>())) return;
      setState(() {
        _error = switch (e) {
          DioException(response: Response(statusCode: 404)) =>
            _ArticleError.unavailable,
          DioException(response: Response(statusCode: 403)) =>
            _ArticleError.denied,
          _ => _ArticleError.read,
        };
      });
    }
    if (_article != null && _error != null) {
      AppFeedback.error('${_error!.title}，已保留本次修改', context: context);
    }
  }

  @override
  Widget build(BuildContext context) {
    final current = context.select<AuthProvider, bool>(_owns);
    if (current && _article != null) {
      return ArticleEditorScreen(
        key: ObjectKey(_article),
        editingPost: _article,
        onReload: _load,
      );
    }
    final error = current ? _error : _ArticleError.session;
    return Scaffold(
      appBar: AppBar(title: const Text('编辑文章')),
      body: Center(
        child: SingleChildScrollView(
          child: StatePlaceholder(
            title: error?.title ?? '正在读取文章…',
            loading: error == null,
            icon: AppIcons.info,
            subtitle: error == _ArticleError.unsupported
                ? '文章格式不受支持或正文不完整，请返回阅读原文。'
                : null,
            actionLabel: error == _ArticleError.read ? '重试' : null,
            onAction: error == _ArticleError.read ? _load : null,
          ),
        ),
      ),
    );
  }
}
