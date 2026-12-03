/// 返回指定日期对应的教学周号。尚未设置开学日或日期早于开学时返回 null。
int? teachingWeekFor(DateTime date, {required DateTime? semesterStart}) {
  if (semesterStart == null) return null;
  final days = date.difference(semesterStart).inDays;
  if (days < 0) return null;
  return days ~/ 7 + 1;
}
