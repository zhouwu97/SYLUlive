import 'dart:convert';
import 'dart:async';
import 'dart:io';
import 'dart:ui' show ImageByteFormat;
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:dio/dio.dart';
import 'package:file_picker/file_picker.dart';
import 'package:image/image.dart' as img;
import 'package:image_picker_platform_interface/image_picker_platform_interface.dart';
import 'package:shenliyuan/models/user.dart';
import 'package:shenliyuan/providers/auth_provider.dart';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shenliyuan/models/exam_schedule.dart';
import 'package:shenliyuan/platform/contracts/preferences_store.dart';
import 'package:shenliyuan/providers/theme_provider.dart';
import 'package:shenliyuan/services/exam_schedule_repository.dart';
import 'package:shenliyuan/screens/exam_schedule_screen.dart';

import '../helpers/golden_test_app.dart';
import '../helpers/golden_viewport.dart';
import '../helpers/load_test_fonts.dart';

void main() {
  setUpAll(() async {
    await loadTestFonts();
    final icons = FontLoader('MaterialIcons')
      ..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf'));
    await icons.load();
  });
  setUp(() {
    AppPreferencesStore.setMockInitialValues(<String, Object>{});
  });

  for (final dark in [false, true]) {
    for (final scale in [1.0, 1.3]) {
      testWidgets('考试空态填满内容区域，材质切换不恢复小浮块 dark=$dark scale=$scale',
          (tester) async {
        await setGoldenViewport(tester, GoldenViewports.phone390x844);
        final bottomInset = 24 * tester.view.devicePixelRatio;
        tester.view.padding = FakeViewPadding(bottom: bottomInset);
        tester.view.viewPadding = FakeViewPadding(bottom: bottomInset);
        addTearDown(tester.view.resetPadding);
        addTearDown(tester.view.resetViewPadding);
        final appearance = ThemeProvider(loadOnStart: false);
        addTearDown(appearance.dispose);
        await appearance.setBackgroundImage('morenbeijing.jpeg');
        await tester.pumpWidget(ChangeNotifierProvider.value(
          value: appearance,
          child: GoldenTestApp(
            themeMode: dark ? ThemeMode.dark : ThemeMode.light,
            textScaler: TextScaler.linear(scale),
            home: const ExamScheduleScreen(),
          ),
        ));
        await tester.pumpAndSettle();
        final page = tester.getRect(find.byType(Scaffold));
        final appBar = tester.getRect(find.byType(AppBar));
        final expected = Rect.fromLTRB(
            16, appBar.bottom + 8, page.right - 16, page.bottom - 8 - 24);
        final panel = find.byKey(const ValueKey('exam-empty-panel'));
        for (final glass in [true, false]) {
          await appearance.setFrostedGlass(glass);
          await tester.pumpAndSettle();
          expect(tester.getRect(panel), expected);
          expect(find.text('当前学期暂无考试安排'), findsOneWidget);
          expect(tester.takeException(), isNull);
        }
      });
    }
  }

  testWidgets('窄屏考试页工具栏不会发生横向溢出', (tester) async {
    for (final width in <double>[432, 360]) {
      tester.view.physicalSize = Size(width, 800);
      tester.view.devicePixelRatio = 1;

      await tester.pumpWidget(
        const MaterialApp(home: ExamScheduleScreen()),
      );
      await tester.pump();

      final titleRect = tester.getRect(find.byType(DropdownButton<String>));
      final actionRects = [
        tester.getRect(find.byTooltip('桌面小组件')),
        tester.getRect(find.byTooltip('导入存档')),
        tester.getRect(find.byTooltip('导出存档')),
        tester.getRect(find.byTooltip('添加考试')),
      ];

      expect(titleRect.right, lessThanOrEqualTo(actionRects.first.left));
      expect(actionRects.last.right, lessThanOrEqualTo(width));
      expect(tester.takeException(), isNull);
    }

    addTearDown(tester.view.reset);
  });

  testWidgets('考试卡片提供明确的删除入口并持久化删除结果', (tester) async {
    final exam = ExamModel(
      name: '数据结构',
      startTime: DateTime(2026, 9, 24, 19, 29),
      endTime: DateTime(2026, 9, 24, 21, 29),
      location: '11',
      semester: '2026-2027-01',
    );
    AppPreferencesStore.setMockInitialValues(<String, Object>{
      ExamScheduleRepository.localExamsKey: jsonEncode([exam.toJson()]),
    });

    await tester.pumpWidget(
      ChangeNotifierProvider<ThemeProvider>(
        create: (_) => ThemeProvider(loadOnStart: false),
        child: const MaterialApp(home: ExamScheduleScreen()),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byTooltip('删除考试'), findsOneWidget);
    await tester.tap(find.byTooltip('删除考试'));
    await tester.pumpAndSettle();
    expect(find.text('确认删除'), findsOneWidget);

    await tester.tap(find.text('删除').last);
    await tester.pumpAndSettle();

    expect(find.text('数据结构'), findsNothing);
    expect(await ExamScheduleRepository().load(), isEmpty);
  });

  testWidgets('取消删除不改变卡片与存档', (tester) async {
    final exam = ExamModel(
      name: '高等数学',
      startTime: DateTime(2026, 9, 25, 8, 0),
      endTime: DateTime(2026, 9, 25, 10, 0),
      location: '教学楼A',
      semester: '2026-2027-01',
    );
    AppPreferencesStore.setMockInitialValues(<String, Object>{
      ExamScheduleRepository.localExamsKey: jsonEncode([exam.toJson()]),
    });

    await tester.pumpWidget(
      ChangeNotifierProvider<ThemeProvider>(
        create: (_) => ThemeProvider(loadOnStart: false),
        child: const MaterialApp(home: ExamScheduleScreen()),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('删除考试'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();

    expect(find.text('高等数学'), findsOneWidget);
    expect((await ExamScheduleRepository().load()).length, 1);
  });

  testWidgets('保存失败时卡片恢复且存档保留', (tester) async {
    final exam = ExamModel(
      name: '大学英语',
      startTime: DateTime(2026, 9, 26, 14, 0),
      endTime: DateTime(2026, 9, 26, 16, 0),
      location: '外语楼',
      semester: '2026-2027-01',
    );
    AppPreferencesStore.setMockInitialValues(<String, Object>{
      ExamScheduleRepository.localExamsKey: jsonEncode([exam.toJson()]),
    });

    await tester.pumpWidget(
      ChangeNotifierProvider<ThemeProvider>(
        create: (_) => ThemeProvider(loadOnStart: false),
        child: MaterialApp(
          home: ExamScheduleScreen(
            examRepository: _FailingExamRepository(),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('删除考试'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('删除').last);
    await tester.pumpAndSettle();

    // 保存失败后卡片必须回到列表，而不是停留在一个“看起来删掉了”的界面。
    expect(find.text('大学英语'), findsOneWidget);
  });

  testWidgets('无障碍树可以找到删除考试入口', (tester) async {
    final exam = ExamModel(
      name: '线性代数',
      startTime: DateTime(2026, 9, 27, 10, 0),
      endTime: DateTime(2026, 9, 27, 12, 0),
      location: '理学院',
      semester: '2026-2027-01',
    );
    AppPreferencesStore.setMockInitialValues(<String, Object>{
      ExamScheduleRepository.localExamsKey: jsonEncode([exam.toJson()]),
    });

    await tester.pumpWidget(
      ChangeNotifierProvider<ThemeProvider>(
        create: (_) => ThemeProvider(loadOnStart: false),
        child: const MaterialApp(home: ExamScheduleScreen()),
      ),
    );
    await tester.pumpAndSettle();

    final semantics = tester.ensureSemantics();
    expect(
      find.bySemanticsLabel('删除考试'),
      findsOneWidget,
    );
    semantics.dispose();
  });

  testWidgets('手动添加考试保存后弹窗退场不触发控制器已释放异常', (tester) async {
    await tester.pumpWidget(
      ChangeNotifierProvider<ThemeProvider>(
        create: (_) => ThemeProvider(loadOnStart: false),
        child: const MaterialApp(home: ExamScheduleScreen()),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('添加考试'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('手动添加 / 粘贴 JSON'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('手动添加'));
    await tester.pumpAndSettle();

    await tester.enterText(
      find.widgetWithText(TextField, '科目名称'),
      '计算机网络',
    );
    await tester.enterText(
      find.widgetWithText(TextField, '考试地点'),
      'A201',
    );
    await tester.tap(find.widgetWithText(FilledButton, '添加'));
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(find.text('计算机网络'), findsOneWidget);
    final saved = await ExamScheduleRepository().load();
    expect(saved.map((e) => e.name), contains('计算机网络'));
  });
  for (final mode in ['手动添加', '粘贴 JSON', '导入存档']) {
    testWidgets('$mode 写入失败不更新列表或提示成功，重试只保存一次', (tester) async {
      final store = _ExamPreferences()..fail = true;
      AppPreferencesStore.setCustomInstance(store);
      final auth = _ExamAuth();
      addTearDown(auth.dispose);
      await _pumpExamImport(tester, auth);
      final semester = tester
          .widget<DropdownButton<String>>(find.byType(DropdownButton<String>))
          .value!;
      final exam = ExamModel(
          name: '概率论',
          startTime: DateTime(2027, 1, 6, 9),
          endTime: DateTime(2027, 1, 6, 11),
          location: 'A101',
          semester: semester);
      if (mode == '导入存档') {
        FilePicker.platform = _ExamArchivePicker(exam);
      } else {
        await tester.tap(find.byTooltip('添加考试'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('手动添加 / 粘贴 JSON'));
        await tester.pumpAndSettle();
        if (mode == '手动添加') {
          await tester.tap(find.text('手动添加'));
          await tester.pumpAndSettle();
          await tester.enterText(
              find.widgetWithText(TextField, '科目名称'), exam.name);
        } else {
          await tester.enterText(
              find.byType(TextField), jsonEncode([exam.toJson()]));
        }
      }
      final action = mode == '导入存档'
          ? find.byTooltip(mode)
          : find.widgetWithText(FilledButton, mode == '手动添加' ? '添加' : '导入');
      await tester.ensureVisible(action);
      await tester.tap(action);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.textContaining('保存失败'), findsOneWidget);
      expect(find.textContaining('成功导入'), findsNothing);
      expect(find.text('当前学期暂无考试安排'), findsOneWidget);
      expect(await ExamScheduleRepository().load(), isEmpty);
      store.fail = false;
      await tester.ensureVisible(action);
      await tester.tap(action);
      await tester.pumpAndSettle();
      expect((await ExamScheduleRepository().load()).single.name, exam.name);
      expect(find.text(exam.name), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    });
  }

  testWidgets('旧会话打开的考试编辑弹窗不能向新会话保存', (tester) async {
    final auth = _ExamAuth();
    addTearDown(auth.dispose);
    await _pumpExamImport(tester, auth);
    await tester.tap(find.byTooltip('添加考试'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('手动添加 / 粘贴 JSON'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('手动添加'));
    await tester.pumpAndSettle();
    await tester.enterText(find.widgetWithText(TextField, '科目名称'), '旧会话考试');
    auth.renewSession();
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, '添加'));
    await tester.pumpAndSettle();
    expect(find.text('旧会话考试'), findsNothing);
    expect(await ExamScheduleRepository().load(), isEmpty);
  });

  for (final dark in [false, true]) {
    testWidgets('AI 考试图文识别选班、预览确认、去重 dark=$dark', (tester) async {
      await setGoldenViewport(tester, GoldenViewports.phone390x844);
      final oldPicker = ImagePickerPlatform.instance;
      ImagePickerPlatform.instance = _ExamImagePicker();
      addTearDown(() => ImagePickerPlatform.instance = oldPicker);
      final auth = _ExamAuth();
      final requests = <RequestOptions>[];
      auth.client.interceptors
          .add(InterceptorsWrapper(onRequest: (options, handler) {
        requests.add(options);
        expect(options.path, '/ai/exam-import');
        expect(options.extra['expectedAuthUserId'], 1);
        final form = options.data as FormData;
        final fields = Map<String, String>.fromEntries(form.fields);
        expect(form.files.single.key, 'image');
        expect(fields['text'], '只添加期末考试');
        expect(fields.containsKey('student_id'), isFalse);
        handler.resolve(Response(
            requestOptions: options,
            statusCode: 200,
            data: fields['class_label'] == null
                ? {
                    'exams': [],
                    'classes': ['测试一班', '测试二班']
                  }
                : {
                    'exams': [_recognizedExam()],
                    'classes': []
                  }));
      }));
      await _pumpExamImport(tester, auth, dark: dark, scale: dark ? 1.3 : 1);
      for (var attempt = 0; attempt < 2; attempt++) {
        await _openExamImport(tester);
        expect(
            tester
                .widget<FilledButton>(
                    find.widgetWithText(FilledButton, '识别并预览'))
                .onPressed,
            isNull);
        final pick =
            tester.widget<TextButton>(find.widgetWithText(TextButton, '选择图片'));
        await tester.runAsync(() async {
          await (pick.onPressed! as Future<void> Function())();
        });
        await tester.pumpAndSettle();
        await tester.enterText(find.byType(TextField), '只添加期末考试');
        tester.view.viewInsets = const FakeViewPadding(bottom: 290);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        tester.view.resetViewInsets();
        await tester.pumpAndSettle();
        await tester.tap(find.text('识别并预览'));
        await tester.pumpAndSettle();
        expect(find.text('选择当前班级'), findsOneWidget);
        await tester.ensureVisible(find.text('测试二班'));
        await tester.tap(find.text('测试二班'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('预览所选班级'));
        await tester.pumpAndSettle();
        expect(find.text('导入预览'), findsOneWidget);
        expect(find.text('2027年1月6日'), findsOneWidget);
        expect(find.text('09:00–11:00'), findsOneWidget);
        expect((await ExamScheduleRepository().load()).length, attempt);
        await _captureExam(tester, dark ? 'dark-preview' : 'light-preview');
        if (attempt == 0) {
          await tester.tap(find.text('返回修改'));
          await tester.pumpAndSettle();
          expect(
              tester.widget<TextField>(find.byType(TextField)).controller!.text,
              '只添加期末考试');
          expect(find.bySemanticsLabel('已选考试图片'), findsOneWidget);
          await tester.tap(find.text('预览所选班级'));
          await tester.pumpAndSettle();
        }
        await tester.tap(find.text('确认添加'));
        await tester.pumpAndSettle();
      }
      final saved = await ExamScheduleRepository().load();
      expect(saved, hasLength(1));
      expect(saved.single.name, '高等数学');
      expect(saved.single.startTime, DateTime(2027, 1, 6, 9));
      expect(saved.single.semester, '2026-2027-01');
      expect(find.text('识别到的考试已在日程中'), findsOneWidget);
      expect(requests.length, 5);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
      await tester.pumpAndSettle();
      auth.dispose();
    });
  }

  testWidgets('AI 考试请求失败、缺少时间和保存失败保留输入且可重试', (tester) async {
    final auth = _ExamAuth();
    final preferences = _ExamPreferences();
    AppPreferencesStore.setCustomInstance(preferences);
    var calls = 0;
    auth.client.interceptors
        .add(InterceptorsWrapper(onRequest: (options, handler) {
      calls++;
      if (calls <= 3) {
        final status = [503, 422, 429][calls - 1];
        handler.reject(DioException(
            requestOptions: options,
            type: DioExceptionType.badResponse,
            response: Response(requestOptions: options, statusCode: status)));
      } else {
        handler
            .resolve(Response(requestOptions: options, statusCode: 200, data: {
          'classes': [],
          'exams': [
            {..._recognizedExam(), if (calls == 4) 'end_time': ''}
          ]
        }));
      }
    }));
    await _pumpExamImport(tester, auth);
    await _openExamImport(tester);
    await tester.enterText(find.byType(TextField), '考试通知');
    await tester.pump();
    for (final expected in ['暂不可用', '没有识别到考试', '过于频繁', '起止时间']) {
      await tester.tap(find.text('识别并预览'));
      await tester.pumpAndSettle();
      expect(find.textContaining(expected), findsOneWidget);
      expect(tester.widget<TextField>(find.byType(TextField)).controller!.text,
          '考试通知');
      expect(await ExamScheduleRepository().load(), isEmpty);
    }
    await _captureExam(tester, 'missing-time');
    await tester.tap(find.text('识别并预览'));
    await tester.pumpAndSettle();
    preferences.fail = true;
    await tester.tap(find.text('确认添加'));
    await tester.pumpAndSettle();
    expect(find.textContaining('考试保存失败'), findsOneWidget);
    expect(find.text('导入预览'), findsOneWidget);
    expect(await ExamScheduleRepository().load(), isEmpty);
    preferences.fail = false;
    preferences.pending = Completer<bool>();
    await tester.tap(find.text('确认添加'));
    await tester.pump();
    expect(find.text('正在保存…'), findsOneWidget);
    expect(
        tester
            .widget<FilledButton>(find.widgetWithText(FilledButton, '正在保存…'))
            .onPressed,
        isNull);
    preferences.pending!.complete(true);
    await tester.pumpAndSettle();
    expect(await ExamScheduleRepository().load(), hasLength(1));
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
    await tester.pumpAndSettle();
    auth.dispose();
  });

  testWidgets('AI 考试关闭、换号、重登和学期切换均阻止旧识别结果写入', (tester) async {
    final auth = _ExamAuth();
    Completer<void>? pending;
    auth.client.interceptors
        .add(InterceptorsWrapper(onRequest: (options, handler) async {
      await pending?.future;
      handler.resolve(Response(requestOptions: options, statusCode: 200, data: {
        'classes': [],
        'exams': [_recognizedExam()]
      }));
    }));
    await _pumpExamImport(tester, auth);
    for (final change in [
      'close',
      'semester',
      'session',
      'account',
      'late-session',
      'late-account'
    ]) {
      await _openExamImport(tester);
      await tester.enterText(find.byType(TextField), '期末考试');
      await tester.pump();
      pending = change.startsWith('late-') ? Completer<void>() : null;
      await tester.tap(find.text('识别并预览'));
      if (pending == null) {
        await tester.pumpAndSettle();
      } else {
        await tester.pump();
      }
      if (change == 'close') {
        await tester.tap(find.byTooltip('关闭'));
      } else if (change == 'semester') {
        final dropdown = tester.widget<DropdownButton<String>>(
            find.byType(DropdownButton<String>).first);
        dropdown.onChanged!('2025-2026-02');
        await tester.pump();
        await tester.tap(find.text('确认添加'));
      } else {
        if (change.endsWith('account')) auth.userId++;
        auth.renewSession();
        if (pending != null) {
          pending.complete();
        } else {
          await tester.tap(find.text('确认添加'));
        }
      }
      await tester.pumpAndSettle();
      expect(await ExamScheduleRepository().load(), isEmpty);
      if (change != 'close') {
        expect(find.textContaining('账号或学期已切换'), findsOneWidget);
        await tester.tap(find.byTooltip('关闭'));
        await tester.pumpAndSettle();
      }
    }
    await tester.pumpWidget(const SizedBox());
    await tester.pumpAndSettle();
    auth.dispose();
  });

  testWidgets('登录失效后本机尚未清理的考试不会重新出现', (tester) async {
    final auth = _ExamAuth();
    await _pumpExamImport(tester, auth);
    final semester = tester
        .widget<DropdownButton<String>>(
            find.byType(DropdownButton<String>).first)
        .value!;
    await ExamScheduleRepository().save([
      ExamModel(
        name: '旧账号考试',
        startTime: DateTime(2027, 1, 6, 9),
        endTime: DateTime(2027, 1, 6, 11),
        location: 'A101',
        semester: semester,
      ),
    ]);
    auth.renewSession();
    await tester.pumpAndSettle();
    expect(find.text('旧账号考试'), findsOneWidget);

    auth.isLoggedIn = false;
    auth.renewSession();
    await tester.pumpAndSettle();
    expect(find.text('旧账号考试'), findsNothing);
    expect(find.text('当前学期暂无考试安排'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    auth.dispose();
  });

  testWidgets('AI 考试真实 HTTP 识别到本机保存链路', (tester) async {
    final origin = Platform.environment['EXAM_IMPORT_CHAIN_ORIGIN']!;
    expect(Uri.parse(origin).host, '127.0.0.1');
    final previousOverrides = HttpOverrides.current;
    HttpOverrides.global = null;
    addTearDown(() => HttpOverrides.global = previousOverrides);
    final picker = ImagePickerPlatform.instance;
    ImagePickerPlatform.instance =
        _ExamImagePicker(path: Platform.environment['EXAM_IMPORT_CHAIN_IMAGE']);
    addTearDown(() => ImagePickerPlatform.instance = picker);
    final auth = _ExamAuth();
    auth.client.options.baseUrl = '$origin/api';
    auth.client.options.headers['Authorization'] = 'Bearer fixture-only';
    await _pumpExamImport(tester, auth);
    await _openExamImport(tester);
    final pick =
        tester.widget<TextButton>(find.widgetWithText(TextButton, '选择图片'));
    await tester.runAsync(() async {
      await (pick.onPressed! as Future<void> Function())();
    });
    await tester.pumpAndSettle();
    await tester.enterText(
        find.byType(TextField), '图文考试联调：2027年1月6日，高等数学，09:00–11:00，A101。');
    await tester.pump();
    await tester.tap(find.text('识别并预览'));
    for (var attempt = 0;
        attempt < 1000 && find.text('导入预览').evaluate().isEmpty;
        attempt++) {
      await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)));
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(find.text('导入预览'), findsOneWidget);
    expect(find.text('高等数学'), findsOneWidget);
    expect(find.text('09:00–11:00'), findsOneWidget);
    expect(await ExamScheduleRepository().load(), isEmpty);
    await tester.tap(find.text('确认添加'));
    await tester.pumpAndSettle();
    expect((await ExamScheduleRepository().load()).single.name, '高等数学');
    await tester.pumpWidget(const SizedBox());
    await tester.pumpAndSettle();
    auth.dispose();
  }, skip: Platform.environment['EXAM_IMPORT_CHAIN_ORIGIN'] == null);

  testWidgets('考试日程读取失败可重试恢复已有考试', (tester) async {
    final repository = _FailingExamRepository()..failLoad = true;
    await tester.pumpWidget(ChangeNotifierProvider<ThemeProvider>(
      create: (_) => ThemeProvider(loadOnStart: false),
      child: MaterialApp(home: ExamScheduleScreen(examRepository: repository)),
    ));
    await tester.pumpAndSettle();
    expect(find.text('考试安排读取失败，请重试'), findsOneWidget);
    repository.failLoad = false;
    await tester.tap(find.text('重试'));
    await tester.pumpAndSettle();
    expect(find.text('考试安排读取失败，请重试'), findsNothing);
    expect(find.text('大学英语'), findsOneWidget);
  });

  testWidgets('匿名 AI 考试提示登录而手动入口保留', (tester) async {
    await tester.pumpWidget(const MaterialApp(home: ExamScheduleScreen()));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('添加考试'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('AI 导入考试'));
    await tester.pumpAndSettle();
    expect(find.text('请先登录后使用 AI 导入考试'), findsOneWidget);
  });
}

/// 保存永远失败的仓储桩：用于验证删除失败路径不破坏界面与数据一致性。
class _FailingExamRepository implements ExamScheduleRepository {
  bool failLoad = false;

  @override
  Future<void> clear() async {}

  @override
  Future<List<ExamModel>> load() async {
    if (failLoad) throw StateError('读取失败');
    final exam = ExamModel(
      name: '大学英语',
      startTime: DateTime(2026, 9, 26, 14, 0),
      endTime: DateTime(2026, 9, 26, 16, 0),
      location: '外语楼',
      semester: '2026-2027-01',
    );
    return [exam];
  }

  @override
  Future<int> addRecognized(List<ExamModel> exams,
          {required bool Function() isCurrent}) async =>
      throw StateError('写入失败');

  @override
  Future<void> save(List<ExamModel> exams) async {
    throw Exception('写入失败');
  }
}

class _ExamAuth extends ChangeNotifier implements AuthProvider {
  final client = Dio();
  int epoch = 0;
  int userId = 1;
  void renewSession() {
    epoch++;
    notifyListeners();
  }

  @override
  User? get user => User(
      id: userId,
      studentId: 's$userId',
      nickname: '测试',
      createdAt: DateTime(2026));
  @override
  bool isLoggedIn = true;
  @override
  int get accountSessionEpoch => epoch;
  @override
  Dio get dio => client;
  @override
  void dispose() {
    client.close(force: true);
    super.dispose();
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

Map<String, dynamic> _recognizedExam() => {
      'name': '高等数学',
      'date': '2027-01-06',
      'start_time': '09:00',
      'end_time': '11:00',
      'location': 'A101',
    };

Future<void> _pumpExamImport(WidgetTester tester, _ExamAuth auth,
    {bool dark = false, double scale = 1}) async {
  await tester.pumpWidget(MultiProvider(
      providers: [
        ChangeNotifierProvider<AuthProvider>.value(value: auth),
        ChangeNotifierProvider(
            create: (_) => ThemeProvider(loadOnStart: false)),
      ],
      child: RepaintBoundary(
          key: const ValueKey('exam-ai-render'),
          child: GoldenTestApp(
            themeMode: dark ? ThemeMode.dark : ThemeMode.light,
            textScaler: TextScaler.linear(scale),
            home: const ExamScheduleScreen(),
          ))));
  await tester.pumpAndSettle();
}

Future<void> _openExamImport(WidgetTester tester) async {
  await tester.tap(find.byTooltip('添加考试'));
  await tester.pumpAndSettle();
  await tester.tap(find.text('AI 导入考试'));
  await tester.pumpAndSettle();
}

Future<void> _captureExam(WidgetTester tester, String name) async {
  if (Platform.environment['EXAM_IMPORT_CAPTURE'] != '1') return;
  final boundary = tester.renderObject<RenderRepaintBoundary>(
      find.byKey(const ValueKey('exam-ai-render')));
  await tester.runAsync(() async {
    final image = await boundary.toImage(pixelRatio: 1);
    final bytes = await image.toByteData(format: ImageByteFormat.png);
    final directory = Directory('build/exam-ai-import-qa');
    await directory.create(recursive: true);
    await File('${directory.path}/$name.png')
        .writeAsBytes(bytes!.buffer.asUint8List());
    image.dispose();
  });
}

class _ExamPreferences extends MemoryPreferencesStore {
  bool fail = false;
  Completer<bool>? pending;
  @override
  Future<bool> setString(String key, String value) async {
    if (fail) return false;
    if (pending != null && !await pending!.future) return false;
    return super.setString(key, value);
  }
}

class _ExamArchivePicker extends FilePicker {
  _ExamArchivePicker(this.exam);
  final ExamModel exam;

  @override
  Future<FilePickerResult?> pickFiles({
    String? dialogTitle,
    String? initialDirectory,
    FileType type = FileType.any,
    List<String>? allowedExtensions,
    Function(FilePickerStatus)? onFileLoading,
    bool allowCompression = true,
    int compressionQuality = 30,
    bool allowMultiple = false,
    bool withData = false,
    bool withReadStream = false,
    bool lockParentWindow = false,
    bool readSequential = false,
  }) async {
    final data = utf8.encode(jsonEncode({
      'exams': [exam.toJson()]
    }));
    return FilePickerResult(
        [PlatformFile(name: '考试.json', size: data.length, bytes: data)]);
  }
}

class _ExamImagePicker extends ImagePickerPlatform {
  _ExamImagePicker({this.path});
  final String? path;

  @override
  Future<XFile?> getImageFromSource(
      {required ImageSource source,
      ImagePickerOptions options = const ImagePickerOptions()}) async {
    if (path != null) return XFile(path!);
    final fixture = img.Image(width: 120, height: 64);
    img.fill(fixture, color: img.ColorRgb8(210, 230, 240));
    return XFile.fromData(img.encodePng(fixture), name: 'exam.png');
  }
}
