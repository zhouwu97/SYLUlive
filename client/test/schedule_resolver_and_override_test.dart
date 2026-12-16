import 'package:flutter_test/flutter_test.dart';
import 'package:shenliyuan/models/schedule/schedule_override.dart';
import 'package:shenliyuan/platform/contracts/preferences_store.dart';
import 'package:shenliyuan/repositories/schedule_override_repository.dart';

class _ThrowingPreferencesStore extends MemoryPreferencesStore {
  bool failReads = true;

  @override
  String? getString(String key) {
    if (failReads) throw StateError('测试读取失败');
    return super.getString(key);
  }
}

void main() {
  test('调课规则读取失败不得当作空列表覆盖原有规则', () async {
    final store = _ThrowingPreferencesStore();
    const rawStored =
        '[{"id":"ov_original","semesterId":"2026_1","courseKey":"c1","meetingKey":"m1","type":"changeRoom","status":"active","affectedWeeks":[1,2],"createdAt":"2026-09-01T00:00:00.000","updatedAt":"2026-09-01T00:00:00.000"}]';
    store.failReads = false;
    await store.setString('schedule_overrides_v1_user-1_2026_1', rawStored);
    store.failReads = true;

    final repo = ScheduleOverrideRepository(() => store);
    await expectLater(
      repo.loadOverrides(semesterId: '2026_1', accountId: 'user-1'),
      throwsA(isA<ScheduleOverrideStorageException>()),
    );

    final newOverride = ScheduleOverride(
      id: 'ov_new',
      semesterId: '2026_1',
      courseKey: 'c2',
      meetingKey: 'm2',
      type: ScheduleOverrideType.changeRoom,
      status: ScheduleOverrideStatus.active,
      affectedWeeks: {3, 4},
      sourceSnapshotHash: 'hash_c2_m2',
      createdAt: DateTime(2026, 9, 14),
      updatedAt: DateTime(2026, 9, 14),
    );

    // 读取失败时 upsertOverride 必须抛出异常且不得覆盖原有存储
    await expectLater(
      repo.upsertOverride(override: newOverride, accountId: 'user-1'),
      throwsA(isA<ScheduleOverrideStorageException>()),
    );

    // 读取失败时 deleteOverride 必须抛出异常且不得覆盖原有存储
    await expectLater(
      repo.deleteOverride(
        overrideId: 'ov_original',
        semesterId: '2026_1',
        accountId: 'user-1',
      ),
      throwsA(isA<ScheduleOverrideStorageException>()),
    );

    // 验证底层存储完全未被修改
    store.failReads = false;
    expect(
      store.getString('schedule_overrides_v1_user-1_2026_1'),
      rawStored,
    );

    // 恢复正常后能够正确加载原有规则
    final restored = await repo.loadOverrides(
      semesterId: '2026_1',
      accountId: 'user-1',
    );
    expect(restored, hasLength(1));
    expect(restored.single.id, 'ov_original');
  });
}
