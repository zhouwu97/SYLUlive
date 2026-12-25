import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shenliyuan/models/exam_schedule.dart';
import 'package:shenliyuan/theme/app_theme.dart';
import 'package:shenliyuan/widgets/course/client_timetable_theme.dart';
import 'package:shenliyuan/widgets/course/week_exam_events.dart';
import 'package:timetable/timetable_core.dart';
import 'package:timetable/timetable_week.dart';

import '../../helpers/load_test_fonts.dart';

void main() {
  final semesterStart = DateTime(2026, 8, 31);
  ExamModel exam(String name, int day, String start, String end) => ExamModel(
        name: name,
        startTime: DateTime.parse('2026-12-$day $start'),
        endTime: DateTime.parse('2026-12-$day $end'),
        location: 'A-219',
      );
  CourseBlock course(int weekday, int start, int end) => CourseBlock(
        id: weekday * 100 + start,
        name: '无线通信系统',
        courseCode: 'WX',
        color: '',
        location: 'XX-229',
        weekday: weekday,
        startSection: start,
        endSection: end,
        weeks: const [17],
      );
  List<TimetableWeekEvent> events(List<ExamModel> exams,
          [List<CourseBlock> courses = const [], VoidCallback? onTap]) =>
      weekExamEvents(exams, courses,
          semesterStart: semesterStart, slotCount: 12, onTap: onTap ?? () {});

  test('考试按时间对齐节次，课间的放到下一节，开学前的不显示', () {
    final placed = events([
      exam('概论', 27, '13:30', '15:30'),
      exam('撞课', 16, '13:00', '14:40'),
      exam('课间', 18, '09:40', '10:00'),
      ExamModel(
          name: '开学前',
          startTime: DateTime(2026, 8, 20, 8),
          endTime: DateTime(2026, 8, 20, 10),
          location: ''),
    ], [
      course(3, 6, 7)
    ]);
    expect(
      [for (final e in placed) (e.week, e.weekday, e.slot.first, e.slot.last)],
      [(17, 7, 5, 7), (16, 3, 5, 6), (16, 5, 3, 3)],
    );
  });

  testWidgets('考试显示在课表里，点开进入考试安排', (tester) async {
    await loadTestFonts();
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(393, 860);
    addTearDown(tester.view.reset);
    var taps = 0;
    final courses = [course(3, 5, 6), course(1, 7, 8)];
    final controller = PageController(initialPage: 16);
    addTearDown(controller.dispose);
    final key = GlobalKey();
    for (final dark in [false, true]) {
      await tester.pumpWidget(MaterialApp(
        theme: dark ? AppTheme.darkTheme : AppTheme.lightTheme,
        home: RepaintBoundary(
          key: key,
          child: ClientTimetableTheme(
            child: Scaffold(
              body: TimetableWeekView(
                header: const SizedBox(height: 40),
                courses: courses,
                events: events([
                  exam('习近平新时代中国特色社会主义思想概论', 27, '13:30', '15:30'),
                  exam('大学物理', 23, '13:00', '15:00'),
                ], courses, () => taps++),
                weekStart: DateTime(2026, 12, 21),
                academicWeek: 17,
                semesterStart: semesterStart,
                maxWeek: 20,
                slotCount: 12,
                controller: controller,
                onWeekSettled: () {},
                canDragWeek: true,
                onCourseTap: (_) {},
              ),
            ),
          ),
        ),
      ));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.text('考试'), findsOneWidget);
      expect(find.text('考试·撞课'), findsOneWidget);
      const output = String.fromEnvironment('SCHEDULE_QA_OUTPUT');
      if (output.isNotEmpty) {
        await tester.runAsync(() async {
          final image = await tester
              .renderObject<RenderRepaintBoundary>(find.byKey(key))
              .toImage(pixelRatio: 2);
          final data = await image.toByteData(format: ui.ImageByteFormat.png);
          await File('$output/exam_${dark ? 'dark' : 'light'}.png')
              .writeAsBytes(data!.buffer.asUint8List());
        });
      }
    }
    await tester.tap(find.textContaining('习近平'));
    await tester.tap(find.textContaining('大学物理'));
    expect(taps, 2);
  });
}
