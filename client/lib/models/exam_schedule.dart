/// 教务来源只在读取加密快照时恢复，用户导入的 JSON 不授予来源标记。
class ExamModel {
  const ExamModel({
    required this.name,
    required this.startTime,
    required this.endTime,
    required this.location,
    this.semester = '',
    this.schoolId,
    this.needsReview = false,
  });

  final bool needsReview;
  final String? schoolId;
  bool matches(ExamModel other) =>
      name.trim() == other.name.trim() &&
      startTime == other.startTime &&
      endTime == other.endTime &&
      location.trim() == other.location.trim();
  bool clashes(ExamModel other) =>
      !identical(this, other) &&
      !matches(other) &&
      ((startTime.isBefore(other.endTime) &&
              endTime.isAfter(other.startTime)) ||
          (name == other.name &&
              semester == other.semester &&
              (schoolId == null) != (other.schoolId == null)));
  final String name;
  final DateTime startTime;
  final DateTime endTime;
  final String location;
  final String semester;

  factory ExamModel.fromJson(Map<String, dynamic> json,
          {bool fromSchool = false}) =>
      ExamModel(
        needsReview: fromSchool && json['review'] == true,
        schoolId: fromSchool ? json['school_id'] as String : null,
        name: json['name'] as String? ?? '',
        startTime: DateTime.parse(json['startTime'] as String),
        endTime: DateTime.parse(json['endTime'] as String),
        location: json['location'] as String? ?? '',
        semester: json['semester'] as String? ?? '',
      );

  Map<String, dynamic> toJson() => {
        'name': name,
        'startTime': startTime.toIso8601String(),
        'endTime': endTime.toIso8601String(),
        'location': location,
        'semester': semester,
      };

  bool occursOn(DateTime date) {
    final dayStart = DateTime(date.year, date.month, date.day);
    final nextDay = dayStart.add(const Duration(days: 1));
    return startTime.isBefore(nextDay) && endTime.isAfter(dayStart);
  }
}
