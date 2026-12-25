import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import '../features/emoji/application/emoji_recent_manager.dart';
import '../features/emoji/adapters/builtin_sticker_adapter.dart';
import '../features/emoji/adapters/favorite_item_adapter.dart';
import '../features/emoji/domain/emoji_asset_ref.dart';

import 'package:dio/dio.dart';
import 'package:flutter_cache_manager/flutter_cache_manager.dart';
import 'package:image_picker/image_picker.dart';

import '../config/api_constants.dart';
import '../controllers/post_reply_composer_controller.dart';
import '../models/reply.dart';
import '../platform/contracts/blob_store.dart';
import 'reply_submission_store.dart';
import 'post_reply_cache.dart';
import 'publish_session_scope.dart';
import '../utils/public_image_compressor.dart';

export 'reply_submission_store.dart' show ReplyReviewRequired;

typedef _ImageUpload = ({Uint8List bytes, String name});

class PostReplyService {
  PostReplyService(this._dio,
      {EmojiRecentManager? recentManager, ReplySubmissionStore? submissions})
      : _recentManager = recentManager ?? EmojiRecentManager.instance,
        _submissions = submissions ?? ReplySubmissionStore.shared;

  final EmojiRecentManager _recentManager;

  final Dio _dio;
  final ReplySubmissionStore _submissions;
  late final _unscoped = ReplySubmissionStore(MemoryBlobStore());
  final PublicImageCompressor _publicImageCompressor = PublicImageCompressor();

  Future<Reply> submit(
    int postId,
    PostReplyDraft draft, {
    String? idempotencyKey,
    PublishSessionScope? session,
    Future<bool> Function()? confirmResend,
  }) async {
    final recentAccount = _recentManager.userId;
    final local =
        draft.localImage == null ? null : await _prepare(draft.localImage!);
    final action = jsonEncode([
      postId,
      draft.text.trim(),
      draft.parentReplyId,
      draft.replyToUserId,
      draft.replyToReplyId,
      draft.mentionUserIds,
      draft.sticker?.id,
      draft.emojiAsset?.assetKey,
      draft.emojiAsset?.packId,
      draft.favoriteImage?.imageUrl,
      // 同一路径可被覆盖。只比较本次实际上传的字节，路径不进入待确认记录。
      if (local == null)
        null
      else
        {'sha256': sha256.convert(local.bytes).toString()},
    ]);
    final store = session == null ? _unscoped : _submissions;
    return store
        .submit<Reply>(
      session: session,
      postId: postId,
      confirmResend: confirmResend,
      action: action,
      suppliedKey: idempotencyKey,
      upload: () async {
        if (local != null) return _uploadPublicImage(local, session);
        if (draft.favoriteImage != null) {
          return _uploadFavoriteImage(draft.favoriteImage!.imageUrl, session);
        }
        return null;
      },
      send: (pending) =>
          _submitOnce(postId, draft, session: session, pending: pending),
    )
        .then((reply) async {
      await _recentManager.recordConfirmed([
        ...EmojiRecentManager.unicodeIn(draft.text),
        if (draft.emojiAsset != null) draft.emojiAsset!,
        if (draft.sticker != null)
          EmojiAssetRef(
              assetKey:
                  BuiltinStickerAdapter().adapt(draft.sticker!).key.serialized),
        if (draft.favoriteImage != null)
          EmojiAssetRef(
              assetKey: FavoriteItemAdapter()
                  .adapt(draft.favoriteImage!)
                  .key
                  .serialized),
      ], accountId: recentAccount);
      return reply;
    });
  }

