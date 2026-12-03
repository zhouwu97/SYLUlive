/// 课表存档
class CourseArchive {
  final String id;
  final String name;
  final DateTime createdAt;
  final int courseCount;

  const CourseArchive({
    required this.id,
    required this.name,
    required this.createdAt,
    required this.courseCount,
  });

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'created_at': createdAt.toIso8601String(),
        'course_count': courseCount,
      };

  factory CourseArchive.fromJson(Map<String, dynamic> json) {
    return CourseArchive(
      id: json['id'] as String,
      name: json['name'] as String,
      createdAt: DateTime.parse(json['created_at'] as String),
      courseCount: (json['course_count'] as num?)?.toInt() ?? 0,
    );
  }
}
