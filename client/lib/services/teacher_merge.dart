import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';

import '../models/teacher_governance.dart';

enum CrossSubjectDecision { unselected, teacherOnly, mergeSubject }

/// 预览和执行共用一次选择。审计原因不参与服务端快照签名，确认时才加入。
final class TeacherMergeReview {
  TeacherMergeReview._(this._dio, this._request, this.impact);

  final Dio _dio;
  final Map<String, dynamic> _request;
  final GovernanceMergePreviewResult impact;

  static Future<TeacherMergeReview> preview(
    Dio dio, {
    required List<TeacherGovernanceTeacherItem> teachers,
    required int keeperId,
    required bool registerAliases,
    required String finalName,
    required CrossSubjectDecision decision,
  }) async {
    final keeper = teachers.firstWhere((t) => t.id == keeperId);
    final losers = teachers.where((t) => t.id != keeperId).toList();
    final keeperSubject = keeper.subjectId;
    final subjects = losers.map((t) => t.subjectId).whereType<int>().toSet()
      ..remove(keeperSubject);
    final decided = decision != CrossSubjectDecision.unselected;
    final mergeSubject = decision == CrossSubjectDecision.mergeSubject;
    final request = <String, dynamic>{
      'keeper_id': keeperId,
      'loser_ids': [for (final teacher in losers) teacher.id],
      'register_teacher_aliases': registerAliases,
      'final_teacher_name': finalName.trim(),
    };
    if (decided && subjects.isNotEmpty) {
      if (keeperSubject == null) {
        throw const FormatException('目标课程信息缺失，请刷新教师列表');
      }
      request['course_merges'] = [
        for (final subject in subjects)
          GovernanceCourseMergePlan(
            loserSubjectId: subject,
            keeperSubjectId: keeperSubject,
            mergeSubjectEntity: mergeSubject,
          ).toJson(),
      ];
    }
    final response = await dio.post(
      '/admin/teacher-governance/merge-preview',
      data: request,
    );
    final data = readMergePreview(response.data);
    final impact = GovernanceMergePreviewResult.fromJson(data);
    if (impact.keeperId != keeperId ||
        impact.loserIds.length != losers.length ||
        !setEquals(impact.loserIds.toSet(), losers.map((t) => t.id).toSet())) {
      throw const FormatException('预览教师与选择不一致');
    }
    if (subjects.isNotEmpty && impact.courseMerges.isEmpty ||
        decided &&
            (!setEquals(subjects,
                    impact.courseMerges.map((c) => c.loserSubjectId).toSet()) ||
                impact.courseMerges.any((c) =>
                    c.keeperSubjectId != keeper.subjectId ||
                    c.mergeSubjectEntity != mergeSubject))) {
      throw const FormatException('预览课程与跨课程处理方式不一致');
    }
    return TeacherMergeReview._(dio, request, impact);
  }

  Future<void> execute(String reason) async {
    if (!impact.mergeAllowed ||
        (impact.courseMerges.isNotEmpty &&
            !_request.containsKey('course_merges'))) {
      throw StateError('请先确认合并影响及跨课程处理方式');
    }
    final response = await _dio.post(
      '/admin/teacher-governance/merge',
      data: {
        ..._request,
        'snapshot_token': impact.snapshotToken,
        'reason': reason.trim()
      },
    );
    if (response.data
        case {
          'snapshot_token': final token,
          'merge_allowed': true,
          'keeper': {'id': final keeperId},
          'loser_ids': final List losers,
        }
        when token == impact.snapshotToken &&
            keeperId == impact.keeperId &&
            losers.length == impact.loserIds.length &&
            setEquals(losers.toSet(), impact.loserIds.toSet())) {
      return;
    }
    throw const FormatException('未收到本次合并的回执，请先核对合并记录');
  }
}
