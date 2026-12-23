import 'package:agent_core/agent_core.dart' show Data;

import '../campus_data/storage/account_scoped_snapshot_store.dart';
import '../campus_data/storage/personal_snapshot_models.dart';

class AgentMemory {
  AgentMemory(this.text, {DateTime? at}) : at = at ?? DateTime.now();
  final String text;
  final DateTime at;
}

/// 一次自动记忆，撤销时恢复被替换的旧内容。
class Remembered {
  Remembered(this.item, this.replaced);
  final AgentMemory item;
  final AgentMemory? replaced;
  bool undone = false;
}

/// 本机加密保存的记忆与历史对话，按本站账号隔离，不上传。
class AgentStore {
  AgentStore(this.user, {AccountScopedSnapshotStore? vault})
      : _vault = vault ??
            AesGcmAccountScopedSnapshotStore(
                appUserId: '$user', identityNamespace: 'agent/$user');
  final int user;
  final AccountScopedSnapshotStore _vault;
  static const maxMemories = 50, maxChats = 30;

  /// 是否使用记忆，从未选择时没有值。
  static String memoryKey(int user) => 'agent_memory_$user';

  final memories = <AgentMemory>[];
  final chats = <Data>[];

  /// 读取失败时不自动写入，避免覆盖原有内容。
  bool broken = false;
  late final ready = _load();

  Future<List> _read(PersonalDataType type) async {
    final saved = await _vault.read(
        type: type, sourceSystem: 'agent', sourceAccountId: '$user');
    return saved?.payload['items'] as List? ?? const [];
  }

  Future<void> _write(PersonalDataType type, List items) => _vault.write(
      type: type,
      schemaVersion: 1,
      sourceSystem: 'agent',
      sourceAccountId: '$user',
      payload: {'items': items});

  Future<void> _load() async {
    try {
      memories.addAll([
        for (final m in await _read(PersonalDataType.agentMemory))
          AgentMemory(m['text'], at: DateTime.parse(m['at']))
      ]);
      chats.addAll((await _read(PersonalDataType.agentHistory)).cast<Data>());
    } catch (_) {
      broken = true;
    }
  }

  Future<void> _saveMemories() => _write(PersonalDataType.agentMemory, [
        for (final m in memories) {'text': m.text, 'at': m.at.toIso8601String()}
      ]);

  /// 新增、替换或删除一条，新内容排在最前。
  Future<void> putMemory(AgentMemory? item, {AgentMemory? replace}) async {
    await ready;
    if (broken) throw StateError('记忆读取失败');
    final before = List.of(memories);
    memories.remove(replace);
    if (item != null) memories.insert(0, item);
    memories.sort((a, b) => b.at.compareTo(a.at));
    try {
      await _saveMemories();
    } catch (_) {
      memories
        ..clear()
        ..addAll(before);
      rethrow;
    }
  }

  Future<void> undo(Remembered change) async {
    await putMemory(change.replaced, replace: change.item);
    change.undone = true;
  }

  Future<void> saveChat(Data chat) async {
    await ready;
    if (broken) return;
    chats
      ..removeWhere((c) => c['id'] == chat['id'])
      ..insert(0, chat);
    if (chats.length > maxChats) chats.removeRange(maxChats, chats.length);
    await _write(PersonalDataType.agentHistory, chats);
  }

  Future<void> deleteChat(Data chat) {
    chats.remove(chat);
    return _write(PersonalDataType.agentHistory, chats);
  }

  Future<void> clearMemories() async {
    await _vault.deleteType(PersonalDataType.agentMemory);
    memories.clear();
    broken = false;
  }

  Future<void> clearChats() async {
    await _vault.deleteType(PersonalDataType.agentHistory);
    chats.clear();
    broken = false;
  }

  /// 注销账号时连同密钥一起删除。
  Future<void> clearAll() => _vault.clearUser();
}
