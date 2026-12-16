import 'package:dio/dio.dart';

import '../models/teacher_governance.dart';

/// 仅记录确定要合并的教师。目标和规范名作为一条配对共同变更。
final class CourseTeacherSelection {
  CourseTeacherSelection(this.sources, this.targets) {
    final byName = <String, TeacherGovernanceTeacherItem?>{};
    for (final target in targets) {
      final name = target.name.trim().toLowerCase();
      byName[name] = byName.containsKey(name) ? null : target;
    }
    for (final source in sources) {
      final match = byName[source.name.trim().toLowerCase()];
      if (match != null) select(source.id, match);
    }
  }

  final List<TeacherGovernanceTeacherItem> sources;
  final List<TeacherGovernanceTeacherItem> targets;
  final _pairs = <int, CourseMergeTeacherPair>{};

  CourseMergeTeacherPair? operator [](int sourceId) => _pairs[sourceId];
  Iterable<CourseMergeTeacherPair> get selected => _pairs.values;

  void select(int sourceId, TeacherGovernanceTeacherItem? target) {
    if (target == null) {
      _pairs.remove(sourceId);
      return;
    }
    _pairs[sourceId] = CourseMergeTeacherPair(
      loserTeacherId: sourceId,
      keeperTeacherId: target.id,
      finalTeacherName: target.name.trim(),
    );
  }

  void rename(int sourceId, String name) {
    _pairs[sourceId] = CourseMergeTeacherPair(
      loserTeacherId: sourceId,
      keeperTeacherId: _pairs[sourceId]!.keeperTeacherId,
      finalTeacherName: name.trim(),
    );
  }
}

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
    required Iterable<CourseMergeTeacherPair> teacherPairs,
  }) async {
    final request = {
      'reason': reason,
      'keeper_subject_id': keeperId,
      'loser_subject_ids': [loserId],
      'final_course_name': finalName,
      'teacher_pairs': [for (final pair in teacherPairs) pair.toJson()],
    };
    final response = await dio.post(
      '/admin/teacher-governance/course-merge-preview',
      data: request,
    );
    final data = readMergePreview(response.data);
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
    if (response.data
        case {
          'snapshot_token': final token,
          'merge_allowed': true,
          'keeper_subject': {'id': final keeperId},
          'loser_subjects': [{'id': final loserId}],
        }
        when token == impact.snapshotToken &&
            keeperId == impact.keeperSubject.id &&
            loserId == impact.loserSubjects.single.id) {
      return;
    }
    throw const FormatException('未收到本次合并的回执，请先核对合并记录');
  }
}
