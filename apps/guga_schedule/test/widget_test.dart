import 'dart:convert';
import 'dart:io';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:guga_schedule/accent.dart';
import 'package:guga_schedule/features/school_import/import_draft.dart';
import 'package:guga_schedule/features/school_import/preview.dart';
import 'package:guga_schedule/features/school_import/school_import.dart';
import 'package:guga_schedule/features/workspaces/transfer.dart';
import 'package:guga_schedule/features/workspaces/workspace.dart';
import 'package:guga_schedule/ios.dart';
import 'package:guga_schedule/main.dart';
import 'package:guga_schedule/settings_tab.dart';
import 'package:timetable/timetable.dart';

class _SchoolAssets extends CachingAssetBundle {
  _SchoolAssets(this.files);
  final Map<String, String> files;
  @override
  Future<ByteData> load(String key) async {
    final value = files[key];
    if (value == null) return rootBundle.load(key);
    return ByteData.sublistView(Uint8List.fromList(utf8.encode(value)));
  }
}

void main() {
  late Directory dir;
  late WorkspaceStore store;
  Json row(String name, {int day = 1, String? classId}) => {
    'name': name,
    'day': day,
    'startSection': 1,
    'endSection': 2,
    'weeks': [1, 3],
    'teachingClassId': classId,
    'position': 'A101',
  };
  ImportDraft draft(List<Json> rows) => ImportDraft.capture(
    {'rows': rows},
    store.book.active,
    '学校',
    school: 'test',
  );
  setUp(() async {
    dir = await Directory.systemTemp.createTemp('guga-test-');
    store = WorkspaceStore(File('${dir.path}/workbook.json'));
    await store.load();
  });
  tearDown(() async {
    await dir.delete(recursive: true);
  });
  test('预览不写盘，确认一次；切换后晚到草稿失效，离线重开保留手动课程', () async {
    await store.change(
      (b) => b.active.saveManual((
        name: '本地课',
        weekday: 2,
        startSection: 3,
        endSection: 4,
        weeks: [1],
        teacher: null,
        location: null,
        note: null,
      )),
    );
    final stamp = store.revision, old = await store.file.readAsString();
    final d = draft([row('代数', classId: 'A'), row('代数', day: 3, classId: 'B')]);
    expect(await store.file.readAsString(), old);
    expect(d.courses.length, 2);
    await d.commit(
      store,
      stamp,
      newTable: false,
      startDate: store.book.active.start,
    );
    await expectLater(
      d.commit(
        store,
        stamp,
        newTable: false,
        startDate: store.book.active.start,
      ),
      throwsStateError,
    );
    final reopened = WorkspaceStore(store.file);
    await reopened.load();
    expect(reopened.book.active.courses.map((c) => c.name), [
      '本地课',
      '代数',
      '代数',
    ]);
  });
  test('刷新保留调课并标出消失的教学班，同名班不继承旧课安排', () async {
    await draft([row('高数', classId: 'A'), row('高数', classId: 'B')]).commit(
      store,
      store.revision,
      newTable: false,
      startDate: store.book.active.start,
    );
    final c = store.book.active.blocks.first;
    await store.change(
      (b) => b.active.adjust(c, ScheduleOverrideType.cancel, {1}),
    );
    final stable = draft([row('高数', classId: 'A'), row('高数', classId: 'B')]);
    expect(
      stable.reconcileInto(LocalTerm.read(store.book.active.toJson())),
      isEmpty,
    );
    final next = draft([row('高数', classId: 'B')]);
    final preview = LocalTerm.read(store.book.active.toJson());
    expect(
      next.reconcileInto(preview).single.status,
      ScheduleOverrideStatus.orphaned,
    );
    expect(preview.blocks.single.weeks, [1, 3]);
  });
  testWidgets('等待本人登录不消耗采集时限，登录后的请求超时可重试', (tester) async {
    const origin = 'https://jw.fjpit.com', script = 'sg-fjpit--fjpit_01.js';
    final messenger = tester.binding.defaultBinaryMessenger;
    var waiting = true;
    var reloads = 0;
    MethodChannel? capture;
    messenger.setMockMethodCallHandler(SystemChannels.platform_views, (
      call,
    ) async {
      if (call.method == 'create') {
        capture = MethodChannel('guga/school/${call.arguments['id']}');
        messenger.setMockMethodCallHandler(capture!, (method) async {
          if (method.method == 'origin') return origin;
          if (method.method == 'reload') {
            reloads++;
            return null;
          }
          if ((method.arguments as String).startsWith('location.origin===')) {
            return jsonEncode({'waitingForLogin': waiting});
          }
          return 'true';
        });
        return 1;
      }
      if (call.method == 'resize') return call.arguments;
      return null;
    });
    addTearDown(() {
      messenger.setMockMethodCallHandler(SystemChannels.platform_views, null);
      if (capture != null) messenger.setMockMethodCallHandler(capture!, null);
    });
    await tester.pumpWidget(
      MaterialApp(
        home: DefaultAssetBundle(
          bundle: _SchoolAssets({
            'assets/adapters/bridge.js': '__ADAPTER__',
            'assets/adapters/$script': 'return true;',
          }),
          child: CapturePage(
            const {
              'school': '福信',
              'url': origin,
              'captureOrigins': [origin],
              'script': script,
            },
            'fixture',
            store,
            store.revision,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(capture, isNotNull);
    expect(
      tester.widget<FilledButton>(find.byType(FilledButton)).onPressed,
      isNotNull,
    );
    await tester.tap(find.text('采集本人课表'));
    await tester.pump();
    for (var i = 0; i < 205; i++) {
      await tester.pump(const Duration(milliseconds: 250));
    }
    expect(find.text('等待本人登录…'), findsOneWidget);
    waiting = false;
    await tester.pump(const Duration(milliseconds: 250));
    await tester.pump();
    expect(find.text('正在采集…'), findsOneWidget);
    for (var i = 0; i < 200; i++) {
      await tester.pump(const Duration(milliseconds: 250));
    }
    expect(find.text('学校请求超时，请检查网络后重试'), findsOneWidget);
    expect(
      tester.widget<FilledButton>(find.byType(FilledButton)).onPressed,
      isNotNull,
    );
    Future<void> pageLoadFailure(bool connectivity) async {
      final done = messenger.handlePlatformMessage(
        capture!.name,
        const StandardMethodCodec().encodeMethodCall(
          MethodCall('pageLoadError', connectivity),
        ),
        (_) {},
      );
      await tester.pump();
      await done;
    }

    await pageLoadFailure(false);
    expect(find.text('学校页面打不开'), findsOneWidget);
    expect(find.textContaining('学校 VPN'), findsNothing);
    await pageLoadFailure(true);
    expect(find.textContaining('学校 VPN'), findsOneWidget);
    await tester.tap(find.text('重试'));
    await tester.pump();
    expect(reloads, 1);
    expect(find.textContaining('学校 VPN'), findsNothing);
  });
  test('未登录、全坏、部分行、合法空表分别处理', () {
    expect(
      () => ImportDraft.capture({'error': '尚未登录'}, store.book.active, '测试'),
      throwsFormatException,
    );
    expect(() => draft([row('坏', day: 8)]), throwsFormatException);
    expect(draft([row('好'), row('坏', day: 0)]).issues, hasLength(1));
    expect(draft([]).meetingCount, 0);
  });
  test('沈理本科取不到开学日期时在预览显示核对提示', () {
    final result = ImportDraft.capture(
      {
        'rows': [row('合成课程')],
        'config': {'confirmSemesterStart': true},
      },
      store.book.active,
      '沈阳理工大学本科教务',
      school: 'sylu/undergraduate',
    );
    expect(result.start, isNull);
    expect(result.issues.single, contains('请点「开学日期」确认或修改'));
  });
  test('保存失败保留旧快照与草稿；修复目标后可以再次确认', () async {
    final d = draft([row('线性代数')]), stamp = store.revision;
    final original = await store.file.readAsString();
    final blocker = Directory('${store.file.path}.tmp');
    await blocker.create();
    await expectLater(
      d.commit(
        store,
        stamp,
        newTable: false,
        startDate: store.book.active.start,
      ),
      throwsA(isA<FileSystemException>()),
    );
    expect(store.revision, stamp);
    expect(await store.file.readAsString(), original);
    await blocker.delete();
    await d.commit(
      store,
      stamp,
      newTable: false,
      startDate: store.book.active.start,
    );
    expect(store.book.active.courses.single.name, '线性代数');
  });
  test('损坏文件重开显示失败，原字节保留', () async {
    await store.file.writeAsString('invalid');
    await expectLater(store.load(), throwsFormatException);
    expect(await store.file.readAsString(), 'invalid');
  });
  test('学校导入到新表沿用预览作息，原表保留', () async {
    await store.change((book) {
      book.active.starts = ['09:10', '10:10'];
      book.active.ends = ['09:55', '10:55'];
    });
    final original = store.book.active;
    await draft([
      row('新学期课'),
    ]).commit(store, store.revision, newTable: true, startDate: original.start);
    final reopened = WorkspaceStore(store.file);
    await reopened.load();
    expect(reopened.book.active.starts, original.starts);
    expect(reopened.book.active.ends, original.ends);
    expect(reopened.book.active.workspace, isNot(original.workspace));
    expect(reopened.book.tables.first.courses, isEmpty);
  });
  test('备份恢复为独立新表；CSV、HTML 和 ICS 导入排课', () async {
    await draft([row('材料,实验')]).commit(
      store,
      store.revision,
      newTable: false,
      startDate: store.book.active.start,
    );
    final t = store.book.active;
    final backup = parseScheduleFile('b.json', backupSchedule(t), t);
    await backup.commit(
      store,
      store.revision,
      newTable: true,
      startDate: t.start,
    );
    expect(store.book.tables.length, 2);
    expect(store.book.active.school, isNull);
    expect(store.book.active.courses.single.semesterId, store.book.activeId);
    final sharedRows = scheduleRowsJson(t);
    final campusRows = (jsonDecode(sharedRows) as List).cast<Json>().map(
      CourseBlock.fromJson,
    );
    expect(campusRows.single.weeks, [1, 3]);
    expect(campusRows.single.location, 'A101');
    for (final f in [
      ('沈理校园课表.json', sharedRows),
      ('课.csv', csvSchedule(t)),
      ('课.ics', icsSchedule(t)),
      (
        '课.html',
        '<table><tr>${['课程名称', '星期', '起始节', '结束节', '周次'].map((v) => '<th>$v</th>').join()}</tr><tr><td>材料,实验</td><td>1</td><td>1</td><td>2</td><td>1,3</td></tr></table>',
      ),
    ]) {
      final d = parseScheduleFile(f.$1, f.$2, t);
      expect(d.courses.first.name, '材料,实验', reason: f.$1);
      expect(
        d.courses.expand((c) => c.meetings).expand((m) => m.weeks).toSet(),
        {1, 3},
      );
    }
    expect(jsonDecode(backupSchedule(t))['table'].containsKey('school'), false);
  });
  test('课程按出现顺序分到不重复的颜色，增删课程不改已有颜色', () async {
    LocalTerm term() => store.book.active;
    CustomCourseDraft course(String name, int day, int start) => (
      name: name,
      weekday: day,
      startSection: start,
      endSection: start,
      weeks: [1],
      teacher: null,
      location: null,
      note: null,
    );
    await store.change((b) {
      b.active.saveManual(course('周二课', 2, 1));
      b.active.saveManual(course('周一下午', 1, 5));
      b.active.saveManual(course('周一上午', 1, 1));
    });
    expect(term().colors, {'周一上午': 0, '周一下午': 1, '周二课': 2});
    await store.change((b) {
      final key = b.active.courses.firstWhere((c) => c.name == '周一下午');
      b.active.courses.remove(key);
      b.active.saveManual(course('周日课', 7, 1));
    });
    // 删掉的课让出槽位 1，新课取第一个空位；其他课颜色不动。
    expect(term().colors['周一上午'], 0);
    expect(term().colors['周二课'], 2);
    expect(term().colors['周日课'], 1);
    final reopened = WorkspaceStore(store.file);
    await reopened.load();
    expect(reopened.book.active.colors, term().colors);
  });
  testWidgets('免注册进入周表与设置，取消空表预览保留来源', (tester) async {
    tester.view.physicalSize = const Size(440, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(GugaApp(store: store));
    await tester.pumpAndSettle();
    expect(find.text('暂无课表'), findsOneWidget);
    expect(find.text('从学校导入'), findsOneWidget);
    expect(find.text('从文件导入'), findsOneWidget);
    expect(find.text('手动添加课程'), findsOneWidget);
    expect(find.byType(PopupMenuButton<CourseMenuAction>), findsNothing);
    await tester.tap(find.byKey(const ValueKey('guga-dock-settings')));
    await tester.pumpAndSettle();
    expect(find.byType(SettingsTab), findsOneWidget);
    expect(find.byType(BackButton), findsNothing);
    expect(find.text('扫码同步'), findsNothing);
    expect(find.byKey(const ValueKey('guga-accent-purple')), findsOneWidget);
    await tester.runAsync(() => store.change((b) => b.accent = 'purple'));
    await tester.pumpAndSettle();
    expect(store.book.accent, 'purple');
    expect(
      Theme.of(tester.element(find.byType(SettingsTab))).colorScheme.primary,
      GugaAccent.purple.light,
    );
    final saved = await tester.runAsync(store.file.readAsString);
    expect(Workbook.read(jsonDecode(saved!)).accent, 'purple');
    await tester.tap(find.byKey(const ValueKey('guga-dock-schedule')));
    await tester.pumpAndSettle();
    final ctx = tester.element(find.byKey(const ValueKey('guga-term-chip')));
    Navigator.push(
      ctx,
      MaterialPageRoute(
        builder: (_) => ImportPreview(draft([]), store, store.revision),
      ),
    );
    await tester.pumpAndSettle();
    expect(
      tester.widget<FilledButton>(find.byType(FilledButton)).onPressed,
      isNull,
    );
    await tester.tap(find.byKey(const ValueKey('guga-import-ack')));
    await tester.pumpAndSettle();
    expect(
      tester.widget<FilledButton>(find.byType(FilledButton)).onPressed,
      isNotNull,
    );
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(store.book.active.courses, isEmpty);
  });
  test('组合作息与自定义钟点在确认后生效，跨边界日期精确导出', () async {
    final start = DateTime(2026, 8, 31);
    final base = [
      {'number': 1, 'startTime': '08:00', 'endTime': '08:45'},
      {'number': 2, 'startTime': '09:00', 'endTime': '09:45'},
    ];
    final template = {
      'name': '夏季',
      'startDate': '2026-08-31',
      'endDate': '2026-09-06',
      'timeSlots': [
        base.first,
        {'number': 2, 'startTime': '09:15', 'endTime': '10:00'},
      ],
    };
    final previous = await store.file.readAsString();
    final d = ImportDraft.capture(
      {
        'rows': [
          {...row('季节作息'), 'startSection': 2},
          {
            ...row('按钟点'),
            'isCustomTime': true,
            'customStartTime': '08:07',
            'customEndTime': '08:39',
          },
        ],
        'slots': base,
        'combo': {
          'name': '校历',
          'publicSchedules': [template],
        },
        'config': {'semesterStartDate': '2026-08-31'},
      },
      store.book.active,
      '合成教务',
      school: 'test',
    );
    expect(await store.file.readAsString(), previous);
    await d.commit(store, store.revision, newTable: false, startDate: start);
    final reopened = WorkspaceStore(store.file);
    await reopened.load();
    final term = reopened.book.active;
    expect(term.periodsOn(DateTime(2026, 9, 6)).starts, ['08:00', '09:15']);
    expect(term.periodsOn(DateTime(2026, 9, 7)).starts.last, '09:00');
    final calendar = icsSchedule(term);
    for (final stamp in [
      '20260831T091500',
      '20260914T090000',
      '20260831T080700',
      '20260914T083900',
    ]) {
      expect(calendar, contains(stamp));
    }
  });

  testWidgets('搜索结果显示对应学校的验证状态', (tester) async {
    final ids = ['sg/WENHUA_01', 'sg/BBGU_01', 'sylu/undergraduate'];
    final rows =
        (jsonDecode(File('assets/schools.json').readAsStringSync()) as List)
            .cast<Json>()
            .where((r) => ids.contains(r['id']))
            .toList();
    rows.add({
      'id': 'sample',
      'school': '合成院校',
      'title': '合成院校',
      'url': 'https://jw.example.edu.cn/',
      'family': '拾光',
      'status': 'unsupported',
      'reason': '缺少学校页面组件',
    });
    await tester.pumpWidget(
      MaterialApp(
        home: DefaultAssetBundle(
          bundle: _SchoolAssets({'assets/schools.json': jsonEncode(rows)}),
          child: SchoolDirectory(store),
        ),
      ),
    );
    await tester.pumpAndSettle();
    for (final sample in [
      ('sg/WENHUA_01', '已验证'),
      ('sg/BBGU_01', null),
      ('沈阳理工', '已验证'),
      ('沈理', '已验证'),
      ('SYLU', '已验证'),
      ('sample', '暂不支持'),
    ]) {
      await tester.enterText(find.byType(CupertinoSearchTextField), sample.$1);
      await tester.pumpAndSettle();
      expect(find.byType(IosRow), findsOneWidget);
      if (sample.$2 case final label?) {
        expect(find.textContaining(label), findsOneWidget);
      } else {
        expect(find.text('已验证'), findsNothing);
      }
      expect(
        tester.widget<IosRow>(find.byType(IosRow)).enabled,
        sample.$1 != 'sample',
      );
    }
    await tester.enterText(find.byType(CupertinoSearchTextField), '未收录的测试学校');
    await tester.pumpAndSettle();
    expect(find.textContaining('未收录此学校'), findsOneWidget);
  });

  testWidgets('开关拖到两端各震一次，松手提交不重复震', (tester) async {
    var haptics = 0;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'HapticFeedback.vibrate') haptics++;
        return null;
      },
    );
    var value = false;
    await tester.pumpWidget(
      MaterialApp(
        home: Center(
          child: StatefulBuilder(
            builder: (context, set) => IosSwitch(
              value: value,
              onChanged: (v) => set(() => value = v),
            ),
          ),
        ),
      ),
    );
    final g = await tester.startGesture(
      tester.getCenter(find.byType(IosSwitch)) - const Offset(13, 0),
    );
    Future<void> slide(double dx) async {
      for (var i = 0; i < 15; i++) {
        await g.moveBy(Offset(dx / 15, 0));
        await tester.pump(const Duration(milliseconds: 16));
      }
    }

    await slide(60);
    expect(haptics, 1);
    await slide(-60);
    expect(haptics, 2);
    await slide(60);
    expect(haptics, 3);
    await g.up();
    await tester.pumpAndSettle();
    expect(value, isTrue);
    expect(haptics, 3);
  });
}
