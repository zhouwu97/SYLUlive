import 'package:dio/dio.dart';

final class GovernanceAliasRepository {
  const GovernanceAliasRepository(this._dio);
  final Dio _dio;
  Future<void> create(
      {required String type,
      required String alias,
      int? teacherId,
      int? courseSubjectId}) async {
    await _dio.post('/admin/teacher-governance/aliases', data: {
      'type': type,
      'alias': alias,
      if (teacherId != null) 'teacher_id': teacherId,
      if (courseSubjectId != null) 'course_subject_id': courseSubjectId
    });
  }

  Future<void> delete(int id, String type) async {
    await _dio.delete('/admin/teacher-governance/aliases/$id',
        queryParameters: {'type': type});
  }
}
