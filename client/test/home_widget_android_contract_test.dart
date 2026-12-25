import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  String source(String path) => File(path).readAsStringSync();

  test('Registry 注册并刷新四种独立组件', () {
    final registry = source(
      'android/app/src/main/kotlin/com/example/shenliyuan/HomeWidgetRegistry.kt',
    );
    for (final variant in const [
      'COURSE_2X2',
      'COURSE_4X2',
      'EXAM_2X2',
      'EXAM_4X2',
    ]) {
      expect(registry, contains(variant));
    }
    expect(registry, contains('for (variant in variants)'));
    expect(
        registry, contains('HomeWidgetRenderer.build(context, id, variant)'));
  });

  test('课表透明度和高度只属于课表显示，不再属于桌面小组件', () {
    final settings = source('../packages/timetable/lib/src/presentation/settings/course_schedule_settings_screen.dart');
    final appearance = source('../packages/timetable/lib/src/presentation/settings/schedule_appearance_screen.dart');
    final schedule = source('lib/screens/course_schedule_screen.dart');
    expect(settings, contains("title: '课表外观'"));
    expect(appearance, contains("title: '课程块不透明度'"));
    expect(appearance, contains("title: '每节课高度'"));
    expect(settings, contains("title: '桌面小组件'"));
    expect(settings, isNot(contains('桌面小组件外观')));
    expect(schedule, isNot(contains('_showOpacitySheet')));
    expect(schedule, contains('_scheduleCardOpacity'));
    expect(schedule, contains('_scheduleSlotHeight'));
  });

  test('WidgetDateChangeReceiver 注册系统日期/时间变更广播', () {
    final manifest = source('android/app/src/main/AndroidManifest.xml');
    expect(manifest, contains('.WidgetDateChangeReceiver'));
    expect(manifest, contains('android.intent.action.DATE_CHANGED'));
    expect(manifest, contains('android.intent.action.TIME_SET'));
    expect(manifest, contains('android.intent.action.TIMEZONE_CHANGED'));

    final receiver = source(
      'android/app/src/main/kotlin/com/example/shenliyuan/WidgetDateChangeReceiver.kt',
    );
    expect(receiver, contains('HomeWidgetRegistry.refreshAll(context)'));
  });

  test('MainActivity onResume 触发桌面小组件全量刷新', () {
    final mainActivity = source(
      'android/app/src/main/kotlin/com/example/shenliyuan/MainActivity.kt',
    );
    expect(mainActivity, contains('HomeWidgetRegistry.refreshAll(this)'));
  });

  test('Flutter 刷新参数先在原生侧原子同步外观，再渲染桌面组件', () {
    final service = source('lib/services/home_widget_service.dart');
    final mainActivity = source(
      'android/app/src/main/kotlin/com/example/shenliyuan/MainActivity.kt',
    );
    final appearanceStore = source(
      'android/app/src/main/kotlin/com/example/shenliyuan/HomeWidgetThemeConfig.kt',
    );
    for (final key in const ['theme', 'title', 'font_size']) {
      expect(service, contains("'\${kind.storageName}_$key'"));
      expect(mainActivity, contains('course_$key'));
      expect(mainActivity, contains('exam_$key'));
    }
    final updateHandler = mainActivity
        .split('"updateWidget" ->')[1]
        .split('"startPeriodicUpdate" ->')[0];
    expect(updateHandler.indexOf('HomeWidgetAppearanceStore.synchronize'),
        lessThan(updateHandler.indexOf('refreshWidgets()')));
    expect(appearanceStore, contains('editor.commit()'));
  });

  test('系统深浅色变化时 MainActivity 主动刷新跟随系统的小组件', () {
    final mainActivity = source(
      'android/app/src/main/kotlin/com/example/shenliyuan/MainActivity.kt',
    );
    expect(mainActivity, contains('override fun onConfigurationChanged'));
    expect(mainActivity, contains('Configuration.UI_MODE_NIGHT_MASK'));
    expect(mainActivity, contains('HomeWidgetRegistry.refreshAll(this)'));
  });
}
