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
    sources.add(source);
    // Cancel scripts are fire-and-forget cleanup calls and do not block test steps.
    if (source.contains('return JSON.stringify({ cancelled: shouldClearTimer })')) {
      return Future<dynamic>.value('{"cancelled":true}');
    }
    final result = Completer<dynamic>();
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

    test('parses radio groups from options isolated by frame and form scope', () {
      final json = _makeProbe(
        radioCount: 6,
        radioOptions: [
          _radioOption(name: 'g1', value: '1', dataDyf: '10'),
          _radioOption(name: 'g1', value: '2', dataDyf: '8'),
          {..._radioOption(name: 'g1', value: '1', dataScore: '95'), 'framePath': 'top/0'},
          {..._radioOption(name: 'g1', value: '2', dataScore: '85'), 'framePath': 'top/0'},
          {..._radioOption(name: 'g1', value: '1', dataFz: '100'), 'formScope': 'form:other'},
          {..._radioOption(name: 'g1', value: '2', dataFz: '90'), 'formScope': 'form:other'},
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

      const blockedByUnknown = EvaluationFillResult(
        radioTotalGroups: 5,
        radioCompletedGroups: 5,
        unknownControls: ['下拉框「等级」需人工确认'],
        warnings: [],
      );
      expect(blockedByUnknown.allCompleted, false);

      const blockedByRequiredComment = EvaluationFillResult(
        radioTotalGroups: 5,
        radioCompletedGroups: 5,
        requiredCommentCount: 1,
        warnings: [],
      );
      expect(blockedByRequiredComment.hasRequiredTextareas, true);
      expect(blockedByRequiredComment.allCompleted, false);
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
      await automation.startSaveBatch();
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

    test('保存跳转到结果页时进入待核对状态，不误报成功或重复提交', () async {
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
        '{"rowId":"r1","fingerprint":"r1|高数","matchCount":1,"rowStatus":"未评"}',
        {'radioTotalGroups': 3, 'radioCompletedGroups': 3},
        '{"rowId":"r1","fingerprint":"r1|高数","matchCount":1,"radioTotalGroups":3,"radioCheckedGroups":3,"summaryText":"单选 3/3 项（满分 3 项）","formDigest":"d1"}',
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
      expect(
        automation.progress.state,
        EvaluationAutomationState.needsVerification,
      );
      expect(automation.progress.message, contains('待人工核对'));
      expect(automation.progress.error, contains('请人工核对'));
      expect(automation.uncertainFingerprints, contains('r1|高数'));
      expect(automation.progress.completedCount, 0);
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

    test('填写存在未知或必填未填项时阻止保存', () async {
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
        '{"rowId":"r1","fingerprint":"course_a","matchCount":1,"rowStatus":"未评"}',
        {
          'radioTotalGroups': 3,
          'radioCompletedGroups': 3,
          'unknownControls': ['下拉框「等级」需人工确认'],
          'requiredCommentCount': 1,
        },
      ]) {
        web.probes.last.complete(response);
        await Future<void>.delayed(Duration.zero);
      }
      await operation;

      expect(automation.progress.state, EvaluationAutomationState.failed);
      expect(automation.progress.error, contains('已阻止自动保存'));
      expect(web.sources.any((s) => s.contains('未找到明确的保存按钮')), isFalse);
    });

    test('连续单条填写不同课程且无冲突时均正常保存并记录摘要', () async {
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

      for (final fp in ['r1|高数', 'r2|英语']) {
        final operation = automation.fillAndSaveCurrent();
        for (final response in [
          form,
          '{"rowId":"${fp.split('|').first}","fingerprint":"$fp","matchCount":1,"rowStatus":"未评"}',
          {'radioTotalGroups': 3, 'radioCompletedGroups': 3},
          '{"rowId":"${fp.split('|').first}","fingerprint":"$fp","matchCount":1,"radioTotalGroups":3,"radioCheckedGroups":3,"summaryText":"单选 3/3 项（满分 3 项）","formDigest":"d_$fp"}',
          '{"success":true}',
          '{"rowId":"${fp.split('|').first}","fingerprint":"$fp","matchCount":1,"rowStatus":"已保存"}',
        ]) {
          web.probes.last.complete(response);
          await Future<void>.delayed(Duration.zero);
        }
        await operation;
        expect(automation.progress.state, EvaluationAutomationState.completed);
      }
      expect(automation.savedCourses, hasLength(2));
    });

    test('提交阶段不调用fill，且内容与确认记录不一致时拒绝提交', () async {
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

      final confirmed = {
        'r0|高数': const EvaluationSavedCourse(
          rowId: 'r0',
          fingerprint: 'r0|高数',
          label: 'r0|高数',
          summary: '单选 3/3 项（满分 2 项）',
          formDigest: 'digest_confirmed',
        ),
      };
      final form = _makeProbe(
        radioCount: 6,
        radioOptions: List.generate(6, (i) => _radioOption(name: 'g${i ~/ 2}')),
      );

      final submit = automation.submitConfirmedCourses(confirmed);
      for (final response in [
        '{"page":1,"totalPages":1,"hasNextButton":true,"nextEnabled":false,"items":[{"safeId":"row_0","rowId":"r0","fingerprint":"r0|高数","selected":false,"status":"已保存","page":1}]}',
        '{"page":1,"totalPages":1,"hasNextButton":true,"nextEnabled":false,"items":[{"safeId":"row_0","rowId":"r0","fingerprint":"r0|高数","selected":false,"status":"已保存","page":1}]}',
        '{"success":true}',
        '{"rowId":"r0","fingerprint":"r0|高数","matchCount":1,"rowStatus":"已保存"}',
        form,
        '{"rowId":"r0","fingerprint":"r0|高数","matchCount":1,"radioTotalGroups":3,"radioCheckedGroups":3,"summaryText":"单选 3/3 项（满分 3 项）","formDigest":"digest_CHANGED"}',
      ]) {
        web.probes.last.complete(response);
        await Future<void>.delayed(Duration.zero);
      }
      await submit;

      expect(automation.progress.state, EvaluationAutomationState.failed);
      expect(automation.progress.error, contains('不一致'));
      expect(web.sources.any((s) => s.contains('Fill script error')), isFalse);
      expect(web.sources.any((s) => s.contains('未找到明确的提交按钮')), isFalse);
    });

    test('翻页未完成或存在未知状态课程时不误报全部完成', () async {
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

      // 场景 1: 当前第 1/3 页，但下一页按钮不可用 -> incomplete
      final op1 = automation.startSaveBatch();
      for (final response in [
        '{"page":1,"totalPages":3,"hasNextButton":true,"nextEnabled":false,"items":[]}',
        '{"page":1,"totalPages":3,"hasNextButton":true,"nextEnabled":false,"items":[]}',
      ]) {
        web.probes.last.complete(response);
        await Future<void>.delayed(Duration.zero);
      }
      await op1;
      expect(automation.progress.state, EvaluationAutomationState.incomplete);

      // 场景 2: 已到最后一页，但存在状态不明课程 -> incomplete
      final op2 = automation.startSaveBatch();
      for (final response in [
        '{"page":1,"totalPages":1,"hasNextButton":true,"nextEnabled":false,"items":[{"safeId":"row_0","rowId":"r0","fingerprint":"r0|神秘课","selected":false,"status":"未知状态","page":1}]}',
        '{"page":1,"totalPages":1,"hasNextButton":true,"nextEnabled":false,"items":[{"safeId":"row_0","rowId":"r0","fingerprint":"r0|神秘课","selected":false,"status":"未知状态","page":1}]}',
      ]) {
        web.probes.last.complete(response);
        await Future<void>.delayed(Duration.zero);
      }
      await op2;
      expect(automation.progress.state, EvaluationAutomationState.incomplete);
      expect(automation.progress.detailLines.join(), contains('神秘课'));
    });

    test('停止正在发出的提交请求会取消JS定时器并进入待人工核对状态', () async {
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

      final confirmed = {
        'r0|高数': const EvaluationSavedCourse(
          rowId: 'r0',
          fingerprint: 'r0|高数',
          label: 'r0|高数',
          summary: '单选 3/3 项（满分 3 项）',
          formDigest: 'digest_ok',
        ),
      };
      final form = _makeProbe(
        radioCount: 6,
        radioOptions: List.generate(6, (i) => _radioOption(name: 'g${i ~/ 2}')),
      );

      final submit = automation.submitConfirmedCourses(confirmed);
      for (final response in [
        '{"page":1,"totalPages":1,"hasNextButton":true,"nextEnabled":false,"items":[{"safeId":"row_0","rowId":"r0","fingerprint":"r0|高数","selected":false,"status":"已保存","page":1}]}',
        '{"page":1,"totalPages":1,"hasNextButton":true,"nextEnabled":false,"items":[{"safeId":"row_0","rowId":"r0","fingerprint":"r0|高数","selected":false,"status":"已保存","page":1}]}',
        '{"success":true}',
        '{"rowId":"r0","fingerprint":"r0|高数","matchCount":1,"rowStatus":"已保存"}',
        form,
        '{"rowId":"r0","fingerprint":"r0|高数","matchCount":1,"radioTotalGroups":3,"radioCheckedGroups":3,"summaryText":"单选 3/3 项（满分 3 项）","formDigest":"digest_ok"}',
      ]) {
        web.probes.last.complete(response);
        await Future<void>.delayed(Duration.zero);
      }

      // 此时已发出 submit JS 请求，尚未收到结果
      final inFlightSubmit = web.probes.last;
      automation.stopBatch();
      inFlightSubmit.complete('{"success":true}');
      await submit;

      expect(
        automation.progress.state,
        EvaluationAutomationState.needsVerification,
      );
      expect(automation.uncertainFingerprints, contains('r0|高数'));
      expect(
        web.sources.any((s) => s.contains('return JSON.stringify({ cancelled: shouldClearTimer })')),
        isTrue,
      );
    });

    testWidgets('保存后显示提交按钮，弹窗展示具体课程与摘要，等满3秒确认后才提交', (tester) async {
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

      expect(find.textContaining('提交已保存评价'), findsNothing);

      final saveOp = automation.fillAndSaveCurrent();
      for (final response in [
        form,
        '{"rowId":"r1","fingerprint":"r1|高数","matchCount":1,"rowStatus":"未评"}',
        {'radioTotalGroups': 3, 'radioCompletedGroups': 3},
        '{"rowId":"r1","fingerprint":"r1|高数","matchCount":1,"radioTotalGroups":3,"radioCheckedGroups":3,"summaryText":"单选 3/3 项（满分 3 项）","formDigest":"d1"}',
        '{"success":true}',
        '{"rowId":"r1","fingerprint":"r1|高数","matchCount":1,"rowStatus":"已保存"}',
      ]) {
        web.probes.last.complete(response);
        await tester.pump();
      }
      await saveOp;
      await tester.pump();

      expect(automation.canSubmit, isTrue);
      expect(find.text('提交已保存评价 (1 门)'), findsOneWidget);

      final callsBefore = web.probes.length;
      await tester.tap(find.text('提交已保存评价 (1 门)'));
      await tester.pump();

      // 弹窗列出具体课程与保存内容摘要，且按钮在 3 秒倒计时内不可点击
      expect(find.text('确认提交 1 门课程'), findsOneWidget);
      expect(find.text('r1|高数'), findsOneWidget);
      expect(find.text('单选 3/3 项（满分 3 项）'), findsOneWidget);
      expect(find.text('请等待 3 秒…'), findsOneWidget);
      expect(web.probes, hasLength(callsBefore));

      await tester.pump(const Duration(seconds: 2));
      expect(find.text('请等待 1 秒…'), findsOneWidget);
      expect(web.probes, hasLength(callsBefore));

      await tester.pump(const Duration(seconds: 1));
      expect(find.text('确认提交这 1 门课程'), findsOneWidget);
      expect(web.probes, hasLength(callsBefore));

      await tester.tap(find.text('确认提交这 1 门课程'));
      await tester.pump();
      expect(web.probes.length, greaterThan(callsBefore));
      expect(automation.isRunning, isTrue);

      final submitResponses = [
        '{"page":1,"totalPages":1,"hasNextButton":true,"nextEnabled":false,"items":[{"safeId":"row_0","rowId":"r1","fingerprint":"r1|高数","selected":false,"status":"已保存","page":1}]}',
        '{"page":1,"totalPages":1,"hasNextButton":true,"nextEnabled":false,"items":[{"safeId":"row_0","rowId":"r1","fingerprint":"r1|高数","selected":false,"status":"已保存","page":1}]}',
        '{"success":true}',
        '{"rowId":"r1","fingerprint":"r1|高数","matchCount":1,"rowStatus":"已保存"}',
        form,
        '{"rowId":"r1","fingerprint":"r1|高数","matchCount":1,"radioTotalGroups":3,"radioCheckedGroups":3,"summaryText":"单选 3/3 项（满分 3 项）","formDigest":"d1"}',
        '{"success":true}',
        '{"rowId":"r1","fingerprint":"r1|高数","matchCount":1,"rowStatus":"已提交"}',
        '{"page":1,"totalPages":1,"hasNextButton":true,"nextEnabled":false,"items":[{"safeId":"row_0","rowId":"r1","fingerprint":"r1|高数","selected":true,"status":"已提交","page":1}]}',
      ];
      for (final response in submitResponses) {
        await tester.pump(const Duration(milliseconds: 10));
        expect(web.probes.last.isCompleted, isFalse,
            reason: 'Expected pending JS call before completing $response; last=${web.sources.last}');
        web.probes.last.complete(response);
        await tester.pump(const Duration(milliseconds: 10));
      }
      expect(automation.progress.state, EvaluationAutomationState.completed);
      expect(automation.canSubmit, isFalse);

      // 登录态失效会清空已保存记录
      automation.onPageTypeChanged(EvaluationPageType.login);
      await tester.pump();
      expect(automation.savedCourses, isEmpty);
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

      final batch = automation.startSaveBatch();
      for (final response in [
        '{"page":1,"totalPages":1,"hasNextButton":true,"nextEnabled":false,"items":[{"safeId":"row_0","rowId":"r0","fingerprint":"r0|高数","selected":false,"status":"未评","page":1}]}',
        '{"page":1,"totalPages":1,"hasNextButton":true,"nextEnabled":false,"items":[{"safeId":"row_0","rowId":"r0","fingerprint":"r0|高数","selected":false,"status":"未评","page":1}]}',
        '{"success":true}',
        '{"rowId":"r0","fingerprint":"r0|高数","matchCount":1,"rowStatus":"未评"}',
        form,
        {'radioTotalGroups': 3, 'radioCompletedGroups': 3},
        '{"rowId":"r0","fingerprint":"r0|高数","matchCount":1,"radioTotalGroups":3,"radioCheckedGroups":3,"summaryText":"单选 3/3 项（满分 3 项）","formDigest":"d0"}',
        '{"success":true}',
        '{"rowId":"r0","fingerprint":"r0|高数","matchCount":1,"rowStatus":"已保存"}',
        '{"page":1,"totalPages":1,"hasNextButton":true,"nextEnabled":false,"items":[{"safeId":"row_0","rowId":"r0","fingerprint":"r0|高数","selected":true,"status":"已保存","page":1}]}',
      ]) {
        web.probes.last.complete(response);
        await Future<void>.delayed(Duration.zero);
      }
      await batch;

      expect(automation.progress.state, EvaluationAutomationState.completed);
      expect(automation.progress.completedCount, 1);
      expect(automation.canSubmit, isTrue);
      expect(
        web.sources.where((s) => s.contains('hasEvaluationForm')).length,
        1,
      );
    });

    test('批量暂停后可通过resumeBatch继续执行直到完成', () async {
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

      final form = _makeProbe(
        radioCount: 6,
        radioOptions: List.generate(6, (i) => _radioOption(name: 'g${i ~/ 2}')),
      );
      final batch = automation.startSaveBatch();
      for (final response in [
        '{"page":1,"totalPages":1,"hasNextButton":true,"nextEnabled":false,"items":[{"safeId":"row_0","rowId":"r0","fingerprint":"r0|高数","selected":false,"status":"未评","page":1}]}',
        '{"page":1,"totalPages":1,"hasNextButton":true,"nextEnabled":false,"items":[{"safeId":"row_0","rowId":"r0","fingerprint":"r0|高数","selected":false,"status":"未评","page":1}]}',
        '{"success":true}',
        '{"rowId":"r0","fingerprint":"r0|高数","matchCount":1,"rowStatus":"未评"}',
        form,
      ]) {
        web.probes.last.complete(response);
        await Future<void>.delayed(Duration.zero);
      }
      automation.pauseBatch();
      for (final response in [
        {'radioTotalGroups': 3, 'radioCompletedGroups': 3},
        '{"rowId":"r0","fingerprint":"r0|高数","matchCount":1,"radioTotalGroups":3,"radioCheckedGroups":3,"summaryText":"单选 3/3 项（满分 3 项）","formDigest":"d0"}',
        '{"success":true}',
        '{"rowId":"r0","fingerprint":"r0|高数","matchCount":1,"rowStatus":"已保存"}',
      ]) {
        web.probes.last.complete(response);
        await Future<void>.delayed(Duration.zero);
      }
      await batch;
      expect(automation.progress.state, EvaluationAutomationState.paused);

      final resumed = automation.resumeBatch();
      for (final response in [
        '{"page":1,"totalPages":1,"hasNextButton":true,"nextEnabled":false,"items":[{"safeId":"row_0","rowId":"r0","fingerprint":"r0|高数","selected":true,"status":"已保存","page":1}]}',
        '{"page":1,"totalPages":1,"hasNextButton":true,"nextEnabled":false,"items":[{"safeId":"row_0","rowId":"r0","fingerprint":"r0|高数","selected":true,"status":"已保存","page":1}]}',
      ]) {
        web.probes.last.complete(response);
        await Future<void>.delayed(Duration.zero);
      }
      await resumed;
      expect(automation.progress.state, EvaluationAutomationState.completed);
    });

    test('状态解析拒绝未提交/未保存误判，且快照缺失matchCount默认0', () {
      expect(parseEvaluationItemStatus('not submitted'),
          EvaluationItemStatus.unknown);
      expect(parseEvaluationItemStatus('unsubmitted'),
          EvaluationItemStatus.unknown);
      expect(parseEvaluationItemStatus('unsaved'),
          EvaluationItemStatus.unknown);
      expect(parseEvaluationItemStatus('un-submitted'),
          EvaluationItemStatus.unknown);
      expect(parseEvaluationItemStatus('non-submitted'),
          EvaluationItemStatus.unknown);
      expect(parseEvaluationItemStatus('un-saved'),
          EvaluationItemStatus.unknown);
      expect(parseEvaluationItemStatus('non-saved'),
          EvaluationItemStatus.unknown);
      expect(parseEvaluationItemStatus('not pending'),
          EvaluationItemStatus.unknown);
      expect(parseEvaluationItemStatus('not\tpending'),
          EvaluationItemStatus.unknown);
      expect(parseEvaluationItemStatus('not\nsubmitted'),
          EvaluationItemStatus.unknown);
      expect(parseEvaluationItemStatus('non-pending'),
          EvaluationItemStatus.unknown);
      expect(parseEvaluationItemStatus('未评 / 已评'),
          EvaluationItemStatus.unknown);
      expect(parseEvaluationItemStatus('未评 / 已提交'),
          EvaluationItemStatus.unknown);
      expect(parseEvaluationItemStatus('已评未保存'),
          EvaluationItemStatus.unknown);
      expect(parseEvaluationItemStatus('已评(未提交)'),
          EvaluationItemStatus.saved);
      expect(parseEvaluationItemStatus('已保存 未提交'),
          EvaluationItemStatus.saved);
      expect(parseEvaluationItemStatus('已提交'),
          EvaluationItemStatus.submitted);

      final snap = EvaluationSaveSnapshot.fromJson({'fingerprint': 'r1|高数'});
      expect(snap.matchCount, 0);
    });

    test('已保存或已提交课程调用填写保存时拒绝覆盖，不污染待核对列表', () async {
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

      for (final status in ['已保存', '已提交']) {
        web.sources.clear();
        final op = automation.fillAndSaveCurrent();
        web.probes.last.complete(form);
        await Future<void>.delayed(Duration.zero);
        web.probes.last.complete(
          '{"rowId":"r1","fingerprint":"r1|高数","matchCount":1,"rowStatus":"$status"}',
        );
        await op;
        expect(automation.progress.state, EvaluationAutomationState.failed);
        expect(automation.uncertainFingerprints, isEmpty);
        expect(web.sources.any((s) => s.contains('Fill script error')), isFalse);
      }
    });

    test('保存或提交发出后异常/空返回/坏JSON进入待核对而非failed', () async {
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

      final cases = <({String fp, Object? response})>[
        (fp: 'r1|空返回', response: null),
        (fp: 'r2|坏JSON', response: '{bad json'),
        (fp: 'r3|无success', response: '{"ok":true}'),
      ];
      for (final c in cases) {
        final op = automation.fillAndSaveCurrent();
        for (final r in [
          form,
          '{"rowId":"${c.fp.split('|').first}","fingerprint":"${c.fp}","matchCount":1,"rowStatus":"未评"}',
          {'radioTotalGroups': 3, 'radioCompletedGroups': 3},
          '{"rowId":"${c.fp.split('|').first}","fingerprint":"${c.fp}","matchCount":1,"radioTotalGroups":3,"radioCheckedGroups":3,"summaryText":"单选 3/3 项","formDigest":"d1"}',
        ]) {
          web.probes.last.complete(r);
          await Future<void>.delayed(Duration.zero);
        }
        web.probes.last.complete(c.response);
        await op;
        expect(
          automation.progress.state,
          EvaluationAutomationState.needsVerification,
          reason: 'case ${c.fp}',
        );
        expect(automation.uncertainFingerprints, contains(c.fp));
        expect(automation.progress.error, contains('勿重复保存'));
      }

      // 抛异常分支
      final opErr = automation.fillAndSaveCurrent();
      for (final r in [
        form,
        '{"rowId":"r4","fingerprint":"r4|抛异常","matchCount":1,"rowStatus":"未评"}',
        {'radioTotalGroups': 3, 'radioCompletedGroups': 3},
        '{"rowId":"r4","fingerprint":"r4|抛异常","matchCount":1,"radioTotalGroups":3,"radioCheckedGroups":3,"summaryText":"单选 3/3 项","formDigest":"d1"}',
      ]) {
        web.probes.last.complete(r);
        await Future<void>.delayed(Duration.zero);
      }
      web.probes.last.completeError(Exception('bridge lost'));
      await opErr;
      expect(
        automation.progress.state,
        EvaluationAutomationState.needsVerification,
      );
      expect(automation.uncertainFingerprints, contains('r4|抛异常'));
    });

    test('批量提交若有已确认课程丢失或未核对，不误报completed', () async {
      final automation = EvaluationAutomationController(
        webViewController: controller,
      );
      addTearDown(automation.dispose);
      final init = controller.probePage();
      web.probes.single.complete(_makeProbe(
        url: EvaluationUrls.evaluationIndex,
        pageTextSample: '课程列表',
      ));
      await init;

      final confirmed = {
        'r1|高数': const EvaluationSavedCourse(
          rowId: 'r1',
          fingerprint: 'r1|高数',
          label: 'r1|高数',
          summary: '单选 3/3',
          formDigest: 'd1',
        ),
        'r2|英语': const EvaluationSavedCourse(
          rowId: 'r2',
          fingerprint: 'r2|英语',
          label: 'r2|英语',
          summary: '单选 3/3',
          formDigest: 'd2',
        ),
      };
      final form = _makeProbe(
        radioCount: 6,
        radioOptions: List.generate(6, (i) => _radioOption(name: 'g${i ~/ 2}')),
      );
      final op = automation.submitConfirmedCourses(confirmed);
      for (final r in [
        '{"page":1,"totalPages":1,"hasNextButton":true,"nextEnabled":false,"items":[{"safeId":"row_0","rowId":"r1","fingerprint":"r1|高数","selected":false,"status":"已保存","page":1}]}',
        '{"page":1,"totalPages":1,"hasNextButton":true,"nextEnabled":false,"items":[{"safeId":"row_0","rowId":"r1","fingerprint":"r1|高数","selected":false,"status":"已保存","page":1}]}',
        '{"success":true}',
        '{"rowId":"r1","fingerprint":"r1|高数","matchCount":1,"rowStatus":"已保存"}',
        form,
        '{"rowId":"r1","fingerprint":"r1|高数","matchCount":1,"radioTotalGroups":3,"radioCheckedGroups":3,"summaryText":"单选 3/3","formDigest":"d1"}',
        '{"success":true}',
        '{"rowId":"r1","fingerprint":"r1|高数","matchCount":1,"rowStatus":"已提交"}',
        '{"page":1,"totalPages":1,"hasNextButton":true,"nextEnabled":false,"items":[{"safeId":"row_0","rowId":"r1","fingerprint":"r1|高数","selected":true,"status":"已提交","page":1}]}',
      ]) {
        web.probes.last.complete(r);
        await Future<void>.delayed(Duration.zero);
      }
      await op;
      expect(automation.progress.state, EvaluationAutomationState.incomplete);
      expect(automation.progress.detailLines.join(), contains('r2|英语'));
    });

    test('缺失翻页控件且总页数未知时报incomplete，且保存第2页后会回扫第1页', () async {
      final automation = EvaluationAutomationController(
        webViewController: controller,
      );
      addTearDown(automation.dispose);
      final init = controller.probePage();
      web.probes.single.complete(_makeProbe(
        url: EvaluationUrls.evaluationIndex,
        pageTextSample: '课程列表',
      ));
      await init;

      final op1 = automation.startSaveBatch();
      for (final r in [
        '{"page":1,"totalPages":null,"hasNextButton":false,"nextEnabled":false,"items":[]}',
        '{"page":1,"totalPages":null,"hasNextButton":false,"nextEnabled":false,"items":[]}',
      ]) {
        web.probes.last.complete(r);
        await Future<void>.delayed(Duration.zero);
      }
      await op1;
      expect(automation.progress.state, EvaluationAutomationState.incomplete);

      // 场景2: 第1页暂无未评 -> 翻第2页保存 -> 复扫第1页发现重排回来的未评课
      final form = _makeProbe(
        radioCount: 6,
        radioOptions: List.generate(6, (i) => _radioOption(name: 'g${i ~/ 2}')),
      );
      final op2 = automation.startSaveBatch();
      for (final r in [
        '{"page":1,"totalPages":2,"hasNextButton":true,"nextEnabled":true,"items":[{"safeId":"row_0","rowId":"r0","fingerprint":"r0|已存","selected":false,"status":"已保存","page":1}]}',
        '{"page":1,"totalPages":2,"hasNextButton":true,"nextEnabled":true,"items":[{"safeId":"row_0","rowId":"r0","fingerprint":"r0|已存","selected":false,"status":"已保存","page":1}]}',
        '{"success":true}',
        // 瞬态空表格不误判翻页完成
        '{"page":2,"totalPages":2,"hasNextButton":true,"nextEnabled":false,"items":[]}',
      ]) {
        web.probes.last.complete(r);
        await Future<void>.delayed(Duration.zero);
      }
      // 必须仍在等待翻页，未误结束
      await Future<void>.delayed(const Duration(milliseconds: 120));
      for (final r in [
        '{"page":2,"totalPages":2,"hasNextButton":true,"nextEnabled":false,"items":[{"safeId":"row_0","rowId":"r2","fingerprint":"r2|物理","selected":false,"status":"未评","page":2}]}',
        '{"page":2,"totalPages":2,"hasNextButton":true,"nextEnabled":false,"items":[{"safeId":"row_0","rowId":"r2","fingerprint":"r2|物理","selected":false,"status":"未评","page":2}]}',
        '{"success":true}',
        '{"rowId":"r2","fingerprint":"r2|物理","matchCount":1,"rowStatus":"未评"}',
        form,
        {'radioTotalGroups': 3, 'radioCompletedGroups': 3},
        '{"rowId":"r2","fingerprint":"r2|物理","matchCount":1,"radioTotalGroups":3,"radioCheckedGroups":3,"summaryText":"单选 3/3","formDigest":"d2"}',
        '{"success":true}',
        '{"rowId":"r2","fingerprint":"r2|物理","matchCount":1,"rowStatus":"已保存"}',
        // 第2页扫完 -> 回扫第1页
        '{"page":2,"totalPages":2,"hasNextButton":true,"nextEnabled":false,"items":[{"safeId":"row_0","rowId":"r2","fingerprint":"r2|物理","selected":true,"status":"已保存","page":2}]}',
        '{"page":2,"totalPages":2,"hasNextButton":true,"nextEnabled":false,"items":[{"safeId":"row_0","rowId":"r2","fingerprint":"r2|物理","selected":true,"status":"已保存","page":2}]}',
        '{"success":true}',
        '{"page":1,"totalPages":2,"hasNextButton":true,"nextEnabled":true,"items":[{"safeId":"row_0","rowId":"r1","fingerprint":"r1|高数","selected":false,"status":"未评","page":1}]}',
        '{"page":1,"totalPages":2,"hasNextButton":true,"nextEnabled":true,"items":[{"safeId":"row_0","rowId":"r1","fingerprint":"r1|高数","selected":false,"status":"未评","page":1}]}',
        '{"success":true}',
        '{"rowId":"r1","fingerprint":"r1|高数","matchCount":1,"rowStatus":"未评"}',
        form,
        {'radioTotalGroups': 3, 'radioCompletedGroups': 3},
        '{"rowId":"r1","fingerprint":"r1|高数","matchCount":1,"radioTotalGroups":3,"radioCheckedGroups":3,"summaryText":"单选 3/3","formDigest":"d1"}',
        '{"success":true}',
        '{"rowId":"r1","fingerprint":"r1|高数","matchCount":1,"rowStatus":"已保存"}',
        '{"page":1,"totalPages":1,"hasNextButton":true,"nextEnabled":false,"items":[{"safeId":"row_0","rowId":"r1","fingerprint":"r1|高数","selected":true,"status":"已保存","page":1}]}',
      ]) {
        web.probes.last.complete(r);
        await Future<void>.delayed(Duration.zero);
      }
      await op2;
      expect(automation.progress.state, EvaluationAutomationState.completed);
      expect(automation.progress.completedCount, 2);
    });

    testWidgets('离开可评价页后待人工核对横幅仍保留显示', (tester) async {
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
      final init = controller.probePage();
      web.probes.single.complete(form);
      await init;
      await tester.pump();

      final saveOp = automation.fillAndSaveCurrent();
      for (final r in [
        form,
        '{"rowId":"r1","fingerprint":"r1|高数","matchCount":1,"rowStatus":"未评"}',
        {'radioTotalGroups': 3, 'radioCompletedGroups': 3},
        '{"rowId":"r1","fingerprint":"r1|高数","matchCount":1,"radioTotalGroups":3,"radioCheckedGroups":3,"summaryText":"单选 3/3","formDigest":"d1"}',
      ]) {
        web.probes.last.complete(r);
        await tester.pump();
      }
      // 保存发出后跳转至登录页（canEvaluate == false）
      final inFlightSave = web.probes.last;
      controller.onLoadStart();
      final login = controller.probePage();
      web.probes.last.complete(_makeProbe(hasLoginForm: true));
      await login;
      inFlightSave.complete('{"success":true}');
      await saveOp;
      await tester.pump();

      expect(controller.canEvaluate, isFalse);
      expect(
        automation.progress.state,
        EvaluationAutomationState.needsVerification,
      );
      expect(find.text('结果待人工核对，不会自动重试'), findsOneWidget);
      expect(find.textContaining('勿重复保存'), findsOneWidget);
      expect(find.text('填写并保存当前'), findsNothing);
    });

    test('提交后脚本返回dispatched:true且带error进入needsVerification', () async {
      final automation = EvaluationAutomationController(
        webViewController: controller,
      );
      addTearDown(automation.dispose);
      final init = controller.probePage();
      web.probes.single.complete(_makeProbe(
        url: EvaluationUrls.evaluationIndex,
        pageTextSample: '课程列表',
      ));
      await init;

      final confirmed = {
        'r1|高数': const EvaluationSavedCourse(
          rowId: 'r1',
          fingerprint: 'r1|高数',
          label: 'r1|高数',
          summary: '单选 3/3',
          formDigest: 'd1',
        ),
      };
      final form = _makeProbe(
        radioCount: 6,
        radioOptions: List.generate(6, (i) => _radioOption(name: 'g${i ~/ 2}')),
      );
      final op = automation.submitConfirmedCourses(confirmed);
      for (final r in [
        '{"page":1,"totalPages":1,"hasNextButton":true,"nextEnabled":false,"items":[{"safeId":"row_0","rowId":"r1","fingerprint":"r1|高数","selected":false,"status":"已保存","page":1}]}',
        '{"page":1,"totalPages":1,"hasNextButton":true,"nextEnabled":false,"items":[{"safeId":"row_0","rowId":"r1","fingerprint":"r1|高数","selected":false,"status":"已保存","page":1}]}',
        '{"success":true}',
        '{"rowId":"r1","fingerprint":"r1|高数","matchCount":1,"rowStatus":"已保存"}',
        form,
        '{"rowId":"r1","fingerprint":"r1|高数","matchCount":1,"radioTotalGroups":3,"radioCheckedGroups":3,"summaryText":"单选 3/3","formDigest":"d1"}',
      ]) {
        web.probes.last.complete(r);
        await Future<void>.delayed(Duration.zero);
      }
      web.probes.last.complete('{"dispatched":true,"error":"timer failed"}');
      await op;
      expect(
        automation.progress.state,
        EvaluationAutomationState.needsVerification,
      );
      expect(automation.uncertainFingerprints, contains('r1|高数'));
    });

    test('保存前摘要缺项或课程不匹配时阻止保存，且提交要求状态仍为已保存', () async {
      final automation = EvaluationAutomationController(
        webViewController: controller,
      );
      addTearDown(automation.dispose);
      final form = _makeProbe(
        radioCount: 6,
        radioOptions: List.generate(6, (i) => _radioOption(name: 'g${i ~/ 2}')),
      );
      final init = controller.probePage();
      web.probes.single.complete(form);
      await init;

      final op = automation.fillAndSaveCurrent();
      for (final r in [
        form,
        '{"rowId":"r1","fingerprint":"r1|高数","matchCount":1,"rowStatus":"未评"}',
        {'radioTotalGroups': 3, 'radioCompletedGroups': 3},
        '{"rowId":"r1","fingerprint":"r1|高数","matchCount":1,"radioTotalGroups":3,"radioCheckedGroups":2,"summaryText":"单选 2/3","formDigest":"d1"}',
      ]) {
        web.probes.last.complete(r);
        await Future<void>.delayed(Duration.zero);
      }
      await op;
      expect(automation.progress.state, EvaluationAutomationState.failed);
      expect(automation.progress.error, contains('未填全'));
      expect(automation.uncertainFingerprints, isEmpty);
    });

    testWidgets('先有待核对课程后完成另一课程再离页，底栏仍明确提示待核对课程', (tester) async {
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
      final init = controller.probePage();
      web.probes.single.complete(form);
      await init;
      await tester.pump();

      // 课程 A 进入 needsVerification
      final opA = automation.fillAndSaveCurrent();
      for (final r in [
        form,
        '{"rowId":"r1","fingerprint":"r1|高数A","matchCount":1,"rowStatus":"未评"}',
        {'radioTotalGroups': 3, 'radioCompletedGroups': 3},
        '{"rowId":"r1","fingerprint":"r1|高数A","matchCount":1,"radioTotalGroups":3,"radioCheckedGroups":3,"summaryText":"单选 3/3","formDigest":"dA"}',
      ]) {
        web.probes.last.complete(r);
        await tester.pump();
      }
      web.probes.last.complete('{"ok":true}');
      await opA;
      await tester.pump();

      // 课程 B 保存完成
      final opB = automation.fillAndSaveCurrent();
      for (final r in [
        form,
        '{"rowId":"r2","fingerprint":"r2|英语B","matchCount":1,"rowStatus":"未评"}',
        {'radioTotalGroups': 3, 'radioCompletedGroups': 3},
        '{"rowId":"r2","fingerprint":"r2|英语B","matchCount":1,"radioTotalGroups":3,"radioCheckedGroups":3,"summaryText":"单选 3/3","formDigest":"dB"}',
        '{"success":true}',
        '{"rowId":"r2","fingerprint":"r2|英语B","matchCount":1,"rowStatus":"已保存"}',
      ]) {
        web.probes.last.complete(r);
        await tester.pump();
      }
      await opB;
      await tester.pump();

      // 离开可评价页
      controller.onLoadStart();
      final login = controller.probePage();
      web.probes.last.complete(_makeProbe(hasLoginForm: true));
      await login;
      await tester.pump();

      expect(find.textContaining('仍有 1 门课程结果待人工核对'), findsOneWidget);
      expect(find.textContaining('r1|高数A'), findsOneWidget);
      expect(find.text('已填写并保存当前项'), findsNothing);
    });

    test('总页数未知且下一页暂禁用时返回incomplete，连续needsVerification保留全部课程，强制重置清掉旧状态', () async {
      final automation = EvaluationAutomationController(
        webViewController: controller,
      );
      addTearDown(automation.dispose);
      final init = controller.probePage();
      web.probes.single.complete(_makeProbe(
        url: EvaluationUrls.evaluationIndex,
        pageTextSample: '课程列表',
      ));
      await init;

      final op1 = automation.startSaveBatch();
      for (final r in [
        '{"page":1,"totalPages":null,"hasNextButton":true,"nextEnabled":false,"items":[{"safeId":"row_0","rowId":"r0","fingerprint":"r0|已存","selected":false,"status":"已保存","page":1}]}',
        '{"page":1,"totalPages":null,"hasNextButton":true,"nextEnabled":false,"items":[{"safeId":"row_0","rowId":"r0","fingerprint":"r0|已存","selected":false,"status":"已保存","page":1}]}',
      ]) {
        web.probes.last.complete(r);
        await Future<void>.delayed(Duration.zero);
      }
      await op1;
      expect(automation.progress.state, EvaluationAutomationState.incomplete);

      // 连续两门提交进入 needsVerification，必须保留两门
      final confirmed = {
        'r1|高数': const EvaluationSavedCourse(
          rowId: 'r1',
          fingerprint: 'r1|高数',
          label: 'r1|高数',
          summary: '单选 3/3',
          formDigest: 'd1',
        ),
        'r2|英语': const EvaluationSavedCourse(
          rowId: 'r2',
          fingerprint: 'r2|英语',
          label: 'r2|英语',
          summary: '单选 3/3',
          formDigest: 'd2',
        ),
      };
      final form = _makeProbe(
        radioCount: 6,
        radioOptions: List.generate(6, (i) => _radioOption(name: 'g${i ~/ 2}')),
      );
      for (final entry in confirmed.entries) {
        final op = automation.submitConfirmedCourses({entry.key: entry.value});
        for (final r in [
          '{"page":1,"totalPages":1,"hasNextButton":true,"nextEnabled":false,"items":[{"safeId":"row_0","rowId":"${entry.value.rowId}","fingerprint":"${entry.key}","selected":false,"status":"已保存","page":1}]}',
          '{"page":1,"totalPages":1,"hasNextButton":true,"nextEnabled":false,"items":[{"safeId":"row_0","rowId":"${entry.value.rowId}","fingerprint":"${entry.key}","selected":false,"status":"已保存","page":1}]}',
          '{"success":true}',
          '{"rowId":"${entry.value.rowId}","fingerprint":"${entry.key}","matchCount":1,"rowStatus":"已保存"}',
          form,
          '{"rowId":"${entry.value.rowId}","fingerprint":"${entry.key}","matchCount":1,"radioTotalGroups":3,"radioCheckedGroups":3,"summaryText":"单选 3/3","formDigest":"${entry.value.formDigest}"}',
        ]) {
          web.probes.last.complete(r);
          await Future<void>.delayed(Duration.zero);
        }
        web.probes.last.complete(null);
        await op;
      }
      expect(automation.uncertainFingerprints, containsAll(['r1|高数', 'r2|英语']));
      expect(automation.progress.detailLines.join('\n'), contains('r1|高数'));
      expect(automation.progress.detailLines.join('\n'), contains('r2|英语'));

      automation.resetSavedState(force: true);
      expect(automation.uncertainFingerprints, isEmpty);
      expect(automation.progress.state, EvaluationAutomationState.idle);
      expect(automation.progress.error, isNull);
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
