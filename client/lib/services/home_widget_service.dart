import 'package:timetable/timetable_week.dart' show assignCourseColorSlots;
import '../features/academic/storage/academic_auxiliary_ownership.dart';
import '../features/academic/domain/academic_provider.dart';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:timetable/timetable_core.dart'
    show scheduleSectionEnds, scheduleSectionStarts, teachingWeekFor;

import '../features/theme_pack/theme_appearance.dart';
import '../features/theme_pack/theme_widget_palette.dart';
import '../models/home_widget_config.dart';
import '../models/schedule_color_option.dart';
import '../providers/course_schedule_provider.dart';
import '../theme/app_palette.dart';
import 'package:shenliyuan/platform/contracts/preferences_store.dart';

class HomeWidgetExamEntry {
  const HomeWidgetExamEntry({
    required this.name,
    required this.startTime,
    required this.endTime,
    required this.location,
  });

  final String name;
  final DateTime startTime;
  final DateTime endTime;
  final String location;
}

class HomeWidgetPreviewItem {
  const HomeWidgetPreviewItem({
    required this.title,
    required this.primaryDetail,
    this.secondaryDetail = '',
    this.badge = '',
    this.color = '#3B82F6',
  });

  final String title;
  final String primaryDetail;
  final String secondaryDetail;
  final String badge;
  final String color;
}

class HomeWidgetPreviewData {
  const HomeWidgetPreviewData({
    this.subtitle = '',
    this.items = const [],
    this.nextLabel = '',
    this.next = const [],
    this.over = false,
  });

  final String subtitle;
  final List<HomeWidgetPreviewItem> items;

  /// 今天没课时，下一个有课的日子和那天的课。
  final String nextLabel;
  final List<HomeWidgetPreviewItem> next;

  /// 整张课表后面都没有课了；此时 [next] 是最近的考试。
  final bool over;
}

class HomeWidgetInstalledCounts {
  const HomeWidgetInstalledCounts({
    this.course2x2 = 0,
    this.course4x2 = 0,
    this.exam2x2 = 0,
    this.exam4x2 = 0,
  });

  final int course2x2;
  final int course4x2;
  final int exam2x2;
  final int exam4x2;

  int totalFor(HomeWidgetKind kind) => switch (kind) {
        HomeWidgetKind.course => course2x2 + course4x2,
        HomeWidgetKind.exam => exam2x2 + exam4x2,
      };

  int countFor(HomeWidgetKind kind, HomeWidgetSize size) =>
      switch ((kind, size)) {
        (HomeWidgetKind.course, HomeWidgetSize.size2x2) => course2x2,
        (HomeWidgetKind.course, HomeWidgetSize.size4x2) => course4x2,
        (HomeWidgetKind.exam, HomeWidgetSize.size2x2) => exam2x2,
        (HomeWidgetKind.exam, HomeWidgetSize.size4x2) => exam4x2,
      };

  factory HomeWidgetInstalledCounts.fromMap(Map<Object?, Object?> map) {
    int read(String key) => (map[key] as num?)?.toInt() ?? 0;
    return HomeWidgetInstalledCounts(
      course2x2: read('course2x2'),
      course4x2: read('course4x2'),
      exam2x2: read('exam2x2'),
      exam4x2: read('exam4x2'),
    );
  }
}

enum HomeWidgetPinStatus {
  requested,
  unsupported,
  rejected,

  /// 小米关闭了“桌面快捷方式”权限，要用户到系统设置里打开。
  permissionRequired,
  failed,
}

class HomeWidgetPinResult {
  const HomeWidgetPinResult(this.status, {this.message});

  final HomeWidgetPinStatus status;
  final String? message;

  bool get requestSent => status == HomeWidgetPinStatus.requested;
}

enum HomeWidgetSyncStage { idle, writing, refreshing, success, failed }

/// 小组件同步的最后一次结果，供设置页和诊断日志展示；不承载课程内容。
class HomeWidgetSyncStatus {
  const HomeWidgetSyncStatus({
    this.stage = HomeWidgetSyncStage.idle,
    this.lastWriteAt,
    this.lastRefreshAt,
    this.writeSucceeded,
    this.refreshSucceeded,
    this.accountId,
    this.dataVersion,
    this.errorCode,
    this.errorMessage,
  });

