import '../../services/request_id.dart';
import 'figure/blocks.dart';
import 'trace_lesson.dart';
import 'lesson.dart';

/// 同题可重学，同名文件也可换内容。明确开课时重新关联，追问沿用原轮次。
class StudyPath {
  const StudyPath(this.id, this.topic, this.material, this.intent);
  final String id;
  final String? topic;
  final bool material;
  final StudyIntent intent;

  factory StudyPath.start(
          {required String? topic,
          required bool material,
          required StudyIntent intent}) =>
      StudyPath(RequestId.newId(), topic, material, intent);

  StudyPath follow(StudyIntent action) =>
      StudyPath(id, topic, material, action);

  Map<String, dynamic> toJson() => {
        'id': id,
        if (topic != null) 'topic': topic,
        'material': material,
        'intent': intent.name,
      };

  factory StudyPath.fromJson(Map data) => StudyPath(data['id'], data['topic'],
      data['material'], StudyIntent.values.byName(data['intent']));

  // 旧记录或自由问答也能收到测验。按这条回复单独续学，不推断相邻对话属于同一课。
  static StudyPath? forExercise(String answer, {required bool material}) {
    for (final block in answerFences(answer)) {
      if (!block.closed) continue;
      if (block.trace) {
        final demo = TraceLesson.parse(block.body);
        if (demo != null) {
          return StudyPath.start(
              topic: demo.title, material: material, intent: StudyIntent.trace);
        }
      }
      if (block.figure &&
          (block.body.contains('<quiz') || block.body.contains('<plan'))) {
        return StudyPath.start(
            topic: null, material: material, intent: StudyIntent.learn);
      }
    }
    return null;
  }

  String get label => [
        if (topic != null) topic!,
        if (material) '所选材料' else 'AI 学习',
      ].join(' · ');

  String guide({required bool visual, required bool attached}) {
    final practice = visual
        ? '在独立的 figure 围栏里用 quiz 组件让用户点选，题目和解析一一对应，正文不要提前给答案。'
        : '出题后等用户作答，再逐题反馈。只用文字，不输出交互模板。';
    final action = switch (intent) {
      StudyIntent.trace => visual
          ? '用户选择交互推演。选用贴合输入的表示，按推演协议给出可逐步操作的完整示例。缺少必要的规则或材料先询问。'
          : '按步骤列出初值、状态变化与原因，用文字提问，等待回答后再揭晓。',
      StudyIntent.learn => '先用小例子讲清一个核心概念，再分步骤演示。'
          '${visual ? "需要分课时先给精简的 plan。选择适合内容的图、对照表或实例。" : ""}'
          '最后给对应练习和小结，默认一课 8 题，数量以用户为准。$practice',
      StudyIntent.practice => '直接出本主题的练习，遵守指定题数和难度，不另开课程。$practice',
      StudyIntent.concept => '解释概念，举一个例子和一个容易混淆的反例。不要自动组课或出题。',
      StudyIntent.advice => '按目标和时间给可执行的学习建议，条件不足先问关键问题。不要自动出题或创建日历。',
      StudyIntent.hint => '只给原题下一步所需的一条线索，没有题干时只给本主题的入门提示。不要透露选项、答案或完整解法，不另出题。',
      StudyIntent.explain => '围绕用户指定的原题或步骤解释依据和易错点。题意或题号不清先询问，不要另出题。',
      StudyIntent.next => '承接本主题用户选中的任务或下一节，依据本次明示的错题先复盘，再给新例子和同类练习。$practice',
      _ => '结合上下文理解本轮原话。相关追问承接上文，换话题则独立回答，不沿用先前题目、成绩、来源或教学形式。',
    };
    return [
      action,
      if (attached)
        '仅以本轮选中的正文、列或照片作为所选材料。先读相关部分，写明依据。读不到就说明，不猜内容。'
      else if (material)
        '本轮未带原始材料。只能承接对话中已有的教学内容，核对原文须让用户重新选择材料。'
      else
        '通用知识举例和练习须标自编，不宣称来自题库。',
      '信息不足或指代不清先问。严禁把示例、校园数据或其他课程当作用户原题。只在用户明确要求查校园信息时调用对应工具。',
    ].join('\n');
  }
}

const studyNeedsFile = '本轮还没有原始材料。请用「＋」选文件或照片，或把原题贴到输入框。';
