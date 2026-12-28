import 'package:agent_core/agent_core.dart' show Data;
import '../../platform/contracts/preferences_store.dart';

import '../campus_data/storage/account_scoped_snapshot_store.dart';
import '../campus_data/storage/personal_snapshot_models.dart';

class AgentMemory {
  AgentMemory(this.text, {DateTime? at, this.requiresAccess = false})
      : at = at ?? DateTime.now();
  final bool requiresAccess;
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
  static String lessonChecksKey(int? user) =>
      'device_agent_lesson_checks_v1_${user ?? "offline"}';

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
          AgentMemory(m['text'],
              at: DateTime.parse(m['at']),
              requiresAccess: m['personal'] == true)
      ]);
      chats.addAll((await _read(PersonalDataType.agentHistory)).cast<Data>());
    } catch (_) {
      broken = true;
    }
  }

  Future<void> _saveMemories() => _write(PersonalDataType.agentMemory, [
        for (final m in memories)
          {
            'text': m.text,
            'at': m.at.toIso8601String(),
            if (m.requiresAccess) 'personal': true
          }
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

  /// 置顶的在前，其余按最近更新排列。
  List<Data> get ordered => [
        ...chats.where((c) => c['pinned'] == true),
        ...chats.where((c) => c['pinned'] != true)
      ];

  static String nameOf(Data chat) => chat['name'] ?? chat['title'];

  Future<void> saveChat(Data chat) async {
    await ready;
    if (broken) throw StateError('历史读取失败');
    final old = chats.where((c) => c['id'] == chat['id']).firstOrNull;
    chats
      ..remove(old)
      ..insert(0, {
        ...chat,
        for (final key in const ['name', 'pinned'])
          if (old?[key] case final value?) key: value
      });
    while (chats.length > maxChats) {
      final oldest = chats.lastIndexWhere((c) => c['pinned'] != true);
      // 第一项是刚保存的对话，其余全部置顶时移除最旧的一段。
      chats.removeAt(oldest > 0 ? oldest : chats.length - 1);
    }
    await _write(PersonalDataType.agentHistory, chats);
  }

  /// 改名或置顶，[value] 为空时恢复默认。
  Future<void> markChat(Data chat, String key, Object? value) async {
    final before = chat[key];
    value == null ? chat.remove(key) : chat[key] = value;
    try {
      await _write(PersonalDataType.agentHistory, chats);
    } catch (_) {
      before == null ? chat.remove(key) : chat[key] = before;
      rethrow;
    }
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
  Future<void> clearAll() async {
    await _vault.clearUser();
    final prefs = await AppPreferencesStore.getInstance();
    await prefs.remove(lessonChecksKey(user));
  }
}
