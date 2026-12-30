import '../../services/request_id.dart';
import 'figure/blocks.dart';
import 'figure/language.dart';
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
              topic: demo.title, material: material, intent: StudyIntent.other);
        }
      }
      if (!block.figure ||
          !block.body.contains('<quiz') && !block.body.contains('<plan')) {
        continue;
      }
      try {
        final nodes = FigureParser().parse(block.body).evaluate().allNodes;
        if (nodes.any((node) => node.type == 'quiz' || node.type == 'plan')) {
          return StudyPath.start(
              topic: null, material: material, intent: StudyIntent.other);
        }
      } on FigureLangException {
        // 损坏的图解不建立学习记录。
      }
    }
    return null;
  }

  String get label => [
        if (topic != null) topic!,
        if (material) '所选材料' else 'AI 学习',
      ].join(' · ');

  String guide(
      {required bool visual,
      required bool attached,
      bool canLookupPdf = false}) {
    final practice = visual
        ? '在独立的 figure 围栏里用 quiz 组件让用户点选，题目和解析一一对应，正文不要提前给答案。'
        : '出题后等用户作答，再逐题反馈。只用文字，不输出交互模板。';
    final action = switch (intent) {
      StudyIntent.trace => visual
          ? '若本轮需要推演，使用用户给出的输入和规则，按推演协议逐步演示。缺少必要的规则或材料先询问。'
          : '按步骤列出初值、状态变化与原因，用文字提问，等待回答后再揭晓。',
      StudyIntent.learn => '按这次的提问讲解。只在用户要求练习时出题。必要时用例子说明。',
      StudyIntent.practice => '直接出本主题的练习，遵守指定题数和难度，不另开课程。$practice',
      StudyIntent.concept => '解释概念，举一个例子和一个容易混淆的反例。不要自动组课或出题。',
      StudyIntent.advice => '按目标和时间给可执行的学习建议，条件不足先问关键问题。不要自动出题或创建日历。',
      StudyIntent.hint => '只给原题下一步所需的一条线索，没有题干时只给本主题的入门提示。不要透露选项、答案或完整解法，不另出题。',
      StudyIntent.explain => '围绕用户指定的原题或步骤解释依据和易错点。题意或题号不清先询问，不要另出题。',
      StudyIntent.next =>
        '只讲用户选中的任务或继续下一节。本次提供了错题就先复盘对应要点。遵循用户的学习目标、练习约定和输出范围，点选任务或带成绩继续本身不要求新增测验。',
      _ =>
        '结合上下文理解本轮原话。未指明对象的追问承接最近问答，旧题不覆盖后来的提问。当前题标记表示用户最近又点选了该题。换话题则独立回答，不沿用先前题目、成绩、来源或教学形式。',
    };
    return [
      action,
      if (attached)
        '仅以本轮选中的正文、列或照片作为所选材料。先读相关部分，写明依据。读不到就说明，不猜内容。'
      else if (canLookupPdf)
        '需核对这份 PDF 时先用 read_file 回查原页，仍缺依据再请用户补充。'
      else if (material)
        '如需核对先前附件的原文且当前看不到，请用户补发。用户本轮粘贴的新材料可直接分析。'
      else
        '通用知识举例和练习须标自编，不宣称来自题库。',
      '信息不足或指代不清先问。严禁把示例、校园数据或其他课程当作用户原题。只在用户明确要求查校园信息时调用对应工具。',
    ].join('\n');
  }
}
