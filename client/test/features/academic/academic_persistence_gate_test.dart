import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shenliyuan/features/academic/storage/academic_persistence_policy.dart';
import 'package:shenliyuan/features/academic/storage/academic_storage_preferences.dart';
import 'package:shenliyuan/features/campus_data/storage/account_scoped_snapshot_store.dart';
import 'package:shenliyuan/features/campus_data/storage/personal_snapshot_models.dart';
import 'package:shenliyuan/platform/contracts/preferences_store.dart';
import 'package:shenliyuan/providers/edu_provider.dart';

import '../../helpers/personal_snapshot_test_fakes.dart';

import 'package:shenliyuan/features/academic/storage/academic_persistence_gate.dart';

class _CleanupPreferences extends MemoryPreferencesStore {
  String? failKey;

  @override
  Future<bool> setBool(String key, bool value) async =>
      key != failKey && await super.setBool(key, value);

  @override
  Future<bool> remove(String key) async =>
      key != failKey && await super.remove(key);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('关闭保存先持久化清理标记，未能写入时不删除任何资料', () async {
    final prefs = _CleanupPreferences();
    var calls = 0;
    final policy = AcademicPersistencePolicy(
      appUserId: 'disable-save',
      preferences: prefs,
      academicStore: null,
      scheduleStore: null,
      auxiliaryCleanup: () async {
        calls++;
      },
    );
    addTearDown(() => AcademicPersistenceRegistry.clear('disable-save'));
    prefs.failKey = policy.preferences.cleanupPendingKey;
    await expectLater(policy.disableAndClear(), throwsStateError);
    expect(calls, 0);
    prefs.failKey = null;
    await policy.disableAndClear();
    expect(calls, 1);
    expect(policy.memoryOnly, isTrue);
  });

  test('重启时继续清理，失败期间禁止读写和启用，下次启动只恢复临时模式', () async {
    const user = 'resume-cleanup';
    final prefs = _CleanupPreferences();
    AppPreferencesStore.setCustomInstance(prefs);
    addTearDown(() {
      AppPreferencesStore.setCustomInstance(null);
      AcademicPersistenceRegistry.clear(user);
    });
    final settings = AcademicStoragePreferences(appUserId: user, store: prefs);
    await settings.setSaveAcademicData(true);
    await settings.setCleanupPending(true);
    final files = MemoryPersonalSnapshotFileBackend();
    final vault = AesGcmAccountScopedSnapshotStore(
      appUserId: user,
      secureStore: MemoryPersonalSnapshotSecureStore(),
      fileBackend: files,
    );
    for (final type in [PersonalDataType.academic, PersonalDataType.schedule]) {
      files.values[files.key(vault.accountFingerprint, type)] = Uint8List(1);
    }
    await prefs.setString('widget_course_data', 'course');
    await prefs.setString('widget_exam_data', 'exam');
    await prefs.setStringList('course_reminder_notification_ids', []);
    Future<void> restart() async {
      AcademicPersistenceRegistry.clear(user);
      final provider = EduProvider(Dio(), (_) => vault)..setUserId(user);
      await AcademicPersistenceRegistry.waitUntilReady(user);
      provider.dispose();
    }

    for (final key in [
      'widget_exam_data',
      'course_reminder_notification_ids',
      settings.saveDataKey!,
      settings.cleanupPendingKey!
    ]) {
      prefs.failKey = key;
      await restart();
      expect(files.values, isEmpty);
      expect(prefs.containsKey('widget_course_data'), isFalse);
      expect(settings.cleanupPending, isTrue, reason: key);
      expect(AcademicPersistenceRegistry.allowsRead(user), isFalse);
      expect(AcademicPersistenceRegistry.isMemoryOnly(user), isFalse);
      final policy = AcademicPersistencePolicy(
          appUserId: user,
          preferences: prefs,
          academicStore: null,
          scheduleStore: null);
      await expectLater(policy.enable(), throwsStateError);
    }
    prefs.failKey = null;
    await restart();
    expect(prefs.containsKey('widget_exam_data'), isFalse);
    expect(prefs.containsKey('course_reminder_notification_ids'), isFalse);
    expect(settings.cleanupPending, isFalse);
    expect(settings.saveAcademicData, isFalse);
    expect(AcademicPersistenceRegistry.isMemoryOnly(user), isTrue);
  });
  test('Registry 未初始化时默认拒绝读写', () {
    const userId = 'unknown-academic-user';
    AcademicPersistenceRegistry.clear(userId);
    const gate = RegistryAcademicPersistenceGate(userId);

    expect(gate.allowPersonalDataPersistence, isFalse);
    expect(gate.allowPersonalDataRead, isFalse);
  });

  test('Registry 明确启用后允许读写', () {
    const userId = 'enabled-academic-user';
    AcademicPersistenceRegistry.set(userId, enabled: true);
    addTearDown(() => AcademicPersistenceRegistry.clear(userId));
    const gate = RegistryAcademicPersistenceGate(userId);

    expect(gate.allowPersonalDataPersistence, isTrue);
    expect(gate.allowPersonalDataRead, isTrue);
  });
}
