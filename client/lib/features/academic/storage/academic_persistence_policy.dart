import 'package:flutter/foundation.dart';
import '../domain/academic_provider.dart';

import '../../../platform/contracts/preferences_store.dart';
import '../../campus_data/storage/academic_cache_store.dart';
import '../../campus_data/storage/account_scoped_snapshot_store.dart';
import '../../campus_data/storage/schedule_cache_store.dart';
import '../../../services/course_reminder_service.dart';
import '../../../services/home_widget_service.dart';
import 'academic_storage_preferences.dart';
import 'academic_persistence_gate.dart';

typedef AcademicAuxiliaryCleanup = Future<void> Function();

/// 教务资料保存策略。
///
/// 该策略只控制成绩、课表、Profile 及相关提醒/小组件的持久化，不控制
/// 学校 Cookie，也不把服务端法律授权字段当成本机保存许可。
final class AcademicPersistencePolicy extends ChangeNotifier
    implements AcademicPersistenceGate {
  AcademicPersistencePolicy({
    required String appUserId,
    AcademicIdentityKey? identity,
    required AppPreferencesStore preferences,
    required this.academicStore,
    required this.scheduleStore,
    this.auxiliaryCleanup,
    bool supported = true,
  })  : preferences = AcademicStoragePreferences(
          appUserId: appUserId,
          identity: identity,
          store: preferences,
        ),
        _supported = supported;

  factory AcademicPersistencePolicy.forAccount({
    required String appUserId,
    required AcademicIdentityKey? identity,
    required AppPreferencesStore preferences,
    required String sourceAccountId,
    String sourceSystem = 'edu',
    AccountScopedSnapshotStore? snapshotStore,
  }) {
    final identityNamespace = identity?.storageId;
    final vault = snapshotStore ??
        AesGcmAccountScopedSnapshotStore(
          appUserId: appUserId,
          identityNamespace: identityNamespace,
        );
    return AcademicPersistencePolicy(
      appUserId: appUserId,
      identity: identity,
      preferences: preferences,
      supported: !kIsWeb,
      academicStore: AcademicCacheStore(
        appUserId: appUserId,
        sourceAccountId: sourceAccountId,
        sourceSystem: sourceSystem,
        identityNamespace: identityNamespace,
        snapshotStore: vault,
        persistenceGate: RegistryAcademicPersistenceGate(appUserId),
      ),
      scheduleStore: ScheduleCacheStore(
        appUserId: appUserId,
        sourceAccountId: sourceAccountId,
        sourceSystem: sourceSystem,
        identityNamespace: identityNamespace,
        snapshotStore: vault,
        persistenceGate: RegistryAcademicPersistenceGate(appUserId),
      ),
      auxiliaryCleanup: () => clearAuxiliaryData(identity),
    );
  }

  final AcademicStoragePreferences preferences;
  final AcademicCacheStore? academicStore;
  final ScheduleCacheStore? scheduleStore;
  final AcademicAuxiliaryCleanup? auxiliaryCleanup;
  final bool _supported;
  bool _loaded = false;

  bool get isSupported => _supported;
  @override
  bool get allowPersonalDataPersistence =>
      _supported &&
      _loaded &&
      preferences.saveAcademicData &&
      !preferences.cleanupPending;
  @override
  bool get allowPersonalDataRead => allowPersonalDataPersistence;
  @override
  bool get memoryOnly =>
      _loaded && !preferences.saveAcademicData && !preferences.cleanupPending;

  bool get saveAcademicData => preferences.saveAcademicData;
  bool get cleanupPending => preferences.cleanupPending;

  Future<void> load() async {
    if (cleanupPending) await _finishCleanup();
    _loaded = true;
    notifyListeners();
  }

  Future<void> enable() async {
    if (!_supported) throw StateError('当前平台不支持本机教务资料保险箱');
    if (cleanupPending) throw StateError('请先完成上次教务资料清理');
    await preferences.setSaveAcademicData(true);
    await preferences.markMigrated();
    _loaded = true;
    AcademicPersistenceRegistry.set(
      preferences.appUserId,
      enabled: true,
    );
    notifyListeners();
  }

  Future<void> disableAndClear() async {
    _loaded = false;
    AcademicPersistenceRegistry.set(preferences.appUserId, enabled: false);
    try {
      // 进程可以在任意一次删除后终止。先记录清理意图，最后一步才移除。
      await preferences.setCleanupPending(true);
      await _finishCleanup();
      _loaded = true;
      AcademicPersistenceRegistry.set(
        preferences.appUserId,
        enabled: false,
        memoryOnly: true,
      );
    } finally {
      notifyListeners();
    }
  }

  Future<void> _finishCleanup() async {
    await academicStore?.clearAll();
    await scheduleStore?.clearAll();
    await auxiliaryCleanup?.call();
    await preferences.setSaveAcademicData(false);
    await preferences.markMigrated();
    await preferences.setCleanupPending(false);
  }

  Future<void> clearAcademicData() => disableAndClear();

  Future<void> close() async {
    await academicStore?.close();
    await scheduleStore?.close();
  }

  /// 清理教务相关的小组件数据（课表、考试）和提醒。
  static Future<void> clearAuxiliaryData(
      [AcademicIdentityKey? identity]) async {
    if (identity != null) {
      await HomeWidgetService.clearCourseDataForIdentity(identity,
          includeLegacy: true);
      await HomeWidgetService.clearExamDataForIdentity(identity,
          includeLegacy: true);
      await CourseReminderService.instance
          .cancelCourseReminders(identity: identity);
      return;
    }
    await HomeWidgetService.clearCourseData();
    await HomeWidgetService.clearExamData();
    await CourseReminderService.instance.cancelCourseReminders();
  }
}
