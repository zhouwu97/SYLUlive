library;

import 'dart:convert';
import '../evaluation_constants.dart';
import '../evaluation_script_builder.dart';

/// Shared JS helpers for button scoping, strict status matching, and iframe origin checks.
const String _saveScriptHelpersJs = r'''
    function isSubmitAction(element) {
      if (!element) return false;
      var text = (element.innerText || element.value || element.getAttribute('title') || '').replace(/\s+/g, '').toLowerCase();
      if (text.indexOf('提交') >= 0) return true;
      if (text.indexOf('submit') >= 0) return true;
      return false;
    }
    function isExactSubmitText(element) {
      if (!element) return false;
      var text = (element.innerText || element.value || element.getAttribute('title') || '').replace(/\s+/g, '').toLowerCase();
      return text === '提交' || text === '提交评价' || text === 'submit';
    }
    function isOriginAllowed(loc) {
      return !!(loc && loc.origin === '__ORIGIN__' &&
          String(loc.pathname || '').indexOf('__PATH_PREFIX__') === 0);
    }
    function isDocLocationAllowed(doc) {
      try {
        var view = doc && doc.defaultView;
        if (!view || !view.location) return false;
        return isOriginAllowed(view.location);
      } catch (e) {
        return false;
      }
    }
    function classifyRowStatus(statusText) {
      var s = String(statusText || '').toLowerCase().replace(/\s+/g, ' ').trim();
      if (!s) return 'unknown';
      if (s.indexOf('未保存') >= 0 || s.indexOf('unsaved') >= 0 || s.indexOf('un-saved') >= 0 ||
          s.indexOf('non-saved') >= 0 || s.indexOf('not saved') >= 0) {
        return 'unknown';
      }
      var hasNegatedEval = s.indexOf('未评') >= 0 || s.indexOf('待评') >= 0 ||
          s.indexOf('unevaluated') >= 0 || s.indexOf('un-evaluated') >= 0 || s.indexOf('not evaluated') >= 0;
      var hasSavedWord = s.indexOf('已保存') >= 0 || /(?:^|[^a-z-])saved\b/.test(s);
      var hasEvaluatedWord = s.indexOf('已评') >= 0 || hasSavedWord;
      var negatedSubmit = s.indexOf('未提交') >= 0 || s.indexOf('待提交') >= 0 ||
          s.indexOf('unsubmitted') >= 0 || s.indexOf('un-submitted') >= 0 ||
          s.indexOf('non-submitted') >= 0 || s.indexOf('not submitted') >= 0;
      var hasSubmittedWord = s.indexOf('已提交') >= 0 || (!negatedSubmit && /(?:^|[^a-z-])submitted\b/.test(s));
      var hasPendingWord = /(?:^|[^a-z-])pending\b/.test(s);
      var negatedPending = s.indexOf('not pending') >= 0 || s.indexOf('non-pending') >= 0 || s.indexOf('unpending') >= 0;
      var isPendingCue = hasNegatedEval || (hasPendingWord && !negatedPending);

      if (isPendingCue && (hasEvaluatedWord || hasSubmittedWord)) return 'unknown';
      if (negatedSubmit) return hasEvaluatedWord ? 'saved' : 'unknown';
      if (hasSubmittedWord) return 'submitted';
      if (hasEvaluatedWord) return 'saved';
      if (isPendingCue) return 'pending';
      return 'unknown';
    }
    function isRowStatusPending(statusText) {
      return classifyRowStatus(statusText) === 'pending';
    }
    function isRowStatusSaved(statusText) {
      return classifyRowStatus(statusText) === 'saved';
    }
    function hasVisibleFormControls(doc) {
      if (!doc || !doc.querySelectorAll) return false;
      var els = doc.querySelectorAll('input, textarea, select, [contenteditable]');
      for (var i = 0; i < els.length; i++) {
        var el = els[i];
        var tag = String(el.tagName || '').toLowerCase();
        if (el.classList && el.classList.contains('ui-pg-input')) continue;
        if (tag === 'input') {
          var t = String((el.getAttribute && el.getAttribute('type')) || el.type || '').toLowerCase();
          if (t === 'search' || t === 'password' || t === 'hidden' || t === 'submit' || t === 'button' || t === 'reset' || t === 'image') continue;
        }
        if (tag !== 'input' && tag !== 'textarea' && tag !== 'select') {
          var ceAttr = String((el.getAttribute && el.getAttribute('contenteditable')) || '').toLowerCase().trim();
          if (ceAttr === 'false' || ceAttr === 'inherit') continue;
        }
        var nameId = ((el.name || '') + ' ' + (el.id || '')).toLowerCase();
        if (isSearchControlName(nameId) || isPagerSelect(el, nameId)) continue;
        if (!isEffectivelyDisabled(el) && isVisible(el)) return true;
      }
      return false;
    }
    function hasVisibleActionButtons(doc, matcher) {
      if (!doc || !doc.querySelectorAll) return false;
      var btns = doc.querySelectorAll('button, input[type="submit"], input[type="button"], a.btn, a[role="button"]');
      for (var i = 0; i < btns.length; i++) {
        if (isElementVisible(btns[i]) && matcher(btns[i])) return true;
      }
      return false;
    }
    function countFormsWithControls(doc) {
      if (!doc || !doc.querySelectorAll) return 0;
      var formRefs = [];
      var els = doc.querySelectorAll('input, textarea, select, [contenteditable]');
      for (var i = 0; i < els.length; i++) {
        var el = els[i];
        var tag = String(el.tagName || '').toLowerCase();
        if (el.classList && el.classList.contains('ui-pg-input')) continue;
        if (tag === 'input') {
          var t = String((el.getAttribute && el.getAttribute('type')) || el.type || '').toLowerCase();
          if (t === 'search' || t === 'password' || t === 'hidden' || t === 'submit' || t === 'button' || t === 'reset' || t === 'image') continue;
        }
        if (tag !== 'input' && tag !== 'textarea' && tag !== 'select') {
          var ceAttr = String((el.getAttribute && el.getAttribute('contenteditable')) || '').toLowerCase().trim();
          if (ceAttr === 'false' || ceAttr === 'inherit') continue;
        }
        var nameId = ((el.name || '') + ' ' + (el.id || '')).toLowerCase();
        if (isSearchControlName(nameId) || isPagerSelect(el, nameId)) continue;
        var form = el.form || (el.closest ? el.closest('form') : null);
        if (form && formRefs.indexOf(form) === -1) {
          formRefs.push(form);
        }
      }
      return formRefs.length;
    }
    function collectScopedButtons(rootWin, activeScope, matcher) {
      var inScope = [];
      if (activeScope && activeScope.doc && activeScope.doc.querySelectorAll) {
        if (countFormsWithControls(activeScope.doc) > 1) {
          // Multiple evaluation forms in the same document cannot be safely disambiguated by row highlight alone.
          return [];
        }
        var btns = activeScope.doc.querySelectorAll('button, input[type="submit"], input[type="button"], a.btn, a[role="button"]');
        for (var i = 0; i < btns.length; i++) {
          var b = btns[i];
          if (isEffectivelyDisabled(b) || !isElementVisible(b)) continue;
          if (matcher(b)) inScope.push({ btn: b, doc: activeScope.doc });
        }
        if (inScope.length > 0) return inScope;
        // Never cross into another iframe if the active course doc already hosts its own form or visible matching buttons.
        if (hasVisibleFormControls(activeScope.doc) || hasVisibleActionButtons(activeScope.doc, matcher)) {
          return [];
        }
      }

      var formDocs = [];
      traverseFramesWithScope(rootWin, 'top', function(doc) {
        if (activeScope && doc === activeScope.doc) return;
        if (hasVisibleFormControls(doc)) {
          formDocs.push(doc);
        }
      }, true);
      if (activeScope && formDocs.length !== 1) {
        return [];
      }
      var targetDocs = activeScope ? formDocs : [];
      if (!activeScope) {
        traverseFramesWithScope(rootWin, 'top', function(doc) { targetDocs.push(doc); }, true);
      }
      var out = [];
      for (var d = 0; d < targetDocs.length; d++) {
        var tdoc = targetDocs[d];
        if (countFormsWithControls(tdoc) > 1) return [];
        var tbtns = tdoc.querySelectorAll ? tdoc.querySelectorAll('button, input[type="submit"], input[type="button"], a.btn, a[role="button"]') : [];
        for (var j = 0; j < tbtns.length; j++) {
          var tb = tbtns[j];
          if (isEffectivelyDisabled(tb) || !isElementVisible(tb)) continue;
          if (matcher(tb)) out.push({ btn: tb, doc: tdoc });
        }
      }
      return out;
    }
''';

