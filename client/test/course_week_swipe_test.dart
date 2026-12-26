import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as image;
import 'package:image_picker_platform_interface/image_picker_platform_interface.dart';
import 'package:provider/provider.dart';
import 'package:timetable/timetable_week.dart' show TimetableCourseEditor;
import 'package:shenliyuan/models/user.dart';
import 'package:shenliyuan/providers/auth_provider.dart';
import 'package:shenliyuan/providers/course_schedule_provider.dart';
import 'package:shenliyuan/providers/edu_provider.dart';
import 'package:shenliyuan/providers/theme_provider.dart';
import 'package:shenliyuan/screens/course_schedule_screen.dart';
import 'package:shenliyuan/screens/course_schedule_settings_screen.dart';
import 'package:shenliyuan/widgets/app_card.dart';
import 'package:shenliyuan/theme/app_palette.dart';
import 'package:shenliyuan/theme/app_theme.dart';
import 'package:shenliyuan/theme/app_theme_style.dart';
import 'package:shenliyuan/features/academic/storage/academic_persistence_gate.dart';
import 'package:shenliyuan/features/academic/domain/academic_provider.dart';
import 'package:shenliyuan/features/campus_data/storage/account_scoped_snapshot_store.dart';
import 'package:shenliyuan/features/campus_data/storage/personal_snapshot_models.dart';
import 'package:shenliyuan/features/campus_data/storage/schedule_cache_store.dart';
import 'package:shenliyuan/models/course_term.dart';
import 'package:shenliyuan/platform/contracts/preferences_store.dart';
import 'package:shenliyuan/features/theme_pack/theme_manifest.dart';
import 'package:shenliyuan/features/theme_pack/theme_appearance.dart';
import 'package:shenliyuan/features/theme_pack/theme_pack_codec.dart';
import 'package:shenliyuan/features/theme_pack/theme_pack_store.dart';

import 'helpers/load_test_fonts.dart';
import 'theme_pack/theme_pack_test.dart' show themeFixture, themeImage;

class _ScheduleAppearanceProvider extends ThemeProvider {
  _ScheduleAppearanceProvider(this.appearance) : super(loadOnStart: false);

  @override
  final ThemeAppearance appearance;
}

class _FailingSchedulePreferences extends MemoryPreferencesStore {
  bool fail = true;

  @override
  Future<bool> setString(String key, String value) async =>
      fail && key == 'schedule_text_color'
          ? false
          : await super.setString(key, value);

  @override
  Future<bool> setInt(String key, int value) async =>
      fail && key == 'course_reminder_advance_minutes'
          ? false
          : await super.setInt(key, value);
}

/// 无延迟的内存快照存储。不能用 YieldingPersonalSnapshotStore：
/// 它的 `Future.delayed(Duration.zero)` 在 testWidgets 的 FakeAsync 里、
/// 首次 pump 之前永远不会完成，会导致 setup await 挂死。
class _MemorySnapshotStore implements AccountScopedSnapshotStore {
  PersonalSnapshot? _snapshot;
  Completer<bool>? pendingWrite;
  int writes = 0;

  @override
  final String accountFingerprint = 'course-test-account';

  @override
  Future<void> clearUser() async {
    _snapshot = null;
  }

  @override
  Future<void> close() async {}

  @override
  Future<void> deleteType(PersonalDataType type) async {
    if (_snapshot?.type == type) _snapshot = null;
  }

  @override
  Future<PersonalSnapshot?> read({
    required PersonalDataType type,
    required String sourceSystem,
    required String sourceAccountId,
  }) async {
    final snapshot = _snapshot;
    if (snapshot == null || snapshot.type != type) return null;
    return PersonalSnapshot(
      appUserFingerprint: snapshot.appUserFingerprint,
      sourceAccountFingerprint: snapshot.sourceAccountFingerprint,
      type: snapshot.type,
      schemaVersion: snapshot.schemaVersion,
      encryptionVersion: snapshot.encryptionVersion,
      fetchedAt: snapshot.fetchedAt,
      expiresAt: snapshot.expiresAt,
      contentHash: snapshot.contentHash,
      payload: Map<String, dynamic>.from(snapshot.payload),
    );
  }

  @override
  Future<void> write({
    required PersonalDataType type,
    required int schemaVersion,
    required String sourceSystem,
    required String sourceAccountId,
    required Map<String, dynamic> payload,
    DateTime? fetchedAt,
    DateTime? expiresAt,
  }) async {
    writes++;
    final pending = pendingWrite;
    if (pending != null && !await pending.future) throw StateError('测试保存失败');
    _snapshot = PersonalSnapshot(
      appUserFingerprint: accountFingerprint,
      sourceAccountFingerprint: 'test-source',
      type: type,
      schemaVersion: schemaVersion,
      encryptionVersion: 1,
      fetchedAt: fetchedAt ?? DateTime.now().toUtc(),
      expiresAt: expiresAt,
      contentHash: 'test-content-hash',
      payload: Map<String, dynamic>.from(payload),
    );
  }
}

class _CourseAuthProvider extends ChangeNotifier implements AuthProvider {
  _CourseAuthProvider({required this.client});

  final Dio client;
  int _authEpoch = 0;

  void renewSession() {
    _authEpoch++;
    notifyListeners();
  }

  @override
  User? get user =>
      User(id: 1, studentId: 's1', nickname: '测试用户', createdAt: DateTime(2026));

  @override
  bool get isLoggedIn => true;

  @override
  int get sessionGeneration => 0;

  @override
  int get accountSessionEpoch => _authEpoch;

  @override
  Dio get dio => client;

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

class _CourseTestSchedule extends CourseScheduleProvider {
  _CourseTestSchedule(Dio dio, _MemorySnapshotStore store, this.academicIdentity)
      : super(dio, (_) => store);

  @override
  final AcademicIdentityKey? academicIdentity;
}

class _CourseTestImagePicker extends ImagePickerPlatform {
  @override
  Future<XFile?> getImageFromSource({
    required ImageSource source,
    ImagePickerOptions options = const ImagePickerOptions(),
  }) async {
    final fixture = image.Image(width: 120, height: 64);
    image.fill(fixture, color: image.ColorRgb8(225, 239, 246));
    for (final y in [16, 32, 48]) {
      image.drawLine(
        fixture, x1: 0, y1: y, x2: 119, y2: y,
        color: image.ColorRgb8(32, 70, 96),
      );
    }
    return XFile.fromData(image.encodePng(fixture), name: 'timetable.png');
  }
}

class _BoundEduProvider extends EduProvider {
  _BoundEduProvider() : super(Dio());

  @override
  bool get isBound => true;

  @override
  bool get isStatusLoaded => true;

  @override
  void setUserId(String userId) {}

  @override
  Future<void> ensureStatusLoaded() async {}

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

/// 从表头里找到「学期标题  M/D - M/D」的周日期文本。
String? _weekHeaderText(WidgetTester tester) {
  final datePattern = RegExp(r'\d{1,2}/\d{1,2} - \d{1,2}/\d{1,2}');
  for (final text in tester.widgetList<Text>(find.byType(Text))) {
    // 页头日期区间用 en dash 排版，这里统一成连字符再比较。
    final data = (text.data ?? '').replaceAll('–', '-');
    if (datePattern.hasMatch(data)) return data;
  }
  return null;
}

DateTime _mondayOf(DateTime d) {
  return DateTime(d.year, d.month, d.day)
      .subtract(Duration(days: d.weekday - 1));
}

void main() {
  setUpAll(() async {
    await loadTestFonts();
    final icons = FontLoader('MaterialIcons')
      ..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf'));
    await icons.load();
  });
  setUp(() {
    AcademicPersistenceRegistry.set('1', enabled: true);
    const widgets = MethodChannel('shenliyuan/widget');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(widgets, (call) async => null);
    addTearDown(() => TestDefaultBinaryMessengerBinding
        .instance.defaultBinaryMessenger
        .setMockMethodCallHandler(widgets, null));
  });

  tearDown(() {
    AcademicPersistenceRegistry.clear('1');
    AppPreferencesStore.setCustomInstance(null);
  });

  Future<void> openArchives(WidgetTester tester) async {
    await tester.tap(find.byIcon(Icons.more_horiz_rounded));
    await tester.pumpAndSettle();
    await tester.tap(find.text('课表存档'));
    await tester.pumpAndSettle();
  }

  testWidgets('存档面板从空列表更新，读取失败后可重试载入', (tester) async {
    final store = _MemorySnapshotStore();
    final page = await _pumpCourse(tester, memoryStore: store);
    await openArchives(tester);
    expect(find.text('暂无存档'), findsOneWidget);
    await _captureDisplay(tester, 'archive-empty');
    const name = '学期初的原始课表';
    await page.scheduleProvider.saveCurrentAsArchive(name);
    await tester.pumpAndSettle();
    expect(find.text('暂无存档'), findsNothing);
    await tester.ensureVisible(find.text(name));
    await tester.pumpAndSettle();
    await _captureDisplay(tester, 'archive-list');
    final pending = Completer<bool>();
    store.pendingWrite = pending;
    await tester.tap(find.text(name));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 150));
    expect(find.byType(CircularProgressIndicator), findsWidgets);
    store.pendingWrite = null;
    pending.complete(false);
    await tester.pumpAndSettle();
    expect(find.text('载入存档失败，请重试'), findsOneWidget);
    expect(find.text(name), findsOneWidget);
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
    await tester.tap(find.text(name));
    await tester.pumpAndSettle();
    expect(find.text(name), findsNothing);
    expect(page.scheduleProvider.courses.single.name, '高等数学');
    expect(tester.takeException(), isNull);
    await _disposeCourse(tester, page);
  });

