import '../../theme/sheet_handle.dart';
import 'package:timetable/timetable_theme.dart';
import 'package:flutter/material.dart';
import 'course_preview_tile.dart';
import '../../theme/app_icons.dart';

class CoursePreviewSheet extends StatelessWidget {
  final List<Map<String, dynamic>> courses;
  final String termTitle;

  const CoursePreviewSheet({
    super.key,
    required this.courses,
    required this.termTitle,
  });

  static Future<bool?> show(
    BuildContext context, {
    required List<Map<String, dynamic>> courses,
    required String termTitle,
  }) {
    return showTimetableSheet<bool>(
      context: context,
      isScrollControlled: true,
      builder: (context) => CoursePreviewSheet(
        courses: courses,
        termTitle: termTitle,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;

    // 按星期分组
    final Map<int, List<Map<String, dynamic>>> grouped = {};
    for (var c in courses) {
      final wd = CoursePreviewFields.weekDay(c);
      grouped.putIfAbsent(wd, () => []).add(c);
    }

    // 排序
    for (var list in grouped.values) {
      list.sort((a, b) {
        final ta = CoursePreviewFields.startSection(a);
        final tb = CoursePreviewFields.startSection(b);
        return ta.compareTo(tb);
      });
    }

    final sortedKeys = grouped.keys.toList()..sort();
    final courseDayCount =
        sortedKeys.where((day) => day >= 1 && day <= 7).length;
    final invalidCoordinateCount = courses
        .where((course) => !CoursePreviewFields.hasValidCoordinate(course))
        .length;
    final weekNames = ['一', '二', '三', '四', '五', '六', '日'];

    return TimetableSurface(
      followCardOpacity: false,
      height: MediaQuery.of(context).size.height * 0.85,
      decoration: BoxDecoration(
        color: TimetableColors.of(context).background,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
      ),
      child: Column(
        children: [
          const AppSheetHandle(margin: EdgeInsets.symmetric(vertical: 12)),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 8),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        termTitle,
                        style: TextStyle(
                          fontSize: 18,
                          fontWeight: FontWeight.bold,
                          color: TimetableColors.of(context).textPrimary,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        '共 ${courses.length} 门课 · $courseDayCount 个上课日'
                        '${invalidCoordinateCount == 0 ? '' : ' · $invalidCoordinateCount 门课程缺少有效排课坐标'}',
                        style: TextStyle(
                          fontSize: 13,
                          color: TimetableColors.of(context).textSecondary,
                        ),
                      ),
                    ],
                  ),
                ),
                IconButton(
                  icon: Icon(AppIcons.close,
                      color: TimetableColors.of(context).textSecondary),
                  onPressed: () => Navigator.pop(context),
                ),
              ],
            ),
          ),
          Expanded(
            child: courses.isEmpty
                ? Center(
                    child: Text('暂无课程，尝试重新获取',
                        style: TextStyle(
                            color: TimetableColors.of(context).textSecondary)))
                : ListView.builder(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 24, vertical: 8),
                    itemCount: sortedKeys.length,
                    itemBuilder: (context, index) {
                      final wd = sortedKeys[index];
                      final list = grouped[wd]!;

                      return Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Padding(
                            padding: const EdgeInsets.only(top: 8, bottom: 12),
                            child: Text(
                              wd >= 1 && wd <= 7
                                  ? '周${weekNames[wd - 1]}'
                                  : '星期未知',
                              style: TextStyle(
                                fontSize: 16,
                                fontWeight: FontWeight.bold,
                                color: TimetableColors.of(context).textPrimary,
                              ),
                            ),
                          ),
                          ...list.map((c) =>
                              CoursePreviewTile(course: c, isDark: isDark)),
                        ],
                      );
                    },
                  ),
          ),
          SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: ElevatedButton(
                onPressed: courses.isEmpty
                    ? null
                    : () {
                        Navigator.pop(context, true);
                      },
                style: ElevatedButton.styleFrom(
                  backgroundColor: TimetableColors.of(context).primaryFill,
                  foregroundColor: TimetableColors.of(context).onPrimaryFill,
                  elevation: 0,
                  minimumSize: const Size(double.infinity, 50),
                ),
                child: const Text(
                  '导入到课表',
                  style: TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
