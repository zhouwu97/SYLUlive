import '../features/academic/storage/academic_auxiliary_ownership.dart';
import '../features/academic/domain/academic_provider.dart';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:timetable/timetable_core.dart' show CourseReminderEntry, courseReminderEntries;

import '../providers/course_schedule_provider.dart';
import '../platform/app_platform.dart';
import 'package:shenliyuan/platform/contracts/preferences_store.dart';
import 'package:shenliyuan/platform/contracts/reminder_notification_client.dart';

class CourseReminderResult {
  final bool enabled;
  final bool permissionGranted;
  final int scheduledCount;
  final String message;

  const CourseReminderResult({
    required this.enabled,
    required this.permissionGranted,
    required this.scheduledCount,
    required this.message,
  });
}

class CourseBackgroundKeepAliveStatus {
  final bool supported;
  final bool isIgnoringBatteryOptimizations;
  final bool canScheduleExactAlarms;
  final String manufacturer;
  final int sdkInt;

  const CourseBackgroundKeepAliveStatus({
    required this.supported,
    required this.isIgnoringBatteryOptimizations,
    required this.canScheduleExactAlarms,
    required this.manufacturer,
    required this.sdkInt,
  });

  const CourseBackgroundKeepAliveStatus.unsupported()
      : supported = false,
        isIgnoringBatteryOptimizations = true,
        canScheduleExactAlarms = true,
        manufacturer = '',
        sdkInt = 0;

  bool get isReady =>
      !supported || (isIgnoringBatteryOptimizations && canScheduleExactAlarms);

  factory CourseBackgroundKeepAliveStatus.fromMap(Map<dynamic, dynamic> map) {
    return CourseBackgroundKeepAliveStatus(
      supported: map['supported'] == true,
      isIgnoringBatteryOptimizations:
          map['isIgnoringBatteryOptimizations'] == true,
      canScheduleExactAlarms: map['canScheduleExactAlarms'] != false,
      manufacturer: map['manufacturer']?.toString() ?? '',
      sdkInt: (map['sdkInt'] as num?)?.toInt() ?? 0,
    );
  }
}

class CourseReminderService {
  CourseReminderService._();

  static final CourseReminderService instance = CourseReminderService._();

  static const String _enabledKey = 'course_reminder_enabled';
  static const String _advanceMinutesKey = 'course_reminder_advance_minutes';
  static const String _notificationIdsKey = 'course_reminder_notification_ids';
  static const int _maxPendingNotifications = 60;
  static const MethodChannel _platform = MethodChannel(
    'shenliyuan/course_reminders',
  );

  bool _initialized = false;

  Future<void> initialize() async {
    if (_initialized) return;

    await ReminderNotificationClient.instance.initializeCourseReminders();

    _initialized = true;
  }

  Future<bool> isEnabled() async {
    final prefs = await AppPreferencesStore.getInstance();
    return prefs.getBool(_enabledKey) ?? false;
  }

  Future<int> getAdvanceMinutes() async {
    final prefs = await AppPreferencesStore.getInstance();
    return prefs.getInt(_advanceMinutesKey) ?? 5;
  }

  Future<void> setAdvanceMinutes(int minutes, {
    required List<CourseBlock> courses, required DateTime? semesterStart,
    AcademicIdentityKey? identity,
  }) async {
    await AcademicAuxiliaryOwnership.write('reminders', identity,
        () => _setAdvanceMinutes(minutes, courses: courses, semesterStart: semesterStart));
  }

  Future<void> _setAdvanceMinutes(
    int minutes, {
    required List<CourseBlock> courses,
    required DateTime? semesterStart,
  }) async {
    final prefs = await AppPreferencesStore.getInstance();
    if (!await prefs.setInt(_advanceMinutesKey, minutes)) {
      throw StateError('课程提醒时间未保存');
    }
    if (await isEnabled()) {
      await _reschedule(courses: courses, semesterStart: semesterStart);
    }
  }

  Future<int> pendingCourseReminderCount() async {
    final prefs = await AppPreferencesStore.getInstance();
    return prefs.getStringList(_notificationIdsKey)?.length ?? 0;
  }

  static const _unavailable = CourseReminderResult(
    enabled: false,
    permissionGranted: true,
    scheduledCount: 0,
    message: '请先连接教务并开启本机资料保存',
  );

