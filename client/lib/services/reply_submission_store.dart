import 'dart:convert';

import 'package:flutter/foundation.dart';

import '../platform/contracts/blob_store.dart';
import 'async_action_guard.dart';
import 'idempotency_key.dart';
import 'publish_session_scope.dart';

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

  Future<Map<String, dynamic>> _read(int account) async {
    final raw = await _storage.read('$account');
    if (raw == null) return {};
    final entries = jsonDecode(raw) as Map<String, dynamic>;
    final now = DateTime.now().millisecondsSinceEpoch;
    entries.removeWhere((_, entry) => (entry['expires'] as int) <= now);
    return entries;
  }

  Future<void> clear(int account) => _exclusive(() async {
        _epochs.remove(account);
        await _storage.delete('$account');
      });

  Future<T> submit<T>({
    required PublishSessionScope? session,
    required String action,
    required String? suppliedKey,
    required Future<int?> Function() upload,
    required Future<T> Function(PendingReply pending) send,
  }) {
    final account = session?.accountId ?? 0;
    final epoch = session?.accountSessionEpoch ?? 0;
    return _guard.run('$account/$epoch/$action', () async {
      final saved = await _exclusive(() async {
        // 进程重启会重置会话代次。只有本进程观察到的换号/重新登录才作废旧记录。
        final previous = _epochs[account];
        if (previous != null && previous != epoch) {
          await _storage.delete('$account');
        }
        _epochs[account] = epoch;
        return (await _read(account))[action] as Map<String, dynamic>?;
      });
      final explicit = suppliedKey?.trim();
      final key = explicit != null && explicit.isNotEmpty
          ? explicit
          : saved?['key'] as String? ?? newIdempotencyKey('reply');
      final reuse = saved?['key'] == key;
      final fileId = reuse ? saved!['file_id'] as int? : await upload();
      if (!reuse) {
        await _exclusive(() async {
          if (_epochs[account] != epoch) throw const PublishSessionChanged();
          final entries = await _read(account);
          entries[action] = {
            'key': key,
            'file_id': fileId,
            'expires': DateTime.now()
                .add(const Duration(hours: 24))
                .millisecondsSinceEpoch,
          };
          await _storage.write('$account', jsonEncode(entries));
        });
      }
      final reply = await send((key: key, fileId: fileId));
      // 已经收到创建结果，清理失败不能向用户报告发送失败。
      try {
        await _exclusive(() async {
          if (_epochs[account] != epoch) return;
          final entries = await _read(account);
          if (entries[action]?['key'] != key) return;
          entries.remove(action);
          if (entries.isEmpty) {
            await _storage.delete('$account');
          } else {
            await _storage.write('$account', jsonEncode(entries));
          }
        });
      } catch (error) {
        debugPrint('清理已发送评论的本地记录失败: ${error.runtimeType}');
      }
      return reply;
    });
  }
}
