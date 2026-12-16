import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:timetable/timetable_settings.dart' as timetable;

import '../providers/theme_provider.dart';
import '../theme/app_theme_tokens.dart';
import '../widgets/app_page_background.dart';
import '../widgets/course/client_timetable_theme.dart';

export 'package:timetable/timetable_settings.dart'
    show
        CourseScheduleSettingsCallbacks,
        CourseScheduleSettingsSnapshot,
        ScheduleColorOption;

class CourseScheduleSettingsScreen extends StatelessWidget {
  const CourseScheduleSettingsScreen({
    super.key,
    required this.initialSnapshot,
    required this.callbacks,
  });

  final timetable.CourseScheduleSettingsSnapshot initialSnapshot;
  final timetable.CourseScheduleSettingsCallbacks callbacks;

  static timetable.ScheduleColorOption? _readDisplayColor(
    BuildContext context, {
    required bool forText,
  }) {
    final theme = context.watch<ThemeProvider?>();
    return forText
        ? theme?.scheduleTextColorPreference
        : theme?.scheduleCourseColorPreference;
  }

  @override
  Widget build(BuildContext context) => AppPageBackground(
        builder: (context) => ClientTimetableTheme(
          child: timetable.CourseScheduleSettingsScreen(
            initialSnapshot: initialSnapshot,
            callbacks: callbacks,
            scaffoldBackgroundColor: AppPageBackground.color(
              context,
              AppThemeTokens.of(context).background,
            ),
            readDisplayColor: _readDisplayColor,
            refreshCoursesSubtitle: '拉取最新数据并覆盖当前课表',
            homeWidgetsSubtitle: '课表、考试、样式与尺寸',
          ),
        ),
      );
}