  final HomeWidgetSyncStage stage;
  final DateTime? lastWriteAt;
  final DateTime? lastRefreshAt;
  final bool? writeSucceeded;
  final bool? refreshSucceeded;
  final int? accountId;
  final String? dataVersion;
  final String? errorCode;
  final String? errorMessage;
}

/// Flutter 与 Android RemoteViews / iOS WidgetKit 之间唯一的数据同步入口。
class HomeWidgetService {
  HomeWidgetService._();

  static const _channel = MethodChannel('shenliyuan/widget');
  static const _courseDataKey = 'widget_course_data';
  static const _examDataKey = 'widget_exam_data';
  static const courseWidgetSchemaVersion = 2;
  static const examWidgetSchemaVersion = 2;

  static CourseScheduleProvider? _lastCourseProvider;
  static List<HomeWidgetExamEntry>? _lastExamEntries;
  // 重新同步考试数据时必须沿用最近一次写入的身份，避免无参刷新把 owner 清掉。
  static AcademicIdentityKey? _lastExamIdentity;
  static Future<void>? _appearanceUpdateQueue;
  static HomeWidgetSyncStatus _syncStatus = const HomeWidgetSyncStatus();

  static HomeWidgetSyncStatus get syncStatus => _syncStatus;

  static void _setSyncStatus(HomeWidgetSyncStatus status) {
    _syncStatus = status;
  }

  static Future<void> migrateLegacyAppearance() async {
    final prefs = await AppPreferencesStore.getInstance();
    final legacyTheme =
        prefs.containsKey(HomeWidgetPreferenceKeys.legacyTextColor)
            ? HomeWidgetTheme.fromLegacyTextColor(
                prefs.getString(HomeWidgetPreferenceKeys.legacyTextColor),
              )
            : HomeWidgetTheme.system;
    final legacyTitle = prefs.getString(HomeWidgetPreferenceKeys.legacyTitle);

    for (final kind in HomeWidgetKind.values) {
      final themeKey = HomeWidgetPreferenceKeys.theme(kind);
      final titleKey = HomeWidgetPreferenceKeys.title(kind);
      final fontSizeKey = HomeWidgetPreferenceKeys.fontSize(kind);
      if (!prefs.containsKey(themeKey)) {
        await prefs.setString(themeKey, legacyTheme.storageName);
      }
      final savedTitle = prefs.getString(titleKey);
      final title = (savedTitle ?? legacyTitle)?.trim();
      // 旧默认标题会写入偏好，升级时保留用户自定义的其他标题。
      const oldDefaults = {'沈理院课表', '沈理院', 'shenliyuan'};
      if (savedTitle == null || oldDefaults.contains(title)) {
        await prefs.setString(
            titleKey,
            title == null || title.isEmpty || oldDefaults.contains(title)
                ? kind.defaultTitle
                : title);
      }
      if (!prefs.containsKey(fontSizeKey)) {
        await prefs.setString(
          fontSizeKey,
          HomeWidgetFontSize.standard.storageName,
        );
      }
    }
  }

  static Future<HomeWidgetAppearance> getAppearance(
    HomeWidgetKind kind,
  ) async {
    await migrateLegacyAppearance();
    final prefs = await AppPreferencesStore.getInstance();
    return HomeWidgetAppearance(
      kind: kind,
      theme: HomeWidgetTheme.fromStorage(
        prefs.getString(HomeWidgetPreferenceKeys.theme(kind)),
      ),
      title: prefs.getString(HomeWidgetPreferenceKeys.title(kind)) ??
          kind.defaultTitle,
      fontSize: HomeWidgetFontSize.fromStorage(
        prefs.getString(HomeWidgetPreferenceKeys.fontSize(kind)),
      ),
      frostedGlass:
          prefs.getBool(HomeWidgetPreferenceKeys.frostedGlass(kind)) ?? false,
    );
  }

  static Future<void> updateAppearance(HomeWidgetAppearance appearance) =>
      _queueAppearanceUpdate(() => _persistAppearance(appearance));

