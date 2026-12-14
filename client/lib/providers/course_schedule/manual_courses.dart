part of '../course_schedule_provider.dart';

mixin _ManualCourses on _ScheduleState {
  /// 添加自定义课程到本地缓存
  Future<CourseBlock> addCustomCourse({
    required String name,
    required int weekday,
    required int startSection,
    required int endSection,
    required int startWeek,
    required int endWeek,
    String? teacher,
    String? location,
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
        weeks: List.generate(endWeek - startWeek + 1, (i) => startWeek + i),
        teacher: teacher,
        location: location,
        note: null,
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
      _saveManualChange(generation, () {
        if (replaceIds.isNotEmpty) _removeCourses(replaceIds);
        _courses.insertAll(0, added);
      });

  /// 编辑自定义课程
  Future<CourseBlock> editCustomCourse({
    required int id,
    required String name,
    required int weekday,
    required int startSection,
    required int endSection,
    required int startWeek,
    required int endWeek,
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
    final weeks = oldWeeks.isNotEmpty &&
            oldWeeks.first == startWeek &&
            oldWeeks.last == endWeek
        ? oldWeeks
        : List.generate(endWeek - startWeek + 1, (i) => startWeek + i);

    final course = CourseBlock(
      id: oldCourse.id,
      courseCode: oldCourse.courseCode,
      name: name,
      teacher: teacher,
      location: location,
      weekday: weekday,
      startSection: startSection,
      endSection: endSection,
      weeks: weeks,
      color: oldCourse.color,
      note: note ?? oldCourse.note,
      periodOrder: oldCourse.periodOrder,
      periodLabel: oldCourse.periodLabel,
      periodLabels: oldCourse.periodLabels,
      courseKey: oldCourse.courseKey,
      meetingKey: oldCourse.meetingKey,
    );

    await _saveManualChange(generation, () => _courses[idx] = course);
    return course;
  }

  Future<void> removeCustomCourse(int courseId) async {
    final generation = _contextGeneration;
    await _ensureTrustedSourceForMutation();
    _ensureMutationGeneration(generation);
    await _saveManualChange(generation, () => _removeCourses({courseId}));
  }

  void _removeCourses(Set<int> ids) {
    _courses.removeWhere((course) => ids.contains(course.id));
    _hiddenCourseIds.addAll(ids.where((id) => id > 0));
  }

  Future<void> _saveManualChange(int generation, VoidCallback change) async {
    final previousCourses = List<CourseBlock>.from(_courses);
    final previousManual = List<Course>.from(_manualCourses);
    final previousResolved = List<ResolvedMeeting>.from(_resolvedMeetings);
    final previousHidden = Set<int>.from(_hiddenCourseIds);

    try {
      change();
      _populateManualCoursesFromBlocks(_courses.where((c) => c.id < 0));
      _syncResolvedSchedule();
      await _persistResolvedScheduleOrThrow();
      _ensureMutationGeneration(generation);

      notifyListeners();
    } catch (e) {
      if (_disposed || generation != _contextGeneration) rethrow;

      _courses = previousCourses;
      _manualCourses = previousManual;
      _resolvedMeetings = previousResolved;
      _hiddenCourseIds = previousHidden;
      _buildGrid();
      _syncWidget();
      rethrow;
    }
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