String get _saveScriptHelpersResolved => _saveScriptHelpersJs
    .replaceAll('__ORIGIN__', EvaluationUrls.jxwBase)
    .replaceAll('__PATH_PREFIX__', EvaluationUrls.evaluationPathPrefix);

/// Cancels a specific pending JS confirmation timer (or only ops <= [cancelBeforeSeq];
/// clears unconditionally only when both [cancelBeforeSeq] == 0 and [targetOpId] is empty).
String buildCancelActiveOpScript({
  int cancelBeforeSeq = 0,
  String targetOpId = '',
}) {
  final encodedTargetOpId = jsonEncode(targetOpId);
  return '''
(function () {
  'use strict';
  try {
    var seq = $cancelBeforeSeq;
    var targetOpId = $encodedTargetOpId;
    if (seq > 0) {
      window.__syluEvalCancelBeforeSeq = Math.max(window.__syluEvalCancelBeforeSeq || 0, seq);
    } else if (!targetOpId) {
      window.__syluEvalCancelBeforeSeq = Math.max(window.__syluEvalCancelBeforeSeq || 0, (window.__syluEvalLastSeenSeq || 0));
    }
    var activeSeq = window.__syluEvalActiveOpSeq || 0;
    var shouldClearTimer =
        (seq === 0 && !targetOpId) ||
        (!!targetOpId && window.__syluEvalActiveOpId === targetOpId) ||
        (seq > 0 && activeSeq <= seq);
    if (shouldClearTimer) {
      window.__syluEvalActiveOpId = null;
      window.__syluEvalActiveOpSeq = 0;
      if (window.__syluEvalConfirmTimer) {
        clearTimeout(window.__syluEvalConfirmTimer);
        window.__syluEvalConfirmTimer = null;
      }
    }
    return JSON.stringify({ cancelled: shouldClearTimer });
  } catch (e) {
    return JSON.stringify({ cancelled: false });
  }
})();
''';
}