  testWidgets('存档命名期间切换学期，不得把原学期操作提交到新学期', (tester) async {
    final page = await _pumpCourse(tester,
        themeMode: ThemeMode.dark,
        physicalSize: const Size(360, 780),
        textScaleFactor: 1.3);
    final sc = page.scheduleProvider;
    await openArchives(tester);
    await tester.tap(find.text('保存当前课表为新存档'));
    await tester.pumpAndSettle();
    expect(find.text('保存为存档'), findsOneWidget);
    await _captureDisplay(tester, 'archive-name-dark');
    await sc.switchTerm(sc.buildTerm('2020', 1));
    await tester.pumpAndSettle();
    expect(find.text('保存为存档'), findsNothing);
    expect(find.text('课表存档'), findsNothing);
    expect(sc.archives, isEmpty);
    expect(tester.takeException(), isNull);
    await _disposeCourse(tester, page);
  });

  testWidgets('应用主题同步课表颜色选择，手动调整、重新应用和撤销保持真实颜色', (tester) async {
    final directory = await tester.runAsync(
        () => Directory.systemTemp.createTemp('schedule-theme-sync-'));
    addTearDown(() => directory!.delete(recursive: true));
    final theme = ThemeProvider(
        loadOnStart: false,
        themePackStore: ThemePackStore(directory: directory));
    final page = await _pumpCourse(tester,
        appearanceProvider: theme,
        initialPreferences: const {
          'schedule_text_color': 'dark',
          'schedule_course_color': 'blue'
        });
    late InstalledTheme installed;
    await tester.runAsync(() async {
      await theme.loadThemeForTesting();
      final manifest = themeFixture();
      for (final mode in ['light', 'dark']) {
        manifest[mode]['tokens']['courseCardText'] = '#6D4C9A';
        manifest[mode]['coursePalette'] = List.filled(5, '#D2D4FF');
      }
      installed = await theme.installTheme(PreparedThemePack(
          ThemeManifest.parse(manifest, appVersion: '9.0.0'),
          {'preview/cover.png': themeImage(1080, 2340)}));
      await theme.applyInstalledTheme(installed, ThemeGroup.defaultApply);
    });
    await tester.pumpAndSettle();
    expect(tester.widget<Text>(find.text('高等数学')).style!.color,
        const Color(0xFF6D4C9A));
    expect(_courseDecoration(tester, '高等数学').color, const Color(0xFFD2D4FF));
    await _openDisplaySettings(tester);
    final cocoa = ScheduleColorOption.of(const Color(0xFF4A3426));
    expect(theme.scheduleTextColorPreference, ScheduleColorOption.theme);
    expect(theme.scheduleCourseColorPreference, ScheduleColorOption.theme);
    await _openDisplayColorPicker(tester, '文字颜色');
    final swatch = find.byKey(ValueKey('schedule-swatch-${cocoa.name}'));
    await tester.ensureVisible(swatch);
    await tester.pumpAndSettle();
    await tester.runAsync(() async {
      await tester.tap(swatch);
      await tester.pumpAndSettle();
    });
    expect(theme.scheduleTextColorPreference, cocoa);
    expect(
        (await AppPreferencesStore.getInstance())
            .getString('schedule_text_color'),
        'dark');
    final savedAppearance = (await AppPreferencesStore.getInstance())
        .getString(ThemeProvider.appearanceKey);
    await tester.runAsync(() => theme.startTrial(
        installed: installed, groups: ThemeGroup.defaultApply));
    await tester.pumpAndSettle();
    expect(theme.scheduleTextColorPreference, ScheduleColorOption.theme);
    await tester.runAsync(theme.endTrial);
    await tester.pumpAndSettle();
    expect(theme.scheduleTextColorPreference, cocoa);
    expect(
        (await AppPreferencesStore.getInstance())
            .getString(ThemeProvider.appearanceKey),
        savedAppearance);
    await tester.runAsync(
        () => theme.applyInstalledTheme(installed, ThemeGroup.defaultApply));
    await tester.pumpAndSettle();
    expect(theme.scheduleTextColorPreference, ScheduleColorOption.theme);
    await tester.runAsync(theme.restorePreviousAppearance);
    await tester.pumpAndSettle();
    expect(theme.scheduleTextColorPreference, cocoa);
    await _closeDisplaySettings(tester);
    expect(tester.widget<Text>(find.text('高等数学')).style!.color,
        cocoa.color);
    expect(tester.takeException(), isNull);
    await _disposeCourse(tester, page);
  });

  testWidgets('课表字号和颜色可保存、重新进入并恢复原默认显示', (tester) async {
    var page = await _pumpCourse(tester);
    final defaultSize = tester.widget<Text>(find.text('高等数学')).style!.fontSize!;
    final defaultColor = _courseDecoration(tester, '高等数学').color;
    final defaultTextColor =
        tester.widget<Text>(find.text('高等数学')).style!.color;

    await _openDisplaySettings(tester);
    await tester.scrollUntilVisible(find.text('字体大小'), 100,
        scrollable: _settingsScrollable());
    await tester.pumpAndSettle();
    final fontTile = find
        .ancestor(
          of: find.text('字体大小'),
          matching: find.byType(Column),
        )
        .first;
    final fontSlider =
        find.descendant(of: fontTile, matching: find.byType(Slider));
    final sliderRect = tester.getRect(fontSlider);
    await tester.tapAt(
        Offset(sliderRect.left + sliderRect.width * .75, sliderRect.center.dy));
    await tester.pumpAndSettle();
    await _selectDisplayColor(tester, '文字颜色', 'dark');
    await _selectDisplayColor(tester, '课程块颜色', '#8E98A8');
    await _captureDisplay(tester, 'settings-custom');

    final prefs = await AppPreferencesStore.getInstance();
    final saved = <String, Object>{
      'schedule_font_scale': prefs.getDouble('schedule_font_scale')!,
      'schedule_text_color': prefs.getString('schedule_text_color')!,
      'schedule_course_color': prefs.getString('schedule_course_color')!,
    };
    expect(saved['schedule_font_scale'], greaterThan(1));
    expect(saved['schedule_text_color'], 'dark');
    expect(saved['schedule_course_color'], '#8E98A8');
    await _closeDisplaySettings(tester);
    expect(tester.widget<Text>(find.text('高等数学')).style!.fontSize,
        closeTo(defaultSize * (saved['schedule_font_scale']! as double), .001));
    expect(tester.widget<Text>(find.text('高等数学')).style!.color,
        ScheduleColorOption.dark.color);
    expect(_courseDecoration(tester, '高等数学').color,
        const Color(0xFF8E98A8));
    await _captureDisplay(tester, 'course-custom');
    await _disposeCourse(tester, page);

    page = await _pumpCourse(tester, initialPreferences: saved);
    expect(tester.widget<Text>(find.text('高等数学')).style!.color,
        ScheduleColorOption.dark.color);
    expect(tester.widget<Text>(find.text('高等数学')).style!.fontSize,
        closeTo(defaultSize * (saved['schedule_font_scale']! as double), .001));
    await _openDisplaySettings(tester);
    await tester.scrollUntilVisible(find.text('恢复默认显示'), 220,
        scrollable: _settingsScrollable());
    await tester.pumpAndSettle();
    await tester.tap(find.text('恢复默认显示'));
    await tester.pumpAndSettle();
    await _closeDisplaySettings(tester);
    expect(tester.widget<Text>(find.text('高等数学')).style!.fontSize, defaultSize);
    expect(
        tester.widget<Text>(find.text('高等数学')).style!.color, defaultTextColor);
    expect(_courseDecoration(tester, '高等数学').color, defaultColor);
    expect(
        (await AppPreferencesStore.getInstance())
            .getDouble('schedule_font_scale'),
        1);
    await _captureDisplay(tester, 'course-restored');
    expect(tester.takeException(), isNull);
    await _disposeCourse(tester, page);
  });