  static Future<void> _queueAppearanceUpdate(Future<void> Function() action) {
    final operation = _appearanceUpdateQueue?.then((_) => action()) ?? action();
    // 外观写入和原生刷新必须保持调用顺序，避免快速切换时旧请求后完成并覆盖新主题。
    late final Future<void> tail;
    void release() {
      if (identical(_appearanceUpdateQueue, tail)) {
        _appearanceUpdateQueue = null;
      }
    }

    tail = operation.then<void>((_) => release(),
        onError: (Object _, StackTrace __) => release());
    _appearanceUpdateQueue = tail;
    return operation;
  }

  static Future<void> _persistAppearance(
    HomeWidgetAppearance appearance,
  ) async {
    await migrateLegacyAppearance();
    final prefs = await AppPreferencesStore.getInstance();
    final results = await Future.wait([
      prefs.setBool(HomeWidgetPreferenceKeys.frostedGlass(appearance.kind),
          appearance.frostedGlass),
      prefs.setString(
        HomeWidgetPreferenceKeys.theme(appearance.kind),
        appearance.theme.storageName,
      ),
      prefs.setString(
        appearance.kind == HomeWidgetKind.course
            ? HomeWidgetPreferenceKeys.manualCourseTheme
            : HomeWidgetPreferenceKeys.manualExamTheme,
        appearance.theme.storageName,
      ),
      prefs.setString(
        HomeWidgetPreferenceKeys.title(appearance.kind),
        appearance.title.trim().isEmpty
            ? appearance.kind.defaultTitle
            : appearance.title.trim(),
      ),
      prefs.setString(
        HomeWidgetPreferenceKeys.fontSize(appearance.kind),
        appearance.fontSize.storageName,
      ),
    ]);
    if (results.any((saved) => !saved)) {
      throw StateError('桌面小组件外观保存失败');
    }
    await _refreshNative();
  }

  static Future<void> syncCourseData(CourseScheduleProvider provider) async {
    if (provider.isMemoryOnly) return;
    final generation = provider.contextGeneration;
    await AcademicAuxiliaryOwnership.write(
        'widget', provider.academicIdentity, () => _syncCourseData(provider),
        isCurrent: () => generation == provider.contextGeneration);
  }

  static Future<void> clearCourseDataForIdentity(AcademicIdentityKey identity,
          {bool includeLegacy = false}) =>
      AcademicAuxiliaryOwnership.clear('widget', identity, _clearCourseData,
          includeLegacy: includeLegacy);

  static Future<void> _syncCourseData(CourseScheduleProvider provider) async {
    _lastCourseProvider = provider;
    final startedAt = DateTime.now();
    var written = false;
    _setSyncStatus(HomeWidgetSyncStatus(
      stage: HomeWidgetSyncStage.writing,
      accountId: int.tryParse(provider.academicIdentity?.studentId ?? ''),
    ));
    try {
      final now = DateTime.now();
      final prefs = await AppPreferencesStore.getInstance();
      final coursePalette = _readActiveCoursePalette(prefs);
      final semesterStartStr = provider.semesterStart != null
          ? _date(provider.semesterStart!)
          : null;

      final slots = assignCourseColorSlots(
          provider.courses.map((course) => course.name), coursePalette.length);
      final chosenColor = _readChosenCourseColor(prefs);
      final courses = [
        for (final course in provider.courses)
          course.toWidgetData(
              color: chosenColor ??
                  ThemeWidgetPalette.resolveCourseHex(
                    course.name,
                    palette: coursePalette,
                    courseCode: course.courseCode,
                    location: course.location,
                    slots: slots,
                  )),
      ];

      final payload = {
        'schema_version': courseWidgetSchemaVersion,
        'updated_at': now.toIso8601String(),
        'title': HomeWidgetKind.course.defaultTitle,
        'semester_start': semesterStartStr,
        'academic_year': provider.selectedYear,
        'semester': provider.selectedSemester,
        'courses': courses,
      };

      final saved = await prefs.setString(_courseDataKey, jsonEncode(payload));
      if (!saved) {
        throw StateError('共享存储写入失败');
      }
      written = true;
      _setSyncStatus(HomeWidgetSyncStatus(
        stage: HomeWidgetSyncStage.refreshing,
        lastWriteAt: startedAt,
        writeSucceeded: true,
        accountId: int.tryParse(provider.academicIdentity?.studentId ?? ''),
        dataVersion: '${provider.selectedYear}_${provider.selectedSemester}',
      ));
      await _refreshNative();
      _setSyncStatus(HomeWidgetSyncStatus(
        stage: HomeWidgetSyncStage.success,
        lastWriteAt: startedAt,
        lastRefreshAt: DateTime.now(),
        writeSucceeded: true,
        refreshSucceeded: true,
        accountId: int.tryParse(provider.academicIdentity?.studentId ?? ''),
        dataVersion: '${provider.selectedYear}_${provider.selectedSemester}',
      ));
      debugPrint(
          '课表小组件已全量同步 (Schema v$courseWidgetSchemaVersion)：${courses.length} 门课');
    } catch (error) {
      final appGroupUnavailable = error is PlatformException &&
          error.code == 'WIDGET_APP_GROUP_UNAVAILABLE';
      _setSyncStatus(HomeWidgetSyncStatus(
        stage: HomeWidgetSyncStage.failed,
        lastWriteAt: startedAt,
        writeSucceeded: written,
        refreshSucceeded: written ? false : null,
        accountId: int.tryParse(provider.academicIdentity?.studentId ?? ''),
        errorCode: appGroupUnavailable
            ? error.code
            : written
                ? 'native_refresh_failed'
                : 'storage_write_failed',
        errorMessage: appGroupUnavailable ? error.message : error.toString(),
      ));
      debugPrint('课表小组件同步失败：$error');
      rethrow;
    }
  }

