import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

class LegacyCourseJsonPanel extends StatelessWidget {
  const LegacyCourseJsonPanel(
      {super.key, required this.jsonController, required this.classController});

  final TextEditingController jsonController;
  final TextEditingController classController;

  @override
  Widget build(BuildContext context) {
    const classFilterRule =
        '7. 班级过滤 (Class Filtering)：如果我提供了我的班级号，并且图片中包含班级信息，请严格对比后只提取属于我的课程行。';

    const aiPromptTemplate =
        """你现在是一个专业的“教务数据提取引擎”。请读取我提供的教学日历/课表图片或文字说明，提取其中的课程安排，并严格按照以下 JSON 格式输出数据。

【数据提取规则】
1. 操作类型 (action)：默认为 "add"。如果我额外说明了是删除，请改为 "delete"。
2. 周次处理 (weeks) [极度重要]：请将所有上课的周次展开，提取为一个包含纯数字的数组。例如：“1-4周, 6周”应转换为 [1, 2, 3, 4, 6]；“1-9单周”应转换为 [1, 3, 5, 7, 9]。
3. 数据类型：所有的星期、节次必须转化为纯数字 (int)。例如：“周三”转换为 3，“第5-6节”转换为 startNode: 5, endNode: 6。
4. 处理缺失值：如果图片或文字中缺少关键信息（如未写明教师或教室），请先向我提问确认。如果我回复确实没有，对应的 teacher 或 location 字段再填入空字符串 ""，绝对不要生造数据。
5. 拆分原则：如果一门课跨越了不同的星期或节次，请将其拆分为多个独立的 JSON 对象放入数组中。
6. 输出格式：请务必将 JSON 放在标准的 Markdown 代码块中（```json ... ```）。在输出 JSON 之后，请用中文简短地为我总结一下提取出的结果（“何时、何地、上什么课”），方便我进行核对。
$classFilterRule

【JSON 结构模板】
```json
{
  "action": "add",
  "courses": [
    {
      "name": "大学物理",
      "weeks": [1, 3, 5, 7, 9],
      "dayOfWeek": 3,
      "startNode": 5,
      "endNode": 6,
      "teacher": "张三",
      "location": "A-101"
    }
  ]
}

```""";

    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: Theme.of(
            context,
          ).colorScheme.secondaryContainer.withValues(alpha: 0.5),
          borderRadius: BorderRadius.circular(12),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(
                  Icons.lightbulb_outline,
                  size: 16,
                  color: Theme.of(context).colorScheme.secondary,
                ),
                const SizedBox(width: 4),
                Text(
                  '使用步骤',
                  style: TextStyle(
                    fontWeight: FontWeight.bold,
                    fontSize: 14,
                    color: Theme.of(context).colorScheme.secondary,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Text(
              '1. 点击下方按钮复制提示词；',
              style: TextStyle(
                fontSize: 13,
                color: Theme.of(
                  context,
                ).colorScheme.onSurfaceVariant,
              ),
            ),
            Text(
              '2. 发送提示词与课表(图/文)给 AI，建议关闭 AI 的“快速/极速模式”；',
              style: TextStyle(
                fontSize: 13,
                color: Theme.of(
                  context,
                ).colorScheme.onSurfaceVariant,
              ),
            ),
            Text(
              '3. 粘贴 AI 的全部回复。请务必利用 AI 的中文总结核对时间地点。',
              style: TextStyle(
                fontSize: 13,
                color: Theme.of(
                  context,
                ).colorScheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 6),
            TextField(
              controller: classController,
              maxLength: 64,
              decoration: const InputDecoration(
                labelText: '当前班级（选填）',
                counterText: '',
              ),
            ),
            Text(
              'AI 识别结果可能存在遗漏或错误。导入前请逐项核对课程名称、周次、时间、地点和班级范围，并以学校官方课表为准。未经用户确认的结果不会自动写入正式课表。',
              style: TextStyle(
                fontSize: 11,
                color: Theme.of(context).colorScheme.outline,
              ),
            ),
          ],
        ),
      ),
      const SizedBox(height: 16),
      ElevatedButton.icon(
        icon: const Icon(Icons.copy, size: 18),
        label: const Text('一键复制 AI 提示词'),
        style: ElevatedButton.styleFrom(
          backgroundColor: Theme.of(
            context,
          ).colorScheme.primaryContainer,
          foregroundColor: Theme.of(
            context,
          ).colorScheme.onPrimaryContainer,
        ),
        onPressed: () {
          final classLabel = classController.text.trim();
          final prompt = classLabel.isNotEmpty
              ? aiPromptTemplate.replaceFirst(
                  classFilterRule,
                  '7. 当前班级是 ${jsonEncode(classLabel)}。请提取该班及全体通用的课程。',
                )
              : aiPromptTemplate;
          Clipboard.setData(ClipboardData(text: prompt));
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text(
                '提示词已复制。请前往你选择的外部 AI 服务提交，处理规则由对应服务商决定。',
              ),
            ),
          );
        },
      ),
      const SizedBox(height: 16),
      TextField(
        controller: jsonController,
        maxLines: 8,
        minLines: 5,
        decoration: InputDecoration(
          hintText: '在此粘贴 AI 生成的 JSON 代码...',
          border: const OutlineInputBorder(),
          filled: true,
          fillColor: Theme.of(
            context,
          ).colorScheme.surfaceContainerHighest.withValues(alpha: 0.3),
        ),
      ),
      const SizedBox(height: 8),
      Text(
        '请确保粘贴的内容包含完整的 { } 结构',
        style: TextStyle(
          fontSize: 12,
          color: Theme.of(context).colorScheme.outline,
        ),
      ),
    ]);
  }
}