  testWidgets('提醒时间保存失败保留原值，当前设置页可以再次选择', (tester) async {
    final page = await _pumpCourse(tester);
    final prefs = _FailingSchedulePreferences();
    AppPreferencesStore.setCustomInstance(prefs);
    await tester.tap(find.byIcon(Icons.more_horiz_rounded));
    await tester.pumpAndSettle();
    await tester.tap(find.text('课表设置'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('提醒时间'));
    await tester.pumpAndSettle();
    await _captureDisplay(tester, 'reminder-initial');

    Future<void> selectMinutes() async {
      await tester.tap(find.text('提醒时间'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('提前 15 分钟'));
      await tester.pumpAndSettle();
    }

    await selectMinutes();
    expect(find.text('操作失败，请重试'), findsOneWidget);
    expect(find.text('提前 5 分钟'), findsOneWidget);
    await _captureDisplay(tester, 'reminder-error');
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
    prefs.fail = false;
    await selectMinutes();
    expect(prefs.getInt('course_reminder_advance_minutes'), 15);
    expect(find.text('提前 15 分钟'), findsOneWidget);
    await _captureDisplay(tester, 'reminder-recovered');
    await _disposeCourse(tester, page);
  });

  testWidgets('颜色保存失败显示原选择并可重试', (tester) async {
    final page = await _pumpCourse(tester);
    final prefs = _FailingSchedulePreferences();
    AppPreferencesStore.setCustomInstance(prefs);
    await _openDisplaySettings(tester);
    await _selectDisplayColor(tester, '文字颜色', 'dark');
    expect(find.text('没有保存成功，请重试'), findsOneWidget);
    expect(
        tester.getSemantics(
            find.byKey(const ValueKey('schedule-swatch-theme'))),
        matchesSemantics(label: '默认，跟随主题', isButton: true, isSelected: true,
            hasSelectedState: true, hasTapAction: true));
    expect(prefs.getString('schedule_text_color'), isNull);
    prefs.fail = false;
    await _selectDisplayColor(tester, '文字颜色', 'dark');
    expect(prefs.getString('schedule_text_color'), 'dark');
    expect(tester.takeException(), isNull);
    await _disposeCourse(tester, page);
  });

  for (final mode in [ThemeMode.light, ThemeMode.dark]) {
    testWidgets('最大课表字号与系统大字在单节、非本周、冲突课程无溢出 $mode', (tester) async {
      final page = await _pumpCourse(
        tester,
        physicalSize: const Size(360, 800),
        themeMode: mode,
        textScaleFactor: 1.3,
        initialPreferences: const {
          'slot_height': 55.0,
          'schedule_font_scale': 1.5,
          'schedule_text_color': 'dark',
          'schedule_course_color': 'blue',
        },
        seededCourses: [
          for (final entry in [
            (1, 1, [1]),
            (2, 2, [2]),
            (3, 3, [1]),
            (4, 3, [1])
          ])
            {
              'id': entry.$1,
              'name': '课程${entry.$1}',
              'location': '综合楼 A224',
              'weekday': entry.$2,
              'start_section': 1,
              'end_section': 1,
              'weeks': entry.$3,
            },
        ],
      );
      final foreground = mode == ThemeMode.dark
          ? Colors.white
          : ScheduleColorOption.dark.color;
      for (final name in ['课程1', '课程2']) {
        expect(tester.widget<Text>(find.text(name)).style!.color, foreground);
      }
      final prefs = await AppPreferencesStore.getInstance();
      expect(prefs.getString('schedule_text_color'), 'dark');
      expect(_courseDecoration(tester, '课程1').color,
          ScheduleColorOption.blue.color);
      expect(_courseDecoration(tester, '课程2').color, const Color(0xFF9E9E9E));
      expect(
          _courseDecoration(tester, '2门课程冲突').color, const Color(0xFFE65100));
      expect(tester.takeException(), isNull);
      await _captureDisplay(tester, 'large-${mode.name}');
      await _openDisplaySettings(tester);
      await _captureDisplay(tester, 'settings-large-${mode.name}');
      expect(tester.takeException(), isNull);
      await _disposeCourse(tester, page);
    });
  }

  testWidgets('粘贴 JSON 只在整批有效且保存成功后覆盖旧课，保留离散周', (tester) async {
    final store = _MemorySnapshotStore();
    final page = await _pumpCourse(tester, memoryStore: store);
    final schedule = page.scheduleProvider;
    await schedule.applyFetchedCourses([
      {
        'name': '原有课程',
        'time': 1,
        'end_time': 2,
        'week_day': 1,
        'weeks': [1, 2],
      }
    ]);
    await tester.pumpAndSettle();
    await tester.tap(find.byIcon(Icons.more_horiz_rounded));
    await tester.pumpAndSettle();
    await tester.tap(find.text('添加自定义课程'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('粘贴 JSON'));
    await tester.pumpAndSettle();
    Future<void> submit(String json) async {
      await tester.enterText(find.byType(TextField).last, json);
      await tester.tap(find.text('解析并导入'));
      await tester.pumpAndSettle();
    }

    const course = '{"name":"补课","weeks":[1,3],"dayOfWeek":1,'
        '"startNode":1,"endNode":2}';
    final writesBefore = store.writes;
    await submit('{"courses":[$course,{"name":"残缺课程"}]}');
    expect(find.text('覆盖原有'), findsNothing);
    expect(store.writes, writesBefore);
    expect(schedule.courses.single.name, '原有课程');

    const valid = '{"action":"add","courses":[$course]}';
    await submit(valid);
    store.pendingWrite = Completer<bool>()..complete(false);
    await tester.tap(find.text('覆盖原有'));
    await tester.pumpAndSettle();
    expect(schedule.courses.single.name, '原有课程');
    expect(find.text('解析并导入'), findsOneWidget);
    expect(tester.takeException(), isNull);

    store.pendingWrite = null;
    await submit(valid);
    final beforeRetry = store.writes;
    await tester.tap(find.text('覆盖原有'));
    await tester.pumpAndSettle();
    expect(store.writes, beforeRetry + 1);
    expect(schedule.courses.single.name, '补课');
    expect(schedule.courses.single.weeks, [1, 3]);
    expect(find.text('解析并导入'), findsNothing);
    await schedule.loadCachedCoursesIfAvailable();
    expect(schedule.courses.single.name, '补课');
    expect(tester.takeException(), isNull);
    await _disposeCourse(tester, page);
  });

  testWidgets('手动添加显示保存状态，失败提示留在弹窗中，重试后立即关闭并显示课程', (tester) async {
    final store = _MemorySnapshotStore();
    final page = await _pumpCourse(tester, memoryStore: store);
    await page.scheduleProvider.applyFetchedCourses([
      {
        'name': '原有课程',
        'time': 1,
        'end_time': 2,
        'week_day': 1,
        'weeks': [1, 2],
      }
    ]);
    await tester.pumpAndSettle();
    await tester.tap(find.byIcon(Icons.more_horiz_rounded));
    await tester.pumpAndSettle();
    await tester.tap(find.text('课表设置'));
    await tester.pumpAndSettle();
    expect(find.text('课程管理'), findsNothing);
    expect(find.text('添加自定义课程'), findsNothing);
    await tester.pageBack();
    await tester.pumpAndSettle();
    await tester.tap(find.byIcon(Icons.more_horiz_rounded));
    await tester.pumpAndSettle();
    await tester.tap(find.text('添加自定义课程'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(
        tester
            .widget<TextButton>(find.widgetWithText(TextButton, '添加'))
            .onPressed,
        isNull,
        reason: '没填课名不能添加');
    await tester.enterText(find.byType(TextField).first, '手动补课');
    await tester.scrollUntilVisible(find.text('单周'), 120,
        scrollable: find
            .descendant(
                of: find.byType(TimetableCourseEditor),
                matching: find.byType(Scrollable))
            .first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('单周'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const ValueKey('week-grid-1')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('week-grid-1')));
    await tester.pumpAndSettle();
    store.pendingWrite = Completer<bool>();
    final writesBefore = store.writes;
    await tester.tap(find.text('添加'));
    await tester.pump();
    expect(find.text('保存中'), findsOneWidget);
    expect(
        tester
            .widget<TextButton>(find.widgetWithText(TextButton, '保存中'))
            .onPressed,
        isNull);
    expect(store.writes, writesBefore + 1);
    store.pendingWrite!.complete(false);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await tester.drag(
        find
            .descendant(
                of: find.byType(TimetableCourseEditor),
                matching: find.byType(ListView))
            .first,
        const Offset(0, 1000));
    await tester.pumpAndSettle();
    expect(find.textContaining('保存失败，请重试'), findsOneWidget);
    expect(page.scheduleProvider.courses.any((c) => c.name == '手动补课'), isFalse);
    expect(
        tester.widget<TextField>(find.byType(TextField).first).controller!.text,
        '手动补课');
    store.pendingWrite = null;
    await tester.tap(find.text('添加'));
    await tester.pumpAndSettle();
    expect(find.byType(TimetableCourseEditor), findsNothing);
    final added = page.scheduleProvider.courses
        .singleWhere((c) => c.name == '手动补课');
    expect(added.weeks, [
      for (var w = 3; w <= page.scheduleProvider.currentTerm.maxWeek; w += 2) w
    ]);
    expect(tester.takeException(), isNull);
    await _disposeCourse(tester, page);
  });

  testWidgets('课表加号 AI 导入单日全节次和备注并避免重复写入', (tester) async {
    const note = '有考试的同学在考试时段自行前往考场。';
    const notice = '明天11月30日为实验【数据整理实训】\n时间：1-12节\n地点：实验楼B206\n\n$note';
    final store = _MemorySnapshotStore();
    var recognitionCount = 0;
    final page = await _pumpCourse(
      tester,
      memoryStore: store,
      semesterStart: DateTime(2026, 8, 24),
      noticeRequest: (options, handler) {
        final form = options.data as FormData;
        expect(Map<String, String>.fromEntries(form.fields)['text'], notice);
        expect(form.fields.any((field) => field.key == 'class_label'), isFalse);
        _finishNoticeRequest(options, handler, courses: [
          _noticeCourse(
            name: '数据整理实训', date: '2026-11-30', start: 1, end: 12,
            location: ++recognitionCount == 1 ? '实验楼B206' : '实验楼 B206',
            note: note,
          ),
        ]);
      },
    );
    await page.scheduleProvider.applyFetchedCourses([
      {'name': '原有课程', 'time': 1, 'end_time': 2, 'week_day': 2, 'weeks': [15]},
    ]);
    await tester.pumpAndSettle();
    final shortcut = find.byKey(const ValueKey('schedule-ai-import'));
    final more = find.byIcon(Icons.more_horiz_rounded);
    final actionOffset = tester.getCenter(more) - tester.getCenter(shortcut);
    expect(actionOffset.dx, closeTo(48, 1));
    expect(actionOffset.dy, closeTo(0, 1));
    expect(tester.getSize(shortcut), const Size(48, 48));
    expect(tester.widget<IconButton>(shortcut).tooltip, 'AI 导入课表');
    await _captureDisplay(tester, 'ai-import-entry');
    final writes = store.writes;
    for (var attempt = 0; attempt < 2; attempt++) {
      await tester.tap(shortcut);
      await tester.pumpAndSettle();
      expect(tester.widget<FilledButton>(
        find.widgetWithText(FilledButton, '识别并预览'),
      ).onPressed, isNull);
      await tester.enterText(find.byType(TextField), notice);
      await tester.pump();
      if (attempt == 0) await _captureDisplay(tester, 'ai-import-text');
      await tester.tap(find.text('识别并预览'));
      await tester.pumpAndSettle();
      expect(find.text('导入预览'), findsOneWidget);
      expect(find.textContaining('2026年11月30日 周一'), findsOneWidget);
      expect(find.textContaining(note), findsOneWidget);
      expect(store.writes, writes + attempt);
      if (attempt == 0) await _captureDisplay(tester, 'ai-import-review');
      await tester.tap(find.text('确认添加'));
      await tester.pumpAndSettle();
      expect(find.text('AI 导入课表'), findsNothing);
    }
    expect(store.writes, writes + 1);
    expect(find.text('第 15 周'), findsOneWidget);
    final course = page.scheduleProvider.courses.singleWhere(
      (course) => course.name == '数据整理实训',
    );
    expect(course.weeks, [15]);
    expect((course.weekday, course.startSection, course.endSection), (1, 1, 12));
    expect(course.location, '实验楼B206');
    expect(course.note, note);
    final persisted = await ScheduleCacheStore(
      appUserId: '1', sourceAccountId: 'edu-1', snapshotStore: store,
    ).readTerm(year: '2026', semester: 3);
    expect(persisted!.manualCourses.single['note'], note);
    await tester.tap(find.text('数据整理实训').last);
    await tester.pumpAndSettle();
    expect(find.text(note), findsOneWidget);
    await _captureDisplay(tester, 'ai-import-detail');
    expect(tester.takeException(), isNull);
    await _disposeCourse(tester, page);
  });

  testWidgets('AI 导入精确钟点时换算节次，不对齐时保留原文让用户补齐', (tester) async {
    const earlyNotice = '下周三9:00到10:45实验课，实验楼B206';
    const exactNotice = '下周三8:55到10:45实验课，实验楼B206';
    final page = await _pumpCourse(
      tester,
      semesterStart: DateTime(2026, 8, 24),
      noticeRequest: (options, handler) {
        final form = options.data as FormData;
        final fields = Map<String, String>.fromEntries(form.fields);
        _finishNoticeRequest(options, handler, courses: [
          _noticeCourse(
            name: '实验课',
            date: '2026-12-02',
            start: 0,
            end: 0,
            startTime: fields['text'] == exactNotice ? '08:55' : '09:00',
            endTime: '10:45',
            location: '实验楼B206',
          ),
        ]);
      },
    );
    await page.scheduleProvider.applyFetchedCourses([]);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('schedule-ai-import')));
    await tester.pumpAndSettle();
    final input = find.byType(TextField);
    final submit = find.text('识别并预览');
    await tester.enterText(input, earlyNotice);
    await tester.pump();
    await tester.tap(submit);
    await tester.pumpAndSettle();
    expect(find.textContaining('09:00–10:45 无法对应完整课表节次'), findsOneWidget);
    expect(tester.widget<TextField>(input).controller!.text, earlyNotice);
    expect(page.scheduleProvider.manualCourses, isEmpty);

    await tester.enterText(input, exactNotice);
    await tester.pump();
    await tester.tap(submit);
    await tester.pumpAndSettle();
    expect(find.text('导入预览'), findsOneWidget);
    expect(find.textContaining('2026年12月2日 周三'), findsOneWidget);
    expect(find.text('第2-3节'), findsOneWidget);
    expect(page.scheduleProvider.manualCourses, isEmpty);
    await tester.tap(find.text('返回修改'));
    await tester.pumpAndSettle();
    expect(tester.widget<TextField>(input).controller!.text, exactNotice);
    expect(page.scheduleProvider.manualCourses, isEmpty);
    await tester.tap(submit);
    await tester.pumpAndSettle();
    await tester.tap(find.text('确认添加'));
    await tester.pumpAndSettle();
    expect(find.text('第 15 周'), findsOneWidget);
    final course =
        page.scheduleProvider.courses.singleWhere((c) => c.name == '实验课');
    expect(course.weeks, [15]);
    expect((course.weekday, course.startSection, course.endSection), (3, 2, 3));
    await _disposeCourse(tester, page);
  });

  testWidgets('图文 AI 导入选图后补字，修改内容后重新选班并保存离散周', (tester) async {
    final picker = ImagePickerPlatform.instance;
    ImagePickerPlatform.instance = _CourseTestImagePicker();
    addTearDown(() => ImagePickerPlatform.instance = picker);
    final requestedLabels = <String?>[];
    final requestedText = <String>[];
    final page = await _pumpCourse(
      tester,
      physicalSize: const Size(360, 800),
      themeMode: ThemeMode.dark,
      textScaleFactor: 1.5,
      // 转专业后，当前班级与之前分配学号时的班级不同。
      academicIdentity: const AcademicIdentityKey(
        appUserId: '1',
        providerId: AcademicProviderId.syluUndergraduate,
        studentId: '1999990107',
      ),
      noticeRequest: (options, handler) {
        final form = options.data as FormData;
        final fields = Map<String, String>.fromEntries(form.fields);
        requestedText.add(fields['text']!);
        expect(form.files.single.key, 'image');
        final label = fields['class_label'];
        requestedLabels.add(label);
        expect(fields.values, isNot(contains('1999990107')));
        if (label == null) {
          _finishNoticeRequest(options, handler,
              classes: ['19999901班', '19999902班']);
        } else {
          _finishNoticeRequest(options, handler, courses: [
            _noticeCourse(
                name: '班级实训', weekday: 5, weeks: [1, 3, 5], start: 3, end: 4),
            _noticeCourse(
                name: '共同课程', weekday: 3, weeks: [2], start: 5, end: 6),
          ]);
        }
      },
    );
    await page.scheduleProvider.applyFetchedCourses([]);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('schedule-ai-import')));
    await tester.pumpAndSettle();
    final pick = tester.widget<TextButton>(
      find.widgetWithText(TextButton, '选择图片'),
    );
    await tester.runAsync(() async {
      await (pick.onPressed! as Future<void> Function())();
    });
    await tester.pumpAndSettle();
    final thumbnail = find.byWidgetPredicate(
      (widget) => widget is Image && widget.semanticLabel == '已选课表图片',
    );
    final imageProvider = tester.widget<Image>(thumbnail).image;
    await tester.runAsync(
      () => precacheImage(imageProvider, tester.element(thumbnail)),
    );
    await tester.pump();
    expect(find.text('补充文字说明'), findsOneWidget);
    final description = find.byType(TextField);
    final submit = find.widgetWithText(FilledButton, '识别并预览');
    tester.view.viewInsets = const FakeViewPadding(bottom: 288);
    await tester.pumpAndSettle();
    await tester.ensureVisible(description);
    await tester.enterText(description, '保留单双周');
    await tester.pumpAndSettle();
    expect(tester.getBottomRight(submit).dy, lessThanOrEqualTo(512));
    tester.view.viewInsets = const FakeViewPadding(bottom: 620);
    await tester.pumpAndSettle();
    expect(
      tester.widget<EditableText>(find.byType(EditableText)).focusNode.hasFocus,
      isTrue,
    );
    expect(tester.takeException(), isNull);
    tester.view.resetViewInsets();
    await tester.pumpAndSettle();
    await _captureDisplay(tester, 'ai-import-image');
    await tester.tap(submit);
    await tester.pumpAndSettle();
    expect(requestedLabels, [null]);
    expect(page.scheduleProvider.manualCourses, isEmpty);
    expect(find.text('选择当前班级'), findsOneWidget);
    expect(tester.widget<TextField>(description).controller!.text, '保留单双周');
    await tester.ensureVisible(description);
    await tester.enterText(description, '保留单双周，考试时段自行去考试');
    await tester.pumpAndSettle();
    expect(find.text('选择当前班级'), findsNothing);
    expect(thumbnail, findsOneWidget);
    await tester.tap(submit);
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('19999902班').last);
    await tester.tap(find.text('19999902班').last);
    await tester.pumpAndSettle();
    await _captureDisplay(tester, 'ai-import-class');
    await tester.tap(find.text('预览所选班级'));
    await tester.pumpAndSettle();
    expect(find.text('导入预览'), findsOneWidget);
    expect(find.text('班级实训'), findsOneWidget);
    expect(find.text('共同课程'), findsOneWidget);
    expect(page.scheduleProvider.manualCourses, isEmpty);
    await tester.tap(find.text('确认添加'));
    await tester.pumpAndSettle();
    expect(requestedLabels, [null, null, '19999902班']);
    expect(requestedText, [
      '保留单双周',
      '保留单双周，考试时段自行去考试',
      '保留单双周，考试时段自行去考试',
    ]);
    final imported = page.scheduleProvider.courses.where((course) => course.id < 0);
    expect(imported, hasLength(2));
    final classCourse = imported.singleWhere((course) => course.name == '班级实训');
    expect(classCourse.weeks, [1, 3, 5]);
    await page.scheduleProvider.editCustomCourse(
      id: classCourse.id,
      name: classCourse.name,
      weekday: classCourse.weekday,
      startSection: 3,
      endSection: 4,
      startWeek: 1,
      endWeek: 5,
      location: 'A405',
    );
    expect(
      page.scheduleProvider.courses.singleWhere((c) => c.name == '班级实训').weeks,
      [1, 3, 5],
    );
    expect(tester.takeException(), isNull);
    await _disposeCourse(tester, page);
  });

