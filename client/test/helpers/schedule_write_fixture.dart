import 'dart:async';
import 'dart:typed_data';
import 'package:shenliyuan/features/academic/storage/academic_persistence_gate.dart';
import 'package:shenliyuan/features/academic/domain/academic_provider.dart';
import 'package:shenliyuan/features/campus_data/storage/account_scoped_snapshot_store.dart';
import 'package:shenliyuan/features/campus_data/storage/personal_snapshot_models.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shenliyuan/providers/course_schedule_provider.dart';
import 'package:shenliyuan/platform/contracts/preferences_store.dart';
import 'personal_snapshot_test_fakes.dart';

class ControlledScheduleFiles extends MemoryPersonalSnapshotFileBackend {
  Completer<bool>? pending;
  int writes = 0;
  final started = Completer<void>();

  @override
  Future<void> write({
    required String accountHash,
    required PersonalDataType type,
    required Uint8List bytes,
  }) async {
    writes++;
    if (pending != null) {
      if (!started.isCompleted) started.complete();
      if (!await pending!.future) throw StateError('写入失败');
    }
    await super.write(accountHash: accountHash, type: type, bytes: bytes);
  }
}

Future<CourseScheduleProvider> connectedScheduleProvider(
    ControlledScheduleFiles files) async {
  final preferences = await AppPreferencesStore.getInstance();
  const identity = AcademicIdentityKey(
    appUserId: '1001',
    providerId: AcademicProviderId.syluUndergraduate,
    studentId: '2403130233',
  );
  await preferences.setBool(
      'academic_lifecycle_${identity.storageId}_connected', true);
  AcademicPersistenceRegistry.set('1001', enabled: true);
  addTearDown(() => AcademicPersistenceRegistry.clear('1001'));
  final provider = CourseScheduleProvider(
    null,
    (appUserId) => AesGcmAccountScopedSnapshotStore(
      appUserId: appUserId,
      secureStore: MemoryPersonalSnapshotSecureStore(),
      fileBackend: files,
      randomBytes: IncrementingRandomBytes().call,
    ),
  );
  addTearDown(provider.dispose);
  provider.syncSessionContext('1001', '2403130233');
  await provider.retryLocalRestore();
  return provider;
}
