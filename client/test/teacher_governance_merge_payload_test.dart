import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shenliyuan/services/teacher_merge.dart';
import 'package:shenliyuan/models/teacher_governance.dart';

void main() {
  group('Teacher Governance Merge Payload Contract Tests', () {
    test('GovernanceCourseMergePlan deserializes and serializes with exact server keys', () {
      final json = {
        'loser_subject_id': 201,
        'loser_subject_name': '高等数学 B',
        'keeper_subject_id': 101,
        'keeper_subject_name': '高等数学 A',
        'merge_subject_entity': true,
        'rehung_teachers': 1,
        'collision_teachers': 0,
        'course_alias': '高数B',
        'course_alias_status': 'to_create',
      };

      final plan = GovernanceCourseMergePlan.fromJson(json);

      expect(plan.loserSubjectId, 201);
      expect(plan.keeperSubjectId, 101);
      expect(plan.mergeSubjectEntity, isTrue);
      expect(plan.rehungTeachers, 1);

      final outJson = plan.toJson();
      expect(outJson['loser_subject_id'], 201);
      expect(outJson['keeper_subject_id'], 101);
      expect(outJson['merge_subject_entity'], isTrue);

      final overridden = plan.toJson(overrideMergeSubjectEntity: false);
      expect(overridden['merge_subject_entity'], isFalse);
    });

    test('GovernanceMergePreviewResult parses course_merges array from preview response', () {
      final previewResponse = {
        'keeper': {'id': 1, 'name': '张三'},
        'loser_ids': [2, 3],
        'snapshot_token': 'snap_token_12345',
        'merge_allowed': true,
        'course_merges': [
          {
            'loser_subject_id': 20,
            'loser_subject_name': '线性代数（英）',
            'keeper_subject_id': 10,
            'keeper_subject_name': '线性代数',
            'merge_subject_entity': false,
            'rehung_teachers': 1,
          },
        ],
        'ratings_migrated': 5,
        'ratings_soft_deleted': 1,
        'votes_migrated': 10,
      };

      final preview = GovernanceMergePreviewResult.fromJson(previewResponse);

      expect(preview.keeperId, 1);
      expect(preview.loserIds, [2, 3]);
      expect(preview.snapshotToken, 'snap_token_12345');
      expect(preview.courseMerges.length, 1);
      expect(preview.courseMerges.first.loserSubjectId, 20);
      expect(preview.courseMerges.first.keeperSubjectId, 10);
      expect(preview.courseMerges.first.mergeSubjectEntity, isFalse);
    });

    test('教师合并复用已确认的决策，错误对象、空回执和旧快照都不能报告成功', () async {
      final dio = Dio();
      final sent = <RequestOptions>[];
      final teachers = [
        const TeacherGovernanceTeacherItem(id: 100, name: '李四', subjectId: 40),
        const TeacherGovernanceTeacherItem(id: 101, name: '李四', subjectId: 50),
        const TeacherGovernanceTeacherItem(id: 102, name: '李四', subjectId: 50),
      ];
      final result = <String, dynamic>{
        'keeper': {'id': 100},
        'loser_ids': [101, 102],
        'snapshot_token': 'snapshot_token_abc_xyz',
        'merge_allowed': true,
        'course_merges': [
          {
            'loser_subject_id': 50,
            'keeper_subject_id': 40,
            'merge_subject_entity': true
          }
        ],
      };
      Object? response = result;
      dio.interceptors.add(InterceptorsWrapper(onRequest: (request, handler) {
        sent.add(request);
        handler.resolve(
            Response(requestOptions: request, statusCode: 200, data: response));
      }));
      Future<TeacherMergeReview> preview() => TeacherMergeReview.preview(
            dio,
            teachers: teachers,
            keeperId: 100,
            registerAliases: true,
            finalName: ' 李四 ',
            decision: CrossSubjectDecision.mergeSubject,
          );
      for (final invalid in [
        {...result, 'merge_allowed': null},
        {...result, 'snapshot_token': ' '},
        {
          ...result,
          'keeper': {'id': 101}
        },
        {
          ...result,
          'loser_ids': [101, 103]
        },
        {...result, 'course_merges': <dynamic>[]},
      ]) {
        response = invalid;
        await expectLater(preview(), throwsFormatException);
      }
      response = {...result, 'merge_allowed': false};
      final blocked = await preview();
      final before = sent.length;
      await expectLater(blocked.execute('重名'), throwsStateError);
      expect(sent, hasLength(before));
      response = result;
      final keeper = teachers.first;
      teachers[0] = const TeacherGovernanceTeacherItem(id: 100, name: '李四');
      await expectLater(preview(), throwsFormatException);
      teachers[0] = keeper;
      final confirmed = await preview();
      final original = sent.last.data as Map;
      teachers.removeLast();
      for (final invalid in [
        '',
        {...result, 'snapshot_token': 'another'},
        {...result, 'merge_allowed': false},
        {
          ...result,
          'keeper': {'id': 102}
        },
        {
          ...result,
          'loser_ids': [101, 103]
        },
        {
          ...result,
          'loser_ids': [101, 101, 102]
        },
      ]) {
        response = invalid;
        await expectLater(confirmed.execute('重名'), throwsFormatException);
      }
      response = result;
      await confirmed.execute(' 重名 ');
      final payload = sent.last.data as Map;
      expect(sent.last.path, '/admin/teacher-governance/merge');
      expect(payload, {
        ...original,
        'reason': '重名',
        'snapshot_token': 'snapshot_token_abc_xyz'
      });
      expect(payload['final_teacher_name'], '李四');
      // Assert formal keys
      expect(payload.containsKey('register_teacher_aliases'), isTrue);
      expect(payload['register_teacher_aliases'], isTrue);
      // Ensure deprecated 'register_aliases' is NOT sent by new client
      expect(payload.containsKey('register_aliases'), isFalse);

      expect(payload['keeper_id'], 100);
      expect(payload['loser_ids'], [101, 102]);
      expect(payload['snapshot_token'], 'snapshot_token_abc_xyz');

      final courseMerges = payload['course_merges'] as List<Map<String, dynamic>>;
      expect(courseMerges.length, 1);
      expect(courseMerges.first['loser_subject_id'], 50);
      expect(courseMerges.first['keeper_subject_id'], 40);
      expect(courseMerges.first['merge_subject_entity'], isTrue);
    });
  });
}
