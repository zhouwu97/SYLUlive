import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:shenliyuan/features/campus_data/storage/academic_cache_store.dart';
import 'package:shenliyuan/features/campus_data/storage/account_cache_namespace.dart';
import 'package:shenliyuan/features/campus_data/storage/account_scoped_snapshot_store.dart';
import 'package:shenliyuan/features/campus_data/storage/personal_snapshot_models.dart';
import 'package:shenliyuan/features/campus_data/storage/schedule_cache_store.dart';
import 'package:shenliyuan/features/academic/storage/academic_persistence_gate.dart';
import 'package:shenliyuan/features/academic/domain/academic_provider.dart';
import 'package:shenliyuan/features/academic/storage/academic_connection_store.dart';
import 'package:shenliyuan/features/academic/storage/local_academic_account_store.dart';

import '../../../helpers/personal_snapshot_test_fakes.dart';
import 'package:shenliyuan/platform/contracts/preferences_store.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late MemoryPersonalSnapshotSecureStore secureStore;
  late MemoryPersonalSnapshotFileBackend files;
  late IncrementingRandomBytes random;

  setUp(() {
    AppPreferencesStore.setMockInitialValues(<String, Object>{});
    secureStore = MemoryPersonalSnapshotSecureStore();
    files = MemoryPersonalSnapshotFileBackend();
    random = IncrementingRandomBytes();
    for (final userId in const <String>['app-user-a', 'app-user-b']) {
      AcademicPersistenceRegistry.set(userId, enabled: true);
    }
  });

  AesGcmAccountScopedSnapshotStore createVault(String appUserId) {
    return AesGcmAccountScopedSnapshotStore(
      appUserId: appUserId,
      secureStore: secureStore,
      fileBackend: files,
      randomBytes: random.call,
    );
  }

  for (final provider in AcademicProviderId.values) {
    for (final state in [
      'reconnected',
      'disabled',
      'cleanup',
      'legacy-off',
      'new'
    ]) {
      test('${provider.value} $state：课表、存档与成绩共用当前连接许可', () async {
        final preferences = await AppPreferencesStore.getInstance();
        final identity = AcademicIdentityKey(
            appUserId: 'app-user-a',
            providerId: provider,
            studentId: '20240001');
        final local =
            LocalAcademicAccountStore(identity.appUserId, preferences);
        final connection = AcademicConnectionStore(identity, preferences);
        if (state != 'legacy-off' && state != 'new') {
          await local.commitIdentity(identity);
          await connection.setConnected(state != 'disabled');
        }
        if (state == 'cleanup') await connection.setCleanupPending(true);
        if (state != 'new') {
          await preferences.setBool(
              'academic_lifecycle_${identity.storageId}_connected',
              state != 'reconnected' && state != 'legacy-off');
        }
        final allowed = state == 'reconnected' || state == 'new';
        AesGcmAccountScopedSnapshotStore vault() =>
            AesGcmAccountScopedSnapshotStore(
                appUserId: identity.appUserId,
                identityNamespace: identity.storageId,
                secureStore: secureStore,
                fileBackend: files,
                randomBytes: random.call);
        ScheduleCacheStore schedule() => ScheduleCacheStore(
            appUserId: identity.appUserId,
            sourceAccountId: identity.studentId,
            identityNamespace: identity.storageId,
            snapshotStore: vault());
        AcademicCacheStore academic() => AcademicCacheStore(
            appUserId: identity.appUserId,
            sourceAccountId: identity.studentId,
            identityNamespace: identity.storageId,
            snapshotStore: vault());
        await preferences.setBool(
            AccountCacheNamespace.scheduleNeedsResync(identity.appUserId,
                identityNamespace: identity.storageId),
            true);
        final written = await schedule().writeCourses(
            year: '2026', semester: 3, courses: [_coursePayload(name: '重连课程')]);
        expect(
            written,
            allowed
                ? ScheduleWriteResult.persisted
                : ScheduleWriteResult.rejected);
        expect(await schedule().needsResync(), !allowed);
        await academic().writeGrades(year: '2026', semester: 3, grades: [
          {'name': '合成成绩', 'score': 90}
        ]);
        final archive = ScheduleArchiveSnapshot(
            id: 'archive',
            name: '重连存档',
            createdAt: DateTime(2026),
            courseCount: 1,
            courses: [_coursePayload(name: '重连课程')]);
        if (allowed) {
          await schedule()
              .saveArchive(year: '2026', semester: 3, archive: archive);
          final restored = await schedule().readTerm(year: '2026', semester: 3);
          expect(restored?.courses.single['name'], '重连课程');
          expect(restored?.archives.single.name, '重连存档');
          expect(await academic().readSnapshot(), isNotNull);
        } else {
          await expectLater(
              () => schedule()
                  .saveArchive(year: '2026', semester: 3, archive: archive),
              throwsA(isA<PersonalSnapshotStoreException>()));
          expect(await schedule().readSnapshot(), isNull);
          expect(await academic().readSnapshot(), isNull);
          expect(files.values, isEmpty);
        }
      });
    }
  }

  test('规则和课程已提交后，清除旧版提示失败不改变保存结果', () async {
    final store = ScheduleCacheStore(
      appUserId: 'app-user-a',
      sourceAccountId: '20240001',
      snapshotStore: createVault('app-user-a'),
      preferencesLoader: () async => throw StateError('偏好存储暂时不可用'),
    );
    final course = _coursePayload(name: '离散数学');
    await store.writeSourceCourses(
      year: '2026',
      semester: 3,
      courses: [course],
      baseCourses: [course],
      manualCourses: const [],
      overrides: const [],
    );
    final reopened = ScheduleCacheStore(
      appUserId: 'app-user-a',
      sourceAccountId: '20240001',
      snapshotStore: createVault('app-user-a'),
    );
    final snapshot = await reopened.readTerm(year: '2026', semester: 3);
    expect(snapshot?.courses.single['name'], '离散数学');
    expect(snapshot?.overrides, isEmpty);
  });

  test('课表按 App 用户和来源账号隔离，密文不含课程明文', () async {
    final owner = ScheduleCacheStore(
      appUserId: 'app-user-a',
      sourceAccountId: '20240001',
      snapshotStore: createVault('app-user-a'),
    );
    await owner.writeSemesterStart(
      year: '2026',
      semester: 3,
      semesterStart: DateTime(2026, 9, 7),
    );
    await owner.writeCourses(
      year: '2026',
      semester: 3,
      courses: <Map<String, dynamic>>[
        _coursePayload(name: '离散数学', teacher: '张老师'),
      ],
    );

    final sameOwner = await owner.readTerm(year: '2026', semester: 3);
    expect(sameOwner?.courses.single['name'], '离散数学');
    expect(sameOwner?.semesterStart, DateTime.utc(2026, 9, 7));

    final changedSource = ScheduleCacheStore(
      appUserId: 'app-user-a',
      sourceAccountId: '20240002',
      snapshotStore: createVault('app-user-a'),
    );
    expect(
      await changedSource.readTerm(year: '2026', semester: 3),
      isNull,
    );

    final otherUser = ScheduleCacheStore(
      appUserId: 'app-user-b',
      sourceAccountId: '20240001',
      snapshotStore: createVault('app-user-b'),
    );
    expect(await otherUser.readTerm(year: '2026', semester: 3), isNull);

    final storedText =
        files.values.values.map((bytes) => utf8.decode(bytes)).join('\n');
    expect(storedText, isNot(contains('离散数学')));
    expect(storedText, isNot(contains('20240001')));
  });

  test('同一 Store 连续和并发读取只解密一次，写入后失效', () async {
    final snapshotStore = YieldingPersonalSnapshotStore(
      accountFingerprint: 'schedule-memo-account',
    );
    final store = ScheduleCacheStore(
      appUserId: 'app-user-a',
      sourceAccountId: '20240001',
      snapshotStore: snapshotStore,
    );
    await store.writeCourses(
      year: '2026',
      semester: 3,
      courses: <Map<String, dynamic>>[_coursePayload(name: '缓存课程')],
    );
    snapshotStore.readCount = 0;

    await store.readSnapshot();
    await store.readSnapshot();
    await Future.wait(<Future<ScheduleVaultSnapshot?>>[
      store.readSnapshot(),
      store.readSnapshot(),
      store.readSnapshot(),
    ]);
    expect(snapshotStore.readCount, 1);

    final readsBeforeWrite = snapshotStore.readCount;
    await store.writeCourses(
      year: '2026',
      semester: 3,
      courses: <Map<String, dynamic>>[_coursePayload(name: '更新课程')],
    );
    final updated = await store.readSnapshot();
    expect(updated?.terms['2026_3']?.courses.single['name'], '更新课程');
    expect(snapshotStore.readCount, readsBeforeWrite + 2,
        reason: '写入读改写和写后首次读取都不能复用旧 Memo');
  });

  test('课表读改写期间撤销许可，旧请求不能转为临时导入或写盘', () async {
    final vault = YieldingPersonalSnapshotStore();
    final store = ScheduleCacheStore(
      appUserId: 'app-user-a',
      sourceAccountId: '20240001',
      snapshotStore: vault,
    );
    final pending = store.writeCourses(
      year: '2026',
      semester: 3,
      courses: [_coursePayload(name: '未授权')],
    );
    await Future<void>.delayed(Duration.zero);
    expect(vault.readCount, 1);
    AcademicPersistenceRegistry.set('app-user-a',
        enabled: false, memoryOnly: true);
    expect(await pending, ScheduleWriteResult.rejected);
    AcademicPersistenceRegistry.set('app-user-a', enabled: true);
    expect(await store.readSnapshot(), isNull);
  });

  test('clearAll 后不能返回旧 Memo，close 后禁止重新填充', () async {
    final snapshotStore = YieldingPersonalSnapshotStore(
      accountFingerprint: 'schedule-clear-account',
    );
    final store = ScheduleCacheStore(
      appUserId: 'app-user-a',
      sourceAccountId: '20240001',
      snapshotStore: snapshotStore,
    );
    await store.writeCourses(
      year: '2026',
      semester: 3,
      courses: <Map<String, dynamic>>[_coursePayload(name: '待清理课程')],
    );
    expect((await store.readSnapshot())?.terms, isNotEmpty);
    await store.clearAll();
    expect(await store.readSnapshot(), isNull);
    await store.close();
    expect(await store.readSnapshot(), isNull);
  });

  test('同一 Vault 的另一个 Store 写入后，旧实例 Memo 自动失效', () async {
    final snapshotStore = YieldingPersonalSnapshotStore(
      accountFingerprint: 'schedule-shared-memo-account',
    );
    final first = ScheduleCacheStore(
      appUserId: 'app-user-a',
      sourceAccountId: '20240001',
      snapshotStore: snapshotStore,
    );
    final second = ScheduleCacheStore(
      appUserId: 'app-user-a',
      sourceAccountId: '20240001',
      snapshotStore: snapshotStore,
    );
    await first.writeCourses(
      year: '2026',
      semester: 3,
      courses: <Map<String, dynamic>>[_coursePayload(name: '旧课程')],
    );
    expect(
        (await first.readSnapshot())?.terms['2026_3']?.courses.single['name'],
        '旧课程');
    await second.writeCourses(
      year: '2026',
      semester: 3,
      courses: <Map<String, dynamic>>[_coursePayload(name: '新课程')],
    );
    expect(
        (await first.readSnapshot())?.terms['2026_3']?.courses.single['name'],
        '新课程');
  });

  test('课表不同学期并发写入后全部保留', () async {
    final snapshotStore = YieldingPersonalSnapshotStore(
      accountFingerprint: 'schedule-concurrent-account',
    );
    final first = ScheduleCacheStore(
      appUserId: 'app-user-a',
      sourceAccountId: '20240001',
      snapshotStore: snapshotStore,
    );
    final second = ScheduleCacheStore(
      appUserId: 'app-user-a',
      sourceAccountId: '20240001',
      snapshotStore: snapshotStore,
    );

    await Future.wait(<Future<void>>[
      first.writeCourses(
        year: '2025',
        semester: 3,
        courses: <Map<String, dynamic>>[_coursePayload(name: '高等数学')],
      ),
      second.writeCourses(
        year: '2026',
        semester: 12,
        courses: <Map<String, dynamic>>[_coursePayload(name: '大学英语')],
      ),
    ]);

    final snapshot = await first.readSnapshot();
    expect(snapshot?.terms.keys, containsAll(<String>['2025_3', '2026_12']));
    expect(snapshot?.terms['2025_3']?.courses.single['name'], '高等数学');
    expect(snapshot?.terms['2026_12']?.courses.single['name'], '大学英语');
  });

  test('未带来源账号的旧课表只清理并标记重新同步', () async {
    AppPreferencesStore.setMockInitialValues(<String, Object>{
      'course_cache_v5_app-user-a_2026_3': '[{"name":"旧课表"}]',
      'course_cache_v5_app-user-a_2026_3_ver': 5,
      'course_hidden_v5_app-user-a_2026_3': '[7]',
      'course_archives_v2_app-user-a_2026_3': '[]',
      'course_archive_data_v2_archive-old': '[{"name":"旧存档"}]',
      'active_archive_v2_app-user-a_2026_3': 'archive-old',
      'semester_start_v2_app-user-a_2026_3': '2026-09-07T00:00:00',
      'semester_start': '2026-09-07T00:00:00',
    });
    final store = ScheduleCacheStore(
      appUserId: 'app-user-a',
      sourceAccountId: '20240001',
      snapshotStore: createVault('app-user-a'),
    );

    await store.discardUnownedLegacy();

    final preferences = await AppPreferencesStore.getInstance();
    expect(
      preferences.containsKey('course_cache_v5_app-user-a_2026_3'),
      isFalse,
    );
    expect(
        preferences.containsKey('course_archive_data_v2_archive-old'), isFalse);
    expect(preferences.containsKey('semester_start'), isFalse);
    expect(
      preferences.getBool(
        AccountCacheNamespace.scheduleNeedsResync('app-user-a'),
      ),
      isTrue,
    );
    expect(await store.readSnapshot(), isNull);
  });

  test('成绩按学期合并并按来源账号失败关闭', () async {
    final owner = AcademicCacheStore(
      appUserId: 'app-user-a',
      sourceAccountId: '20240001',
      snapshotStore: createVault('app-user-a'),
    );
    await owner.writeGrades(
      year: '2025',
      semester: 3,
      grades: <Map<String, dynamic>>[_gradePayload('数据结构', '92')],
    );
    await owner.writeGrades(
      year: '2026',
      semester: 12,
      grades: <Map<String, dynamic>>[_gradePayload('操作系统', '88')],
    );
    await owner.writeAcademicSituation(
      data: <String, dynamic>{
        'success': true,
        'total_courses': 2,
        'courses': <Map<String, dynamic>>[],
      },
    );

    final snapshot = await owner.readSnapshot();
    expect(snapshot?.terms.keys, containsAll(<String>['2025_3', '2026_12']));
    expect(snapshot?.situation?.data['total_courses'], 2);

    final changedSource = AcademicCacheStore(
      appUserId: 'app-user-a',
      sourceAccountId: '20240002',
      snapshotStore: createVault('app-user-a'),
    );
    expect(await changedSource.readSnapshot(), isNull);

    final storedText =
        files.values.values.map((bytes) => utf8.decode(bytes)).join('\n');
    expect(storedText, isNot(contains('数据结构')));
    expect(storedText, isNot(contains('20240001')));
  });

  test('同一 App 用户的本科和研究生成绩使用独立物理身份分区', () async {
    const undergraduate = AcademicIdentityKey(
      appUserId: 'app-user-a',
      providerId: AcademicProviderId.syluUndergraduate,
      studentId: 'U-001',
    );
    const graduate = AcademicIdentityKey(
      appUserId: 'app-user-a',
      providerId: AcademicProviderId.syluGraduate,
      studentId: 'G-001',
    );
    final undergraduateVault = AesGcmAccountScopedSnapshotStore(
      appUserId: 'app-user-a',
      identityNamespace: undergraduate.storageId,
      secureStore: secureStore,
      fileBackend: files,
      randomBytes: random.call,
    );
    final graduateVault = AesGcmAccountScopedSnapshotStore(
      appUserId: 'app-user-a',
      identityNamespace: graduate.storageId,
      secureStore: secureStore,
      fileBackend: files,
      randomBytes: random.call,
    );
    final undergraduateStore = AcademicCacheStore(
      appUserId: undergraduate.appUserId,
      sourceAccountId: undergraduate.studentId,
      sourceSystem: undergraduate.providerId.value,
      identityNamespace: undergraduate.storageId,
      snapshotStore: undergraduateVault,
    );
    final graduateStore = AcademicCacheStore(
      appUserId: graduate.appUserId,
      sourceAccountId: graduate.studentId,
      sourceSystem: graduate.providerId.value,
      identityNamespace: graduate.storageId,
      snapshotStore: graduateVault,
    );

    await undergraduateStore.writeGrades(
      year: '2026',
      semester: 3,
      grades: <Map<String, dynamic>>[_gradePayload('本科课程', '90')],
    );
    await graduateStore.writeGrades(
      year: '2026',
      semester: 3,
      grades: <Map<String, dynamic>>[_gradePayload('研究生课程', '88')],
    );

    expect(
      (await undergraduateStore.readSnapshot())!
          .terms['2026_3']!
          .grades
          .single['name'],
      '本科课程',
    );
    expect(
      (await graduateStore.readSnapshot())!
          .terms['2026_3']!
          .grades
          .single['name'],
      '研究生课程',
    );
    expect(undergraduateVault.storageNamespace,
        isNot(graduateVault.storageNamespace));
    expect(files.values.keys, hasLength(2));
    expect(
      secureStore.values.keys,
      contains(
        'ai_personal_vault_key/${undergraduateVault.storageNamespace}/v1',
      ),
    );
    expect(
      secureStore.values.keys,
      contains('ai_personal_vault_key/${graduateVault.storageNamespace}/v1'),
    );
  });

  test('成绩不同学期并发写入后全部保留', () async {
    final snapshotStore = YieldingPersonalSnapshotStore(
      accountFingerprint: 'academic-concurrent-account',
    );
    final first = AcademicCacheStore(
      appUserId: 'app-user-a',
      sourceAccountId: '20240001',
      snapshotStore: snapshotStore,
    );
    final second = AcademicCacheStore(
      appUserId: 'app-user-a',
      sourceAccountId: '20240001',
      snapshotStore: snapshotStore,
    );

    await Future.wait(<Future<void>>[
      first.writeGrades(
        year: '2025',
        semester: 3,
        grades: <Map<String, dynamic>>[_gradePayload('高等数学', '90')],
      ),
      second.writeGrades(
        year: '2026',
        semester: 12,
        grades: <Map<String, dynamic>>[_gradePayload('概率论', '91')],
      ),
    ]);

    final snapshot = await first.readSnapshot();
    expect(snapshot?.terms.keys, containsAll(<String>['2025_3', '2026_12']));
  });

  test('未知课表版本拒绝写入课程且保留原密文', () async {
    final vault = createVault('app-user-a');
    final store = ScheduleCacheStore(
      appUserId: 'app-user-a',
      sourceAccountId: '20240001',
      snapshotStore: vault,
    );
    await vault.write(
      type: PersonalDataType.schedule,
      schemaVersion: 99,
      sourceSystem: 'edu',
      sourceAccountId: '20240001',
      payload: <String, dynamic>{'terms': <String, dynamic>{}},
    );
    final fileKey =
        files.key(vault.accountFingerprint, PersonalDataType.schedule);
    final before = List<int>.from(files.values[fileKey]!);

    await expectLater(
      store.writeCourses(
        year: '2026',
        semester: 3,
        courses: <Map<String, dynamic>>[_coursePayload(name: '离散数学')],
      ),
      throwsA(isA<PersonalSnapshotStoreException>()),
    );

    expect(files.values[fileKey], orderedEquals(before));
  });

  test('未知课表版本拒绝写入学期起始日且保留原密文', () async {
    final vault = createVault('app-user-a');
    final store = ScheduleCacheStore(
      appUserId: 'app-user-a',
      sourceAccountId: '20240001',
      snapshotStore: vault,
    );
    await vault.write(
      type: PersonalDataType.schedule,
      schemaVersion: 99,
      sourceSystem: 'edu',
      sourceAccountId: '20240001',
      payload: <String, dynamic>{'terms': <String, dynamic>{}},
    );
    final fileKey =
        files.key(vault.accountFingerprint, PersonalDataType.schedule);
    final before = List<int>.from(files.values[fileKey]!);

    await expectLater(
      store.writeSemesterStart(
        year: '2026',
        semester: 3,
        semesterStart: DateTime.utc(2026, 9, 7),
      ),
      throwsA(isA<PersonalSnapshotStoreException>()),
    );

    expect(files.values[fileKey], orderedEquals(before));
  });

  test('未知成绩版本拒绝写入成绩且保留原密文', () async {
    final vault = createVault('app-user-a');
    final store = AcademicCacheStore(
      appUserId: 'app-user-a',
      sourceAccountId: '20240001',
      snapshotStore: vault,
    );
    await vault.write(
      type: PersonalDataType.academic,
      schemaVersion: 99,
      sourceSystem: 'edu',
      sourceAccountId: '20240001',
      payload: <String, dynamic>{
        'grade_terms': <String, dynamic>{},
        'academic_situation': null,
      },
    );
    final fileKey =
        files.key(vault.accountFingerprint, PersonalDataType.academic);
    final before = List<int>.from(files.values[fileKey]!);

    await expectLater(
      store.writeGrades(
        year: '2026',
        semester: 3,
        grades: <Map<String, dynamic>>[_gradePayload('离散数学', '90')],
      ),
      throwsA(isA<PersonalSnapshotStoreException>()),
    );

    expect(files.values[fileKey], orderedEquals(before));
  });

  test('未知成绩版本拒绝写入学业情况且保留原密文', () async {
    final vault = createVault('app-user-a');
    final store = AcademicCacheStore(
      appUserId: 'app-user-a',
      sourceAccountId: '20240001',
      snapshotStore: vault,
    );
    await vault.write(
      type: PersonalDataType.academic,
      schemaVersion: 99,
      sourceSystem: 'edu',
      sourceAccountId: '20240001',
      payload: <String, dynamic>{
        'grade_terms': <String, dynamic>{},
        'academic_situation': null,
      },
    );
    final fileKey =
        files.key(vault.accountFingerprint, PersonalDataType.academic);
    final before = List<int>.from(files.values[fileKey]!);

    await expectLater(
      store.writeAcademicSituation(
        data: <String, dynamic>{'success': true, 'total_courses': 1},
      ),
      throwsA(isA<PersonalSnapshotStoreException>()),
    );

    expect(files.values[fileKey], orderedEquals(before));
  });
}

Map<String, dynamic> _coursePayload({
  required String name,
  String? teacher,
}) {
  return <String, dynamic>{
    'id': 1,
    'course_code': 'CODE-1',
    'name': name,
    'teacher': teacher,
    'location': 'A101',
    'color': '#6366F1',
    'weekday': 1,
    'start_section': 1,
    'end_section': 2,
    'weeks': <int>[1, 2, 3],
    'note': null,
  };
}

Map<String, dynamic> _gradePayload(String name, String grade) {
  return <String, dynamic>{
    'name': name,
    'grade': grade,
    'credits': 3,
    'gpa': 4.0,
    'is_degree': true,
  };
}