  /// 清理教务资料时同步撤回课表小组件中的个人课程数据。
  static Future<void> clearCourseData() async {
    await AcademicAuxiliaryOwnership.write('widget', null, _clearCourseData);
  }

  static Future<void> _clearCourseData() async {
    try {
      final prefs = await AppPreferencesStore.getInstance();
      if (!await prefs.remove(_courseDataKey)) throw StateError('清理课表小组件失败');
      _lastCourseProvider = null;
      await _refreshNative();
    } catch (error) {
      debugPrint('清理课表小组件数据失败：${error.runtimeType}');
      rethrow;
    }
  }

  static Future<void> syncExamData(
    Iterable<HomeWidgetExamEntry> entries, {
    AcademicIdentityKey? identity,
  }) async {
    try {
      await _syncExamData(entries, identity: identity);
    } catch (error) {
      debugPrint('考试小组件同步失败：$error');
    }
  }

  static Future<void> _syncExamData(
    Iterable<HomeWidgetExamEntry> entries, {
    AcademicIdentityKey? identity,
  }) async {
    final cached = entries.toList()
      ..sort((a, b) => a.startTime.compareTo(b.startTime));
    Future<void> action() async {
      _lastExamEntries = cached;
      _lastExamIdentity = identity;
      final now = DateTime.now();
      final exams =
          cached.where((exam) => exam.endTime.isAfter(now)).map((exam) {
        final date = _date(exam.startTime);
        return {
          'name': exam.name,
          'date': date,
          'time': '${_time(exam.startTime)}-${_time(exam.endTime)}',
          'location': exam.location.isEmpty ? '未指定' : exam.location,
          'countdown': _countdown(exam.startTime, now),
        };
      }).toList();

      final prefs = await AppPreferencesStore.getInstance();
      final saved = await prefs.setString(
        _examDataKey,
        jsonEncode({
          'schema_version': examWidgetSchemaVersion,
          if (identity?.studentId != null) 'account_id': identity!.studentId,
          'updated_at': now.toIso8601String(),
          'exams': exams,
        }),
      );
      if (!saved) throw StateError('考试小组件数据保存失败，请重试');
      await _refreshNative();
      debugPrint('考试小组件已同步：${exams.length} 场考试');
    }

    await AcademicAuxiliaryOwnership.write('widget_exam', identity, action);
  }

  static Future<void> clearExamDataForIdentity(AcademicIdentityKey identity,
          {bool includeLegacy = false}) =>
      AcademicAuxiliaryOwnership.clear('widget_exam', identity, _clearExamData,
          includeLegacy: includeLegacy);

  /// 清理教务资料时同步撤回考试小组件中的个人考试数据。
  static Future<void> clearExamData() async {
    await AcademicAuxiliaryOwnership.write('widget_exam', null, _clearExamData);
  }

