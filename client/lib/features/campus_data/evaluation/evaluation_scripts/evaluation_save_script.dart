library;

import 'dart:convert';
import '../evaluation_constants.dart';
import '../evaluation_script_builder.dart';

const String _isElementVisibleJs = r'''
    function isElementVisible(el) {
      if (!el) return false;
      var style = window.getComputedStyle(el);
      if (style && (style.display === 'none' || style.visibility === 'hidden')) return false;
      return el.offsetWidth > 0 && el.offsetHeight > 0;
    }
''';

/// Helper JS string to identify if a button is a submit action.
const String _isSubmitActionJs = r'''
    function isSubmitAction(element) {
      if (!element) return false;
      var text = (element.innerText || element.value || element.getAttribute('title') || '').replace(/\s+/g, '').toLowerCase();
      if (text.indexOf('提交') >= 0) return true;
      if (text.indexOf('submit') >= 0) return true;
      return false;
    }
''';

const String _rowFingerprintHelperJs = r'''
    function readHeaderIndices() {
      var headerCells = document.querySelectorAll('.ui-jqgrid-htable th');
      var statusColIndex = -1, courseColIndex = -1, teacherColIndex = -1;
      for (var i = 0; i < headerCells.length; i++) {
        var ht = (headerCells[i].textContent || '').replace(/\s+/g, '');
        if (statusColIndex === -1 && ht.indexOf('状态') >= 0) statusColIndex = i;
        if (courseColIndex === -1 && ht.indexOf('课程') >= 0) courseColIndex = i;
        if (teacherColIndex === -1 && ht.indexOf('教师') >= 0) teacherColIndex = i;
      }
      return { status: statusColIndex, course: courseColIndex, teacher: teacherColIndex };
    }
    function buildRowRecord(row, cols) {
      var rowId = row.getAttribute('id') || '';
      var cells = row.querySelectorAll('td');
      var fp = rowId;
      if (cols.course >= 0 && cols.course < cells.length) {
        fp += '|' + (cells[cols.course].textContent || '').trim();
      }
      if (cols.teacher >= 0 && cols.teacher < cells.length) {
        fp += '|' + (cells[cols.teacher].textContent || '').trim();
      }
      var status = null;
      if (cols.status >= 0 && cols.status < cells.length) {
        status = (cells[cols.status].textContent || '').trim();
      }
      return { rowId: rowId, fingerprint: fp.trim().substring(0, 100), rowStatus: status };
    }
''';

/// Cancels any pending JS confirmation timer injected by submit scripts.
String buildCancelActiveOpScript() {
  return '''
(function () {
  'use strict';
  try {
    window.__syluEvalActiveOpId = null;
    if (window.__syluEvalConfirmTimer) {
      clearTimeout(window.__syluEvalConfirmTimer);
      window.__syluEvalConfirmTimer = null;
    }
    return JSON.stringify({ cancelled: true });
  } catch (e) {
    return JSON.stringify({ cancelled: false });
  }
})();
''';
}

/// JavaScript to find and click the exact "保存" button.
String buildSaveCurrentScript() {
  return '''
(function () {
  'use strict';
  try {
    $evaluationOriginGuardJs
    $_isElementVisibleJs
    $_isSubmitActionJs

    function findSaveButton() {
      var btns = document.querySelectorAll('button, input[type="submit"], input[type="button"], a.btn, a[role="button"]');
      var candidates = [];
      for (var i = 0; i < btns.length; i++) {
        var b = btns[i];
        if (b.disabled || !isElementVisible(b)) continue;
        if (isSubmitAction(b)) continue;

        var text = (b.innerText || b.value || b.getAttribute('title') || '').replace(/\\s+/g, '');
        if (text === '保存') {
          candidates.push(b);
        }
      }
      return candidates;
    }

    var candidates = findSaveButton();
    if (candidates.length === 0) {
      return JSON.stringify({ error: '未找到明确的保存按钮' });
    }
    if (candidates.length > 1) {
      return JSON.stringify({ error: '找到多个保存按钮，为安全起见放弃点击' });
    }

    var saveBtn = candidates[0];
    try {
      saveBtn.scrollIntoView({ block: 'center' });
    } catch (e) {}

    saveBtn.click();

    return JSON.stringify({ success: true, message: '已点击保存按钮' });
  } catch (e) {
    return JSON.stringify({ error: 'Save script exception: ' + (e.message || String(e)) });
  }
})();
''';
}

