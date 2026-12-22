import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shenliyuan/features/agent/agent_library.dart';
import 'package:shenliyuan/features/agent/agent_memory.dart';
import 'package:shenliyuan/features/agent/agent_skills.dart';
import 'package:shenliyuan/features/agent/agent_store.dart';
import 'package:shenliyuan/features/agent/agent_turn.dart';
import 'package:shenliyuan/features/campus_data/storage/account_scoped_snapshot_store.dart';
import 'package:shenliyuan/platform/contracts/preferences_store.dart';

import '../../helpers/personal_snapshot_test_fakes.dart';

void main() {
  final secrets = MemoryPersonalSnapshotSecureStore();
  final files = MemoryPersonalSnapshotFileBackend();
  AgentStore open([int user = 9]) => AgentStore(user,
      vault: AesGcmAccountScopedSnapshotStore(
          appUserId: '$user',
          identityNamespace: 'agent/$user',
          secureStore: secrets,
          fileBackend: files));
  setUp(() {
    secrets.values.clear();
    files
      ..values.clear()
      ..failWrites = false;
  });

  const tail =
      '\n```memory\n{"used":[2],"new":[{"text":"目标 3.6","quote":"想到 3.6"}]}\n```';
  test('末尾的记忆内容不出现在正文，生成途中也不闪现', () {
    final (answer, note) = splitMemory('先保住专业课。$tail');
    expect(answer, '先保住专业课。');
    expect(note.used, [2]);
    expect(note.drafts.single['text'], '目标 3.6');
    for (var i = 0; i <= tail.length; i++) {
      expect(
          splitMemory('先保住专业课。${tail.substring(0, i)}', streaming: true)
              .$1
              .trim(),
          '先保住专业课。');
    }
    expect(splitMemory('答\n```memory\n{坏的').$1, '答');
    expect(splitMemory('```dart\na\n```').$1, '```dart\na\n```');
  });

  test('只记用户原话里有依据的内容，可替换和撤销', () async {
    final store = open();
    await store.ready;
    const question = '我准备保研，绩点想到 3.5。我的密码是 abc123';
    Future<List<Remembered>> run(String text, String quote, [int? replace]) =>
        remember(
            store,
            [
              {'text': text, 'quote': quote, 'replace': replace}
            ],
            question,
            List.of(store.memories));
    expect(await run('住在三号楼', '我住三号楼'), isEmpty);
    expect(await run('密码 abc123', '我的密码是 abc123'), isEmpty);
    final first = await run('准备保研，目标绩点 3.5', '我准备保研,绩点想到3.5');
    expect(first.single.replaced, isNull);
    expect(await run('准备保研，目标绩点 3.5', '我准备保研'), isEmpty);
    final second = await run('准备保研', '我准备保研', 1);
    expect(store.memories.map((m) => m.text), ['准备保研']);
    await store.undo(second.single);
    expect(store.memories.map((m) => m.text), ['准备保研，目标绩点 3.5']);

    files.failWrites = true;
    expect(await run('准备保研', '我准备保研'), isEmpty);
    expect(store.memories, hasLength(1));
    files.failWrites = false;

    final again = open();
    await again.ready;
    expect(again.memories.single.text, '准备保研，目标绩点 3.5');
    final other = open(10);
    await other.ready;
    expect(other.memories, isEmpty);
    expect(files.values.values.map(utf8.decode).join(), isNot(contains('保研')));
  });

  test('历史最多 30 段，退出登录只清历史', () async {
    final store = open();
    await store.putMemory(AgentMemory('晚上不排事'));
    for (var i = 0; i < 32; i++) {
      await store.saveChat({'id': '$i', 'turns': []});
    }
    await store.saveChat({'id': '5', 'turns': []});
    expect(store.chats, hasLength(30));
    expect(store.chats.first['id'], '5');
    await open().clearChats();
    final again = open();
    await again.ready;
    expect(again.chats, isEmpty);
    expect(again.memories, hasLength(1));
    await again.clearAll();
    expect(files.values, isEmpty);
  });

  test('对话存取后能继续追问', () {
    final turn = AgentTurn('明天有空吗')
      ..steps.addAll([
        AgentStep('载入技能', name: loadSkillName)..finish(true),
        AgentStep('计算空闲时间', name: 'find_free_slots', query: '至少 60 分钟')
          ..finish(true)
      ])
      ..record('find_free_slots', {
        'slots': [
          {'from': '2026-12-23T08:00:00', 'to': '2026-12-23T13:00:00'}
        ],
        'exams': {'status': '未同步'}
      })
      ..answer = '有两段'
      ..finish();
    final results = [
      {'role': 'system', 'content': '已加入日历'}
    ];
    final data = jsonDecode(jsonEncode(turn.toJson(results)));
    final back = AgentTurn.fromJson(data);
    expect(back.history(), turn.history());
    expect(back.cards.keys, ['find_free_slots']);
    expect(back.notices, ['考试安排']);
    expect(data['results'], results);
    expect(jsonEncode(back.toJson(results)), jsonEncode(turn.toJson(results)));
  });

  for (final dark in [false, true]) {
    testWidgets('记忆页与历史页 ${dark ? '深色大字' : '浅色'}', (tester) async {
      tester.view
        ..physicalSize = const Size(375, 812)
        ..devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      AppPreferencesStore.setMockInitialValues({});
      final prefs = await AppPreferencesStore.getInstance();
      final store = open();
      await tester.runAsync(() async {
        await store.putMemory(AgentMemory('准备保研，目标绩点 3.5'));
        await store.saveChat({
          'id': '1',
          'at': DateTime.now().toIso8601String(),
          'title': '帮我排一下期末复习',
          'preview': '都排在晚上 8 点前',
          'turns': []
        });
      });
      Object? chosen;
      await tester.pumpWidget(MaterialApp(
          theme: dark ? ThemeData.dark() : ThemeData.light(),
          builder: (_, child) => MediaQuery(
              data: MediaQueryData(
                  size: const Size(375, 812),
                  textScaler: TextScaler.linear(dark ? 1.6 : 1)),
              child: child!),
          home: Builder(
              builder: (context) => Scaffold(
                  body: TextButton(
                      onPressed: () async => chosen =
                          await showAgentLibrary(context, store, prefs),
                      child: const Text('打开'))))));
      await tester.tap(find.text('打开'));
      await tester.pumpAndSettle();
      expect(find.text('1 条，未开启'), findsOneWidget);
      await tester.tap(find.text('助手的记忆'));
      await tester.pumpAndSettle();
      await tester.tap(find.byType(Switch));
      await tester.pumpAndSettle();
      expect(prefs.getBool(AgentStore.memoryKey(9)), isTrue);
      await tester.tap(find.byTooltip('返回'));
      await tester.pumpAndSettle();
      expect(find.text('1 条，已开启'), findsOneWidget);
      await tester.tap(find.text('历史对话'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('帮我排一下期末复习').last);
      await tester.pumpAndSettle();
      expect((chosen as Map)['id'], '1');
    });
  }
}