  testWidgets('课表 AI 导入失败保留输入，重登后丢弃晚到结果', (tester) async {
    final lateResult = Completer<void>();
    var calls = 0;
    final page = await _pumpCourse(
      tester,
      noticeRequest: (options, handler) async {
        if (++calls == 1) {
          handler.reject(DioException(requestOptions: options));
          return;
        }
        await lateResult.future;
        _finishNoticeRequest(options, handler, courses: [
          _noticeCourse(name: '旧会话实训', weekday: 2, weeks: [1], start: 1, end: 2),
        ]);
      },
    );
    await page.scheduleProvider.applyFetchedCourses([]);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('schedule-ai-import')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), '星期二第1周第1-2节实训');
    await tester.pump();
    await tester.tap(find.text('识别并预览'));
    await tester.pumpAndSettle();
    expect(find.textContaining('输入已保留'), findsOneWidget);
    expect(find.text('星期二第1周第1-2节实训'), findsOneWidget);
    await tester.tap(find.text('识别并预览'));
    await tester.pump();
    expect(find.text('正在识别…'), findsOneWidget);
    page.auth.renewSession();
    lateResult.complete();
    await tester.pumpAndSettle();
    expect(find.textContaining('账号或学期已切换'), findsOneWidget);
    expect(page.scheduleProvider.manualCourses, isEmpty);
    expect(tester.takeException(), isNull);
    await _disposeCourse(tester, page);
  });

  testWidgets('AI 导入预览取消或会话变化都不会写入课表', (tester) async {
    final store = _MemorySnapshotStore();
    final page = await _pumpCourse(
      tester,
      memoryStore: store,
      noticeRequest: (options, handler) {
        _finishNoticeRequest(options, handler, courses: [
          _noticeCourse(
            name: '待确认实训', weekday: 2, weeks: [1], start: 1, end: 2,
          ),
        ]);
      },
    );
    await page.scheduleProvider.applyFetchedCourses([]);
    await tester.pumpAndSettle();
    final saved = store.writes;
    for (final cancel in [true, false]) {
      await tester.tap(find.byKey(const ValueKey('schedule-ai-import')));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), '第1周周二第1-2节实训');
      await tester.pump();
      await tester.tap(find.text('识别并预览'));
      await tester.pumpAndSettle();
      expect(find.text('导入预览'), findsOneWidget);
      expect(store.writes, saved);
      if (cancel) {
        await tester.tap(find.byTooltip('关闭'));
        await tester.pumpAndSettle();
        expect(find.text('导入预览'), findsNothing);
      } else {
        page.auth.renewSession();
        await tester.pump();
        await tester.tap(find.text('确认添加'));
        await tester.pumpAndSettle();
        expect(find.textContaining('账号或学期已切换'), findsOneWidget);
      }
      expect(store.writes, saved);
      expect(page.scheduleProvider.manualCourses, isEmpty);
    }
    await _disposeCourse(tester, page);
  });

  testWidgets('平板今日概览和周网格使用主题材质', (tester) async {
    final directory = await tester.runAsync(
        () => Directory.systemTemp.createTemp('schedule-tablet-theme-'));
    addTearDown(() => directory!.delete(recursive: true));
    final art = File('${directory!.path}/decorations/art.png');
    art.parent.createSync();
    art.writeAsBytesSync(themeImage(256, 256));
    final manifest = themeFixture();
    for (final mode in ['light', 'dark']) {
      manifest[mode]['componentOpacity'] = 0.7;
      manifest[mode]['frostedGlass'] = {'enabled': true, 'strength': 0.3};
      manifest[mode]['cardStyle'] = {'fill': 'tint', 'shadow': 'soft'};
      manifest[mode]['cardArt'] = {'image': 'decorations/art.png'};
      manifest[mode]['tokens']['courseCardText'] = '#FFFFFF';
    }
    final theme = _ScheduleAppearanceProvider(const ThemeAppearance.empty().apply(
      ThemeManifest.parse(manifest, appVersion: '9.0.0'),
      ThemeGroup.defaultApply,
      directory.path,
    ));
    final page = await _pumpCourse(tester,
        physicalSize: const Size(1280, 800), appearanceProvider: theme,
        seededCourses: [
      {
        'id': -1,
        'name': '今日测试课程',
        'course_code': 'CUSTOM',
        'weekday': DateTime.now().weekday,
        'start_section': 1,
        'end_section': 2,
        'weeks': [1],
      },
    ]);
    final overview = find.byKey(const ValueKey('schedule-tablet-overview'));
    final grid = find.byKey(const ValueKey('schedule-tablet-grid'));
    for (final surface in [overview, grid]) {
      expect(find.descendant(of: surface, matching: find.byType(BackdropFilter)),
          findsWidgets);
      expect(find.descendant(of: surface, matching: find.byType(ThemeCardArt)),
          findsWidgets);
      expect(tester.widgetList<DecoratedBox>(find.descendant(
        of: surface, matching: find.byType(DecoratedBox),
      )).map((box) => box.decoration).whereType<BoxDecoration>()
          .any((box) => (box.color?.a ?? 1) < 1), isTrue);
      expect(tester.widgetList<Container>(find.descendant(
        of: surface, matching: find.byType(Container),
      )).map((container) => container.decoration).whereType<ShapeDecoration>()
          .any((decoration) => decoration.shadows?.isNotEmpty ?? false), isTrue);
    }
    final course = find.descendant(of: overview, matching: find.text('今日测试课程'));
    expect(tester.widget<Text>(course).style!.color, Colors.white);
    // 课程格子本身不再重复叠加 ThemeCardArt 水印，只在平板外层概览和网格容器绘制。
    final courseCell = find.byKey(ValueKey('-1_${DateTime.now().weekday}_1'));
    expect(
      find.descendant(of: courseCell, matching: find.byType(ThemeCardArt)),
      findsNothing,
    );
    // 平板今日概览课程卡片支持点击查看详情，与手机网格交互一致。
    await tester.tap(course);
    await tester.pumpAndSettle();
    expect(find.text('编辑课程'), findsOneWidget);
    await tester.tapAt(const Offset(20, 20));
    await tester.pumpAndSettle();

    // 840px 窗口扣除 104px 侧栏后仅剩 736px，不强行双栏挤压周网格。
    tester.view.physicalSize = const Size(840, 1024);
    await tester.pumpWidget(MaterialApp(
      theme: theme.buildAppTheme(Brightness.light),
      home: MultiProvider(
        providers: [
          ChangeNotifierProvider<AuthProvider>.value(value: page.auth),
          ChangeNotifierProvider<EduProvider>.value(value: page.eduProvider),
          ChangeNotifierProvider<CourseScheduleProvider>.value(
              value: page.scheduleProvider),
          ChangeNotifierProvider<ThemeProvider>.value(value: theme),
        ],
        child: const Row(
          children: [
            SizedBox(width: 104),
            Expanded(child: CourseScheduleScreen()),
          ],
        ),
      ),
    ));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('schedule-tablet-overview')), findsNothing);
    expect(tester.takeException(), isNull);
    await _disposeCourse(tester, page);
  });

  for (final customColor in [null, Colors.indigo]) {
    testWidgets('本周课程恢复白字并支持主题覆盖 custom=$customColor', (tester) async {
      final palette = AppPalette.defaults(Brightness.light);
      final page = await _pumpCourse(
        tester,
        lightTheme: AppTheme.build(
          brightness: Brightness.light,
          palette: customColor == null
              ? null
              : palette.copyWith(courseCardText: customColor),
        ),
        seededCourses: [
          {
            'id': 1,
            'name': '高等数学',
            'teacher': '张老师',
            'location': 'A101',
            'weekday': 1,
            'start_section': 1,
            'end_section': 2,
            'weeks': [1],
          },
          {
            'id': 2,
            'name': '后期开课',
            'weekday': 2,
            'start_section': 1,
            'end_section': 2,
            'weeks': [2],
          },
        ],
      );

      final activeColor = customColor ?? Colors.white;
      for (final label in ['高等数学', 'A101']) {
        expect(tester.widget<Text>(find.text(label)).style!.color, activeColor);
      }
      expect(tester.widget<Text>(find.text('张老师')).style!.color,
          activeColor.withValues(alpha: 0.6));
      expect(tester.widget<Text>(find.text('后期开课')).style!.color,
          palette.textPrimary);
      expect(find.text('后期'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await _disposeCourse(tester, page);
    });
  }

  testWidgets('课表中部横滑切周', (tester) async {
    final page = await _pumpCourse(tester);

    final before = _weekHeaderText(tester);
    expect(before, isNotNull);

    await tester.dragFrom(const Offset(220, 400), const Offset(-250, 0));
    await tester.pumpAndSettle();

    expect(_weekHeaderText(tester), isNot(before));

    await _disposeCourse(tester, page);
  });

  testWidgets('课表底部 120px 区域横滑仍可切周', (tester) async {
    final page = await _pumpCourse(tester);

    final before = _weekHeaderText(tester);
    expect(before, isNotNull);

    // 屏幕高度 800，底部 120px 即 y >= 680。旧行为在这里拒绝周横滑。
    await tester.dragFrom(const Offset(220, 760), const Offset(-250, 0));
    await tester.pumpAndSettle();

    expect(_weekHeaderText(tester), isNot(before));

    await _disposeCourse(tester, page);
  });

  testWidgets('未设置开学周时不展示课程且不能横向切周', (tester) async {
    final page = await _pumpCourse(
      tester,
      configureSemesterStart: false,
    );

    expect(find.text('未设置开学周'), findsNothing);
    expect(
      find.byKey(const ValueKey('schedule-semester-start-required')),
      findsOneWidget,
    );
    expect(find.byType(PageView), findsNothing);

    await tester.dragFrom(const Offset(220, 400), const Offset(-250, 0));
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('schedule-semester-start-required')),
      findsOneWidget,
    );

    await _disposeCourse(tester, page);
  });

  testWidgets('课表拖动时保持跟手，松手后才同步周次', (tester) async {
    final page = await _pumpCourse(tester);
    final before = _weekHeaderText(tester);
    expect(before, isNotNull);

    final controller =
        tester.widget<PageView>(find.byType(PageView)).controller!;
    final startPage = controller.page!;
    final gesture = await tester.startGesture(const Offset(220, 400));
    await gesture.moveBy(const Offset(-25, 0));
    await gesture.moveBy(const Offset(-25, 0));
    await gesture.moveBy(const Offset(-25, 0));
    await gesture.moveBy(const Offset(-25, 0));
    await gesture.moveBy(const Offset(-25, 0));
    await gesture.moveBy(const Offset(-25, 0));
    await gesture.moveBy(const Offset(-25, 0));
    await gesture.moveBy(const Offset(-25, 0));
    await gesture.moveBy(const Offset(-25, 0));
    await gesture.moveBy(const Offset(-25, 0));
    await tester.pump();

    final pageWhileHolding = controller.page!;
    expect(pageWhileHolding, isNot(closeTo(startPage, 0.001)));
    expect(_weekHeaderText(tester), before);

    await tester.pump(const Duration(milliseconds: 300));
    expect(controller.page, closeTo(pageWhileHolding, 0.001));
    expect(_weekHeaderText(tester), before);

    await gesture.up();
    await tester.pumpAndSettle();
    expect(_weekHeaderText(tester), isNot(before));

    await _disposeCourse(tester, page);
  });

  // ====== 有限分页边界 ======

  String weekRange(DateTime monday) =>
      '${monday.month}/${monday.day} - ${monday.add(const Duration(days: 6)).month}/${monday.add(const Duration(days: 6)).day}';

  // 当前日期早于开学 → 锚定到第 1 周
  testWidgets('开学日在未来时 page0 就是第1周', (tester) async {
    final futureMonday =
        _mondayOf(DateTime.now()).add(const Duration(days: 21));
    final page = await _pumpCourse(tester, semesterStart: futureMonday);

    final controller =
        tester.widget<PageView>(find.byType(PageView)).controller!;
    expect(controller.page, closeTo(0, 0.001));
    expect(find.text('第 1 周'), findsOneWidget);
    expect(_weekHeaderText(tester), contains(weekRange(futureMonday)));

    await _disposeCourse(tester, page);
  });

  testWidgets('第1周向前(右滑)不能进入第0周', (tester) async {
    final futureMonday =
        _mondayOf(DateTime.now()).add(const Duration(days: 21));
    final page = await _pumpCourse(tester, semesterStart: futureMonday);
    expect(find.text('第 1 周'), findsOneWidget);
    final before = _weekHeaderText(tester);

    await tester.dragFrom(const Offset(220, 400), const Offset(250, 0));
    await tester.pumpAndSettle();

    final controller =
        tester.widget<PageView>(find.byType(PageView)).controller!;
    expect(controller.page, closeTo(0, 0.001));
    expect(find.text('第 1 周'), findsOneWidget);
    expect(_weekHeaderText(tester), before);

    await _disposeCourse(tester, page);
  });

  testWidgets('第1周向后(左滑)进入第2周', (tester) async {
    final futureMonday =
        _mondayOf(DateTime.now()).add(const Duration(days: 21));
    final page = await _pumpCourse(tester, semesterStart: futureMonday);

    final controller =
        tester.widget<PageView>(find.byType(PageView)).controller!;
    expect(controller.page, closeTo(0, 0.001));

    await tester.dragFrom(const Offset(220, 400), const Offset(-250, 0));
    await tester.pumpAndSettle();

    expect(controller.page, closeTo(1, 0.001));
    expect(find.text('第 2 周'), findsOneWidget);
    final week2 = futureMonday.add(const Duration(days: 7));
    expect(_weekHeaderText(tester), contains(weekRange(week2)));

    await _disposeCourse(tester, page);
  });

  testWidgets('第2周向前(右滑)返回第1周', (tester) async {
    final futureMonday =
        _mondayOf(DateTime.now()).add(const Duration(days: 21));
    final page = await _pumpCourse(tester, semesterStart: futureMonday);

    await tester.dragFrom(const Offset(220, 400), const Offset(-250, 0));
    await tester.pumpAndSettle();
    expect(find.text('第 2 周'), findsOneWidget);

    await tester.dragFrom(const Offset(220, 400), const Offset(250, 0));
    await tester.pumpAndSettle();

    final controller =
        tester.widget<PageView>(find.byType(PageView)).controller!;
    expect(controller.page, closeTo(0, 0.001));
    expect(find.text('第 1 周'), findsOneWidget);

    await _disposeCourse(tester, page);
  });

  testWidgets('最后一周不能再向后(左滑)', (tester) async {
    const maxWeek = 20; // CourseTerm 默认值
    final lastWeekMonday = _mondayOf(DateTime.now());
    final semesterStart =
        lastWeekMonday.subtract(const Duration(days: (maxWeek - 1) * 7));
    final page = await _pumpCourse(tester, semesterStart: semesterStart);

    final controller =
        tester.widget<PageView>(find.byType(PageView)).controller!;
    expect(controller.page, closeTo(maxWeek - 1, 0.001));
    expect(find.text('第 $maxWeek 周'), findsOneWidget);
    final before = _weekHeaderText(tester);

    await tester.dragFrom(const Offset(220, 400), const Offset(-250, 0));
    await tester.pumpAndSettle();

    expect(controller.page, closeTo(maxWeek - 1, 0.001));
    expect(find.text('第 $maxWeek 周'), findsOneWidget);
    expect(_weekHeaderText(tester), before);

    await _disposeCourse(tester, page);
  });

  testWidgets('重设开学周后分页器日期与页码同步重置', (tester) async {
    final original = _mondayOf(DateTime.now()).add(const Duration(days: 21));
    final page = await _pumpCourse(tester, semesterStart: original);
    expect(find.text('第 1 周'), findsOneWidget);

    // 先滑到第2周，制造非初始状态
    await tester.dragFrom(const Offset(220, 400), const Offset(-250, 0));
    await tester.pumpAndSettle();
    expect(find.text('第 2 周'), findsOneWidget);

    final newStart = _mondayOf(DateTime.now()).add(const Duration(days: 42));
    await page.scheduleProvider.setSemesterStart(newStart);
    await tester.pumpAndSettle();

    final controller =
        tester.widget<PageView>(find.byType(PageView)).controller!;
    expect(controller.page, closeTo(0, 0.001));
    expect(find.text('第 1 周'), findsOneWidget);
    expect(_weekHeaderText(tester), contains(weekRange(newStart)));

    await _disposeCourse(tester, page);
  });

  testWidgets('拖动时星期表头与课程网格保持同一水平位移', (tester) async {
    final page = await _pumpCourse(tester);

    final headerBefore = tester.getCenter(find.text('一')).dx;
    final cardBefore = tester.getCenter(find.text('高等数学')).dx;

    final gesture = await tester.startGesture(const Offset(220, 400));
    await gesture.moveBy(const Offset(-100, 0));
    await tester.pump();

    final headerDuring = tester.getCenter(find.text('一')).dx;
    final cardDuring = tester.getCenter(find.text('高等数学')).dx;

    await gesture.up();
    await tester.pumpAndSettle();

    expect(headerDuring - headerBefore, closeTo(cardDuring - cardBefore, 0.5));

    await _disposeCourse(tester, page);
  });

  testWidgets('研究生稀疏及超过本科范围的行序沿用本科节次时间轴', (tester) async {
    final page = await _pumpCourse(
      tester,
      seededCourses: [
        <String, dynamic>{
          'id': 1,
          'course_code': 'G-1',
          'name': '研究生上午课',
          'weekday': 1,
          'start_section': 3,
          'end_section': 3,
          'period_order': 2,
          'period_label': '上午3',
          'weeks': <int>[1, 2, 3],
        },
        <String, dynamic>{
          'id': 2,
          'course_code': 'G-2',
          'name': '研究生晚间课',
          'weekday': 2,
          'start_section': 15,
          'end_section': 15,
          'period_order': 14,
          'period_label': '下午8',
          'weeks': <int>[1, 2, 3],
        },
      ],
    );

    expect(find.text('1\n08:00\n08:45'), findsOneWidget);
    expect(find.text('3\n10:00\n10:45'), findsOneWidget);
    expect(find.text('15'), findsOneWidget);
    expect(find.text('上午3'), findsNothing);
    expect(find.text('下午8'), findsNothing);
    expect(find.textContaining('时段'), findsNothing);

    await _disposeCourse(tester, page);
  });

  testWidgets('研究生双小节课程跨两行展示并完整占用节次', (tester) async {
    final page = await _pumpCourse(
      tester,
      initialPreferences: const <String, Object>{'slot_height': 120.0},
      seededCourses: [
        <String, dynamic>{
          'id': 11,
          'course_code': 'G-11',
          'name': '新时代中国特色社会主义理论与实践研究4班',
          'teacher': '张慧雪',
          'location': '综合楼 A224',
          'weekday': 1,
          'start_section': 3,
          'end_section': 4,
          'period_order': 2,
          'period_label': '上午3-4',
          'period_labels': <String>['上午3', '上午4'],
          'weeks': <int>[1, 2, 3],
        },
        <String, dynamic>{
          'id': 12,
          'course_code': 'G-12',
          'name': '不应叠加的后续课程',
          'weekday': 1,
          'start_section': 4,
          'end_section': 4,
          'period_order': 3,
          'period_label': '上午4',
          'weeks': <int>[2, 3],
        },
      ],
    );

    expect(find.text('3\n10:00\n10:45'), findsOneWidget);
    expect(find.text('4\n10:55\n11:40'), findsOneWidget);
    expect(find.text('不应叠加的后续课程'), findsNothing);
    expect(find.text('张慧雪'), findsNothing);
    expect(
      tester.getSize(find.byKey(const ValueKey('11_1_3'))).height,
      120 * 2 - 2,
    );
    expect(tester.takeException(), isNull);

    await _disposeCourse(tester, page);
  });

  testWidgets('研究生双小节课程在深色大字号手机视口无溢出', (tester) async {
    final page = await _pumpCourse(
      tester,
      physicalSize: const Size(360, 800),
      themeMode: ThemeMode.dark,
      textScaleFactor: 1.3,
      seededCourses: [
        <String, dynamic>{
          'id': 21,
          'course_code': 'G-21',
          'name': '新时代中国特色社会主义理论与实践研究4班',
          'teacher': '张慧雪',
          'location': '综合楼 A224',
          'weekday': 1,
          'start_section': 3,
          'end_section': 4,
          'period_order': 2,
          'period_label': '上午3-4',
          'period_labels': <String>['上午3', '上午4'],
          'weeks': <int>[1, 2, 3],
        },
      ],
    );

    expect(find.text('3\n10:00\n10:45'), findsOneWidget);
    expect(find.text('4\n10:55\n11:40'), findsOneWidget);
    expect(find.byKey(const ValueKey('21_1_3')), findsOneWidget);
    expect(tester.takeException(), isNull);

    await _disposeCourse(tester, page);
  });
}

