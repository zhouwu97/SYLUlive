import 'dart:math' as math;

import '../sheet_parts.dart';
import '../week_header.dart';
import 'package:timetable/timetable_theme.dart';
import 'package:timetable/timetable_core.dart';
import 'package:flutter/material.dart';

/// 调课第二步：选择目标时间
class SelectTimeSheet extends StatefulWidget {
  final CourseBlock course;
  final Set<int> affectedWeeks;
  final int? initialWeekday;
  final int? initialStartSection;
  final int? initialEndSection;
  final String? initialRoom;
  final int initialWeekOffset;
  final int totalTeachingWeeks;
  final VoidCallback? onBack;
  final VoidCallback? onClose;
  final void Function(int weekday, int startSection, int endSection,
      String? newRoom, int weekOffset) onNext;

  const SelectTimeSheet({
    super.key,
    required this.course,
    required this.affectedWeeks,
    this.initialWeekday,
    this.initialStartSection,
    this.initialEndSection,
    this.initialRoom,
    this.initialWeekOffset = 0,
    this.totalTeachingWeeks = 20,
    this.onBack,
    this.onClose,
    required this.onNext,
  });

  static Future<
      ({
        int weekday,
        int startSection,
        int endSection,
        String? newRoom,
        int weekOffset
      })?> show(
    BuildContext context, {
    required CourseBlock course,
    required Set<int> affectedWeeks,
    int? initialWeekday,
    int? initialStartSection,
    int? initialEndSection,
    String? initialRoom,
    int initialWeekOffset = 0,
    int totalTeachingWeeks = 20,
  }) {
    return showTimetableSheet<
        ({
          int weekday,
          int startSection,
          int endSection,
          String? newRoom,
          int weekOffset
        })>(
      context: context,
      isScrollControlled: true,
      builder: (ctx) => SelectTimeSheet(
        course: course,
        affectedWeeks: affectedWeeks,
        initialWeekday: initialWeekday,
        initialStartSection: initialStartSection,
        initialEndSection: initialEndSection,
        initialRoom: initialRoom,
        initialWeekOffset: initialWeekOffset,
        totalTeachingWeeks: totalTeachingWeeks,
        onNext: (weekday, start, end, room, offset) {
          Navigator.pop(ctx, (
            weekday: weekday,
            startSection: start,
            endSection: end,
            newRoom: room,
            weekOffset: offset,
          ));
        },
      ),
    );
  }

  @override
  State<SelectTimeSheet> createState() => _SelectTimeSheetState();
}

class _SelectTimeSheetState extends State<SelectTimeSheet> {
  int _selectedWeekday = 1;
  int _selectedStartSection = 1;
  int _selectedEndSection = 2;
  late int _weekOffset;
  late TextEditingController _roomController;

  @override
  void initState() {
    super.initState();
    final first = widget.affectedWeeks.reduce((a, b) => a < b ? a : b);
    final last = widget.affectedWeeks.reduce((a, b) => a > b ? a : b);
    _weekOffset = widget.initialWeekOffset
        .clamp(1 - first, widget.totalTeachingWeeks - last);
    _selectedWeekday = widget.initialWeekday ?? widget.course.weekday;
    _selectedStartSection =
        widget.initialStartSection ?? widget.course.startSection;
    _selectedEndSection = widget.initialEndSection ?? widget.course.endSection;
    _roomController = TextEditingController(
        text: widget.initialRoom ?? widget.course.location ?? '');
  }

  @override
  void dispose() {
    _roomController.dispose();
    super.dispose();
  }

  Future<void> _pickWeek(List<int> weeks) async {
    final first = 1 - weeks.first;
    final last = widget.totalTeachingWeeks - weeks.last;
    final picked = await showSheetWheel(context, '调到哪一周', columns: [
      [
        for (var offset = first; offset <= last; offset++)
          '${_format([
                for (final week in weeks) week + offset
              ])}${offset == 0 ? '（不变）' : ''}',
      ],
    ], initial: [
      _weekOffset - first
    ]);
    if (picked != null && mounted) {
      setState(() => _weekOffset = first + picked.first);
    }
  }

  static String _format(List<int> weeks) =>
      WeekFormatter.format(weeks, prefixWithDi: true);

  @override
  Widget build(BuildContext context) {
    final tokens = TimetableColors.of(context);
    final course = widget.course;
    final weeks = widget.affectedWeeks.toList()..sort();
    final small = TextStyle(fontSize: 13, color: tokens.textSecondary);

    return SheetFrame(
      header: SheetHeader(
        title: '调整课程安排',
        subtitle: '第 2 步，共 3 步',
        cancelLabel: '上一步',
        onCancel: widget.onBack ?? () => Navigator.pop(context),
        action: '取消',
        strongAction: false,
        onAction: widget.onClose ?? () => Navigator.pop(context),
      ),
      actions: [
        SheetPrimaryButton(
          '下一步：冲突检查与确认',
          onPressed: () {
            final room = _roomController.text.trim();
            widget.onNext(
              _selectedWeekday,
              _selectedStartSection,
              _selectedEndSection,
              room.isNotEmpty ? room : null,
              _weekOffset,
            );
          },
        ),
      ],
      children: [
        SheetCourseTitle(
          course,
          child: Text(
            '原时间：${_format(weeks)} 周${timetableWeekdayNames[course.weekday - 1]} '
            '第${course.startSection}-${course.endSection}节',
            style: small,
          ),
        ),
        SheetGroup(
          title: '新时间',
          footer: weeks.length > 1 ? '选中的几周一起平移，间隔不变。' : null,
          children: [
            SheetRow(
              key: const ValueKey('reschedule-target-week'),
              title: '周次',
              value:
                  '${_format([for (final week in weeks) week + _weekOffset])}'
                  '${_weekOffset == 0 ? '（不变）' : ''}',
              onTap: () => _pickWeek(weeks),
            ),
            SheetRow(
              title: '星期',
              value: '周${timetableWeekdayNames[_selectedWeekday - 1]}',
              onTap: () async {
                final picked = await showSheetWheel(context, '星期', columns: [
                  [for (final day in timetableWeekdayNames) '周$day'],
                ], initial: [
                  _selectedWeekday - 1
                ]);
                if (picked != null && mounted) {
                  setState(() => _selectedWeekday = picked.first + 1);
                }
              },
            ),
            SheetRow(
              title: '节次',
              value: '第 ${_selectedStartSection == _selectedEndSection ? _selectedStartSection : '$_selectedStartSection–$_selectedEndSection'} 节',
              valueNote:
                  sectionClock(_selectedStartSection, _selectedEndSection),
              onTap: () async {
                // 研究生课表可能超过本科 12 节。
                final picked = await showSectionWheel(context,
                    maxSection: math.max(12, course.endSection),
                    start: _selectedStartSection,
                    end: _selectedEndSection);
                if (picked != null && mounted) {
                  setState(() {
                    _selectedStartSection = picked.start;
                    _selectedEndSection = picked.end;
                  });
                }
              },
            ),
          ],
        ),
        SheetGroup(
          title: '教室',
          children: [
            TextField(
              controller: _roomController,
              style: TextStyle(fontSize: 16, color: tokens.textPrimary),
              decoration: InputDecoration(
                hintText: '可选，如：XX-430',
                hintStyle: TextStyle(color: tokens.textTertiary),
                border: InputBorder.none,
                enabledBorder: InputBorder.none,
                focusedBorder: InputBorder.none,
                filled: false,
                isDense: true,
                contentPadding:
                    const EdgeInsets.symmetric(horizontal: 16, vertical: 15),
              ),
            ),
          ],
        ),
      ],
    );
  }
}
