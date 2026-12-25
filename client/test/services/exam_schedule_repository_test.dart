import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:shenliyuan/models/exam_schedule.dart';
import 'package:shenliyuan/platform/contracts/preferences_store.dart';
import 'package:shenliyuan/services/exam_schedule_repository.dart';

void main() {
  test('教务与手动考试只折叠相同安排，变更考场后分别显示且不写回手动列表', () async {
    AppPreferencesStore.setCustomInstance(MemoryPreferencesStore());
    addTearDown(() {
      AppPreferencesStore.setCustomInstance(null);
      ExamScheduleRepository.school = const [];
    });
    ExamModel exam(String room, [String? id]) => ExamModel(
        name: '数学',
        location: room,
        startTime: DateTime(2026, 6, 1, 8),
        endTime: DateTime(2026, 6, 1, 10),
        schoolId: id);
    final repo = ExamScheduleRepository();
    await repo.save([exam('A')]);
    ExamScheduleRepository.school = [exam('A', 'id')];
    expect(await repo.load(), hasLength(1));
    ExamScheduleRepository.school = [exam('B', 'id')];
    final combined = await repo.load();
    expect(combined.first.clashes(combined.last), isTrue);
    await repo.save(combined);
    ExamScheduleRepository.school = const [];
    expect((await repo.load()).single.location, 'A');
  });
  TestWidgetsFlutterBinding.ensureInitialized();

  test('读取考试页导入的本地考试安排', () async {
    AppPreferencesStore.setMockInitialValues({
      'local_exams': jsonEncode([
        {
          'name': '高等数学',
          'startTime': '2026-07-15T09:00:00.000',
          'endTime': '2026-07-15T11:00:00.000',
          'location': '教学楼 A101',
          'semester': '2025-2026-02',
        },
      ]),
    });

    final exams = await ExamScheduleRepository().load();

    expect(exams, hasLength(1));
    expect(exams.single.name, '高等数学');
    expect(exams.single.startTime, DateTime(2026, 7, 15, 9));
    expect(exams.single.occursOn(DateTime(2026, 7, 15)), isTrue);
    expect(exams.single.occursOn(DateTime(2026, 7, 16)), isFalse);
  });

  for (final failedWithException in [false, true]) {
    test('考试写入${failedWithException ? '抛错' : '返回失败'}后重试仍会落盘', () async {
      final store = _OptimisticExamPreferences();
      AppPreferencesStore.setCustomInstance(store);
      final repository = ExamScheduleRepository();
      ExamModel exam(String name) => ExamModel(
          name: name,
          startTime: DateTime(2027, 1, 6, 9),
          endTime: DateTime(2027, 1, 6, 11),
          location: 'A101');
      final saved = failedWithException ? [exam('原考试')] : <ExamModel>[];
      if (saved.isNotEmpty) await repository.save(saved);
      final pending = exam('新考试');
      Future<int> submit() =>
          repository.addRecognized([pending], isCurrent: () => true);

      store.onWrite = () {
        if (failedWithException) throw StateError('写入失败');
        return false;
      };
      await expectLater(submit(), throwsStateError);
      expect((await repository.load()).map((e) => e.name),
          saved.map((e) => e.name));
      expect(await submit(), 1);
      expect(store.persisted, contains(pending.name));
    });
  }

  test('AI 考试保存排队期间换号，清理结束后旧写入不能复活', () async {
    final store = _DelayedExamPreferences();
    AppPreferencesStore.setCustomInstance(store);
    final repository = ExamScheduleRepository();
    var current = true;
    final pending = repository.addRecognized([
      ExamModel(
          name: '测试考试',
          startTime: DateTime(2027, 1, 6, 9),
          endTime: DateTime(2027, 1, 6, 11),
          location: 'A101')
    ], isCurrent: () => current);
    await store.started.future;
    current = false;
    final clear = ExamScheduleRepository().clear();
    store.allow.complete();
    await pending;
    await clear;
    expect(await repository.load(), isEmpty);
    await expectLater(
        repository.addRecognized([
          ExamModel(
              name: '迟到考试',
              startTime: DateTime(2027, 1, 7, 9),
              endTime: DateTime(2027, 1, 7, 11),
              location: '')
        ], isCurrent: () => current),
        throwsStateError);
    expect(await repository.load(), isEmpty);
  });
}

class _OptimisticExamPreferences extends MemoryPreferencesStore {
  bool Function()? onWrite;
  String? persisted;

  @override
  Future<bool> setString(String key, String value) async {
    // shared_preferences 在平台返回写入结果之前已经更新 Dart 缓存。
    await super.setString(key, value);
    final result = onWrite;
    onWrite = null;
    if (result != null) return result();
    persisted = value;
    return true;
  }
}

class _DelayedExamPreferences extends MemoryPreferencesStore {
  final started = Completer<void>();
  final allow = Completer<void>();
  @override
  Future<bool> setString(String key, String value) async {
    started.complete();
    await allow.future;
    return super.setString(key, value);
  }
}
