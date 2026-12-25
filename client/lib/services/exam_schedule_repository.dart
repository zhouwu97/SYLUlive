import 'dart:convert';

import 'package:flutter/foundation.dart';

import '../models/exam_schedule.dart';
import 'package:shenliyuan/platform/contracts/preferences_store.dart';

/// 统一管理考试页与其它校园页面共享的本地考试安排。
class ExamScheduleRepository {
  static String currentSemester(DateTime now) {
    final year = now.year;
    if (now.month >= 8) {
      return '$year-${year + 1}-01';
    } else if (now.month == 1) {
      return '${year - 1}-$year-01';
    } else {
      return '${year - 1}-$year-02';
    }
  }

  static const localExamsKey = 'local_exams';
  static Future<void>? _pendingWrite;

  // 换号清理与保存共用串行边界，防止旧写入在清理后复活；空闲时不持有会话 Future。
  Future<T> _write<T>(Future<T> Function() action) {
    final previous = _pendingWrite;
    final result = previous == null
        ? Future<T>.sync(action)
        : previous.then((_) => action());
    late final Future<void> tail;
    void complete() {
      if (identical(_pendingWrite, tail)) _pendingWrite = null;
    }

    tail = result.then<void>((_) => complete(),
        onError: (Object _, StackTrace __) => complete());
    _pendingWrite = tail;
    return result;
  }

  /// 考试安排有增删改时加一，课表据此刷新。
  static final changes = ValueNotifier<int>(0);
  static List<ExamModel> _school = const [];
  static List<ExamModel> get school => _school;
  static set school(List<ExamModel> value) {
    if (value.isEmpty && _school.isEmpty) return;
    _school = value;
    changes.value++;
  }

  static List<ExamModel> combine(List<ExamModel> manual) => [
        ...manual,
        for (final item in school)
          if (!manual.any(item.matches)) item,
      ]..sort((a, b) => a.startTime.compareTo(b.startTime));

  Future<List<ExamModel>> load() async {
    await _pendingWrite;
    return combine(await _read());
  }

  Future<List<ExamModel>> _read() async {
    final preferences = await AppPreferencesStore.getInstance();
    final encoded = preferences.getString(localExamsKey);
    if (encoded == null || encoded.isEmpty) return const [];

    try {
      final decoded = jsonDecode(encoded);
      if (decoded is! List) return const [];

      final exams = <ExamModel>[];
      for (final item in decoded) {
        if (item is! Map) continue;
        try {
          exams.add(ExamModel.fromJson(Map<String, dynamic>.from(item)));
        } on FormatException {
          // 忽略损坏的单条记录，避免其余导入安排无法展示。
        }
      }
      exams.sort((left, right) => left.startTime.compareTo(right.startTime));
      return exams;
    } on FormatException {
      return const [];
    }
  }

  Future<void> save(List<ExamModel> exams) =>
      _write(() => _persist(exams.where((e) => e.schoolId == null).toList()));

  Future<void> _persist(List<ExamModel> exams) async {
    final preferences = await AppPreferencesStore.getInstance();
    final encoded = jsonEncode(exams.map((exam) => exam.toJson()).toList());
    final previous = preferences.getString(localExamsKey);
    try {
      if (!await preferences.setString(localExamsKey, encoded)) {
        throw StateError('考试保存失败');
      }
      changes.value++;
    } catch (_) {
      // shared_preferences 先改缓存再写盘；失败的缓存会让下次确认误判为重复。
      if (previous != encoded &&
          preferences.getString(localExamsKey) == encoded) {
        if (previous == null) {
          await preferences.remove(localExamsKey);
        } else {
          await preferences.setString(localExamsKey, previous);
        }
      }
      rethrow;
    }
  }

  Future<int> addRecognized(List<ExamModel> exams,
          {required bool Function() isCurrent}) =>
      _write(() async {
        final current = (await _read()).toList();
        if (!isCurrent()) throw StateError('考试导入会话已变化');
        var added = 0;
        for (final exam in exams) {
          if (current.any((saved) =>
              saved.name == exam.name && saved.startTime == exam.startTime)) {
            continue;
          }
          current.add(exam);
          added++;
        }
        if (added > 0) {
          current.sort((a, b) => a.startTime.compareTo(b.startTime));
          await _persist(current);
        }
        return added;
      });

  Future<void> clear() => _write(() async {
        school = const [];
        final preferences = await AppPreferencesStore.getInstance();
        if (!await preferences.remove(localExamsKey)) {
          throw StateError('考试清理失败');
        }
        changes.value++;
      });
}
