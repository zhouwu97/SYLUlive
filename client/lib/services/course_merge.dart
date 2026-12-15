import 'package:dio/dio.dart';

import '../models/teacher_governance.dart';

/// 将预览、用户看到的影响和确认请求绑定在一起。输入框改动只能发起下一次预览。
final class CourseMergeReview {
  CourseMergeReview._(this._dio, this._request, this.impact);

  final Dio _dio;
  final Map<String, dynamic> _request;
  final CourseMergePreviewResult impact;

  static Future<CourseMergeReview> preview(
    Dio dio, {
    required int keeperId,
    required int loserId,
    required String finalName,
    required String reason,
    required Map<int, int?> pairings,
    required Map<int, String> names,
  }) async {
    final request = {
      'reason': reason,
      'keeper_subject_id': keeperId,
      'loser_subject_ids': [loserId],
      'final_course_name': finalName,
      'teacher_pairs': [
        for (final entry in pairings.entries)
          if (entry.value case final target?)
            CourseMergeTeacherPair(
              loserTeacherId: entry.key,
              keeperTeacherId: target,
              finalTeacherName: names[entry.key]?.trim() ?? '',
            ).toJson(),
      ],
    };
    final response = await dio.post(
      '/admin/teacher-governance/course-merge-preview',
      data: request,
    );
    final data = response.data;
    if (data is! Map<String, dynamic> ||
        data['merge_allowed'] is! bool ||
        data['snapshot_token'] is! String ||
        (data['snapshot_token'] as String).trim().isEmpty) {
      throw const FormatException('预览缺少有效快照');
    }
    final impact = CourseMergePreviewResult.fromJson(data);
    if (impact.keeperSubject.id != keeperId ||
        impact.loserSubjects.length != 1 ||
        impact.loserSubjects.single.id != loserId) {
      throw const FormatException('预览课程与选择不一致');
    }
    return CourseMergeReview._(dio, request, impact);
  }

  Future<void> execute() async {
    if (!impact.mergeAllowed) throw StateError('请先解决合并冲突');
    final response = await _dio.post(
      '/admin/teacher-governance/course-merge',
      data: {..._request, 'snapshot_token': impact.snapshotToken},
    );
    final data = response.data;
    if (data is! Map ||
        data['snapshot_token'] != impact.snapshotToken ||
        data['merge_allowed'] != true) {
      throw const FormatException('未收到本次合并的回执，请先核对合并记录');
    }
  }
}
