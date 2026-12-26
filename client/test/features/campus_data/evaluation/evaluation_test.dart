import 'dart:async';

import 'package:flutter/material.dart' hide RadioGroup;
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shenliyuan/features/campus_data/evaluation/evaluation_automation_bar.dart';
import 'package:shenliyuan/features/campus_data/evaluation/evaluation_automation_controller.dart';
import 'package:shenliyuan/features/campus_data/evaluation/evaluation_automation_models.dart';
import 'package:shenliyuan/features/campus_data/evaluation/evaluation_models.dart';
import 'package:shenliyuan/features/campus_data/evaluation/evaluation_page_detector.dart';
import 'package:shenliyuan/features/campus_data/evaluation/evaluation_constants.dart';
import 'package:shenliyuan/features/campus_data/evaluation/evaluation_webview_controller.dart';

class _WebView implements InAppWebViewController {
  final probes = <Completer<dynamic>>[];
  final sources = <String>[];

  @override
  Future<dynamic> evaluateJavascript({
    required String source,
    ContentWorld? contentWorld,
  }) {
    final result = Completer<dynamic>();
    sources.add(source);
    probes.add(result);
    return result.future;
  }

  @override
  Future<void> reload() async {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// Build a minimal probe map.
Map<String, dynamic> _makeProbe({
  String url = 'https://jxw.sylu.edu.cn/xspjgl/eval_detail.html',
  String title = '',
  String pageTextSample = '',
  int radioCount = 0,
  List<Map<String, dynamic>> radioOptions = const [],
  int textareaCount = 0,
  List<Map<String, dynamic>> forms = const [],
  List<Map<String, dynamic>> buttons = const [],
  List<Map<String, dynamic>> possibleCourseRows = const [],
  bool hasLoginForm = false,
  bool hasEvaluationForm = false,
  bool hasSubmittedText = false,
  bool hasSessionExpiredText = false,
  bool hasAccessDeniedText = false,
  bool hasMaintenanceText = false,
  bool hasAlreadyEvaluatedText = false,
  List<Map<String, dynamic>> scoreInputs = const [],
  String? error,
}) {
  return {
    'url': url,
    'title': title,
    'pageTextSample': pageTextSample,
    'radioCount': radioCount,
    'radioOptions': radioOptions,
    'textareaCount': textareaCount,
    'forms': forms,
    'buttons': buttons,
    'possibleCourseRows': possibleCourseRows,
    'hasLoginForm': hasLoginForm,
    'hasEvaluationForm': hasEvaluationForm,
    'hasSubmittedText': hasSubmittedText,
    'hasSessionExpiredText': hasSessionExpiredText,
    'hasAccessDeniedText': hasAccessDeniedText,
    'hasMaintenanceText': hasMaintenanceText,
    'hasAlreadyEvaluatedText': hasAlreadyEvaluatedText,
    'scoreInputs': scoreInputs,
    if (error != null) 'error': error,
  };
}

Map<String, dynamic> _radioOption({
  String? name,
  String? id,
  String? value,
  String? dataDyf,
  String? dataScore,
  String? dataFz,
  bool checked = false,
  bool disabled = false,
}) {
  final m = <String, dynamic>{
    'name': name ?? 'group1',
    'id': id ?? 'opt1',
    'value': value ?? '1',
    'className': 'radio-option',
    'checked': checked,
    'disabled': disabled,
  };
  if (dataDyf != null) m['data_dyf'] = dataDyf;
  if (dataScore != null) m['data_score'] = dataScore;
  if (dataFz != null) m['data_fz'] = dataFz;
  return m;
}

void main() {
  // ═══════════════════════════════════════════════════════════════════
  //  ProbeResult JSON parsing
  // ═══════════════════════════════════════════════════════════════════
  group('EvaluationProbeResult.fromJson', () {
    test('parses new boolean text flags', () {
      final json = _makeProbe(
        hasSubmittedText: true,
        hasSessionExpiredText: false,
        hasAccessDeniedText: false,
        hasMaintenanceText: false,
        hasAlreadyEvaluatedText: true,
      );
      final result = EvaluationProbeResult.fromJson(json);
      expect(result.hasSubmittedText, true);
      expect(result.hasSessionExpiredText, false);
      expect(result.hasAccessDeniedText, false);
      expect(result.hasMaintenanceText, false);
      expect(result.hasAlreadyEvaluatedText, true);
    });

    test('boolean flags default to false when absent', () {
      final result = EvaluationProbeResult.fromJson({
        'url': '',
        'title': '',
        'pageTextSample': '',
        'radioCount': 0,
        'radioOptions': <Map<String, dynamic>>[],
        'textareaCount': 0,
        'forms': <Map<String, dynamic>>[],
        'buttons': <Map<String, dynamic>>[],
        'possibleCourseRows': <Map<String, dynamic>>[],
        'hasLoginForm': false,
        'hasEvaluationForm': false,
      });
      expect(result.hasSubmittedText, false);
      expect(result.hasSessionExpiredText, false);
      expect(result.hasAccessDeniedText, false);
      expect(result.hasMaintenanceText, false);
      expect(result.hasAlreadyEvaluatedText, false);
    });

    test('parses radio groups from options', () {
      final json = _makeProbe(
        radioCount: 6,
        radioOptions: [
          _radioOption(name: 'g1', value: '1', dataDyf: '10'),
          _radioOption(name: 'g1', value: '2', dataDyf: '8'),
          _radioOption(name: 'g2', value: '1', dataScore: '95'),
          _radioOption(name: 'g2', value: '2', dataScore: '85'),
          _radioOption(name: 'g3', value: '1', dataFz: '100'),
          _radioOption(name: 'g3', value: '2', dataFz: '90'),
        ],
      );
      final result = EvaluationProbeResult.fromJson(json);
      expect(result.radioGroups.length, 3);
    });

    test('handles empty probe gracefully', () {
      final result = EvaluationProbeResult.fromJson({});
      expect(result.url, '');
      expect(result.radioCount, 0);
    });
  });

  // ═══════════════════════════════════════════════════════════════════
  //  RadioGroup — score extraction (data attributes ONLY, no value)
  // ═══════════════════════════════════════════════════════════════════
  group('RadioGroup score extraction (data attributes only)', () {
    test('data-dyf selects highest', () {
      final opts = [
        const RadioOption(value: '1', dataDyf: '2'),
        const RadioOption(value: '2', dataDyf: '10'),
        const RadioOption(value: '3', dataDyf: '6'),
      ];
      final group = RadioGroup(name: 'test', options: opts);
      expect(group.bestScore, 10);
      expect(group.bestOption!.dataDyf, '10');
    });

    test('data-score fallback', () {
      final opts = [
        const RadioOption(value: 'a', dataScore: '85'),
        const RadioOption(value: 'b', dataScore: '95'),
      ];
      final group = RadioGroup(name: 'test', options: opts);
      expect(group.bestScore, 95);
    });

    test('data-fz fallback', () {
      final opts = [
        const RadioOption(value: 'x', dataFz: '70'),
        const RadioOption(value: 'y', dataFz: '100'),
      ];
      final group = RadioGroup(name: 'test', options: opts);
      expect(group.bestScore, 100);
    });

    test('numeric value NEVER used as score', () {
      final opts = [
        const RadioOption(value: '100'), // looks like a score but has no data attrs
        const RadioOption(value: '1'),
      ];
      final group = RadioGroup(name: 'test', options: opts);
      expect(group.hasScoreAttribute, false);
      expect(group.bestScore, isNull);
      expect(group.bestOption, isNull);
    });

    test('value=1/2/3/4/5 without data attrs → no selection', () {
      final opts = [
        const RadioOption(value: '1'),
        const RadioOption(value: '2'),
        const RadioOption(value: '3'),
        const RadioOption(value: '4'),
        const RadioOption(value: '5'),
      ];
      final group = RadioGroup(name: 'test', options: opts);
      expect(group.bestOption, isNull);
    });

    test('value=100 without data attrs → no selection', () {
      final opts = [const RadioOption(value: '50'), const RadioOption(value: '100')];
      final group = RadioGroup(name: 'test', options: opts);
      expect(group.bestOption, isNull);
    });

    test('data-dyf present → works correctly', () {
      final opts = [
        const RadioOption(value: '1', dataDyf: '10'),
        const RadioOption(value: '2', dataDyf: '8'),
      ];
      final group = RadioGroup(name: 'test', options: opts);
      expect(group.hasScoreAttribute, true);
      expect(group.bestScore, 10);
      expect(group.bestOption!.dataDyf, '10');
    });

    test('skips disabled options', () {
      final opts = [
        const RadioOption(value: '1', dataDyf: '10'),
        const RadioOption(value: '2', dataDyf: '99', disabled: true),
      ];
      final group = RadioGroup(name: 'test', options: opts);
      expect(group.bestScore, 10);
    });

    test('all disabled → null', () {
      final opts = [
        const RadioOption(dataDyf: '10', disabled: true),
        const RadioOption(dataDyf: '99', disabled: true),
      ];
      final group = RadioGroup(name: 'test', options: opts);
      expect(group.bestScore, isNull);
      expect(group.bestOption, isNull);
    });

    test('no score attributes → null', () {
      final opts = [const RadioOption(value: '完全符合'), const RadioOption(value: '比较符合')];
      final group = RadioGroup(name: 'test', options: opts);
      expect(group.hasScoreAttribute, false);
      expect(group.bestOption, isNull);
    });

    test('isAlreadyCompleted detects checked', () {
      final opts = [
        const RadioOption(value: '1', checked: false),
        const RadioOption(value: '2', checked: true),
      ];
      final group = RadioGroup(name: 'test', options: opts);
      expect(group.isAlreadyCompleted, true);
    });

    test('isAlreadyCompleted ignores checked+disabled', () {
      final opts = [
        const RadioOption(value: '1', checked: false),
        const RadioOption(value: '2', checked: true, disabled: true),
      ];
      final group = RadioGroup(name: 'test', options: opts);
      expect(group.isAlreadyCompleted, false);
    });
  });

  // ═══════════════════════════════════════════════════════════════════
  //  FillResult
  // ═══════════════════════════════════════════════════════════════════
  group('EvaluationFillResult', () {
    test('parses complete', () {
      final json = {
        'radioTotalGroups': 10,
        'radioCompletedGroups': 8,
        'unresolvedRadioGroups': ['g1'],
        'unresolvedScoreInputs': [],
        'scoreInputCount': 0,
        'scoreInputCompletedCount': 0,
        'optionalCommentCount': 2,
        'warnings': ['Group "g1" has no scoreable options'],
      };
      final r = EvaluationFillResult.fromJson(json);
      expect(r.radioTotalGroups, 10);
      expect(r.radioCompletedGroups, 8);
      expect(r.hasUnresolved, true);
      expect(r.hasRequiredTextareas, false);
      expect(r.allCompleted, false);
    });

    test('all completed', () {
      final json = {
        'radioTotalGroups': 5,
        'radioCompletedGroups': 5,
        'unresolvedRadioGroups': <String>[],
        'unresolvedScoreInputs': <String>[],
        'scoreInputCount': 0,
        'scoreInputCompletedCount': 0,
        'optionalCommentCount': 0,
        'warnings': <String>[],
      };
      final r = EvaluationFillResult.fromJson(json);
      expect(r.allCompleted, true);
    });

    test('all completed requires every detected control type completed', () {
      const mixedIncomplete = EvaluationFillResult(
        radioTotalGroups: 5,
        radioCompletedGroups: 5,
        scoreInputCount: 3,
        scoreInputCompletedCount: 0,
        warnings: [],
      );
      expect(mixedIncomplete.allCompleted, false);

      const emptyResult = EvaluationFillResult(warnings: []);
      expect(emptyResult.allCompleted, false);

      const mixedComplete = EvaluationFillResult(
        radioTotalGroups: 5,
        radioCompletedGroups: 5,
        scoreInputCount: 3,
        scoreInputCompletedCount: 3,
        warnings: [],
      );
      expect(mixedComplete.allCompleted, true);
    });

    test('parses course evaluation statuses without misclassifying 未提交', () {
      final cases = <String?, EvaluationItemStatus>{
        null: EvaluationItemStatus.unknown,
        '': EvaluationItemStatus.unknown,
        '未评': EvaluationItemStatus.pending,
        '未评价': EvaluationItemStatus.pending,
        '待评': EvaluationItemStatus.pending,
        '已保存': EvaluationItemStatus.saved,
        '已评': EvaluationItemStatus.saved,
        '已评(未提交)': EvaluationItemStatus.saved,
        '已评教，已提交': EvaluationItemStatus.submitted,
        '已提交': EvaluationItemStatus.submitted,
        '未提交': EvaluationItemStatus.unknown,
      };
      for (final entry in cases.entries) {
        final item = EvaluationListItem.fromJson({
          'safeId': 'row_0',
          'rowId': '1',
          'fingerprint': '1|高数|张老师',
          'selected': false,
          'status': entry.key,
          'page': 1,
        });
        expect(item.status, entry.value, reason: 'status=${entry.key}');
      }
    });

    test('error factory', () {
      final r = EvaluationFillResult.error('bad');
      expect(r.error, 'bad');
      expect(r.radioTotalGroups, 0);
    });
  });

  // ═══════════════════════════════════════════════════════════════════
  //  Page detector (tightened rules)
  // ═══════════════════════════════════════════════════════════════════
  group('EvaluationPageDetector', () {
    const detector = EvaluationPageDetector();

    test('评价首页只返回空白文档时不开放课程操作', () {
      final blank = EvaluationProbeResult.fromJson(
        _makeProbe(url: EvaluationUrls.evaluationIndex, pageTextSample: '  '),
      );
      expect(detector.classify(blank), EvaluationPageType.loadFailed);
    });

    test('登录、无权限和不属于教务评价的页面不能被表单控件误判', () {
      final radios = List.generate(6, (i) => _radioOption(name: 'g${i ~/ 2}'));
      for (final (url, login, denied, expected) in [
        (EvaluationUrls.evaluationIndex, true, false, EvaluationPageType.login),
        (EvaluationUrls.evaluationIndex, false, true, EvaluationPageType.accessDenied),
        ('https://jxw.sylu.edu.cn/other?next=/xspjgl/', false, false, EvaluationPageType.unknown),
        ('https://other.sylu.edu.cn/xspjgl/', false, false, EvaluationPageType.unknown),
      ]) {
        final page = EvaluationProbeResult.fromJson(
          _makeProbe(url: url, hasLoginForm: login, hasAccessDeniedText: denied,
              radioCount: 6, radioOptions: radios),
        );
        expect(detector.classify(page), expected);
      }
    });

    // ── Login ──
    test('detects login by form', () {
      final p = EvaluationProbeResult.fromJson(_makeProbe(hasLoginForm: true));
      expect(detector.classify(p), EvaluationPageType.login);
    });

    test('detects login by CAS title', () {
      final p = EvaluationProbeResult.fromJson(
        _makeProbe(title: '统一身份认证 - 登录'),
      );
      expect(detector.classify(p), EvaluationPageType.login);
    });

    // ── Session expired ──
    test('detects session expired via boolean flag', () {
      final p = EvaluationProbeResult.fromJson(
        _makeProbe(hasSessionExpiredText: true),
      );
      expect(detector.classify(p), EvaluationPageType.sessionExpired);
    });

    // ── Access denied / maintenance ──
    test('detects access denied', () {
      final p = EvaluationProbeResult.fromJson(
        _makeProbe(hasAccessDeniedText: true),
      );
      expect(detector.classify(p), EvaluationPageType.accessDenied);
    });

    test('detects maintenance', () {
      final p = EvaluationProbeResult.fromJson(
        _makeProbe(hasMaintenanceText: true),
      );
      expect(detector.classify(p), EvaluationPageType.accessDenied);
    });

    // ── Submitted ──
    test('detects submitted via flag', () {
      final p = EvaluationProbeResult.fromJson(
        _makeProbe(hasSubmittedText: true),
      );
      expect(detector.classify(p), EvaluationPageType.submitted);
    });

    test('detects already evaluated', () {
      final p = EvaluationProbeResult.fromJson(
        _makeProbe(hasAlreadyEvaluatedText: true),
      );
      expect(detector.classify(p), EvaluationPageType.submitted);
    });

    // ── Evaluation form (requires /xspjgl/ + ≥3 groups with ≥2 options) ──
    test('detects evaluation form with correct URL and groups', () {
      final p = EvaluationProbeResult.fromJson(
        _makeProbe(
          url: 'https://jxw.sylu.edu.cn/xspjgl/eval_detail.html',
          hasEvaluationForm: true,
          radioCount: 9,
          radioOptions: [
            _radioOption(name: 'g1', value: '1', dataDyf: '10'),
            _radioOption(name: 'g1', value: '2', dataDyf: '8'),
            _radioOption(name: 'g2', value: '1', dataScore: '95'),
            _radioOption(name: 'g2', value: '2', dataScore: '85'),
            _radioOption(name: 'g3', value: '1', dataFz: '100'),
            _radioOption(name: 'g3', value: '2', dataFz: '90'),
            _radioOption(name: 'g4', value: '1', dataDyf: '10'),
            _radioOption(name: 'g4', value: '2', dataDyf: '8'),
            _radioOption(name: 'g5', value: '1', dataScore: '95'),
          ],
        ),
      );
      expect(detector.classify(p), EvaluationPageType.evaluationForm);
    });

    test('rejects evaluation form without /xspjgl/ in URL', () {
      final p = EvaluationProbeResult.fromJson(
        _makeProbe(
          url: 'https://jxw.sylu.edu.cn/other/page.html',
          radioCount: 15,
          radioOptions: List.generate(
            15,
            (i) => _radioOption(
              name: 'g${i ~/ 3}',
              value: '${(i % 5) + 1}',
              dataDyf: '${(i % 5) * 2 + 2}',
            ),
          ),
        ),
      );
      // Without /xspjgl/ in URL, should NOT be evaluationForm
      expect(detector.classify(p), isNot(EvaluationPageType.evaluationForm));
    });

    test('5 plain radios without /xspjgl/ → not evaluation form', () {
      final p = EvaluationProbeResult.fromJson(
        _makeProbe(
          url: 'https://jxw.sylu.edu.cn/some/query_page.html',
          radioCount: 5,
          radioOptions: List.generate(
            5,
            (i) => _radioOption(name: 'g$i', value: '${i + 1}'),
          ),
        ),
      );
      expect(detector.classify(p), isNot(EvaluationPageType.evaluationForm));
    });

    // ── Course list ──
    test('detects course list by index URL + few radios', () {
      final p = EvaluationProbeResult.fromJson(
        _makeProbe(
          url: 'https://jxw.sylu.edu.cn/xspjgl/xspj_cxXspjIndex.html',
          possibleCourseRows: [
            {
              'index': 0,
              'cells': ['高数', '李老师', '待评价'],
            },
            {
              'index': 1,
              'cells': ['英语', '张老师', '已评价'],
            },
          ],
        ),
      );
      expect(detector.classify(p), EvaluationPageType.courseList);
    });

    test('course list not mistaken for evaluation form', () {
      // URL has xspjIndex but few radio groups → courseList
      final p = EvaluationProbeResult.fromJson(
        _makeProbe(
          url: 'https://jxw.sylu.edu.cn/xspjgl/xspj_cxXspjIndex.html',
          radioCount: 4,
          radioOptions: [
            _radioOption(name: 'g1', value: '1'),
            _radioOption(name: 'g1', value: '2'),
          ],
          possibleCourseRows: [],
        ),
      );
      expect(detector.classify(p), EvaluationPageType.courseList);
    });

    test('mixed course list and evaluation form prioritizes evaluation form',
        () {
      final p = EvaluationProbeResult.fromJson(
        _makeProbe(
            url: 'https://jxw.sylu.edu.cn/xspjgl/xspj_cxXspjIndex.html',
            possibleCourseRows: [
              {
                'index': 0,
                'cells': ['高数']
              },
              {
                'index': 1,
                'cells': ['英语']
              },
            ],
            scoreInputs: [
              {
                'id': 'i1',
                'minScore': 0,
                'maxScore': 8,
                'rangeSource': 'placeholder',
                'isVisible': true
              },
              {
                'id': 'i2',
                'minScore': 0,
                'maxScore': 6,
                'rangeSource': 'placeholder',
                'isVisible': true
              },
              {
                'id': 'i3',
                'minScore': 0,
                'maxScore': 10,
                'rangeSource': 'placeholder',
                'isVisible': true
              },
            ]),
      );
      expect(detector.classify(p), EvaluationPageType.evaluationForm);
    });

    // ── Unknown ──
    test('empty page → unknown', () {
      final p = EvaluationProbeResult.fromJson(
        _makeProbe(url: 'https://jxw.sylu.edu.cn/unknown_page.html'),
      );
      expect(detector.classify(p), EvaluationPageType.unknown);
    });

    test('error probe → unknown', () {
      final p = EvaluationProbeResult.fromJson(_makeProbe(error: 'fail'));
      expect(detector.classify(p), EvaluationPageType.unknown);
    });
  });

  group('WebView 加载恢复', () {
    late _WebView web;
    late EvaluationWebViewController controller;

    setUp(() {
      web = _WebView();
      controller = EvaluationWebViewController()..attach(web);
    });
    tearDown(() => controller.dispose());

    testWidgets('仅在可信评价页显示操作栏，失效后不能继续批量处理', (tester) async {
      final automation = EvaluationAutomationController(
        webViewController: controller,
      );
      addTearDown(automation.dispose);
      Future<void> render() => tester.pumpWidget(MaterialApp(
            home: Scaffold(
              bottomNavigationBar: EvaluationAutomationBar(controller: automation),
            ),
          ));
      final action = find.text('填写并保存当前');
      await render();
      expect(action, findsNothing);
      final login = controller.probePage();
      web.probes.single.complete(_makeProbe(hasLoginForm: true));
      await login;
      await render();
      expect(action, findsNothing);
      controller.onLoadStart();
      final list = controller.probePage();
      web.probes.last.complete(_makeProbe(
        url: EvaluationUrls.evaluationIndex,
        pageTextSample: '课程列表',
      ));
      await list;
      await render();
      expect(action, findsOneWidget);
      expect(find.text('批量仅保存'), findsOneWidget);
      expect(find.text('提交已保存评价'), findsNothing);
      controller.onHttpError(401);
      await render();
      expect(action, findsNothing);
      await automation.startBatch();
      expect(web.probes, hasLength(2));
    });

    test('主文档的 HTTP 错误不被后续加载完成覆盖，刷新后能登录', () async {
      controller.onHttpError(403);
      final failed = controller.probePage();
      expect(web.probes, isEmpty);
      expect(await failed, EvaluationPageType.accessDenied);
      await controller.reload();
      expect(controller.currentPageType, EvaluationPageType.loading);
      final login = controller.probePage();
      web.probes.single.complete(_makeProbe(hasLoginForm: true));
      expect(await login, EvaluationPageType.login);
      expect(controller.lastHttpError, isNull);
    });

    test('停止后返回的旧课程快照不会触发填写', () async {
      final automation = EvaluationAutomationController(
        webViewController: controller,
      );
      addTearDown(automation.dispose);
      final form = _makeProbe(
        radioCount: 6,
        radioOptions: List.generate(6, (i) => _radioOption(name: 'g${i ~/ 2}')),
      );
      final page = controller.probePage();
      web.probes.single.complete(form);
      expect(await page, EvaluationPageType.evaluationForm);

      final operation = automation.fillAndSaveCurrent();
      web.probes.last.complete(form);
      await Future<void>.delayed(Duration.zero);
      expect(web.probes, hasLength(3));
      automation.stopBatch();
      web.probes.last.complete('{"fingerprint":"course"}');
      await Future<void>.delayed(Duration.zero);
      expect(web.probes, hasLength(3));
      await operation;
      expect(automation.isRunning, isFalse);
    });

    test('保存跳转到结果页时停止自动处理，不误报手动停止或重复提交', () async {
      final automation = EvaluationAutomationController(
        webViewController: controller,
      );
      addTearDown(automation.dispose);
      controller.onPageTypeChanged = automation.onPageTypeChanged;
      final form = _makeProbe(
        radioCount: 6,
        radioOptions: List.generate(6, (i) => _radioOption(name: 'g${i ~/ 2}')),
      );
      final page = controller.probePage();
      web.probes.single.complete(form);
      await page;
      final operation = automation.fillAndSaveCurrent();
      for (final response in [
        form,
        '{"fingerprint":"course"}',
        {'radioTotalGroups': 3, 'radioCompletedGroups': 3},
      ]) {
        web.probes.last.complete(response);
        await Future<void>.delayed(Duration.zero);
      }
      final save = web.probes.last;
      controller.onLoadStart();
      final result = controller.probePage();
      web.probes.last.complete(_makeProbe(
        hasSubmittedText: true,
        pageTextSample: '保存成功',
      ));
      expect(await result, EvaluationPageType.submitted);
      save.complete('{"success":true}');
      await operation;
      expect(automation.isRunning, isFalse);
      expect(automation.progress.message, contains('请核对'));
      expect(automation.progress.completedCount, 0);
      await automation.startBatch(submitMode: true);
      expect(web.probes, hasLength(6));
    });

    test('连续导航时旧表单的识别结果不阻塞、不覆盖新登录页', () async {
      final previous = controller.probePage();
      await controller.reload();
      final login = controller.probePage();
      expect(web.probes, hasLength(2));
      web.probes.last.complete(_makeProbe(
        url: 'https://jxw.sylu.edu.cn/xtgl/login_slogin.html?ticket=private',
        title: 'private',
        hasLoginForm: true,
      ));
      expect(await login, EvaluationPageType.login);
      web.probes.first.complete(_makeProbe(
        url: EvaluationUrls.evaluationIndex, pageTextSample: '课程列表',
      ));
      await previous;
      expect(controller.currentPageType, EvaluationPageType.login);
      expect(controller.buildDiagnosticMessage(), isNot(contains('private')));
    });

    test('填写存在未识别项时停止保存', () async {
      final automation = EvaluationAutomationController(
        webViewController: controller,
      );
      addTearDown(automation.dispose);
      final form = _makeProbe(
        radioCount: 6,
        radioOptions: List.generate(6, (i) => _radioOption(name: 'g${i ~/ 2}')),
      );
      final page = controller.probePage();
      web.probes.single.complete(form);
      await page;

      final operation = automation.fillAndSaveCurrent();
      for (final response in [
        form,
        '{"fingerprint":"course_a"}',
        {
          'radioTotalGroups': 3,
          'radioCompletedGroups': 2,
          'unresolvedRadioGroups': ['g2'],
        },
      ]) {
        web.probes.last.complete(response);
        await Future<void>.delayed(Duration.zero);
      }
      await operation;

      expect(automation.progress.state, EvaluationAutomationState.failed);
      expect(automation.progress.error, contains('已停止保存'));
      expect(web.sources.any((s) => s.contains('findSaveButton')), isFalse);
    });

    test('连续单条填写空指纹不触发防死循环保护', () async {
      final automation = EvaluationAutomationController(
        webViewController: controller,
      );
      addTearDown(automation.dispose);
      final form = _makeProbe(
        radioCount: 6,
        radioOptions: List.generate(6, (i) => _radioOption(name: 'g${i ~/ 2}')),
      );
      final page = controller.probePage();
      web.probes.single.complete(form);
      await page;

      for (var run = 0; run < 2; run++) {
        final operation = automation.fillAndSaveCurrent();
        for (final response in [
          form,
          '{"fingerprint":"","successMarkerCount":0}',
          {'radioTotalGroups': 3, 'radioCompletedGroups': 3},
          '{"success":true}',
          '{"fingerprint":"","successMarkerCount":1}',
        ]) {
          web.probes.last.complete(response);
          await Future<void>.delayed(Duration.zero);
        }
        await operation;
        expect(automation.progress.state, EvaluationAutomationState.completed);
      }
    });

    test('批量提交模式仅选择已保存项并跳过未评项', () async {
      final automation = EvaluationAutomationController(
        webViewController: controller,
      );
      addTearDown(automation.dispose);
      final initList = controller.probePage();
      web.probes.single.complete(_makeProbe(
        url: EvaluationUrls.evaluationIndex,
        pageTextSample: '课程列表',
      ));
      await initList;

      final operation = automation.startBatch(submitMode: true);
      web.probes.last.complete(
        '{"page":1,"items":[{"safeId":"row_0","rowId":"r0","fingerprint":"r0|高数","selected":false,"status":"未评","page":1}]}',
      );
      await Future<void>.delayed(Duration.zero);
      web.probes.last.complete('{"error":"no next"}');
      await operation;

      expect(automation.progress.state, EvaluationAutomationState.completed);
      expect(automation.progress.message, '所有可提交项已处理完成');
      expect(web.sources.any((s) => s.contains('findSubmitButtons')), isFalse);
    });

    testWidgets('保存后才显示提交按钮，且首次点击后需等待3秒再点才真正提交', (tester) async {
      final automation = EvaluationAutomationController(
        webViewController: controller,
      );
      addTearDown(automation.dispose);
      controller.onPageTypeChanged = automation.onPageTypeChanged;

      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          bottomNavigationBar: EvaluationAutomationBar(controller: automation),
        ),
      ));

      final form = _makeProbe(
        radioCount: 6,
        radioOptions: List.generate(6, (i) => _radioOption(name: 'g${i ~/ 2}')),
      );
      final initPage = controller.probePage();
      web.probes.single.complete(form);
      await initPage;
      await tester.pump();

      // 保存前不显示提交按钮
      expect(find.text('提交已保存评价'), findsNothing);

      // 完成一次保存
      final saveOp = automation.fillAndSaveCurrent();
      for (final response in [
        form,
        '{"fingerprint":"course_1","successMarkerCount":0}',
        {'radioTotalGroups': 3, 'radioCompletedGroups': 3},
        '{"success":true}',
        '{"fingerprint":"course_1","successMarkerCount":1}',
      ]) {
        web.probes.last.complete(response);
        await tester.pump();
      }
      await saveOp;
      await tester.pump();

      expect(automation.canSubmit, isTrue);
      expect(find.text('提交已保存评价'), findsOneWidget);

      final callsBeforeSubmit = web.probes.length;

      // 首次点击：开始 3 秒倒计时，不提交
      await tester.tap(find.text('提交已保存评价'));
      await tester.pump();
      expect(find.text('请等待 3 秒…'), findsOneWidget);
      expect(find.textContaining('请等待 3 秒后再点一次提交'), findsOneWidget);
      expect(web.probes, hasLength(callsBeforeSubmit));

      // 2 秒后仍在倒计时，按钮不可点
      await tester.pump(const Duration(seconds: 2));
      expect(find.text('请等待 1 秒…'), findsOneWidget);
      expect(web.probes, hasLength(callsBeforeSubmit));

      // 满 3 秒后仍需再次点击，不会自动提交
      await tester.pump(const Duration(seconds: 1));
      expect(find.text('再次点击提交'), findsOneWidget);
      expect(web.probes, hasLength(callsBeforeSubmit));

      // 点取消后恢复初始状态，不提交
      await tester.tap(find.text('取消'));
      await tester.pump();
      expect(find.text('提交已保存评价'), findsOneWidget);
      expect(web.probes, hasLength(callsBeforeSubmit));

      // 重新点击 -> 等满 3 秒 -> 第二次点击，才真正开始提交
      await tester.tap(find.text('提交已保存评价'));
      await tester.pump();
      await tester.pump(const Duration(seconds: 3));
      await tester.tap(find.text('再次点击提交'));
      await tester.pump();

      expect(web.probes.length, greaterThan(callsBeforeSubmit));
      expect(automation.isRunning, isTrue);
      web.probes.last.complete('{"page":1,"items":[]}');
      await tester.pump();
      web.probes.last.complete('{"error":"no next"}');
      await tester.pump();
      expect(automation.progress.state, EvaluationAutomationState.completed);
      expect(automation.canSubmit, isFalse);

      // 再次保存后切到登录页，保存状态会被清空、提交按钮隐藏
      final saveOp2 = automation.fillAndSaveCurrent();
      for (final response in [
        form,
        '{"fingerprint":"course_2","successMarkerCount":0}',
        {'radioTotalGroups': 3, 'radioCompletedGroups': 3},
        '{"success":true}',
        '{"fingerprint":"course_2","successMarkerCount":1}',
      ]) {
        web.probes.last.complete(response);
        await tester.pump();
      }
      await saveOp2;
      await tester.pump();
      expect(automation.canSubmit, isTrue);

      automation.onPageTypeChanged(EvaluationPageType.login);
      await tester.pump();
      expect(automation.canSubmit, isFalse);
      expect(find.text('提交已保存评价'), findsNothing);
    });

    test('批量模式复用已校验的表单快照，不重复探测页面', () async {
      final automation = EvaluationAutomationController(
        webViewController: controller,
      );
      addTearDown(automation.dispose);
      final initList = controller.probePage();
      web.probes.single.complete(_makeProbe(
        url: EvaluationUrls.evaluationIndex,
        pageTextSample: '课程列表',
      ));
      await initList;
      web.sources.clear();

      final form = _makeProbe(
        radioCount: 6,
        radioOptions: List.generate(6, (i) => _radioOption(name: 'g${i ~/ 2}')),
      );

      final batch = automation.startBatch(submitMode: false);
      for (final response in [
        '{"page":1,"items":[{"safeId":"row_0","rowId":"r0","fingerprint":"r0|高数","selected":false,"status":"未评","page":1}]}',
        '{"success":true}',
        '{"fingerprint":"r0|高数","successMarkerCount":0}',
        form,
        {'radioTotalGroups': 3, 'radioCompletedGroups': 3},
        '{"success":true}',
        '{"fingerprint":"r0|高数","successMarkerCount":1}',
        '{"page":1,"items":[{"safeId":"row_0","rowId":"r0","fingerprint":"r0|高数","selected":true,"status":"已保存","page":1}]}',
        '{"error":"no next"}',
      ]) {
        web.probes.last.complete(response);
        await Future<void>.delayed(Duration.zero);
      }
      await batch;

      expect(automation.progress.state, EvaluationAutomationState.completed);
      expect(automation.progress.completedCount, 1);
      expect(automation.canSubmit, isTrue);
      // 整门课只做一次 probe（而不是等待表单一次 + 执行填写前再一次）
      expect(
        web.sources.where((s) => s.contains('hasEvaluationForm')).length,
        1,
      );
    });
  });

  // ═══════════════════════════════════════════════════════════════════
  //  Domain allowlist (no lnu.edu.cn)
  // ═══════════════════════════════════════════════════════════════════
  group('EvaluationDomainAllowlist', () {
    test('allows sylu.edu.cn subdomains', () {
      expect(EvaluationDomainAllowlist.isAllowed('jxw.sylu.edu.cn'), true);
      expect(
        EvaluationDomainAllowlist.isAllowed('authserver.sylu.edu.cn'),
        true,
      );
      expect(EvaluationDomainAllowlist.isAllowed('webvpn.sylu.edu.cn'), true);
      expect(EvaluationDomainAllowlist.isAllowed('xg.sylu.edu.cn'), true);
    });

    test('rejects external domain', () {
      expect(EvaluationDomainAllowlist.isAllowed('evil.com'), false);
      expect(EvaluationDomainAllowlist.isAllowed('lnu.edu.cn'), false);
    });

    test('rejects empty host', () {
      expect(EvaluationDomainAllowlist.isAllowed(''), false);
    });
  });

  // ═══════════════════════════════════════════════════════════════════
  //  EvaluationUrls
  // ═══════════════════════════════════════════════════════════════════
  group('EvaluationUrls', () {
    test('evaluation index is non-empty', () {
      expect(EvaluationUrls.evaluationIndex.isNotEmpty, true);
      expect(EvaluationUrls.evaluationIndex, contains('/xspjgl/'));
    });

    test('cookie domains are real URLs (no wildcards)', () {
      for (final d in EvaluationUrls.cookieDomains) {
        expect(d, contains('https://'));
        expect(Uri.tryParse(d), isNotNull);
        // Must not be a wildcard/prefix pattern like https://.sylu.edu.cn
        expect(d, isNot(contains('https://.')));
      }
    });

    test('evaluation path prefix is /xspjgl/', () {
      expect(EvaluationUrls.evaluationPathPrefix, '/xspjgl/');
    });
  });

  // ═══════════════════════════════════════════════════════════════════
  //  Labels
  // ═══════════════════════════════════════════════════════════════════
  group('Page detector labels', () {
    test('every type has non-empty label', () {
      for (final t in EvaluationPageType.values) {
        expect(EvaluationPageDetector.label(t).isNotEmpty, true);
      }
    });
  });
}
