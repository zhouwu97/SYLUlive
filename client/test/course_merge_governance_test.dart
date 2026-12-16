import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shenliyuan/services/course_merge.dart';
import 'package:shenliyuan/models/teacher_governance.dart';

void main() {
  test('课程合并只提交已确认的教师配对，缺失回执不能显示成功', () async {
    final dio = Dio();
    final requests = <RequestOptions>[];
    final pairs = CourseTeacherSelection(
      const [
        TeacherGovernanceTeacherItem(id: 8, name: '刘老师'),
        TeacherGovernanceTeacherItem(id: 12, name: '张老师'),
      ],
      const [
        TeacherGovernanceTeacherItem(id: 4, name: ' 刘老师 '),
        TeacherGovernanceTeacherItem(id: 5, name: '张老师'),
        TeacherGovernanceTeacherItem(id: 6, name: '张老师'),
      ],
    );
    expect(pairs[12], isNull, reason: '同名候选有多位，不能默认合并到第一位');
    final body = <String, dynamic>{
      'merge_allowed': true,
      'snapshot_token': 'preview-17',
      'keeper_subject': {'id': 1, 'name': '数学'},
      'loser_subjects': [
        {'id': 2, 'name': '数分'}
      ],
      'final_course_name': '数学',
    };
    Object? response = body;
    dio.interceptors.add(InterceptorsWrapper(onRequest: (request, handler) {
      requests.add(request);
      handler.resolve(
          Response(requestOptions: request, statusCode: 200, data: response));
    }));
    Future<CourseMergeReview> preview() => CourseMergeReview.preview(dio,
        keeperId: 1,
        loserId: 2,
        finalName: '数学',
        reason: '重复',
        teacherPairs: pairs.selected);
    final review = await preview();
    pairs.select(8, pairs.targets[1]);
    expect(pairs[8]!.finalTeacherName, '张老师');
    pairs.rename(8, '修改后的名称');
    expect(pairs[8]!.finalTeacherName, '修改后的名称');
    pairs.select(8, null);
    expect(pairs.selected, isEmpty);
    response = '';
    await expectLater(review.execute(), throwsFormatException);
    expect(requests.first.path, endsWith('/course-merge-preview'));
    expect(requests.last.path, endsWith('/course-merge'));
    expect(requests.first.data, isNot(contains('register_course_aliases')));
    expect(requests.last.data, {
      'reason': '重复',
      'keeper_subject_id': 1,
      'loser_subject_ids': [2],
      'final_course_name': '数学',
      'snapshot_token': 'preview-17',
      'teacher_pairs': [
        {
          'loser_teacher_id': 8,
          'keeper_teacher_id': 4,
          'final_teacher_name': '刘老师'
        }
      ],
    });
    for (final invalid in [
      {...body, 'snapshot_token': 'another'},
      {
        ...body,
        'keeper_subject': {'id': 2}
      },
      {
        ...body,
        'loser_subjects': [
          {'id': 3}
        ]
      },
      {...body, 'loser_subjects': []},
    ]) {
      response = invalid;
      await expectLater(review.execute(), throwsFormatException);
    }
    response = body;
    await review.execute();
    response = {...body, 'snapshot_token': ''};
    await expectLater(preview(), throwsFormatException);
  });

  group('Course & Teacher Governance Unit Tests', () {
    test('CourseMergePreviewResult deserializes and exposes impact getters',
        () {
      final json = {
        'snapshot_token': 'test-snapshot-token-xyz',
        'merge_allowed': true,
        'final_course_name': '高等数学A1',
        'keeper_subject': {
          'id': 101,
          'name': '高等数学A1',
          'teacher_count': 5,
          'rating_count': 42,
        },
        'loser_subjects': [
          {
            'id': 202,
            'name': '高数（上）',
            'teacher_count': 2,
            'rating_count': 18,
          }
        ],
        'migrating_teachers': [
          {
            'teacher_id': 15,
            'teacher_name': '李四',
            'from_subject': '高数（上）',
            'to_subject': '高等数学A1',
            'rating_count': 8,
          }
        ],
        'paired_teacher_merges': [
          {
            'loser_teacher_id': 12,
            'loser_teacher_name': '张老师',
            'keeper_teacher_id': 10,
            'keeper_teacher_name': '张三',
            'final_teacher_name': '张三',
            'migrated_ratings': 10,
            'soft_deleted_ratings': 2,
            'migrated_votes': 15,
          }
        ],
        'total_ratings_migrating': 18,
        'total_ratings_deduped': 2,
        'total_votes_migrating': 15,
        'total_submissions_relinked': 3,
        'course_aliases_to_create': ['高数（上）'],
        'total_teacher_aliases_to_create': 1,
        'conflicts': ['发现 2 组用户同时评价过合并目标与候选'],
      };

      final result = CourseMergePreviewResult.fromJson(json);

      expect(result.snapshotToken, 'test-snapshot-token-xyz');
      expect(result.mergeAllowed, isTrue);
      expect(result.finalCourseName, '高等数学A1');
      expect(result.keeperSubject.id, 101);
      expect(result.loserSubjects.length, 1);
      expect(result.loserSubjects.first.id, 202);
      expect(result.migratingTeachers.length, 1);
      expect(result.migratingTeachers.first.teacherName, '李四');
      expect(result.pairedTeacherMerges.length, 1);
      expect(result.pairedTeacherMerges.first.finalTeacherName, '张三');

      // Helper getters
      expect(result.ratingsMigrated, 18);
      expect(result.ratingsSoftDeleted, 2);
      expect(result.votesMigrated, 15);
      expect(result.submissionsSuperseded, 3);
      expect(result.courseAliasesAdded, 1);
      expect(result.teacherAliasesAdded, 1);
      expect(result.ratingConflicts.length, 1);
    });

    test('GovernanceCourseItem parses isMerged and mergedIntoId accurately',
        () {
      final activeJson = {
        'id': 10,
        'name': '大学物理',
        'teacher_count': 3,
        'rating_count': 20,
        'is_merged': false,
      };
      final activeCourse = GovernanceCourseItem.fromJson(activeJson);
      expect(activeCourse.id, 10);
      expect(activeCourse.name, '大学物理');
      expect(activeCourse.isMerged, isFalse);
      expect(activeCourse.mergedIntoId, isNull);

      final mergedJson = {
        'id': 20,
        'name': '大物',
        'teacher_count': 0,
        'rating_count': 0,
        'is_merged': true,
        'merged_into_id': 10,
      };
      final mergedCourse = GovernanceCourseItem.fromJson(mergedJson);
      expect(mergedCourse.id, 20);
      expect(mergedCourse.isMerged, isTrue);
      expect(mergedCourse.mergedIntoId, 10);
    });

    test('Cross-search teacher selection retention pattern prevents data loss',
        () {
      // Simulation of the Map<int, TeacherGovernanceTeacherItem> selection store
      final selectedMap = <int, TeacherGovernanceTeacherItem>{};

      // Search 1: "张" -> found Teacher #1
      const teacher1 = TeacherGovernanceTeacherItem(
        id: 1,
        name: '张老师',
        course: '高等数学',
        subjectName: '高等数学',
        subjectId: 101,
      );
      selectedMap[teacher1.id] = teacher1;

      // Search 2: "李" -> found Teacher #2
      // The current view displays only Teacher #2, but Teacher #1 must not be lost!
      const teacher2 = TeacherGovernanceTeacherItem(
        id: 2,
        name: '李四',
        course: '高等数学',
        subjectName: '高等数学',
        subjectId: 101,
      );
      selectedMap[teacher2.id] = teacher2;

      // When opening merge sheet, all selected teachers across searches are preserved
      final listForMerge = selectedMap.values.toList();
      expect(listForMerge.length, 2);
      expect(listForMerge.map((t) => t.id).toSet(), {1, 2});
      expect(listForMerge.map((t) => t.name).toSet(), {'张老师', '李四'});
    });
  });
}