  Future<CourseReminderResult> setEnabled(
    bool enabled, {
    required List<CourseBlock> courses,
    required DateTime? semesterStart,
    AcademicIdentityKey? identity,
  }) async {
    if (!enabled) {
      await _clearReminders(identity, () async {
        await initialize();
        final prefs = await AppPreferencesStore.getInstance();
        await prefs.setBool(_enabledKey, false);
        await _cancelCourseReminders();
      });
      return const CourseReminderResult(
        enabled: false,
        permissionGranted: true,
        scheduledCount: 0,
        message: '课程提醒已关闭',
      );
    }
    return await AcademicAuxiliaryOwnership.write('reminders', identity,
            () => _enable(courses: courses, semesterStart: semesterStart)) ??
        _unavailable;
  }

  Future<CourseReminderResult> _enable({
    required List<CourseBlock> courses,
    required DateTime? semesterStart,
  }) async {
    await initialize();
    final prefs = await AppPreferencesStore.getInstance();
    final permissionGranted = await requestPermissions();
    if (!permissionGranted) {
      await prefs.setBool(_enabledKey, false);
      return const CourseReminderResult(
        enabled: false,
        permissionGranted: false,
        scheduledCount: 0,
        message: '未获得通知权限',
      );
    }

    await prefs.setBool(_enabledKey, true);
    return _reschedule(courses: courses, semesterStart: semesterStart);
  }

  Future<CourseReminderResult> reschedule({
    required List<CourseBlock> courses,
    required DateTime? semesterStart,
    AcademicIdentityKey? identity,
  }) async => await AcademicAuxiliaryOwnership.write('reminders', identity,
      () => _reschedule(courses: courses, semesterStart: semesterStart)) ??
      _unavailable;

  Future<void> clearForIdentity(AcademicIdentityKey identity,
      {bool includeLegacy = false}) => AcademicAuxiliaryOwnership.clear(
      'reminders', identity, () async {
        await _cancelCourseReminders();
        final prefs = await AppPreferencesStore.getInstance();
        if (!await prefs.remove(_enabledKey) || !await prefs.remove(_advanceMinutesKey)) {
          throw StateError('清理课程提醒偏好失败');
        }
      }, includeLegacy: includeLegacy);

  Future<CourseReminderResult> _reschedule({
    required List<CourseBlock> courses,
    required DateTime? semesterStart,
  }) async {
    await initialize();
    if (!await isEnabled()) {
      return const CourseReminderResult(
        enabled: false,
        permissionGranted: true,
        scheduledCount: 0,
        message: '课程提醒未开启',
      );
    }

    if (semesterStart == null) {
      await _cancelCourseReminders();
      return const CourseReminderResult(
        enabled: true,
        permissionGranted: true,
        scheduledCount: 0,
        message: '请先设置学期开始日期',
      );
    }

    if (courses.isEmpty) {
      await _cancelCourseReminders();
      return const CourseReminderResult(
        enabled: true,
        permissionGranted: true,
        scheduledCount: 0,
        message: '暂无课程可提醒',
      );
    }

    await _cancelCourseReminders();

    final advanceMinutes = await getAdvanceMinutes();
    final now = DateTime.now();
    final reminders = courseReminderEntries(
      courses,
      semesterStart,
      now,
      advanceMinutes,
    );
    final pendingReminders =
        reminders.take(_maxPendingNotifications).toList(growable: false);
    final ids = <String>[];

    for (final reminder in pendingReminders) {
      final scheduled = await _scheduleReminder(
        reminder,
        true,
      );
      if (scheduled ||
          (!AppPlatforms.current.isOhos && await _scheduleReminder(reminder, false))) {
        ids.add(reminder.id.toString());
      }
    }

    final prefs = await AppPreferencesStore.getInstance();
    await prefs.setStringList(_notificationIdsKey, ids);

    return CourseReminderResult(
      enabled: true,
      permissionGranted: true,
      scheduledCount: ids.length,
      message: AppPlatforms.current.isOhos && ids.length < pendingReminders.length
          ? '已安排 ${ids.length}/${pendingReminders.length} 个课程提醒，请检查系统通知权限和代理提醒额度'
          : ids.isEmpty ? '没有未来课程可提醒' : '已安排 ${ids.length} 个课程提醒',
    );
  }