Finder _settingsScrollable() => find
    .descendant(of: find.byType(ListView), matching: find.byType(Scrollable))
    .first;

Future<void> _openDisplaySettings(WidgetTester tester) async {
  await tester.tap(find.byIcon(Icons.more_horiz_rounded));
  await tester.pumpAndSettle();
  await tester.tap(find.text('课表设置'));
  await tester.pumpAndSettle();
  await tester.scrollUntilVisible(find.text('课表外观'), 250,
      scrollable: _settingsScrollable());
  await tester.pumpAndSettle();
  await tester.tap(find.text('课表外观'));
  await tester.pumpAndSettle();
}

/// 从课表外观退回课表。
Future<void> _closeDisplaySettings(WidgetTester tester) async {
  for (var i = 0; i < 2; i++) {
    await tester.pageBack();
    await tester.pumpAndSettle();
  }
}

Future<void> _selectDisplayColor(
  WidgetTester tester,
  String title,
  String color,
) async {
  final swatch = find.byKey(ValueKey('schedule-swatch-$color'));
  if (swatch.evaluate().isEmpty) await _openDisplayColorPicker(tester, title);
  await tester.ensureVisible(swatch);
  await tester.pumpAndSettle();
  await tester.tap(swatch);
  await tester.pumpAndSettle();
}