  static Future<void> _clearExamData() async {
    try {
      final prefs = await AppPreferencesStore.getInstance();
      if (!await prefs.remove(_examDataKey)) throw StateError('清理考试小组件失败');
      _lastExamEntries = null;
      _lastExamIdentity = null;
      await _refreshNative();
    } catch (error) {
      debugPrint('清理考试小组件数据失败：${error.runtimeType}');
      rethrow;
    }
  }

  static Future<void> syncKind(HomeWidgetKind kind) async {
    switch (kind) {
      case HomeWidgetKind.course:
        final provider = _lastCourseProvider;
        if (provider != null) return syncCourseData(provider);
        break;
      case HomeWidgetKind.exam:
        final exams = _lastExamEntries;
        if (exams != null) {
          final identity = _lastExamIdentity;
          if (identity != null) {
            return _syncExamData(exams, identity: identity);
          }
          // 没有身份的历史缓存不能覆盖 ownership；仅刷新原生展示。
          return _refreshNative();
        }
        break;
    }
    await _refreshNative();
  }

  static Future<void> syncAll() async {
    final course = _lastCourseProvider;
    final exams = _lastExamEntries;
    final identity = _lastExamIdentity;
    if (course != null) await syncCourseData(course);
    if (exams != null) {
      if (identity != null) {
        await _syncExamData(exams, identity: identity);
      } else {
        // 无法确认身份时保留现有 owner，不执行 ownerless 写入。
        await _refreshNative();
      }
    }
    if (course == null && exams == null) await _refreshNative();
  }

  static Future<HomeWidgetPinResult> requestPinWidget(
    HomeWidgetKind kind,
    HomeWidgetSize size,
  ) async {
    try {
      final raw = await _channel.invokeMapMethod<Object?, Object?>(
        'requestPinWidget',
        {'kind': kind.storageName, 'size': size.channelName},
      );
      final status = raw?['status']?.toString();
      final message = raw?['message']?.toString();
      return HomeWidgetPinResult(
        switch (status) {
          'requested' => HomeWidgetPinStatus.requested,
          'unsupported' => HomeWidgetPinStatus.unsupported,
          'rejected' => HomeWidgetPinStatus.rejected,
          'permissionRequired' => HomeWidgetPinStatus.permissionRequired,
          _ => HomeWidgetPinStatus.failed,
        },
        message: message,
      );
    } on MissingPluginException {
      return const HomeWidgetPinResult(HomeWidgetPinStatus.unsupported);
    } catch (error) {
      return HomeWidgetPinResult(
        HomeWidgetPinStatus.failed,
        message: error.toString(),
      );
    }
  }

  static Future<HomeWidgetInstalledCounts> getInstalledWidgetCounts() async {
    try {
      final raw = await _channel.invokeMapMethod<Object?, Object?>(
        'getInstalledWidgetCounts',
      );
      return HomeWidgetInstalledCounts.fromMap(raw ?? const {});
    } catch (_) {
      return const HomeWidgetInstalledCounts();
    }
  }

