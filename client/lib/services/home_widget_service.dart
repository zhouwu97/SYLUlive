import '../features/academic/storage/academic_auxiliary_ownership.dart';
import '../features/academic/domain/academic_provider.dart';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:timetable/timetable_core.dart'
    show scheduleSectionEnds, scheduleSectionStarts, teachingWeekFor;

import '../features/theme_pack/theme_appearance.dart';
import '../features/theme_pack/theme_widget_palette.dart';
import '../models/home_widget_config.dart';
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
    this.emptyMessage,
  });

  final String subtitle;
  final List<HomeWidgetPreviewItem> items;
  final String? emptyMessage;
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

enum HomeWidgetPinStatus { requested, unsupported, rejected, failed }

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
        await prefs.setString(titleKey,
            title == null || title.isEmpty || oldDefaults.contains(title) ? kind.defaultTitle : title);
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

      final courses = [
        for (final course in provider.courses)
          course.toWidgetData(color: ThemeWidgetPalette.resolveCourseHex(
            course.name,
            palette: coursePalette,
            courseCode: course.courseCode,
            location: course.location,
          )),
      ];

      final payload = {
        'schema_version': courseWidgetSchemaVersion,
        'updated_at': now.toIso8601String(),
        'title': HomeWidgetKind.course.defaultTitle,
        'semester_start': semesterStartStr,
        'academic_year': provider.selectedYear,
        'semester': provider.selectedSemester,
        'max_week': provider.currentTerm.maxWeek,
        'term_title': provider.currentTerm.title,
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
    HomeWidgetKind kind, {
    DateTime? now,
  }) async {
    final prefs = await AppPreferencesStore.getInstance();
    try {
      if (kind == HomeWidgetKind.course) {
        final raw = prefs.getString(_courseDataKey);
        if (raw == null) return const HomeWidgetPreviewData();
        final data = jsonDecode(raw) as Map<String, dynamic>;
        final version = data['schema_version'];
        if (version == 2) {
          return _parseCoursePreviewV2(data, now ?? DateTime.now());
        }
        if (version == 1) {
          final courses = (data['courses'] as List<dynamic>? ?? const []);
          return HomeWidgetPreviewData(
            subtitle: data['date']?.toString() ?? '',
            items: courses.map((item) {
              final course = item as Map<String, dynamic>;
              final location = course['location']?.toString() ?? '';
              final teacher = course['teacher']?.toString() ?? '';
              return HomeWidgetPreviewItem(
                title: course['name']?.toString() ?? '',
                primaryDetail: course['time']?.toString() ?? '',
                secondaryDetail: [location, teacher]
                    .where((value) => value.isNotEmpty)
                    .join(' · '),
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
            primaryDetail: [exam['date'], exam['time']]
                .where((value) => value?.toString().isNotEmpty ?? false)
                .join(' '),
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

  static List<Color> _readActiveCoursePalette(AppPreferencesStore prefs) {
    final raw = prefs.getString('theme_appearance_v1');
    if (raw == null || raw.isEmpty) {
      return AppPalette.defaults(Brightness.light).coursePalette;
    }
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map<String, dynamic>) {
        return AppPalette.defaults(Brightness.light).coursePalette;
      }
      return ThemeWidgetPalette.coursePaletteFromAppearance(
        ThemeAppearance(decoded),
      );
    } catch (_) {
      return AppPalette.defaults(Brightness.light).coursePalette;
    }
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
            final updatedCourses = [
              for (final item in decoded['courses'] as List)
                if (item is Map<String, dynamic>)
                  {
                    ...item,
                    'color': ThemeWidgetPalette.resolveCourseHex(
                      item['name']?.toString() ?? '',
                      palette: palette,
                      courseCode: item['course_code']?.toString(),
                      location: item['location']?.toString(),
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

  static const int _defaultMaxWeek = 20;

  static HomeWidgetPreviewData _parseCoursePreviewV2(
    Map<String, dynamic> data,
    DateTime now,
  ) {
    final weekday = now.weekday;
    final weekName = ['', '一', '二', '三', '四', '五', '六', '日'][weekday];
    final rawCourses = (data['courses'] as List<dynamic>? ?? const [])
        .whereType<Map<String, dynamic>>()
        .toList();

    DateTime? semesterStart;
    final semesterStartStr = data['semester_start']?.toString().trim();
    if (semesterStartStr != null && semesterStartStr.isNotEmpty) {
      final parts = semesterStartStr.split('-').map(int.tryParse).toList();
      if (parts.length == 3 && parts.every((p) => p != null)) {
        final candidate = DateTime(parts[0]!, parts[1]!, parts[2]!);
        if (candidate.year == parts[0] &&
            candidate.month == parts[1] &&
            candidate.day == parts[2]) {
          semesterStart = candidate;
        }
      }
    }

    var maxCourseWeek = 0;
    var hasWeekBoundCourse = false;
    for (final item in rawCourses) {
      final weeks = (item['weeks'] as List<dynamic>?)
              ?.map((e) => (e as num?)?.toInt() ?? 0)
              .where((w) => w > 0)
              .toList() ??
          const <int>[];
      if (weeks.isNotEmpty) {
        hasWeekBoundCourse = true;
        for (final week in weeks) {
          if (week > maxCourseWeek) maxCourseWeek = week;
        }
      }
    }

    int? academicWeek;
    if (semesterStart != null) {
      final today = DateTime(now.year, now.month, now.day);
      final diffDays = DateTime.utc(today.year, today.month, today.day)
          .difference(DateTime.utc(
            semesterStart.year,
            semesterStart.month,
            semesterStart.day,
          ))
          .inDays;
      if (diffDays < 0) {
        return const HomeWidgetPreviewData(
          subtitle: '尚未开学',
          emptyMessage: '本学期尚未开始',
        );
      }
      final payloadMaxWeek = (data['max_week'] as num?)?.toInt() ?? 0;
      final baseMaxWeek =
          payloadMaxWeek > 0 ? payloadMaxWeek : _defaultMaxWeek;
      final effectiveMaxWeek =
          maxCourseWeek > baseMaxWeek ? maxCourseWeek : baseMaxWeek;
      final computedWeek =
          teachingWeekFor(today, semesterStart: semesterStart) ??
              (diffDays ~/ 7 + 1);
      if (computedWeek > effectiveMaxWeek) {
        return const HomeWidgetPreviewData(
          subtitle: '本学期已结束',
          emptyMessage: '本学期已结束',
        );
      }
      academicWeek = computedWeek;
    } else if (hasWeekBoundCourse) {
      // 有按周次排课的课程但未设置开学日期时，不能跳过周次过滤将所有周次的课混在一起显示。
      return const HomeWidgetPreviewData(
        subtitle: '未设开学日',
        emptyMessage: '请打开 App 设置开学日期',
      );
    }

    final weekText = academicWeek == null ? '' : '第$academicWeek周 ';
    final date = '${now.month}.${now.day} $weekText周$weekName';

    final matchingCourses = <Map<String, dynamic>>[];
    for (final item in rawCourses) {
      final courseWeekday = (item['weekday'] as num?)?.toInt() ?? 0;
      if (courseWeekday != weekday) continue;
      final weeks = (item['weeks'] as List<dynamic>?)
              ?.map((e) => (e as num?)?.toInt() ?? 0)
              .where((w) => w > 0)
              .toList() ??
          const <int>[];
      if (academicWeek != null &&
          weeks.isNotEmpty &&
          !weeks.contains(academicWeek)) {
        continue;
      }
      matchingCourses.add(item);
    }
    matchingCourses.sort((a, b) {
      final startA = (a['start_section'] as num?)?.toInt() ?? 0;
      final startB = (b['start_section'] as num?)?.toInt() ?? 0;
      return startA.compareTo(startB);
    });

    return HomeWidgetPreviewData(
      subtitle: date,
      items: matchingCourses.map((course) {
        final startSection = (course['start_section'] as num?)?.toInt() ?? 1;
        final rawEnd =
            (course['end_section'] as num?)?.toInt() ?? startSection;
        final endSection = rawEnd < startSection ? startSection : rawEnd;
        final time = startSection >= 1 &&
                endSection <= scheduleSectionEnds.length
            ? '${scheduleSectionStarts[startSection - 1]}-${scheduleSectionEnds[endSection - 1]}'
            : startSection == endSection
                ? '第$startSection节'
                : '第$startSection-$endSection节';
        final location = course['location']?.toString() ?? '';
        final teacher = course['teacher']?.toString() ?? '';
        return HomeWidgetPreviewItem(
          title: course['name']?.toString() ?? '',
          primaryDetail: time,
          secondaryDetail: [location, teacher]
              .where((value) => value.isNotEmpty)
              .join(' · '),
          color: course['color']?.toString() ?? '#3B82F6',
        );
      }).toList(),
    );
  }

  static String _date(DateTime value) =>
      '${value.year}-${value.month.toString().padLeft(2, '0')}-${value.day.toString().padLeft(2, '0')}';

  static String _time(DateTime value) =>
      '${value.hour.toString().padLeft(2, '0')}:${value.minute.toString().padLeft(2, '0')}';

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
