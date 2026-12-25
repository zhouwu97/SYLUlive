import 'package:shenliyuan/widgets/app_bottom_sheet.dart';
import 'package:flutter/material.dart';
import 'package:timetable/timetable_sheets.dart' as shared;

import '../../../models/schedule/meeting.dart';
import '../../../models/schedule/schedule_override.dart';
import '../../../providers/course_schedule_provider.dart';
import '../../../widgets/course/client_timetable_theme.dart';

class CourseAdjustmentSheet extends StatefulWidget {
  const CourseAdjustmentSheet({
    super.key,
    required this.course,
    required this.provider,
    required this.currentAcademicWeek,
    this.existingOverride,
  });

  final CourseBlock course;
  final CourseScheduleProvider provider;
  final int currentAcademicWeek;
  final ScheduleOverride? existingOverride;

  static Future<bool?> show(
    BuildContext context, {
    required CourseBlock course,
    required CourseScheduleProvider provider,
    required int currentAcademicWeek,
    ScheduleOverride? existingOverride,
  }) =>
      showAppModalBottomSheet<bool>(
        context: context,
        isScrollControlled: true,
        isDismissible: false,
        enableDrag: false,
        backgroundColor: Colors.transparent,
        builder: (_) => CourseAdjustmentSheet(
          course: course,
          provider: provider,
          currentAcademicWeek: currentAcademicWeek,
          existingOverride: existingOverride,
        ),
      );

  @override
  State<CourseAdjustmentSheet> createState() => _CourseAdjustmentSheetState();
}

class _CourseAdjustmentSheetState extends State<CourseAdjustmentSheet> {
  CourseScheduleProvider get _provider => widget.provider;

  (int, String?, String) get _currentScope => (
        _provider.contextGeneration,
        _provider.sessionKey,
        _provider.currentTerm.id
      );

  late final _scope = _currentScope;
  late final _totalTeachingWeeks = _provider.currentTerm.maxWeek;
  late final Meeting? _base = _provider.baseSchedule
      .where((course) => course.courseKey == widget.course.courseKey)
      .expand((course) => course.meetings)
      .where((meeting) => meeting.meetingKey == widget.course.meetingKey)
      .firstOrNull;

  Future<void> _save(
    shared.CourseAdjustmentDraft draft,
    bool timeChanged,
    bool roomChanged,
    bool replaceSameCourse,
    bool allowConflict,
  ) async {
    final base = _base!;
    final course = widget.course;
    final overrideId = widget.existingOverride?.id ?? course.overrideId;
    final courseKey = course.courseKey ?? 'edu:course:${course.name}';
    final meetingKey =
        course.meetingKey ?? 'm_${course.weekday}_${course.startSection}';
    final snapshot = widget.existingOverride?.sourceSnapshotHash ??
        base.computeSnapshotHash();
    final room = draft.target.newRoom?.trim() ?? '';

    if (timeChanged) {
      await _provider.createRescheduleOverride(
        overrideId: overrideId,
        courseKey: courseKey,
        meetingKey: meetingKey,
        affectedWeeks: draft.affectedWeeks,
        weekOffset: draft.weekOffset,
        replaceSameCourse: replaceSameCourse,
        toWeekday: draft.target.weekday,
        toStartSection: draft.target.startSection,
        toEndSection: draft.target.endSection,
        toRoom: roomChanged ? room : null,
        sourceSnapshotHash: snapshot,
        fromWeekday: base.weekday,
        fromStartSection: base.startSection,
        fromEndSection: base.endSection,
        fromRoom: base.room,
        allowConflict: allowConflict,
      );
    } else {
      await _provider.createChangeRoomOverride(
        overrideId: overrideId,
        courseKey: courseKey,
        meetingKey: meetingKey,
        affectedWeeks: draft.affectedWeeks,
        toRoom: room,
        sourceSnapshotHash: snapshot,
        fromRoom: base.room,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final scope = _scope;
    final course = widget.course;
    return ClientTimetableTheme(
      child: shared.CourseAdjustmentSheet(
        course: course,
        currentAcademicWeek: widget.currentAcademicWeek,
        existingOverride: widget.existingOverride,
        baseMeeting: _base,
        totalTeachingWeeks: _totalTeachingWeeks,
        isCurrent: () => _currentScope == scope,
        preview: (draft) => _provider.previewReschedule(
          courseKey: course.courseKey ?? '',
          meetingKey: course.meetingKey ?? '',
          toWeekday: draft.target.weekday,
          toStartSection: draft.target.startSection,
          toEndSection: draft.target.endSection,
          affectedWeeks: draft.affectedWeeks,
          weekOffset: draft.weekOffset,
          overrideId: widget.existingOverride?.id ?? course.overrideId,
        ),
        onSave: _save,
      ),
    );
  }
}
