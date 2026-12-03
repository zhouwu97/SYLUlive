class CourseTerm {
  final String id;
  final String year;
  final int semester;
  final String title;

  /// 来源提供的原始学期标识，本地手工课表可留空。
  final String? providerTermId;
  final DateTime? startDate;
  final DateTime? endDate;
  final int maxWeek;
  final bool isCurrent;

  const CourseTerm({
    required this.id,
    required this.year,
    required this.semester,
    required this.title,
    this.providerTermId,
    this.startDate,
    this.endDate,
    this.maxWeek = 20,
    this.isCurrent = false,
  });

  CourseTerm copyWith({
    String? id,
    String? year,
    int? semester,
    String? title,
    String? providerTermId,
    DateTime? startDate,
    bool clearStartDate = false,
    DateTime? endDate,
    int? maxWeek,
    bool? isCurrent,
  }) {
    return CourseTerm(
      id: id ?? this.id,
      year: year ?? this.year,
      semester: semester ?? this.semester,
      title: title ?? this.title,
      providerTermId: providerTermId ?? this.providerTermId,
      startDate: clearStartDate ? null : (startDate ?? this.startDate),
      endDate: endDate ?? this.endDate,
      maxWeek: maxWeek ?? this.maxWeek,
      isCurrent: isCurrent ?? this.isCurrent,
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'year': year,
        'semester': semester,
        'title': title,
        'provider_term_id': providerTermId,
        'start_date': startDate?.toIso8601String(),
        'end_date': endDate?.toIso8601String(),
        'max_week': maxWeek,
        'is_current': isCurrent,
      };

  factory CourseTerm.fromJson(Map<String, dynamic> json) {
    return CourseTerm(
      id: json['id'] as String,
      year: json['year'] as String,
      semester: json['semester'] as int,
      title: json['title'] as String,
      providerTermId: json['provider_term_id'] as String?,
      startDate: json['start_date'] != null
          ? DateTime.parse(json['start_date'] as String)
          : null,
      endDate: json['end_date'] != null
          ? DateTime.parse(json['end_date'] as String)
          : null,
      maxWeek: (json['max_week'] as num?)?.toInt() ?? 20,
      isCurrent: json['is_current'] as bool? ?? false,
    );
  }
}
