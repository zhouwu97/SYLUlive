import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';

import '../platform/contracts/blob_store.dart';
import 'async_action_guard.dart';
import 'idempotency_key.dart';
import 'publish_session_scope.dart';

final class ReplyReviewRequired implements Exception {
  const ReplyReviewRequired();
}

typedef PendingReply = ({String key, int? fileId});

/// 原生端用设备密钥加密未确认的提交。Web 没有持久化的设备密钥，仅跨页面共享。
final class ReplySubmissionStore {
  ReplySubmissionStore(this._storage);

  static final shared = ReplySubmissionStore(kIsWeb
      ? MemoryBlobStore()
      : EncryptedBlobStore(namespace: 'pending_replies_v1'));

  final AppBlobStore _storage;
  final _guard = AsyncActionGuard();
  final _epochs = <int, int>{};
  Future<void> _writing = Future.value();

  // 同账号的不同草稿保存在一份密文内，只有本地读改写互斥，不占用网络时间。
  Future<T> _exclusive<T>(Future<T> Function() work) {
    final result = _writing.then((_) => work());
    _writing = result.then<void>((_) {}, onError: (Object _) {});
    return result;
  }

  Future<Map<String, dynamic>> _read(int account,
      {bool endSession = false}) async {
    final raw = await _storage.read('$account') ??
        await _storage.read('review:$account');
    if (raw == null) return {};
    final entries = jsonDecode(raw) as Map<String, dynamic>;
    if (_markForReview(entries, endSession: endSession)) {
      await _save(account, entries);
    }
    return entries;
  }

  bool _markForReview(Map<String, dynamic> entries, {required bool endSession}) {
    final now = DateTime.now().millisecondsSinceEpoch;
    final markers = <String>{};
    entries.removeWhere((action, entry) {
      if (action.startsWith('review:')) return false;
      // 旧记录只有图片路径，无法证明当前附件和已上传的内容相同。
      final legacy =
          entry['post_id'] == null ? jsonDecode(action) as List : null;
      if (!endSession &&
          (entry['expires'] as int) > now &&
          legacy?.last == null) {
        return false;
      }
      final post = entry['post_id'] ?? legacy!.first;
      markers.add('review:$post');
      return true;
    });
    for (final marker in markers) {
      entries[marker] = {'expires': 0};
    }
    return markers.isNotEmpty;
  }

  Future<void> _save(int account, Map<String, dynamic> entries) async {
    final reviewKey = 'review:$account';
    if (entries.isEmpty) {
      await _erase(reviewKey);
      await _erase('$account');
      return;
    }
    final reviews = Map.of(entries);
    final hasPending = _markForReview(reviews, endSession: true);
    if (hasPending) await _storage.write(reviewKey, jsonEncode(reviews));
    await _storage.write('$account', jsonEncode(entries));
    if (!hasPending) await _erase(reviewKey);
  }

  // 文件系统拒绝删除时清空密文内容，避免下次登录或同文发送读到旧操作。
  Future<void> _erase(String key) => _storage
      .delete(key)
      .catchError((Object _) => _storage.write(key, '{}'));

  Future<void> clear(int account) => _exclusive(() async {
        _epochs.remove(account);
        try {
          await _read(account, endSession: true);
        } catch (_) {
          // 核对标记落盘失败时，退出仍须清除原评论。
          await _erase('$account');
          rethrow;
        }
      });

  Future<T> submit<T>({
    required PublishSessionScope? session,
    required int postId,
    required String action,
    required String? suppliedKey,
    required Future<int?> Function() upload,
    required Future<T> Function(PendingReply pending) send,
    Future<bool> Function()? confirmResend,
  }) {
    final account = session?.accountId ?? 0;
    final epoch = session?.accountSessionEpoch ?? 0;
    final marker = 'review:$postId';
    return _guard.run('$account/$epoch/$action', () async {
      final (saved, expired) = await _exclusive(() async {
        // 进程重启会重置会话代次。只有本进程观察到的换号/重新登录才作废旧记录。
        final previous = _epochs[account];
        if (previous != null && previous > epoch) {
          throw const PublishSessionChanged();
        }
        final entries = await _read(account,
            endSession: previous != null && previous != epoch);
        _epochs[account] = epoch;
        return (
          entries[action] as Map<String, dynamic>?,
          entries.containsKey(marker)
        );
      });
      final needsReview =
          saved?['review'] == true || (saved == null && expired);
      if (needsReview && await confirmResend?.call() != true) {
        throw const ReplyReviewRequired();
      }
      if (_epochs[account] != epoch) throw const PublishSessionChanged();
      final reuse = saved != null && !needsReview;
      final explicit = suppliedKey?.trim();
      final key = reuse
          ? saved['key'] as String
          : !needsReview && explicit != null && explicit.isNotEmpty
              ? explicit
              : newIdempotencyKey('reply');
      final fileId = reuse ? saved['file_id'] as int? : await upload();
      if (!reuse) {
        await _exclusive(() async {
          if (_epochs[account] != epoch) throw const PublishSessionChanged();
          final entries = await _read(account);
          if (needsReview) entries.remove(marker);
          entries[action] = {
            'post_id': postId,
            'key': key,
            'file_id': fileId,
            'expires': DateTime.now()
                .add(const Duration(hours: 24))
                .millisecondsSinceEpoch,
          };
          await _save(account, entries);
        });
      }
      final T reply;
      try {
        reply = await send((key: key, fileId: fileId));
      } on FormatException {
        // 旧实例返回的空成功响应也有写入记录，不能直接当作一次新操作。
        await _finish(account, epoch, action, key, review: true);
        rethrow;
      } on DioException catch (error) {
        final data = error.response?.data;
        final outcome = idempotencyOutcomeFor(
            data is Map ? data['code']?.toString() : null);
        if (outcome == IdempotencyOutcome.needsReview) {
          await _finish(account, epoch, action, key, review: true);
        } else if (outcome == IdempotencyOutcome.none &&
            const {400, 413, 415, 422}.contains(error.response?.statusCode)) {
          // 输入或附件被明确拒绝。修正后重新上传，权限变更和超时仍保留原请求。
          await _finish(account, epoch, action, key);
        }
        rethrow;
      }
      await _finish(account, epoch, action, key);
      return reply;
    });
  }

  Future<void> _finish(int account, int epoch, String action, String key,
      {bool review = false}) async {
    try {
      await _exclusive(() async {
        if (_epochs[account] != epoch) return;
        final entries = await _read(account);
        if (entries[action]?['key'] != key) return;
        if (review) {
          entries[action]['review'] = true;
        } else {
          entries.remove(action);
        }
        await _save(account, entries);
      });
    } catch (error) {
      debugPrint('更新待确认评论记录失败: ${error.runtimeType}');
    }
  }
}