Future<void> _openDisplayColorPicker(WidgetTester tester, String title) async {
  await tester.scrollUntilVisible(find.text(title), 100,
      scrollable: _settingsScrollable());
  await tester.pumpAndSettle();
  await tester.tap(find.text(title));
  await tester.pumpAndSettle();
  await _captureDisplay(
      tester, title == '文字颜色' ? 'text-color-picker' : 'course-color-picker');
}

BoxDecoration _courseDecoration(WidgetTester tester, String name) => tester
    .widget<AppCardSurface>(find
        .ancestor(
          of: find.text(name),
          matching: find.byType(AppCardSurface),
        )
        .first)
    .decoration! as BoxDecoration;

Future<void> _captureDisplay(WidgetTester tester, String name) async {
  final directory = Platform.environment['SCHEDULE_DISPLAY_EVIDENCE'];
  if (directory == null) return;
  await tester.runAsync(() async {
    final render = tester.renderObject<RenderRepaintBoundary>(
        find.byKey(const ValueKey('course-display-render')));
    final image = await render.toImage(pixelRatio: 1);
    try {
      final png = await image.toByteData(format: ui.ImageByteFormat.png);
      await Directory(directory).create(recursive: true);
      await File('$directory/$name.png')
          .writeAsBytes(png!.buffer.asUint8List());
    } finally {
      image.dispose();
    }
  });
}

