import 'package:flutter_test/flutter_test.dart';
import 'package:shenliyuan/features/campus_data/evaluation/evaluation_scripts/evaluation_save_script.dart';
import 'package:shenliyuan/features/campus_data/evaluation/evaluation_scripts/evaluation_navigation_script.dart';
import 'package:shenliyuan/features/campus_data/evaluation/evaluation_scripts/evaluation_list_script.dart';
import 'package:shenliyuan/features/campus_data/evaluation/evaluation_script_builder.dart';

void main() {
  group('Evaluation Automation Security & Logic Tests', () {
    test('All automation scripts must strictly forbid submit actions', () {
      final scripts = [
        buildSaveCurrentScript(),
        buildSaveSnapshotScript(),
        buildGetEvaluationListScript(),
        buildSelectNextPendingScript('row_id'),
        buildGoToNextPageScript(),
        buildFillScript(),
        buildProbeScript(),
      ];

      for (var i = 0; i < scripts.length; i++) {
        final script = scripts[i];

        // 1. Must not explicitly call .submit() on any form
        expect(script.contains(RegExp(r'\.submit\(\)')), isFalse,
            reason: 'Script #$i contains .submit()');

        // 2. Must not explicitly call .requestSubmit()
        expect(script.contains(RegExp(r'\.requestSubmit\(\)')), isFalse,
            reason: 'Script #$i contains .requestSubmit()');

        // 3. Must not query and click submit buttons directly by type="submit" without checking value
        // The save script queries them, BUT it filters them. We should verify it doesn't just do `querySelector('input[type="submit"]').click()`
        expect(
          script.contains(
            RegExp(
                r'querySelector\([^)]*type=["\x27]submit["\x27][^)]*\)\.click\(\)'),
          ),
          isFalse,
          reason: 'Script #$i directly clicks submit query selector',
        );
      }
    });

    test('Save script contains isSubmitAction checks', () {
      final saveScript = buildSaveCurrentScript();
      expect(saveScript, contains('isSubmitAction'));
      expect(saveScript, contains("if (text.indexOf('提交') >= 0) return true;"));
      expect(saveScript, contains("if (text === '保存') {"));
    });

    test('Fill script defaults every score group to max even if preselected', () {
      final fillScript = buildFillScript();
      expect(fillScript, contains("new Event('input'"));
      expect(fillScript, contains("new Event('change'"));
      expect(fillScript, contains("optCount += doc.querySelectorAll('textarea').length;"));
      expect(fillScript, contains('if (best.checked) {'));
      expect(fillScript.indexOf('var best = null;'),
          lessThan(fillScript.indexOf('var alreadyDone = false;')));

      final blurCount =
          RegExp(r"new Event\('blur'").allMatches(fillScript).length;
      expect(blurCount, 0,
          reason: 'Should not fire blur on every input individually');
    });

    test('Scripts enforce origin guard and remove unsafe heuristics', () {
      final guardedScripts = [
        buildSaveCurrentScript(),
        buildSubmitCurrentScript(),
        buildSaveSnapshotScript(),
        buildGetEvaluationListScript(),
        buildSelectNextPendingScript('row_1'),
        buildGoToNextPageScript(),
      ];

      for (final script in guardedScripts) {
        expect(script, contains('window.location.origin !=='));
        expect(script, contains('window.location.pathname.startsWith('));
      }

      // Row ID must be JSON-escaped against quotes, backslashes, and newlines.
      final selectScript = buildSelectNextPendingScript('a"b\\c\nd');
      expect(selectScript, contains(r'var rowId = "a\"b\\c\nd";'));
      expect(selectScript, isNot(contains('return JSON.stringify({ error: \'row not found\' });\n  } catch')));
      expect(selectScript, contains("!row.classList.contains('ui-state-highlight')"));

      // Snapshot script must be strictly read-only with no hardcoded column fallback.
      final snapshotScript = buildSaveSnapshotScript();
      expect(snapshotScript, isNot(contains('.click(')));
      expect(snapshotScript, isNot(contains('statusColIndex = 6')));

      // List script must fail loudly instead of falling back to column 6.
      final listScript = buildGetEvaluationListScript();
      expect(listScript, isNot(contains('statusColIndex = 6')));
      expect(listScript, contains('未找到评价状态列'));

      // Submit script must reject ambiguous buttons and scope modal confirmation.
      final submitScript = buildSubmitCurrentScript();
      expect(submitScript, contains('candidates.length > 1'));
      expect(submitScript, contains('.bootbox .bootbox-accept, .layui-layer .layui-layer-btn0'));
      expect(submitScript, isNot(contains('button.confirm')));
    });
  });
}