/// JavaScript to find and click the exact "保存" button scoped to the target course.
String buildSaveCurrentScript({
  String expectedFingerprint = '',
  String expectedFormDigest = '',
  bool requirePending = false,
  int opSeq = 0,
}) {
  final encodedExpectedFp = jsonEncode(expectedFingerprint);
  final encodedExpectedDigest = jsonEncode(expectedFormDigest);
  final requirePendingJs = requirePending ? 'true' : 'false';
  return '''
(function () {
  'use strict';
  try {
    $evaluationOriginGuardJs
    $sharedEvaluationDomHelpers
    $_saveScriptHelpersResolved

    var opSeq = $opSeq;
    if (opSeq > 0) {
      window.__syluEvalLastSeenSeq = Math.max(window.__syluEvalLastSeenSeq || 0, opSeq);
    }
    if (isOpCancelled(opSeq)) {
      return JSON.stringify({ error: '操作已取消', cancelled: true });
    }

    var expectedFingerprint = $encodedExpectedFp;
    var expectedFormDigest = $encodedExpectedDigest;
    var activeScope = null;
    if (expectedFingerprint) {
      activeScope = findActiveRowScope(window, expectedFingerprint);
      if (!activeScope) {
        return JSON.stringify({ error: '当前选中课程与待保存课程不一致，已取消保存' });
      }
      if ($requirePendingJs && !isRowStatusPending(activeScope.rec.rowStatus)) {
        return JSON.stringify({ error: '当前课程状态已变化（非未评），已取消保存' });
      }
    }
    if (expectedFormDigest) {
      var liveDigest = buildFormStateDigest(collectScopedFormState(window));
      if (liveDigest !== expectedFormDigest) {
        return JSON.stringify({ error: '保存前表单内容已变化，已取消保存' });
      }
    }

    var candidates = collectScopedButtons(window, activeScope, function(b) {
      if (isSubmitAction(b)) return false;
      var text = (b.innerText || b.value || b.getAttribute('title') || '').replace(/\\s+/g, '');
      return text === '保存';
    });

    if (candidates.length === 0) {
      return JSON.stringify({ error: '未找到明确的保存按钮' });
    }
    if (candidates.length > 1) {
      return JSON.stringify({ error: '找到多个保存按钮，为安全起见放弃点击' });
    }

    var saveBtn = candidates[0].btn;
    var saveDoc = candidates[0].doc;
    if (saveDoc !== document && !isDocLocationAllowed(saveDoc)) {
      return JSON.stringify({ error: '保存按钮所在子页面不在评价系统路径内，已拒绝操作' });
    }
    try {
      saveBtn.scrollIntoView({ block: 'center' });
    } catch (e) {}

    try {
      saveBtn.click();
      return JSON.stringify({ success: true, dispatched: true, message: '已点击保存按钮' });
    } catch (postErr) {
      return JSON.stringify({ dispatched: true, error: 'Save click exception: ' + (postErr.message || String(postErr)) });
    }
  } catch (e) {
    return JSON.stringify({ error: 'Save script exception: ' + (e.message || String(e)) });
  }
})();
''';
}