  static Future<HomeWidgetPreviewData> getPreviewData(
    HomeWidgetKind kind,
  ) async {
    final prefs = await AppPreferencesStore.getInstance();
    try {
      if (kind == HomeWidgetKind.course) {
        final raw = prefs.getString(_courseDataKey);
        if (raw == null) return const HomeWidgetPreviewData();
        final data = jsonDecode(raw) as Map<String, dynamic>;
        final version = data['schema_version'];
        if (version == 2) {
          final now = DateTime.now();
          final today = DateTime(now.year, now.month, now.day);
          DateTime? semesterStart;
          final parts = data['semester_start']
                  ?.toString()
                  .split('-')
                  .map(int.tryParse)
                  .toList() ??
              const [];
          if (parts.length == 3 && parts.every((p) => p != null)) {
            semesterStart = DateTime(parts[0]!, parts[1]!, parts[2]!);
          }
          // 没有开学日期时为 null，还没开学时为 0。
          int? weekOf(DateTime day) => semesterStart == null
              ? null
              : teachingWeekFor(day, semesterStart: semesterStart) ?? 0;
          final rawCourses = (data['courses'] as List<dynamic>? ?? const [])
              .whereType<Map<String, dynamic>>()
              .toList();
          if (rawCourses.isEmpty) return const HomeWidgetPreviewData();
          List<int> weeksOf(Map<String, dynamic> course) => [
                for (final week
                    in course['weeks'] as List<dynamic>? ?? const [])
                  if (week is num && week > 0) week.toInt(),
              ];
          List<HomeWidgetPreviewItem> coursesOn(DateTime day) {
            final week = weekOf(day);
            if (week == 0) return const [];
            final courses = rawCourses.where((course) {
              final weeks = weeksOf(course);
              return (course['weekday'] as num?)?.toInt() == day.weekday &&
                  (week == null || weeks.isEmpty || weeks.contains(week));
            }).toList()
              ..sort((a, b) => ((a['start_section'] as num?)?.toInt() ?? 0)
                  .compareTo((b['start_section'] as num?)?.toInt() ?? 0));
            return courses.map(_previewCourse).toList();
          }

          String weekday(DateTime day) =>
              '周${const ['一', '二', '三', '四', '五', '六', '日'][day.weekday - 1]}';
          final week = weekOf(today);
          final subtitle =
              '${weekday(today)}${week == null || week == 0 ? '' : ' · 第 $week 周'}';
          final items = coursesOn(today);
          if (items.isNotEmpty) {
            return HomeWidgetPreviewData(subtitle: subtitle, items: items);
          }

          // 与 CourseData.kt 的 nextDay 同一规则：找到最后一个有课的周为止。
          final lastWeek = rawCourses.expand(weeksOf).fold(0, math.max);
          for (var offset = 1;; offset++) {
            final day = DateTime(today.year, today.month, today.day + offset);
            final dayWeek = weekOf(day);
            if (offset > 6 && (dayWeek == null || dayWeek > lastWeek)) break;
            final next = coursesOn(day);
            if (next.isEmpty) continue;
            return HomeWidgetPreviewData(
              subtitle: subtitle,
              nextLabel: offset == 1
                  ? '明天'
                  : offset <= 6
                      ? weekday(day)
                      : '${day.month} 月 ${day.day} 日',
              next: next,
            );
          }
          return HomeWidgetPreviewData(
            subtitle: subtitle,
            over: true,
            next: (await getPreviewData(HomeWidgetKind.exam))
                .items
                .where((exam) => exam.badge != '已结束')
                .toList(),
          );
        }
        if (version == 1) {
          final courses = (data['courses'] as List<dynamic>? ?? const []);
          return HomeWidgetPreviewData(
            subtitle: data['date']?.toString() ?? '',
            items: courses.map((item) {
              final course = item as Map<String, dynamic>;
              final location = course['location']?.toString() ?? '';
              return HomeWidgetPreviewItem(
                title: course['name']?.toString() ?? '',
                primaryDetail: course['time']?.toString() ?? '',
                secondaryDetail: location,
                color: course['color']?.toString() ?? '#3B82F6',
              );
            }).toList(),
          );
        }
        return const HomeWidgetPreviewData();
      }

      final raw = prefs.getString(_examDataKey);
      if (raw == null) return const HomeWidgetPreviewData();
      final decoded = jsonDecode(raw);
      final exams = decoded is Map<String, dynamic>
          ? (decoded['schema_version'] is int &&
                  (decoded['schema_version'] as int) <= 2)
              ? (decoded['exams'] as List<dynamic>? ?? const [])
              : const <dynamic>[]
          : decoded as List<dynamic>;
      return HomeWidgetPreviewData(
        items: exams.map((item) {
          final exam = item as Map<String, dynamic>;
          return HomeWidgetPreviewItem(
            title: exam['name']?.toString() ?? '',
            primaryDetail: _examTime(
                exam['date']?.toString() ?? '', exam['time']?.toString() ?? ''),
            secondaryDetail: exam['location']?.toString() ?? '',
            badge: exam['countdown']?.toString() ?? '',
          );
        }).toList(),
      );
    } catch (error) {
      debugPrint('读取小组件预览失败：$error');
      return const HomeWidgetPreviewData();
    }
  }