/// JavaScript to find and click an unambiguous "提交" button bound to [opId]
/// and [expectedFingerprint]. Any pending confirm timer aborts immediately if
/// cancelled via [buildCancelActiveOpScript] or if the active course changes.
String buildSubmitCurrentScript({
  String opId = '',
  String expectedFingerprint = '',
}) {
  final encodedOpId = jsonEncode(opId);
  final encodedExpectedFp = jsonEncode(expectedFingerprint);
  return '''
(function () {
  'use strict';
  try {
    $evaluationOriginGuardJs
    $_isElementVisibleJs
    $_isSubmitActionJs
    $_rowFingerprintHelperJs

    var opId = $encodedOpId;
    var expectedFingerprint = $encodedExpectedFp;

    function matchesExpectedCourse() {
      if (!expectedFingerprint) return true;
      var activeRow = document.querySelector('tr.ui-state-highlight');
      if (!activeRow) return false;
      var rec = buildRowRecord(activeRow, readHeaderIndices());
      return rec.fingerprint === expectedFingerprint;
    }

    if (!matchesExpectedCourse()) {
      return JSON.stringify({ error: '当前选中课程与已确认课程不一致，已取消提交' });
    }

    function findSubmitButtons() {
      var btns = document.querySelectorAll('button, input[type="submit"], input[type="button"], a.btn, a[role="button"]');
      var exact = [];
      var partial = [];
      for (var i = 0; i < btns.length; i++) {
        var b = btns[i];
        if (b.disabled || !isElementVisible(b)) continue;
        if (!isSubmitAction(b)) continue;

        var text = (b.innerText || b.value || b.getAttribute('title') || '').replace(/\\s+/g, '').toLowerCase();
        if (text === '提交' || text === 'submit') {
          exact.push(b);
        } else {
          partial.push(b);
        }
      }
      return exact.length > 0 ? exact : partial;
    }

    var candidates = findSubmitButtons();
    if (candidates.length === 0) {
      return JSON.stringify({ error: '未找到明确的提交按钮' });
    }
    if (candidates.length > 1) {
      return JSON.stringify({ error: '找到多个提交按钮，为安全起见放弃点击' });
    }

    if (window.__syluEvalConfirmTimer) {
      clearTimeout(window.__syluEvalConfirmTimer);
      window.__syluEvalConfirmTimer = null;
    }
    window.__syluEvalActiveOpId = opId;

    var submitBtn = candidates[0];
    try {
      submitBtn.scrollIntoView({ block: 'center' });
    } catch (e) {}

    submitBtn.click();

    function tryConfirm(attemptsLeft) {
      if (window.__syluEvalActiveOpId !== opId) return;
      if (window.location.origin !== '${EvaluationUrls.jxwBase}' ||
          !window.location.pathname.startsWith('${EvaluationUrls.evaluationPathPrefix}')) {
        window.__syluEvalActiveOpId = null;
        return;
      }
      if (!matchesExpectedCourse()) {
        window.__syluEvalActiveOpId = null;
        return;
      }
      var confirmBtns = document.querySelectorAll('.bootbox .bootbox-accept, .layui-layer .layui-layer-btn0');
      var visibleConfirms = [];
      for (var j = 0; j < confirmBtns.length; j++) {
        var cb = confirmBtns[j];
        if (cb.disabled || !isElementVisible(cb)) continue;
        var text = (cb.textContent || '').replace(/\\s+/g, '');
        if (text.indexOf('确定') >= 0 || text.indexOf('确认') >= 0 || text.indexOf('提交') >= 0) {
          visibleConfirms.push(cb);
        }
      }
      if (visibleConfirms.length === 1) {
        window.__syluEvalConfirmTimer = null;
        try { visibleConfirms[0].click(); } catch (e) {}
        return;
      }
      if (attemptsLeft > 0) {
        window.__syluEvalConfirmTimer = setTimeout(function () {
          tryConfirm(attemptsLeft - 1);
        }, 80);
      } else {
        window.__syluEvalConfirmTimer = null;
      }
    }
    window.__syluEvalConfirmTimer = setTimeout(function () {
      tryConfirm(15);
    }, 80);

    return JSON.stringify({ success: true, opId: opId, message: '已点击提交按钮' });
  } catch (e) {
    return JSON.stringify({ error: 'Submit script exception: ' + (e.message || String(e)) });
  }
})();
''';
}

/// Strictly read-only snapshot bound to a specific target row (never uses
/// global toast text or total saved counts as proof of success).
String buildSaveSnapshotScript({
  String? targetRowId,
  String? targetFingerprint,
}) {
  final encodedRowId = jsonEncode(targetRowId ?? '');
  final encodedFp = jsonEncode(targetFingerprint ?? '');
  return '''
(function () {
  'use strict';
  try {
    $evaluationOriginGuardJs
    $_rowFingerprintHelperJs

    var targetRowId = $encodedRowId;
    var targetFingerprint = $encodedFp;
    var cols = readHeaderIndices();
    var matches = [];

    if (targetRowId || targetFingerprint) {
      var rows = document.querySelectorAll('table.ui-jqgrid-btable tr.jqgrow');
      for (var i = 0; i < rows.length; i++) {
        var rec = buildRowRecord(rows[i], cols);
        var idOk = !targetRowId || rec.rowId === targetRowId;
        var fpOk = !targetFingerprint || rec.fingerprint === targetFingerprint;
        if (idOk && fpOk) {
          matches.push(rec);
        }
      }
    } else {
      var activeRow = document.querySelector('tr.ui-state-highlight');
      if (activeRow) {
        matches.push(buildRowRecord(activeRow, cols));
      }
    }

    if (matches.length !== 1) {
      return JSON.stringify({
        rowId: '',
        fingerprint: '',
        matchCount: matches.length,
        rowStatus: null
      });
    }

    return JSON.stringify({
      rowId: matches[0].rowId,
      fingerprint: matches[0].fingerprint,
      matchCount: 1,
      rowStatus: matches[0].rowStatus
    });
  } catch (e) {
    return JSON.stringify({ error: String(e), matchCount: 0 });
  }
})();
''';
}
