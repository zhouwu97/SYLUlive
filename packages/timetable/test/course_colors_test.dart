import 'package:flutter_test/flutter_test.dart';
import 'package:timetable/timetable_week.dart';

void main() {
  test('颜色够用时每门课不同色，与课程顺序无关；用完后平均重复', () {
    final names = [for (var i = 0; i < 8; i++) '课程$i'];
    final slots = assignCourseColorSlots(names, 8);
    expect(slots.values.toSet().length, 8);
    expect(assignCourseColorSlots(names.reversed, 8), slots);

    final many =
        assignCourseColorSlots([for (var i = 0; i < 16; i++) '课程$i'], 8);
    for (var slot = 0; slot < 8; slot++) {
      expect(many.values.where((value) => value == slot).length, 2);
    }
  });
}
