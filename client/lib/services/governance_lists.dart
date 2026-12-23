import 'package:dio/dio.dart';

import '../models/teacher_governance.dart';

/// 同一个接口只读取契约指定的列表字段。任意一行不完整都不能作为完整的一页交给管理员。
Future<GovernancePageResult<T>> readGovernancePage<T>(
  Dio dio,
  String resource,
  T Function(Map<String, dynamic>) decode, {
  required CancelToken token,
  Map<String, dynamic> params = const {},
}) async {
  final key = switch (resource) {
    'teachers' || 'aliases' => resource,
    'merge-records' => 'records',
    'duplicate-groups' => 'groups',
    'courses' || 'alias-targets' => 'items',
    _ => throw ArgumentError.value(resource),
  };
  final withCursor = key == 'teachers' || key == 'records';
  final response = await dio.get('/admin/teacher-governance/$resource',
      queryParameters: {
        if (withCursor || key == 'aliases') 'limit': 50,
        ...params
      },
      cancelToken: token);
  final data = response.data;
  if (data is! Map<String, dynamic> || data[key] is! List) {
    throw const FormatException();
  }
  final rows = data[key] as List;
  final more = data['has_more'];
  final cursor = data['next_cursor'];
  if ((data.containsKey('has_more') && more is! bool) ||
      (cursor != null && cursor is! int) ||
      (more == true &&
          (rows.isEmpty ||
              withCursor &&
                  (cursor is! int ||
                      cursor <= 0 ||
                      cursor == params['cursor'])))) {
    throw const FormatException();
  }
  final items = <T>[];
  for (final row in rows) {
    if (row is! Map<String, dynamic> || !_validRow(key, row)) {
      throw const FormatException();
    }
    items.add(decode(row));
  }
  return GovernancePageResult<T>(
      items: items, hasMore: more == true, nextCursor: cursor as int?);
}

bool _validRow(String key, Map<String, dynamic> row) {
  bool named(Object? value) => value is String && value.trim().isNotEmpty;
  bool identified(Object? value) => value is int && value > 0;
  if (key == 'groups') {
    final teachers = row['teachers'];
    return named(row['id'] ?? row['key']) &&
        teachers is List &&
        teachers.length >= 2 &&
        teachers.every(
            (t) => t is Map<String, dynamic> && _validRow('teachers', t));
  }
  if (!identified(row['id'])) return false;
  return switch (key) {
    'aliases' => named(row['alias']) && identified(row['target_id']),
    'records' => named(row['action']) && named(row['batch_id']),
    _ => named(row['name']),
  };
}

Future<GovernancePageResult<TeacherGovernanceTeacherItem>>
    readGovernanceTeachers(
  Dio dio,
  CancelToken token, {
  int? cursor,
  int? subjectId,
  String query = '',
  bool includeMerged = false,
}) =>
        readGovernancePage(
            dio, 'teachers', TeacherGovernanceTeacherItem.fromJson,
            token: token,
            params: {
              'include_merged': includeMerged,
              if (query.trim().isNotEmpty) 'q': query.trim(),
              if (cursor != null) 'cursor': cursor,
              if (subjectId != null) 'subject_id': subjectId,
            });

Future<List<TeacherGovernanceTeacherItem>> readCourseTeachers(
    Dio dio, int id, CancelToken token) async {
  final rows = <TeacherGovernanceTeacherItem>[];
  int? cursor;
  while (true) {
    final page =
        await readGovernanceTeachers(dio, token, subjectId: id, cursor: cursor);
    rows.addAll(page.items);
    if (!page.hasMore) return rows;
    cursor = page.nextCursor;
  }
}