  static HomeWidgetPreviewItem _previewCourse(Map<String, dynamic> course) {
    final startSection = (course['start_section'] as num?)?.toInt() ?? 1;
    final endSection = (course['end_section'] as num?)?.toInt() ?? startSection;
    final startIndex =
        (startSection - 1).clamp(0, scheduleSectionStarts.length - 1);
    final endIndex = (endSection - 1).clamp(0, scheduleSectionEnds.length - 1);
    return HomeWidgetPreviewItem(
      title: course['name']?.toString() ?? '',
      primaryDetail: '${scheduleSectionStarts[startIndex]}-'
          '${scheduleSectionEnds[endIndex]}',
      secondaryDetail: course['location']?.toString() ?? '',
      color: course['color']?.toString() ?? '#3B82F6',
    );
  }

  static Map<String, dynamic>? _readAppearanceData(AppPreferencesStore prefs) {
    final raw = prefs.getString('theme_appearance_v1');
    if (raw == null || raw.isEmpty) return null;
    try {
      return jsonDecode(raw) as Map<String, dynamic>;
    } catch (_) {
      return null;
    }
  }

  static List<Color> _readActiveCoursePalette(AppPreferencesStore prefs) {
    final data = _readAppearanceData(prefs);
    if (data != null) {
      try {
        return ThemeWidgetPalette.coursePaletteFromAppearance(
          ThemeAppearance(data),
        );
      } catch (_) {
        // 损坏的外观数据按默认色板处理。
      }
    }
    return AppPalette.defaults(Brightness.light).coursePalette;
  }

  /// 课表设置里自选的「课程块颜色」；按课程配色时返回 null。
  /// 取值规则与 ThemeProvider.scheduleCourseColorPreference 一致。
  static String? _readChosenCourseColor(AppPreferencesStore prefs) {
    final data = _readAppearanceData(prefs);
    if (data?['_mode'] == 'clean') return null;
    final settings = data?['courseSettings'] as Map?;
    final option = ScheduleColorOption.fromStorage(
        settings == null && data?['colors'] == null
            ? prefs.getString('schedule_course_color')
            : settings?['courseColor'] as String?);
    final color = option.color;
    if (color == null) return null;
    // 小组件只有一条细色条，太浅、太深会和底色混在一起，用中性灰代替。
    final luminance = color.computeLuminance();
    return luminance > .8 || luminance < .03
        ? '#9CA3AF'
        : ThemeWidgetPalette.formatRgbHex(color);
  }

  /// 在启动、应用主题和恢复外观时写入 widget_app_palette_v1，重算已存课程色板并触发两个小部件更新。
  static Future<void> syncThemeAppearance(
    ThemeAppearance appearance, {
    required AppPreferencesStore prefs,
    String? courseThemeOverride,
    String? examThemeOverride,
  }) =>
      _queueAppearanceUpdate(() => _syncThemeAppearance(appearance,
          prefs: prefs,
          courseThemeOverride: courseThemeOverride,
          examThemeOverride: examThemeOverride));

  // 主题应用和手动换色共用顺序，旧主题同步不能在用户的新选择之后回写。
  static Future<void> _syncThemeAppearance(
    ThemeAppearance appearance, {
    required AppPreferencesStore prefs,
    String? courseThemeOverride,
    String? examThemeOverride,
  }) async {
    Future<void> saveString(String key, String value) async {
      if (!await prefs.setString(key, value)) {
        throw StateError('桌面小组件配色保存失败，请重试');
      }
    }

    await saveString(
      HomeWidgetPreferenceKeys.appPalette,
      ThemeWidgetPalette.encodePayload(appearance),
    );
    if (courseThemeOverride != null) {
      await saveString(
        HomeWidgetPreferenceKeys.courseTheme,
        courseThemeOverride,
      );
    }
    if (examThemeOverride != null) {
      await saveString(
        HomeWidgetPreferenceKeys.examTheme,
        examThemeOverride,
      );
    }
    if (_lastCourseProvider == null) {
      final rawCourse = prefs.getString(_courseDataKey);
      if (rawCourse != null && rawCourse.isNotEmpty) {
        try {
          final decoded = jsonDecode(rawCourse);
          if (decoded is Map<String, dynamic> &&
              decoded['schema_version'] == courseWidgetSchemaVersion &&
              decoded['courses'] is List) {
            final palette =
                ThemeWidgetPalette.coursePaletteFromAppearance(appearance);
            // 与 App 课表同一套防撞色分配和自选颜色，换主题后两边仍一致。
            final slots = assignCourseColorSlots([
              for (final item in decoded['courses'] as List)
                if (item is Map<String, dynamic>)
                  item['name']?.toString() ?? '',
            ], palette.length);
            final chosenColor = _readChosenCourseColor(prefs);
            final updatedCourses = [
              for (final item in decoded['courses'] as List)
                if (item is Map<String, dynamic>)
                  {
                    ...item,
                    'color': chosenColor ??
                        ThemeWidgetPalette.resolveCourseHex(
                          item['name']?.toString() ?? '',
                          palette: palette,
                          courseCode: item['course_code']?.toString(),
                          location: item['location']?.toString(),
                          slots: slots,
                        ),
                  }
                else
                  item,
            ];
            await saveString(
              _courseDataKey,
              jsonEncode({...decoded, 'courses': updatedCourses}),
            );
          }
        } on FormatException {
          // 损坏的旧展示缓存不参与重配色；写入失败继续交给调用方报告。
        }
      }
    }
    await syncAll();
  }