/// JavaScript to find and click an unambiguous "提交" button bound to [opId],
/// [expectedFingerprint], and [expectedFormDigest] within the target course scope.
String buildSubmitCurrentScript({
  String opId = '',
  String expectedFingerprint = '',
  String expectedFormDigest = '',
  bool requireSaved = true,
  int opSeq = 0,
}) {
  final encodedOpId = jsonEncode(opId);
  final encodedExpectedFp = jsonEncode(expectedFingerprint);
  final encodedExpectedDigest = jsonEncode(expectedFormDigest);
  final requireSavedJs = requireSaved ? 'true' : 'false';
  return '''
(function () {
  'use strict';
  try {
    $evaluationOriginGuardJs
    $sharedEvaluationDomHelpers
    $_saveScriptHelpersResolved

    var opSeq = $opSeq;
    if (opSeq > 0) {
      window.__syluEvalLastSeenSeq = Math.max(window.__syluEvalLastSeenSeq || 0, opSeq);
    }
    if (isOpCancelled(opSeq)) {
      return JSON.stringify({ error: '操作已取消', cancelled: true });
    }

    var opId = $encodedOpId;
    var expectedFingerprint = $encodedExpectedFp;
    var expectedFormDigest = $encodedExpectedDigest;

    if (!expectedFingerprint) {
      return JSON.stringify({ error: '缺少目标课程标识，已拒绝提交' });
    }
    if (!expectedFormDigest) {
      return JSON.stringify({ error: '缺少已确认内容摘要，已拒绝提交' });
    }

    var activeScope = findActiveRowScope(window, expectedFingerprint);
    if (!activeScope) {
      return JSON.stringify({ error: '当前选中课程与已确认课程不一致，已取消提交' });
    }
    if ($requireSavedJs && !isRowStatusSaved(activeScope.rec.rowStatus)) {
      return JSON.stringify({ error: '当前课程状态不是“已保存”，已拒绝提交' });
    }

    function digestMatchesExpected() {
      var st = collectScopedFormState(window);
      var liveDigest = buildFormStateDigest(st);
      return liveDigest === expectedFormDigest;
    }

    if (!digestMatchesExpected()) {
      return JSON.stringify({ error: '当前表单内容与已确认内容不一致，已取消提交' });
    }

    var candidates = collectScopedButtons(window, activeScope, isExactSubmitText);
    if (candidates.length === 0) {
      return JSON.stringify({ error: '未找到明确的提交按钮' });
    }
    if (candidates.length > 1) {
      return JSON.stringify({ error: '找到多个提交按钮，为安全起见放弃点击' });
    }

    var submitBtn = candidates[0].btn;
    var submitDoc = candidates[0].doc;
    if (submitDoc !== document && !isDocLocationAllowed(submitDoc)) {
      return JSON.stringify({ error: '提交按钮所在子页面不在评价系统路径内，已拒绝操作' });
    }

    if (window.__syluEvalConfirmTimer) {
      clearTimeout(window.__syluEvalConfirmTimer);
      window.__syluEvalConfirmTimer = null;
    }
    window.__syluEvalActiveOpId = opId;
    window.__syluEvalActiveOpSeq = opSeq;

    function isModalRelevantToSubmit(cb, doc) {
      var modal = cb.closest ? cb.closest('.bootbox, .layui-layer') : null;
      var text = modal ? String(modal.textContent || '') : '';
      if (/未提交|尚未提交|放弃|退出|离开|清空|重置|删除|草稿|过期|重新登录|首页/.test(text)) {
        return false;
      }
      return /确认提交|确定提交|是否提交|提交评价|提交后|确定要提交|确认要提交/.test(text);
    }

    function findConfirmButtons() {
      var docs = [submitDoc];
      if (document !== submitDoc) docs.push(document);
      var out = [];
      for (var d = 0; d < docs.length; d++) {
        var doc = docs[d];
        if (!doc || !doc.querySelectorAll) continue;
        var confirmBtns = doc.querySelectorAll('.bootbox .bootbox-accept, .layui-layer .layui-layer-btn0');
        for (var j = 0; j < confirmBtns.length; j++) {
          var cb = confirmBtns[j];
          if (isEffectivelyDisabled(cb) || !isElementVisible(cb)) continue;
          if (!isModalRelevantToSubmit(cb, doc)) continue;
          var text = (cb.textContent || '').replace(/\\s+/g, '');
          if (text.indexOf('确定') >= 0 || text.indexOf('确认') >= 0 || text.indexOf('提交') >= 0) {
            out.push(cb);
          }
        }
      }
      return out;
    }

    var preExistingConfirms = findConfirmButtons();

    try {
      submitBtn.scrollIntoView({ block: 'center' });
    } catch (e) {}

    function clearActiveOp() {
      if (window.__syluEvalConfirmTimer) {
        clearTimeout(window.__syluEvalConfirmTimer);
        window.__syluEvalConfirmTimer = null;
      }
      if (window.__syluEvalActiveOpId === opId) {
        window.__syluEvalActiveOpId = null;
        window.__syluEvalActiveOpSeq = 0;
      }
    }

    try {
      submitBtn.click();

      function tryConfirm(attemptsLeft) {
        if (window.__syluEvalActiveOpId !== opId || isOpCancelled(opSeq)) return;
        if (!isOriginAllowed(window.location)) {
          clearActiveOp();
          return;
        }
        if (submitDoc !== document && !isDocLocationAllowed(submitDoc)) {
          clearActiveOp();
          return;
        }
        if (!findActiveRowScope(window, expectedFingerprint)) {
          clearActiveOp();
          return;
        }
        if (!digestMatchesExpected()) {
          clearActiveOp();
          return;
        }
        var allConfirms = findConfirmButtons();
        var newConfirms = [];
        for (var k = 0; k < allConfirms.length; k++) {
          if (preExistingConfirms.indexOf(allConfirms[k]) === -1) {
            newConfirms.push(allConfirms[k]);
          }
        }
        if (newConfirms.length === 1) {
          clearActiveOp();
          try { newConfirms[0].click(); } catch (e) {}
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

      return JSON.stringify({ success: true, dispatched: true, opId: opId, message: '已点击提交按钮' });
    } catch (postErr) {
      clearActiveOp();
      return JSON.stringify({ dispatched: true, opId: opId, error: 'Submit click exception: ' + (postErr.message || String(postErr)) });
    }
  } catch (e) {
    return JSON.stringify({ error: 'Submit script exception: ' + (e.message || String(e)) });
  }
})();
''';
}