Future<_CourseTestPage> _pumpCourse(
  WidgetTester tester, {
  bool configureSemesterStart = true,
  DateTime? semesterStart,
  List<Map<String, dynamic>>? seededCourses,
  Size physicalSize = const Size(400, 800),
  ThemeMode themeMode = ThemeMode.light,
  ThemeData? lightTheme,
  double textScaleFactor = 1,
  Map<String, Object> initialPreferences = const <String, Object>{},
  _MemorySnapshotStore? memoryStore,
  ThemeProvider? appearanceProvider,
  void Function(RequestOptions, RequestInterceptorHandler)? noticeRequest,
  AcademicIdentityKey? academicIdentity,
}) async {
  AppPreferencesStore.setMockInitialValues(initialPreferences);
  tester.view.physicalSize = physicalSize;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);

  // 课表页会查询课程提醒后台保活状态；不 mock 的话平台通道 Future 永不完成，
  // 其 2s timeout 计时器会残留在测试结束时触发断言。
  const reminderChannel = MethodChannel('shenliyuan/course_reminders');
  TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      .setMockMethodCallHandler(reminderChannel, (call) async => null);
  addTearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(reminderChannel, null);
  });

  final dio = Dio();
  dio.interceptors.add(
    InterceptorsWrapper(
      onRequest: (options, handler) {
        if (options.path == '/ai/schedule-import' && noticeRequest != null) {
          noticeRequest(options, handler);
          return;
        }
        handler.resolve(
          Response(requestOptions: options, statusCode: 200, data: <dynamic>[]),
        );
      },
    ),
  );

  // 通过内存快照商店预置一门课程，让课表走「本地缓存优先」路径渲染周分页器。
  final snapshotStore = memoryStore ?? _MemorySnapshotStore();
  final scheduleProvider = _CourseTestSchedule(dio, snapshotStore, academicIdentity);
  scheduleProvider.syncSessionContext('1', 'edu-1');
  // 测试字体 Ahem 下每个字符都是全宽，过长的学期标题会让表头行溢出；
  // 注入短标题保持 400x800 真实手机宽度下无布局误差。
  await scheduleProvider.switchTerm(
    const CourseTerm(
      id: '2026_3',
      year: '2026',
      semester: 3,
      title: '26 第一学期',
      isCurrent: true,
    ),
    loadCache: false,
  );
  final store = ScheduleCacheStore(
    appUserId: '1',
    sourceAccountId: 'edu-1',
    snapshotStore: snapshotStore,
  );
  await store.writeCourses(
    year: scheduleProvider.currentTerm.year,
    semester: scheduleProvider.currentTerm.semester,
    courses: seededCourses ??
        [
          <String, dynamic>{
            'id': 1,
            'course_code': 'C1',
            'name': '高等数学',
            'teacher': '张老师',
            'location': 'A101',
            'color': '#6366F1',
            'weekday': 1,
            'start_section': 1,
            'end_section': 2,
            'weeks': <int>[
              for (var w = 1; w <= 20; w++) w,
            ],
          },
        ],
  );
  if (configureSemesterStart) {
    await scheduleProvider.setSemesterStart(semesterStart ?? DateTime.now());
  }

  final auth = _CourseAuthProvider(client: dio);
  final eduProvider = _BoundEduProvider();
  final themeProvider = appearanceProvider ?? ThemeProvider(loadOnStart: false);

  final widget = MultiProvider(
    providers: [
      ChangeNotifierProvider<AuthProvider>.value(value: auth),
      ChangeNotifierProvider<EduProvider>.value(value: eduProvider),
      ChangeNotifierProvider<CourseScheduleProvider>.value(
          value: scheduleProvider),
      ChangeNotifierProvider<ThemeProvider>.value(value: themeProvider),
    ],
    child: Builder(
        builder: (context) => MaterialApp(
              debugShowCheckedModeBanner: false,
              themeMode: themeMode,
              theme: lightTheme ??
                  (appearanceProvider == null
                      ? ThemeData(
                          brightness: Brightness.light,
                          fontFamily: 'NotoSansCJKsc')
                      : context
                          .watch<ThemeProvider>()
                          .buildAppTheme(Brightness.light)),
              darkTheme: ThemeData(
                  brightness: Brightness.dark, fontFamily: 'NotoSansCJKsc'),
              builder: (context, child) => MediaQuery(
                data: MediaQuery.of(context).copyWith(
                  textScaler: TextScaler.linear(textScaleFactor),
                ),
                child: child!,
              ),
              home: const CourseScheduleScreen(),
            )),
  );
  await tester.pumpWidget(RepaintBoundary(
    key: const ValueKey('course-display-render'),
    child: widget,
  ));
  await tester.pumpAndSettle();

  return _CourseTestPage(
    auth: auth,
    eduProvider: eduProvider,
    scheduleProvider: scheduleProvider,
    themeProvider: themeProvider,
  );
}

