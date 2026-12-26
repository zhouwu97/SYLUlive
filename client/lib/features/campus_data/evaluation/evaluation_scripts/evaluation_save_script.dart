library;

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

/// JavaScript to find and click an unambiguous "提交" button.
String buildSubmitCurrentScript() {
  return '''
(function () {
  'use strict';
  try {
    $evaluationOriginGuardJs
    $_isElementVisibleJs
    $_isSubmitActionJs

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

    var submitBtn = candidates[0];
    try {
      submitBtn.scrollIntoView({ block: 'center' });
    } catch (e) {}

    submitBtn.click();

    // Only confirm a visible modal belonging to bootbox or layui-layer.
    // Poll briefly at 80ms so fast popups finish right away while slower ones still work.
    (function tryConfirm(attemptsLeft) {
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
        try { visibleConfirms[0].click(); } catch (e) {}
        return;
      }
      if (attemptsLeft > 0) {
        setTimeout(function () { tryConfirm(attemptsLeft - 1); }, 80);
      }
    })(15);

    return JSON.stringify({ success: true, message: '已点击提交按钮' });
  } catch (e) {
    return JSON.stringify({ error: 'Submit script exception: ' + (e.message || String(e)) });
  }
})();
''';
}

/// Read-only snapshot of the current evaluation state before/after save.
String buildSaveSnapshotScript() {
  return '''
(function () {
  'use strict';
  try {
    $evaluationOriginGuardJs
    $_isElementVisibleJs

    var fingerprint = '';
    var rowStatus = null;
    var savedCount = 0;
    var successMarkerCount = 0;

    var activeRow = document.querySelector('tr.ui-state-highlight');
    if (activeRow) {
      var rowId = activeRow.getAttribute('id') || '';
      var cells = activeRow.querySelectorAll('td');
      var headerCells = document.querySelectorAll('.ui-jqgrid-htable th');
      var statusColIndex = -1, courseColIndex = -1, teacherColIndex = -1;

      for (var i = 0; i < headerCells.length; i++) {
        var ht = (headerCells[i].textContent || '').replace(/\\s+/g, '');
        if (statusColIndex === -1 && ht.indexOf('状态') >= 0) statusColIndex = i;
        if (courseColIndex === -1 && ht.indexOf('课程') >= 0) courseColIndex = i;
        if (teacherColIndex === -1 && ht.indexOf('教师') >= 0) teacherColIndex = i;
      }

      fingerprint = rowId;
      if (courseColIndex >= 0 && courseColIndex < cells.length) {
        fingerprint += '|' + (cells[courseColIndex].textContent || '').trim();
      }
      if (teacherColIndex >= 0 && teacherColIndex < cells.length) {
        fingerprint += '|' + (cells[teacherColIndex].textContent || '').trim();
      }

      if (statusColIndex >= 0 && statusColIndex < cells.length) {
        rowStatus = (cells[statusColIndex].textContent || '').trim();
      }
    }

    var savedTextEl = document.querySelector('.saved-count, #savedCount');
    if (savedTextEl) {
      var match = (savedTextEl.textContent || '').match(/(\\d+)/);
      if (match) savedCount = parseInt(match[1], 10);
    }

    // Read only dedicated feedback containers to avoid matching static instructions.
    var successEls = document.querySelectorAll('.alert-success, .bootbox-body, .layui-layer-content, .toast-success, .success, #successMsg');
    for (var i = 0; i < successEls.length; i++) {
      var el = successEls[i];
      if (!isElementVisible(el)) continue;
      var t = (el.textContent || '').replace(/\\s+/g, '');
      if (t.indexOf('保存成功') >= 0 || t.indexOf('提交成功') >= 0 || t.indexOf('评价成功') >= 0 || t.indexOf('操作成功') >= 0) {
        successMarkerCount++;
      }
    }

    return JSON.stringify({
      fingerprint: fingerprint.trim().substring(0, 100),
      savedCount: savedCount,
      rowStatus: rowStatus,
      successMarkerCount: successMarkerCount
    });
  } catch (e) {
    return JSON.stringify({ error: String(e) });
  }
})();
''';
}
