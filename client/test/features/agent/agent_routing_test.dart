import 'package:agent_core/agent_core.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shenliyuan/features/agent/agent_context.dart';
import 'package:shenliyuan/features/agent/agent_turn.dart';

void main() {
  ReadTool tool(String name, String label) => ReadTool({
        'function': {'name': name, 'description': label}
      }, label, (_) => throw StateError('排序不应调用工具'));

  final tools = [
    tool('grades', '查看学期成绩'),
    tool('schedule', '查看课表'),
    tool('free', '查询空闲时间'),
    tool('calendar', '查看校历'),
    tool('papers', '搜索试卷库'),
    tool('dryer', '查吹风机'),
    tool('water', '查热水位置'),
    tool('erke', '查看第二课堂记录'),
  ];

  List<AgentTool> rank(String question, List<AgentTool> enabled) =>
      AgentContext(
        turn: AgentTurn(question),
        previous: const [],
        window: 8192,
        personalAllowed: false,
        availableMemories: const {},
        prompt: '',
      ).orderTools(enabled);

  test('口语优先展示对应的校园工具，不会丢掉其他可用工具', () {
    for (final entry in {
      '帮我找高频的期末真题': 'papers',
      '今年寒假什么时候开始': 'calendar',
      '周三有什么课': 'schedule',
      '我下周什么时候有空': 'free',
      '哪儿能吹干头发': 'dryer',
      '打水去哪个楼层': 'water',
      '看看我二课的分数': 'erke',
    }.entries) {
      final ordered = rank(entry.key, tools);
      expect(ordered.first.name, entry.value, reason: entry.key);
      expect(ordered, unorderedEquals(tools));
    }
  });

  test('复合问题保留多个来源，未开放的工具不补入，无匹配时顺序不变', () {
    final names = rank('查查放假前有无往年卷', tools).map((t) => t.name);
    expect(names.take(2), unorderedEquals(['calendar', 'papers']));
    final restricted = tools.where((t) => t.name != 'papers').toList();
    expect(rank('找份真题', restricted), orderedEquals(restricted));
    expect(rank('你好', tools), orderedEquals(tools));
  });
}
