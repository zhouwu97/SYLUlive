import 'package:flutter/material.dart';
import '../services/school_sync.dart';
import 'school_sync_screen.dart';
import 'package:provider/provider.dart';
import 'package:timetable/timetable_settings.dart' as timetable;

import '../providers/theme_provider.dart';
import '../theme/app_theme_tokens.dart';
import '../widgets/app_art_icon.dart';
import '../widgets/app_page_background.dart';
import '../widgets/fading_app_bar.dart';
import '../widgets/course/client_timetable_theme.dart';
import '../widgets/course/schedule_appearance_preview.dart';
import '../widgets/settings/settings_switch.dart';
import 'package:shenliyuan/theme/app_icons.dart';

export 'package:timetable/timetable_settings.dart'
    show
        CourseScheduleSettingsCallbacks,
        CourseScheduleSettingsSnapshot,
        ScheduleColorOption,
        scheduleReadableText;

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

  static Widget _icon(timetable.TimetableSettingsIcon icon) => AppArtIcon(
        switch (icon) {
          timetable.TimetableSettingsIcon.sync => AppArt.sync,
          timetable.TimetableSettingsIcon.archive => AppArt.archive,
          timetable.TimetableSettingsIcon.semester => AppArt.semester,
          timetable.TimetableSettingsIcon.scan => AppArt.scan,
          timetable.TimetableSettingsIcon.share => AppArt.share,
          timetable.TimetableSettingsIcon.notify => AppArt.notify,
          timetable.TimetableSettingsIcon.timer => AppArt.timer,
          timetable.TimetableSettingsIcon.battery => AppArt.battery,
          timetable.TimetableSettingsIcon.fontsize => AppArt.fontsize,
          timetable.TimetableSettingsIcon.textcolor => AppArt.textcolor,
          timetable.TimetableSettingsIcon.swatch => AppArt.swatch,
          timetable.TimetableSettingsIcon.opacity => AppArt.opacity,
          timetable.TimetableSettingsIcon.height => AppArt.timetable,
          timetable.TimetableSettingsIcon.reset => AppArt.reset,
          timetable.TimetableSettingsIcon.widget => AppArt.widget,
          timetable.TimetableSettingsIcon.reload => AppArt.reload,
        },
        size: 30,
      );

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
            iconBuilder: _icon,
            switchBuilder: (value, onChanged) =>
                SettingsSwitch(value: value, onChanged: onChanged),
            wrapAppBar: (appBar) => FadingAppBar(child: appBar),
            wrapPage: (page) => AppPageBackground(
              builder: (_) => ClientTimetableTheme(
                child: Builder(builder: page),
              ),
            ),
            previewBuilder: scheduleAppearancePreview,
            syncSettings: context.watch<SchoolSync?>()?.supported == true
                ? ListTile(
                    leading: const Icon(AppIcons.sync),
                    title: const Text('教务同步'),
                    subtitle: const Text('自动更新、冲突处理与变更记录'),
                    onTap: () => SchoolSyncScreen.open(context))
                : null,
            refreshCoursesSubtitle: '更新教务课程，保留自定义课程',
          ),
        ),
      );
}
