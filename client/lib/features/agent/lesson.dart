enum StudyIntent {
  learn,
  practice,
  concept,
  advice,
  hint,
  explain,
  next,
  follow,
  other,
  trace
}

class Lesson {
  const Lesson(
      {required this.title,
      required this.level,
      required this.minutes,
      required this.overview,
      required this.lab,
      required this.steps,
      required this.formulas,
      required this.questions});
  final String title, level, overview, lab;
  final int minutes;
  final List<String> steps, formulas;
  final List<LessonQuestion> questions;
}

class LessonQuestion {
  const LessonQuestion(
      this.question, this.answers, this.correct, this.explanation);
  final String question, explanation;
  final List<String> answers;
  final int correct;

  static LessonQuestion parse(Object? row) {
    bool valid(Object? text) =>
        text is String && text.trim().isNotEmpty && text.length <= 500;
    if (row case [String question, List answers, num correct, String why]
        when valid(question) &&
            valid(why) &&
            answers.length >= 2 &&
            answers.length <= 6 &&
            answers.every(valid) &&
            answers.toSet().length == answers.length &&
            correct >= 0 &&
            correct < answers.length &&
            correct % 1 == 0) {
      return LessonQuestion(
          question, answers.cast<String>(), correct.toInt(), why);
    }
    throw const FormatException('题目应为 [题干,2至6个不同选项,正确下标,解析]');
  }
}
