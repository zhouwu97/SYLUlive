import 'dart:convert';

import 'package:agent_core/agent_core.dart';

const loadSkillName = 'load_skill';

/// 服务端下发的做法说明。目录随提示词发送，正文由模型判断需要时再加载。
class AgentSkill {
  AgentSkill(Map data)
      : id = data['id'],
        name = data['name'],
        description = data['description'],
        body = data['body'];
  final String id, name, description, body;

  /// 输入“/名称 要求”时直接使用，省去加载。
  static AgentSkill? command(String text, List<AgentSkill> skills) {
    final name = RegExp(r'^\s*/(\S+)').firstMatch(text)?[1];
    return skills.where((s) => s.name == name).firstOrNull;
  }

  String get instruction => '\n用户指定使用技能“$name”，按以下做法处理：\n$body';

  static String directory(List<AgentSkill> skills) => skills.isEmpty
      ? ''
      : '\n可用技能如下。用户的问题与某项说明相符时，先用 $loadSkillName 加载做法再查询，'
          '每轮最多加载一项；一次查询就能回答的问题不要加载。\n'
          '${skills.map((s) => jsonEncode({
                    'id': s.id,
                    'name': s.name,
                    'description': s.description
                  })).join('\n')}';

  static Data schema(List<AgentSkill> skills) =>
      toolSchema(loadSkillName, '加载一项技能的做法说明，只作指引，不查询数据。', {
        'id': {
          'type': 'string',
          'enum': [for (final s in skills) s.id]
        }
      });
}