  Future<Reply> _submitOnce(
    int postId,
    PostReplyDraft draft, {
    required PublishSessionScope? session,
    required PendingReply pending,
  }) async {
    final adapted = draft.sticker != null
        ? BuiltinStickerAdapter().adapt(draft.sticker!)
        : draft.favoriteImage != null
            ? FavoriteItemAdapter().adapt(draft.favoriteImage!)
            : null;
    final emojiAsset = draft.emojiAsset ??
        (adapted == null
            ? null
            : EmojiAssetRef(
                assetKey: adapted.key.serialized, packId: adapted.key.packId));
    final targetId = draft.replyToReplyId ?? draft.parentReplyId;
    final response = await _dio.post(
      '/posts/$postId/replies',
      data: FormData.fromMap({
        'content': draft.text.trim(),
        if (draft.sticker != null) 'sticker_id': draft.sticker!.id,
        if (emojiAsset case final asset?) ...{
          'asset_key': asset.assetKey,
          if (asset.packId != null) 'pack_id': asset.packId,
        },
        if (pending.fileId != null) 'file_ids': pending.fileId.toString(),
        if (draft.parentReplyId != null)
          'parent_reply_id': draft.parentReplyId.toString(),
        if (draft.replyToUserId != null)
          'reply_to_user_id': draft.replyToUserId.toString(),
        if (targetId != null) 'reply_to_reply_id': targetId.toString(),
        if (draft.mentionUserIds.isNotEmpty)
          'mention_user_ids': draft.mentionUserIds.join(','),
      }),
      options: Options(
          extra: session?.requestExtra,
          headers: {'Idempotency-Key': pending.key}),
    );
    PostReplyCache.forClient(_dio).invalidate();
    final data = response.data;
    if (data is! Map || data['id'] is! int || data['id'] <= 0) {
      throw const FormatException('未收到有效评论回执，请刷新核对');
    }
    return Reply.fromJson(Map<String, dynamic>.from(data));
  }

  Future<int> _uploadFavoriteImage(
      String? rawImageUrl, PublishSessionScope? session) async {
    final imageUrl = rawImageUrl?.trim();
    if (imageUrl == null || imageUrl.isEmpty) {
      throw StateError('收藏图片地址为空');
    }
    final file = await DefaultCacheManager().getSingleFile(
      ApiConstants.fullUrl(imageUrl),
      headers: _authHeaders(),
    );
    final segments = Uri.tryParse(imageUrl)?.pathSegments ?? const [];
    final fileName = segments.isEmpty || segments.last.trim().isEmpty
        ? 'favorite-image.jpg'
        : segments.last.trim();
    return _uploadPublicImage(
        await _prepare(XFile(file.path, name: fileName)), session);
  }

  Future<_ImageUpload> _prepare(XFile source) async {
    final prepared = await _publicImageCompressor.prepare(source);
    try {
      return (
        bytes: await prepared.file.readAsBytes(),
        name: prepared.file.name
      );
    } finally {
      await prepared.dispose();
    }
  }

  Future<int> _uploadPublicImage(
      _ImageUpload upload, PublishSessionScope? session) async {
    final multipart =
        MultipartFile.fromBytes(upload.bytes, filename: upload.name);
    final response = await _dio.post(
      '/upload',
      options: Options(extra: session?.requestExtra),
      data: FormData.fromMap({'file': multipart}),
    );
    final rawFileId =
        response.data is Map ? (response.data as Map)['file_id'] : null;
    final fileId = rawFileId is num
        ? rawFileId.toInt()
        : int.tryParse(rawFileId?.toString() ?? '');
    if (fileId == null || fileId <= 0) {
      throw StateError('服务器未返回有效图片 ID');
    }
    return fileId;
  }

  Map<String, String> _authHeaders() {
    final authorization = _dio.options.headers['Authorization']?.toString();
    if (authorization == null || authorization.trim().isEmpty) {
      return const <String, String>{};
    }
    return <String, String>{'Authorization': authorization};
  }
}

/// 读取楼中楼的一页回复，返回 replies 和 next_cursor。
Future<Map<dynamic, dynamic>> fetchReplyChildren(Dio dio, Reply parent,
    {String? cursor, CancelToken? cancelToken}) async {
  final response = await dio.get(
    '/posts/${parent.postId}/replies/${parent.id}/children',
    queryParameters: {
      'limit': 50,
      if (cursor != null) 'cursor': cursor,
    },
    cancelToken: cancelToken,
  );
  final data = response.data;
  if (data is! Map || data['replies'] is! List) {
    throw const FormatException('Invalid reply page');
  }
  return data;
}