  static Future<void> _refreshNative() async {
    try {
      await migrateLegacyAppearance();
      final prefs = await AppPreferencesStore.getInstance();
      await _channel.invokeMethod<void>('updateWidget', {
        'course_data': prefs.getString(_courseDataKey),
        'exam_data': prefs.getString(_examDataKey),
        'app_palette': prefs.getString(HomeWidgetPreferenceKeys.appPalette),
        for (final kind in HomeWidgetKind.values) ...{
          '${kind.storageName}_theme':
              prefs.getString(HomeWidgetPreferenceKeys.theme(kind)),
          '${kind.storageName}_title':
              prefs.getString(HomeWidgetPreferenceKeys.title(kind)),
          '${kind.storageName}_font_size':
              prefs.getString(HomeWidgetPreferenceKeys.fontSize(kind)),
          '${kind.storageName}_frosted_glass':
              prefs.getBool(HomeWidgetPreferenceKeys.frostedGlass(kind)) ??
                  false,
        },
      });
      _setSyncStatus(HomeWidgetSyncStatus(
        stage: HomeWidgetSyncStage.success,
        lastWriteAt: _syncStatus.lastWriteAt,
        lastRefreshAt: DateTime.now(),
        writeSucceeded: _syncStatus.writeSucceeded,
        refreshSucceeded: true,
        accountId: _syncStatus.accountId,
        dataVersion: _syncStatus.dataVersion,
      ));
    } on MissingPluginException {
      // 桌面端和单元测试没有 Android 通道，数据仍会正常写入。
    } catch (error) {
      debugPrint('原生小组件刷新失败：$error');
      if (error is PlatformException &&
          error.code == 'WIDGET_APP_GROUP_UNAVAILABLE') {
        _setSyncStatus(HomeWidgetSyncStatus(
          stage: HomeWidgetSyncStage.failed,
          lastWriteAt: _syncStatus.lastWriteAt,
          lastRefreshAt: _syncStatus.lastRefreshAt,
          writeSucceeded: _syncStatus.writeSucceeded,
          refreshSucceeded: false,
          accountId: _syncStatus.accountId,
          errorCode: error.code,
          errorMessage: error.message,
        ));
        rethrow;
      }
      throw StateError('原生小组件刷新失败：$error');
    }
  }

  static String _date(DateTime value) =>
      '${value.year}-${value.month.toString().padLeft(2, '0')}-${value.day.toString().padLeft(2, '0')}';

  static String _time(DateTime value) =>
      '${value.hour.toString().padLeft(2, '0')}:${value.minute.toString().padLeft(2, '0')}';

  /// 「2026-12-28」「08:00-10:00」显示成「12 月 28 日 08:00」。
  static String _examTime(String date, String time) {
    final day = DateTime.tryParse(date);
    return '${day == null ? date : '${day.month} 月 ${day.day} 日'} '
            '${time.split('-').first}'
        .trim();
  }

  static String _countdown(DateTime examDateTime, DateTime now) {
    final examDate = DateTime(
      examDateTime.year,
      examDateTime.month,
      examDateTime.day,
    );
    final today = DateTime(now.year, now.month, now.day);
    final days = examDate.difference(today).inDays;
    return switch (days) {
      0 => '今天',
      1 => '明天',
      2 => '后天',
      < 0 => '已结束',
      _ => '$days天后',
    };
  }
}