Map<String, dynamic> _noticeCourse({
  required String name,
  required int start,
  required int end,
  String date = '',
  int weekday = 0,
  List<int> weeks = const [],
  String location = '',
  String note = '',
  String? startTime,
  String? endTime,
}) => {
      'name': name,
      'date': date,
      'weekday': weekday,
      'weeks': weeks,
      'start_section': start,
      'end_section': end,
      if (startTime != null) 'start_time': startTime,
      if (endTime != null) 'end_time': endTime,
      'location': location,
      'teacher': '',
      'note': note,
    };

void _finishNoticeRequest(
  RequestOptions options,
  RequestInterceptorHandler handler, {
  List<Map<String, dynamic>> courses = const [],
  List<String> classes = const [],
}) {
  handler.resolve(Response<Map<String, dynamic>>(
    requestOptions: options,
    statusCode: 200,
    data: {'courses': courses, 'classes': classes},
  ));
}

Future<void> _disposeCourse(WidgetTester tester, _CourseTestPage page) async {
  await tester.pumpWidget(const SizedBox.shrink());
  await tester.pump(const Duration(milliseconds: 100));
  page.auth.dispose();
  page.eduProvider.dispose();
  page.scheduleProvider.dispose();
  page.themeProvider.dispose();
}

class _CourseTestPage {
  const _CourseTestPage({
    required this.auth,
    required this.eduProvider,
    required this.scheduleProvider,
    required this.themeProvider,
  });

  final _CourseAuthProvider auth;
  final _BoundEduProvider eduProvider;
  final CourseScheduleProvider scheduleProvider;
  final ThemeProvider themeProvider;
}
