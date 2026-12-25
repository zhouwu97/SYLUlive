part of '../course_schedule_provider.dart';

mixin _ManualCourses on _ScheduleState {
  /// 添加自定义课程到本地缓存；单双周等不连续的安排用 [weeks] 逐周给出。
  Future<CourseBlock> addCustomCourse({
    required String name,
    required int weekday,
    required int startSection,
    required int endSection,
    required int startWeek,
    required int endWeek,
    List<int>? weeks,
    String? teacher,
    String? location,
    String? note,
  }) async {
    final generation = _contextGeneration;
    await _ensureTrustedSourceForMutation();
    _ensureMutationGeneration(generation);
    _validateManualCourse(
        name, weekday, startSection, endSection, startWeek, endWeek);
    final course = _newCustomCourse(
      (
        name: name,
        weekday: weekday,
        startSection: startSection,
        endSection: endSection,
        weeks: weeks ??
            List.generate(endWeek - startWeek + 1, (i) => startWeek + i),
        teacher: teacher,
        location: location,
        note: note,
      ),
      DateTime.now().millisecondsSinceEpoch * 100 + _courses.length,
    );
    await _saveNewCustomCourses([course], generation);
    return course;
  }

  /// 同一批识别结果复用自定义课程的加密快照，只写一次。
  Future<List<CourseBlock>> importCustomCourses(
    List<CustomCourseDraft> drafts, {
    required bool Function() isCurrent,
    Set<int> replaceIds = const {},
  }) async {
    final generation = _contextGeneration;
    await _ensureTrustedSourceForMutation();
    _ensureMutationGeneration(generation);
    if (!isCurrent()) throw StateError('账号或学期已切换，请重新打开课表导入');

    final spacing = RegExp(r'\s+');
    String key(String? value) =>
        (value ?? '').replaceAll(spacing, '').toLowerCase();
    final added = <CourseBlock>[];
    final retained =
        _courses.where((course) => !replaceIds.contains(course.id));
    final firstId =
        DateTime.now().millisecondsSinceEpoch * 100 + _courses.length;
    for (final draft in drafts) {
      final weeks = draft.weeks.toSet();
      final name = key(draft.name);
      final location = key(draft.location);
      // 逐周去重，原课或本批已有同一安排时只补剩余周次。
      for (final course in retained.followedBy(added)) {
        if (key(course.name) != name ||
            course.weekday != draft.weekday ||
            course.startSection != draft.startSection ||
            course.endSection != draft.endSection ||
            key(course.location) != location) {
          continue;
        }
        if (course.weeks.isEmpty) {
          weeks.clear();
          break;
        }
        weeks.removeAll(course.weeks);
      }
      if (weeks.isEmpty) continue;
      added.add(_newCustomCourse(
        (
          name: draft.name,
          weekday: draft.weekday,
          startSection: draft.startSection,
          endSection: draft.endSection,
          weeks: weeks.toList()..sort(),
          teacher: draft.teacher,
          location: draft.location,
          note: draft.note,
        ),
        firstId + added.length,
      ));
    }
    if (added.isNotEmpty) {
      await _saveNewCustomCourses(added, generation, replaceIds: replaceIds);
    }
    return added;
  }

  CourseBlock _newCustomCourse(CustomCourseDraft draft, int id) {
    final newId = -id;
    return CourseBlock(
      id: newId,
      courseCode: 'CUSTOM',
      name: draft.name,
      teacher: draft.teacher,
      location: draft.location,
      weekday: draft.weekday,
      startSection: draft.startSection,
      endSection: draft.endSection,
      weeks: draft.weeks,
      note: draft.note,
      color: _colorPool[
          deterministicCourseColorIndex(draft.name, _colorPool.length)],
      courseKey: 'manual:${currentTerm.id}:$newId',
      meetingKey: 'manual:${currentTerm.id}:$newId:meeting',
    );
  }

  Future<void> _saveNewCustomCourses(List<CourseBlock> added, int generation,
          {Set<int> replaceIds = const {}}) =>
      _saveManualChange(generation, (draft) {
        draft.removeWhere((c) => replaceIds.contains(c.id));
        draft.insertAll(0, added);
      }, hidden: replaceIds);

  /// 编辑自定义课程
  Future<CourseBlock> editCustomCourse({
    required int id,
    required String name,
    required int weekday,
    required int startSection,
    required int endSection,
    required int startWeek,
    required int endWeek,
    List<int>? weeks,
    String? teacher,
    String? location,
    String? note,
  }) async {
    final generation = _contextGeneration;
    await _ensureTrustedSourceForMutation();
    _ensureMutationGeneration(generation);
    _validateManualCourse(
        name, weekday, startSection, endSection, startWeek, endWeek);
    final idx = _courses.indexWhere((c) => c.id == id);
    if (idx < 0) throw Exception('课程不存在');

    final oldCourse = _courses[idx];
    final oldWeeks = oldCourse.weeks;
    final newWeeks = weeks ??
        (oldWeeks.isNotEmpty &&
            oldWeeks.first == startWeek &&
            oldWeeks.last == endWeek
        ? oldWeeks
        : List.generate(endWeek - startWeek + 1, (i) => startWeek + i));

    final course = CourseBlock(
      id: oldCourse.id,
      courseCode: oldCourse.courseCode,
      name: name,
      teacher: teacher,
      location: location,
      weekday: weekday,
      startSection: startSection,
      endSection: endSection,
      weeks: newWeeks,
      color: oldCourse.color,
      note: note ?? oldCourse.note,
      periodOrder: oldCourse.periodOrder,
      periodLabel: oldCourse.periodLabel,
      periodLabels: oldCourse.periodLabels,
      courseKey: oldCourse.courseKey,
      meetingKey: oldCourse.meetingKey,
    );

    await _saveManualChange(generation, (draft) => draft[idx] = course);
    return course;
  }

  Future<void> removeManualWeek(CourseBlock block, int week) async {
    final generation = _contextGeneration;
    await _ensureTrustedSourceForMutation();
    _ensureMutationGeneration(generation);
    final manual = [
      for (final c in _manualCourses)
        if (c.courseKey != block.courseKey)
          c
        else
          c.copyWith(meetings: [
            for (final m in c.meetings)
              if (m.meetingKey != block.meetingKey)
                m
              else if (m.weeks.length > 1)
                m.copyWith(weeks: m.weeks.difference({week}))
          ])
    ];
    await _commitEdit(
        _plan(manual: manual.where((c) => c.meetings.isNotEmpty).toList()),
        generation);
  }

  Future<void> removeCustomCourse(int courseId) async {
    final generation = _contextGeneration;
    await _ensureTrustedSourceForMutation();
    _ensureMutationGeneration(generation);
    await _saveManualChange(
        generation, (draft) => draft.removeWhere((c) => c.id == courseId),
        hidden: {courseId});
  }

  Future<void> _saveManualChange(
      int generation, void Function(List<CourseBlock>) change,
      {Set<int> hidden = const {}}) async {
    final draft = List<CourseBlock>.from(_courses);
    change(draft);
    final manual = _convertToCourses(
        draft.where((c) => c.id < 0), currentTerm.id,
        source: CourseSource.manual);
    await _commitEdit(
        _plan(
            manual: manual,
            hidden: {..._hiddenCourseIds, ...hidden.where((id) => id > 0)}),
        generation);
  }

  void _validateManualCourse(String name, int weekday, int start, int end,
      int startWeek, int endWeek) {
    if (name.trim().isEmpty) throw StateError('请输入课程名称');
    if (weekday < 1 ||
        weekday > 7 ||
        start < 1 ||
        end < start ||
        startWeek < 1 ||
        endWeek < startWeek ||
        endWeek > currentTerm.maxWeek) {
      throw StateError('课程时间或周次无效，请重新选择');
    }
  }
}