/// Strictly read-only snapshot bound to a specific target row inside the active list table.
String buildSaveSnapshotScript({
  String? targetRowId,
  String? targetFingerprint,
  bool requireSelected = false,
}) {
  final encodedRowId = jsonEncode(targetRowId ?? '');
  final encodedFp = jsonEncode(targetFingerprint ?? '');
  final requireSelectedJs = requireSelected ? 'true' : 'false';
  return '''
(function () {
  'use strict';
  try {
    $evaluationOriginGuardJs
    $sharedEvaluationDomHelpers

    var targetRowId = $encodedRowId;
    var targetFingerprint = $encodedFp;
    var requireSelected = $requireSelectedJs;
    var matches = [];

    if (targetRowId || targetFingerprint) {
      traverseFramesWithScope(window, 'top', function(doc) {
        var tables = doc.querySelectorAll ? doc.querySelectorAll('table.ui-jqgrid-btable') : [];
        if (tables && tables.length > 0) {
          for (var t = 0; t < tables.length; t++) {
            var table = tables[t];
            if (!isElementVisible(table)) continue;
            var container = (table.closest && table.closest('.ui-jqgrid')) || doc;
            var cols = readHeaderIndices(container);
            var rows = table.querySelectorAll ? table.querySelectorAll('tr.jqgrow') : [];
            for (var i = 0; i < rows.length; i++) {
              var row = rows[i];
              if (requireSelected && (!row.classList || !row.classList.contains('ui-state-highlight'))) continue;
              var rec = buildRowRecord(row, cols);
              var idOk = !targetRowId || rec.rowId === targetRowId;
              var fpOk = !targetFingerprint || rec.fingerprint === targetFingerprint;
              if (idOk && fpOk) matches.push(rec);
            }
          }
        } else if (doc.querySelectorAll) {
          var cols2 = readHeaderIndices(doc);
          var rows2 = doc.querySelectorAll('table.ui-jqgrid-btable tr.jqgrow');
          for (var j = 0; j < rows2.length; j++) {
            var row2 = rows2[j];
            if (requireSelected && (!row2.classList || !row2.classList.contains('ui-state-highlight'))) continue;
            var rec2 = buildRowRecord(row2, cols2);
            var idOk2 = !targetRowId || rec2.rowId === targetRowId;
            var fpOk2 = !targetFingerprint || rec2.fingerprint === targetFingerprint;
            if (idOk2 && fpOk2) matches.push(rec2);
          }
        }
      }, true);
    } else {
      var activeMatches = findActiveRowMatches(window);
      for (var a = 0; a < activeMatches.length; a++) {
        matches.push(activeMatches[a].rec);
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