  Future<bool> requestPermissions() async {
    return await ReminderNotificationClient.instance
        .requestCourseReminderPermissions();
  }

  Future<CourseBackgroundKeepAliveStatus> backgroundKeepAliveStatus() async {
    if (!_usesAndroidLiveReminders) {
      return const CourseBackgroundKeepAliveStatus.unsupported();
    }
    try {
      final result = await _platform.invokeMapMethod<String, dynamic>(
        'getAndroidBackgroundStatus',
      );
      if (result == null) {
        return const CourseBackgroundKeepAliveStatus.unsupported();
      }
      return CourseBackgroundKeepAliveStatus.fromMap(result);
    } catch (e) {
      debugPrint('读取 Android 后台保活状态失败: $e');
      return const CourseBackgroundKeepAliveStatus.unsupported();
    }
  }

  Future<CourseBackgroundKeepAliveStatus>
      requestBackgroundKeepAlivePermissions() async {
    if (!_usesAndroidLiveReminders) {
      return const CourseBackgroundKeepAliveStatus.unsupported();
    }

    final status = await backgroundKeepAliveStatus();
    try {
      if (!status.isIgnoringBatteryOptimizations) {
        await _platform.invokeMethod<bool>(
          'requestAndroidBatteryOptimizationExemption',
        );
      } else if (!status.canScheduleExactAlarms) {
        await _platform.invokeMethod<bool>('openAndroidExactAlarmSettings');
      } else {
        await _platform.invokeMethod<bool>(
          'openAndroidBackgroundKeepAliveSettings',
        );
      }
    } catch (e) {
      debugPrint('打开 Android 后台保活设置失败: $e');
    }

    return backgroundKeepAliveStatus();
  }

  Future<bool> _scheduleReminder(
    CourseReminderEntry reminder,
    bool exactAllowWhileIdle,
  ) async {
    return await ReminderNotificationClient.instance.scheduleCourseReminder(
      id: reminder.id,
      title: reminder.title,
      body: reminder.body,
      detailText: reminder.detailText,
      scheduledTime: reminder.time,
      classStart: reminder.classStart,
      payload: reminder.payload,
      ticker: _tickerFor(reminder.course),
      exactAllowWhileIdle: exactAllowWhileIdle,
    );
  }

  Future<void> cancelCourseReminders({AcademicIdentityKey? identity}) =>
      _clearReminders(identity, _cancelCourseReminders);

  Future<void> _clearReminders(
      AcademicIdentityKey? identity, Future<void> Function() clear) async {
    if (identity != null) {
      await AcademicAuxiliaryOwnership.clear(
          'reminders', identity, clear,
          includeLegacy: true);
      return;
    }
    await AcademicAuxiliaryOwnership.write('reminders', null, clear);
  }

  Future<void> _cancelCourseReminders() async {
    final prefs = await AppPreferencesStore.getInstance();
    final ids = prefs.getStringList(_notificationIdsKey) ?? const <String>[];
    final notificationIds = <int>[];
    for (final id in ids) {
      final notificationId = int.tryParse(id);
      if (notificationId != null) {
        notificationIds.add(notificationId);
        await ReminderNotificationClient.instance
            .cancelCourseReminder(notificationId);
      }
    }
    await _cancelAndroidLiveReminders(notificationIds);
    if (!await prefs.remove(_notificationIdsKey)) throw StateError('清理课程提醒失败');
  }

  bool get _usesAndroidLiveReminders =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  Future<void> _cancelAndroidLiveReminders(List<int> ids) async {
    if (!_usesAndroidLiveReminders) return;
    try {
      await _platform.invokeMethod<void>('cancelAndroidLiveReminders', {
        'ids': ids,
      });
    } catch (e) {
      debugPrint('Android Live Updates 课程提醒取消失败: $e');
    }
  }

  String _tickerFor(CourseBlock course) {
    final name = course.name.isEmpty ? '课程' : course.name;
    final teacher = course.teacher?.trim();
    if (teacher != null && teacher.isNotEmpty) {
      return '$teacher · $name · 即将开始';
    }
    return '$name · 即将开始';
  }

}
