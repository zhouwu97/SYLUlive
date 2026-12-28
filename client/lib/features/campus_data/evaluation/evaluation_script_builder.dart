/// Centralized JavaScript scripts for the evaluation WebView.
library;

import 'evaluation_constants.dart';

/// Shared origin/path safety guard for evaluation scripts that return `{ error }`.
const String evaluationOriginGuardJs = '''
    if (window.location.origin !== '${EvaluationUrls.jxwBase}' ||
        !window.location.pathname.startsWith('${EvaluationUrls.evaluationPathPrefix}')) {
      return JSON.stringify({ error: '当前页面不在评价系统路径内，已拒绝操作' });
    }
''';

const String _sharedJsHelpers = r'''
    var MAX_TEXT_LENGTH = 120;
    function safeStr(s) {
      if (s == null) return '';
      return String(s).substring(0, MAX_TEXT_LENGTH);
    }
    function safeText(n) {
      if (!n) return '';
      var t = (n.textContent || '').replace(/\s+/g, ' ').trim();
      return t.substring(0, MAX_TEXT_LENGTH);
    }
    function isVisible(el) {
      try {
        var style = window.getComputedStyle(el);
        if (style && (style.display === 'none' || style.visibility === 'hidden')) {
          var label = null;
          if (el.id) label = (el.ownerDocument || document).querySelector('label[for="' + el.id + '"]');
          if (!label && el.closest) label = el.closest('label');
          if (!label && el.closest) label = el.closest('tr, li, .radio, .option, .item, td, div[class]');
          if (label) {
            var ls = window.getComputedStyle(label);
            if (ls && ls.display !== 'none' && ls.visibility !== 'hidden') return true;
          }
          return false;
        }
        if (el.offsetWidth === 0 && el.offsetHeight === 0) return false;
        return true;
      } catch (e) { return true; }
    }
    function traverseFramesWithScope(win, framePath, callback) {
      var doc = null;
      try { doc = win.document; } catch (e) { return; }
      if (doc) {
        try { callback(doc, framePath); } catch (e) {}
      }
      try {
        var frames = win.frames || [];
        for (var i = 0; i < frames.length; i++) {
          traverseFramesWithScope(frames[i], framePath + '/' + i, callback);
        }
      } catch (e) {}
    }
    function getFormScope(el, doc) {
      try {
        var form = el.form || (el.closest ? el.closest('form') : null);
        if (!form) return 'doc';
        if (form.id) return 'form:' + safeStr(form.id);
        var nm = form.getAttribute && form.getAttribute('name');
        if (nm) return 'form:' + safeStr(nm);
        var forms = doc.querySelectorAll ? doc.querySelectorAll('form') : [];
        for (var i = 0; i < forms.length; i++) {
          if (forms[i] === form) return 'form:#' + i;
        }
        return 'form:anon';
      } catch (e) { return 'doc'; }
    }
    function getControlLabel(el, fallback) {
      try {
        var doc = el.ownerDocument || document;
        if (el.id && doc.querySelector) {
          var lb = doc.querySelector('label[for="' + el.id + '"]');
          if (lb) return safeText(lb);
        }
        var container = el.closest ? el.closest('tr, td, li, div.form-group, .question') : null;
        if (container) {
          var t = safeText(container);
          if (t) return t;
        }
      } catch (e) {}
      return safeStr(el.name || el.id || fallback || '未命名控件');
    }
    var rangeRegex = /(?:打分|评分)?范围\s*[:：]?\s*(-?\d+(?:\.\d+)?)\s*(?:-|－|–|—|~|～|至)\s*(-?\d+(?:\.\d+)?)/gi;
    function extractRange(el) {
      if (el.hasAttribute && el.hasAttribute('min') && el.hasAttribute('max')) {
        return { min: parseFloat(el.getAttribute('min')), max: parseFloat(el.getAttribute('max')), source: 'minMax', ambiguous: false };
      }
      if (el.hasAttribute && el.hasAttribute('data-min') && el.hasAttribute('data-max')) {
        return { min: parseFloat(el.getAttribute('data-min')), max: parseFloat(el.getAttribute('data-max')), source: 'dataAttr', ambiguous: false };
      }
      var ph = (el.getAttribute && el.getAttribute('placeholder')) || '';
      rangeRegex.lastIndex = 0;
      var m = rangeRegex.exec(ph);
      if (m !== null) {
        return { min: parseFloat(m[1]), max: parseFloat(m[2]), source: 'placeholder', ambiguous: false };
      }
      var container = el.closest ? el.closest('td, li, div.form-group, .question, tr') : null;
      if (container) {
        var text = container.textContent || '';
        rangeRegex.lastIndex = 0;
        var match1 = rangeRegex.exec(text);
        if (match1) {
          var match2 = rangeRegex.exec(text);
          if (match2 && (match1[1] !== match2[1] || match1[2] !== match2[2])) {
            return { min: parseFloat(match1[1]), max: parseFloat(match1[2]), source: 'text', ambiguous: true };
          }
          return { min: parseFloat(match1[1]), max: parseFloat(match1[2]), source: 'text', ambiguous: false };
        }
      }
      return null;
    }
    function isOptionalCommentField(el) {
      if (el.tagName && el.tagName.toLowerCase() === 'textarea') return true;
      if (el.isContentEditable) return true;
      var container = el.closest ? el.closest('td, li, div.form-group, tr') : null;
      if (container) {
        var text = container.textContent || '';
        if (text.indexOf('建议') >= 0 || text.indexOf('意见') >= 0 || text.indexOf('评语') >= 0) {
          return true;
        }
      }
      return false;
    }
    function isRequiredField(el) {
      try {
        if (el.required === true) return true;
        if (el.hasAttribute && el.hasAttribute('required')) return true;
        if (el.getAttribute && el.getAttribute('aria-required') === 'true') return true;
        var container = el.closest ? el.closest('tr, td, li, div.form-group, .question') : null;
        if (container) {
          var text = (container.textContent || '').replace(/\s+/g, '');
          if (text.indexOf('必填') >= 0 || text.indexOf('*') >= 0 || text.indexOf('＊') >= 0) {
            return true;
          }
        }
      } catch (e) {}
      return false;
    }
    function extractScore(opt) {
      var candidates = [opt.getAttribute('data-dyf'), opt.getAttribute('data-score'), opt.getAttribute('data-fz')];
      for (var i = 0; i < candidates.length; i++) {
        var v = parseFloat(candidates[i]);
        if (!isNaN(v) && isFinite(v) && v >= 0) return v;
      }
      return null;
    }
    function buildFormStateDigest(state) {
      var parts = [];
      var radioKeys = Object.keys(state.radioGroups).sort();
      for (var i = 0; i < radioKeys.length; i++) {
        var k = radioKeys[i];
        var opts = state.radioGroups[k];
        var picked = '';
        for (var j = 0; j < opts.length; j++) {
          if (opts[j].checked && !opts[j].disabled) {
            var sc = extractScore(opts[j]);
            picked = (sc !== null ? 's:' + sc : 'v:' + safeStr(opts[j].value || opts[j].id || j));
            break;
          }
        }
        parts.push('R|' + k + '=' + picked);
      }
      for (var s = 0; s < state.scoreInputs.length; s++) {
        var si = state.scoreInputs[s];
        parts.push('I|' + si.key + '=' + safeStr(si.el.value));
      }
      for (var t = 0; t < state.textareas.length; t++) {
        var ta = state.textareas[t];
        parts.push('T|' + ta.key + '=' + (ta.el.value || '').trim());
      }
      for (var u = 0; u < state.otherControls.length; u++) {
        var oc = state.otherControls[u];
        parts.push('O|' + oc.key + '=' + safeStr(oc.value));
      }
      return parts.join(';');
    }
    function collectScopedFormState(rootWin) {
      var radioGroups = {};
      var scoreInputs = [];
      var textareas = [];
      var otherControls = [];
      var unknownControls = [];
      var requiredEmptyComments = [];

      traverseFramesWithScope(rootWin, 'top', function(doc, framePath) {
        var radios = doc.querySelectorAll('input[type="radio"]');
        for (var i = 0; i < radios.length; i++) {
          var r = radios[i];
          var formScope = getFormScope(r, doc);
          var scopeKey = framePath + '|' + formScope;
          var name = r.name || r.id || ('__anon_' + i);
          var gKey = scopeKey + '|' + name;
          if (!radioGroups[gKey]) radioGroups[gKey] = [];
          radioGroups[gKey].push(r);
        }

        var tas = doc.querySelectorAll('textarea');
        for (var ti = 0; ti < tas.length; ti++) {
          var ta = tas[ti];
          var taScope = framePath + '|' + getFormScope(ta, doc);
          var taKey = taScope + '|' + safeStr(ta.name || ta.id || ('ta_' + ti));
          textareas.push({ el: ta, key: taKey });
          if (!ta.disabled && !ta.readOnly && isVisible(ta) && isRequiredField(ta)) {
            if (!(ta.value || '').trim()) {
              requiredEmptyComments.push(getControlLabel(ta, '必填评语 #' + (ti + 1)));
            }
          }
        }

        var inputs = doc.querySelectorAll('input:not([type="radio"]):not([type="checkbox"]):not([type="submit"]):not([type="button"]):not([type="hidden"])');
        for (var ii = 0; ii < inputs.length; ii++) {
          var inp = inputs[ii];
          var type = ((inp.getAttribute && inp.getAttribute('type')) || '').toLowerCase();
          if (type === 'search' || type === 'password' || type === 'file') continue;
          var nameId = (inp.name || inp.id || '').toLowerCase();
          if (nameId.indexOf('search') >= 0) continue;
          var inpScope = framePath + '|' + getFormScope(inp, doc);
          var inpKey = inpScope + '|' + safeStr(inp.name || inp.id || ('inp_' + ii));

          if (type === 'range') {
            otherControls.push({ key: inpKey, value: String(inp.value || '') });
            if (!inp.disabled && isVisible(inp)) {
              unknownControls.push('滑块控件「' + getControlLabel(inp, '滑块 #' + (ii + 1)) + '」需人工设置');
            }
            continue;
          }

          if (type !== 'text' && type !== 'number' && type !== 'tel' && type !== '') continue;
          if (inp.disabled || inp.readOnly || !isVisible(inp)) continue;

          var rng = extractRange(inp);
          if (rng && !rng.ambiguous && rng.max > rng.min) {
            scoreInputs.push({ el: inp, key: inpKey, max: rng.max, min: rng.min });
          } else if (isOptionalCommentField(inp)) {
            textareas.push({ el: inp, key: inpKey });
            if (isRequiredField(inp) && !(inp.value || '').trim()) {
              requiredEmptyComments.push(getControlLabel(inp, '必填评语 #' + (ii + 1)));
            }
          } else {
            otherControls.push({ key: inpKey, value: String(inp.value || '') });
            var curVal = String(inp.value || '').trim();
            if (!curVal) {
              unknownControls.push('未知评分框「' + getControlLabel(inp, '输入框 #' + (ii + 1)) + '」缺少明确分值范围');
            }
          }
        }

        var selects = doc.querySelectorAll('select');
        for (var si = 0; si < selects.length; si++) {
          var sel = selects[si];
          if (sel.disabled || !isVisible(sel)) continue;
          var selNameId = (sel.name || sel.id || '').toLowerCase();
          if (selNameId.indexOf('search') >= 0 || selNameId.indexOf('page') >= 0) continue;
          var selScope = framePath + '|' + getFormScope(sel, doc);
          var selKey = selScope + '|' + safeStr(sel.name || sel.id || ('sel_' + si));
          var selVal = String(sel.value || '').trim();
          otherControls.push({ key: selKey, value: selVal });
          if (!selVal || isRequiredField(sel)) {
            unknownControls.push('下拉框「' + getControlLabel(sel, '下拉项 #' + (si + 1)) + '」需人工确认');
          }
        }

        var checks = doc.querySelectorAll('input[type="checkbox"]');
        for (var ci = 0; ci < checks.length; ci++) {
          var chk = checks[ci];
          if (chk.disabled || !isVisible(chk)) continue;
          var chkScope = framePath + '|' + getFormScope(chk, doc);
          var chkKey = chkScope + '|' + safeStr(chk.name || chk.id || ('chk_' + ci));
          otherControls.push({ key: chkKey, value: chk.checked ? '1' : '0' });
          if (isRequiredField(chk) && !chk.checked) {
            unknownControls.push('必填复选框「' + getControlLabel(chk, '复选框 #' + (ci + 1)) + '」需人工勾选');
          }
        }
      });

      return {
        radioGroups: radioGroups,
        scoreInputs: scoreInputs,
        textareas: textareas,
        otherControls: otherControls,
        unknownControls: unknownControls,
        requiredEmptyComments: requiredEmptyComments
      };
    }
    function findMatchingDocs(rootWin, predicate) {
      var found = [];
      traverseFramesWithScope(rootWin, 'top', function(doc, framePath) {
        try {
          if (predicate(doc, framePath)) {
            found.push({ doc: doc, framePath: framePath });
          }
        } catch (e) {}
      });
      return found;
    }
    function readActiveRowIdentity(rootWin) {
      var docs = findMatchingDocs(rootWin, function(doc) {
        return !!(doc.querySelector && doc.querySelector('tr.ui-state-highlight'));
      });
      if (docs.length !== 1) return { rowId: '', fingerprint: '' };
      var doc = docs[0].doc;
      var activeRow = doc.querySelector('tr.ui-state-highlight');
      if (!activeRow) return { rowId: '', fingerprint: '' };
      var rowId = activeRow.getAttribute('id') || '';
      var cells = activeRow.querySelectorAll('td');
      var headerCells = doc.querySelectorAll('.ui-jqgrid-htable th');
      var courseColIndex = -1, teacherColIndex = -1;
      for (var i = 0; i < headerCells.length; i++) {
        var ht = (headerCells[i].textContent || '').replace(/\s+/g, '');
        if (courseColIndex === -1 && ht.indexOf('课程') >= 0) courseColIndex = i;
        if (teacherColIndex === -1 && ht.indexOf('教师') >= 0) teacherColIndex = i;
      }
      var fp = rowId;
      if (courseColIndex >= 0 && courseColIndex < cells.length) {
        fp += '|' + (cells[courseColIndex].textContent || '').trim();
      }
      if (teacherColIndex >= 0 && teacherColIndex < cells.length) {
        fp += '|' + (cells[teacherColIndex].textContent || '').trim();
      }
      return { rowId: rowId, fingerprint: fp.trim().substring(0, 100) };
    }
''';

String buildProbeScript() {
  return '''
(function () {
  'use strict';
  try {
    $_sharedJsHelpers
    var MAX_TEXT_SAMPLE = 300;

    var fullBody = '';
    try { fullBody = document.body ? document.body.innerText || '' : ''; } catch(e){}

    function bodyContainsAny(patterns) {
      for (var i = 0; i < patterns.length; i++) {
        if (fullBody.indexOf(patterns[i]) >= 0) return true;
      }
      return false;
    }

    var hasSubmittedText = bodyContainsAny([
      '提交成功','评价成功','保存成功','操作成功','感谢您的评价','评教完成'
    ]);
    var hasSessionExpiredText = bodyContainsAny([
      '会话已过期','session expired','请重新登录','登录超时','未登录','用户未登录'
    ]);

    var hasAccessDeniedText = false;
    try {
      var title = (document.title || '').toLowerCase();
      if (title.indexOf('无权限') >= 0 || title.indexOf('禁止访问') >= 0 || title.indexOf('access denied') >= 0 || title.indexOf('forbidden') >= 0) {
        hasAccessDeniedText = true;
      }
      if (!hasAccessDeniedText) {
        var errs = document.querySelectorAll('.error-page, .error-message, #error, .alert-danger');
        for (var i = 0; i < errs.length; i++) {
          var t = (errs[i].textContent || '').toLowerCase();
          if (t.indexOf('无权限') >= 0 || t.indexOf('禁止访问') >= 0 || t.indexOf('access denied') >= 0) {
            hasAccessDeniedText = true; break;
          }
        }
      }
    } catch(e){}

    var hasMaintenanceText = bodyContainsAny([
      '系统维护','正在维护','暂未开放','系统升级'
    ]);
    var hasAlreadyEvaluatedText = bodyContainsAny([
      '已评价','已完成','已提交','查看评价'
    ]);

    var allRadios = [];
    var allScoreInputs = [];
    var textareaCount = 0;
    var optionalCommentCount = 0;
    var allForms = [];
    var allButtons = [];
    var possibleCourseRows = [];

    traverseFramesWithScope(window, 'top', function(doc, framePath) {
      var radios = doc.querySelectorAll('input[type="radio"]');
      for (var i = 0; i < radios.length; i++) {
        var r = radios[i];
        var formScope = getFormScope(r, doc);
        allRadios.push({
          name: safeStr(r.name),
          id: safeStr(r.id),
          value: safeStr(r.value),
          className: safeStr(r.className),
          data_dyf: safeStr(r.getAttribute('data-dyf')),
          data_score: safeStr(r.getAttribute('data-score')),
          data_fz: safeStr(r.getAttribute('data-fz')),
          checked: !!r.checked,
          disabled: !!r.disabled,
          framePath: framePath,
          formScope: formScope
        });
      }

      var textareas = doc.querySelectorAll('textarea');
      textareaCount += textareas.length;
      for (var i = 0; i < textareas.length; i++) {
        if (isOptionalCommentField(textareas[i]) && !isRequiredField(textareas[i])) {
          optionalCommentCount++;
        }
      }

      var inputs = doc.querySelectorAll('input:not([type="radio"]):not([type="checkbox"]):not([type="submit"]):not([type="button"]):not([type="hidden"])');
      for (var i = 0; i < inputs.length; i++) {
        var inp = inputs[i];
        var type = (inp.getAttribute('type') || '').toLowerCase();
        if (type !== 'text' && type !== 'number' && type !== 'tel' && type !== '') continue;

        var nameId = (inp.name || inp.id || '').toLowerCase();
        if (nameId.indexOf('search') >= 0) continue;

        var visible = isVisible(inp);
        var rng = extractRange(inp);
        var skipReason = null;
        var isOptionalComment = false;

        if (rng && !rng.ambiguous && rng.max > rng.min) {
          // valid range
        } else if (isOptionalCommentField(inp)) {
          if (!isRequiredField(inp)) optionalCommentCount++;
          continue;
        } else {
          if (!visible) skipReason = 'invisible';
          else if (inp.disabled) skipReason = 'disabled';
          else if (inp.readOnly) skipReason = 'readOnly';
          else if (!rng) skipReason = 'noRange';
          else skipReason = 'ambiguousRange';
        }

        allScoreInputs.push({
          id: safeStr(inp.id),
          name: safeStr(inp.name),
          className: safeStr(inp.className),
          type: safeStr(inp.getAttribute('type')),
          placeholder: safeStr(inp.getAttribute('placeholder')),
          disabled: !!inp.disabled,
          readOnly: !!inp.readOnly,
          isVisible: visible,
          framePath: framePath,
          minScore: rng ? rng.min : null,
          maxScore: rng ? rng.max : null,
          rangeSource: rng ? rng.source : null,
          rangeIsAmbiguous: rng ? rng.ambiguous : false,
          isOptionalComment: isOptionalComment,
          skipReason: skipReason
        });
      }

      var forms = doc.querySelectorAll('form');
      for (var i = 0; i < forms.length; i++) {
        var f = forms[i];
        allForms.push({
          id: safeStr(f.id),
          name: safeStr(f.getAttribute('name')),
          action: safeStr(f.action),
          method: safeStr(f.method)
        });
      }

      var btns = doc.querySelectorAll('button, input[type="submit"], input[type="button"], a.btn, a[role="button"]');
      for (var i = 0; i < btns.length; i++) {
        var b = btns[i];
        allButtons.push({
          id: safeStr(b.id),
          name: safeStr(b.getAttribute('name')),
          text: safeText(b),
          value: safeStr(b.value),
          className: safeStr(b.className),
          type: safeStr(b.type || b.getAttribute('type'))
        });
      }

      var rows = doc.querySelectorAll('tr');
      for (var i = 0; i < rows.length; i++) {
        var r = rows[i];
        var cells = r.querySelectorAll('td');
        if (cells.length >= 3) {
          var rowData = [];
          for (var j = 0; j < cells.length && j < 10; j++) {
            rowData.push(safeText(cells[j]));
          }
          possibleCourseRows.push({ index: i, cells: rowData });
        }
      }
    });

    function detectLoginForm() {
      try {
        var pwds = document.querySelectorAll('input[type="password"]');
        if (pwds.length > 0) return true;
        var inputs = document.querySelectorAll('input[type="text"]');
        var hasUser = false, hasPwd = false;
        for (var i = 0; i < inputs.length; i++) {
          var ph = (inputs[i].placeholder || '').toLowerCase();
          var nm = (inputs[i].name || '').toLowerCase();
          var id = (inputs[i].id || '').toLowerCase();
          var combined = ph + ' ' + nm + ' ' + id;
          if (combined.indexOf('用户') >= 0 || combined.indexOf('学号') >= 0 ||
              combined.indexOf('username') >= 0 || combined.indexOf('account') >= 0) {
            hasUser = true;
          }
          if (combined.indexOf('密码') >= 0 || combined.indexOf('password') >= 0) {
            hasPwd = true;
          }
        }
        return hasUser && hasPwd;
      } catch (e) { return false; }
    }

    function detectEvaluationForm() {
      try {
        var groups = {};
        for (var i = 0; i < allRadios.length; i++) {
          var r = allRadios[i];
          var nm = r.framePath + '|' + r.formScope + '|' + (r.name || r.id || '__none__');
          groups[nm] = (groups[nm] || 0) + 1;
        }
        var multiGroups = 0;
        var keys = Object.keys(groups);
        for (var k = 0; k < keys.length; k++) {
          if (groups[keys[k]] >= 2) multiGroups++;
        }
        if (multiGroups >= 3) return true;

        var reliableScoreInputs = 0;
        for (var i = 0; i < allScoreInputs.length; i++) {
          var s = allScoreInputs[i];
          if (!s.disabled && !s.readOnly && s.isVisible && !s.rangeIsAmbiguous && s.maxScore !== null && s.maxScore > (s.minScore||0)) {
            reliableScoreInputs++;
          }
        }
        if (reliableScoreInputs >= 3) return true;

        var body = fullBody.substring(0, 2000);
        var evalKeywords = ['评价指标','教学态度','教学内容','教学方法','评教','打分'];
        var hits = 0;
        for (var i = 0; i < evalKeywords.length; i++) {
          if (body.indexOf(evalKeywords[i]) >= 0) hits++;
        }
        return hits >= 2;
      } catch (e) { return false; }
    }

    var bodyText = '';
    try {
      bodyText = fullBody.replace(/\\s+/g, ' ').trim().substring(0, MAX_TEXT_SAMPLE);
    } catch (e) {}

    var title = '';
    try { title = document.title || ''; } catch (e) {}

    return JSON.stringify({
      url: window.location.href || '',
      title: safeStr(title),
      pageTextSample: bodyText,
      radioCount: allRadios.length,
      radioOptions: allRadios,
      scoreInputs: allScoreInputs,
      textareaCount: textareaCount,
      optionalCommentCount: optionalCommentCount,
      forms: allForms,
      buttons: allButtons,
      possibleCourseRows: possibleCourseRows,
      hasLoginForm: detectLoginForm(),
      hasEvaluationForm: detectEvaluationForm(),
      hasSubmittedText: hasSubmittedText,
      hasSessionExpiredText: hasSessionExpiredText,
      hasAccessDeniedText: hasAccessDeniedText,
      hasMaintenanceText: hasMaintenanceText,
      hasAlreadyEvaluatedText: hasAlreadyEvaluatedText
    });
  } catch (e) {
    return JSON.stringify({ error: 'Probe script error: ' + (e.message || String(e)) });
  }
})();
''';
}

String buildFillScript() {
  return '''
(function () {
  'use strict';
  try {
    $_sharedJsHelpers

    if (window.location.origin !== '${EvaluationUrls.jxwBase}' ||
        !window.location.pathname.startsWith('${EvaluationUrls.evaluationPathPrefix}')) {
      return JSON.stringify({
        radioTotalGroups: 0,
        radioCompletedGroups: 0,
        scoreInputCount: 0,
        scoreInputCompletedCount: 0,
        unresolvedRadioGroups: [],
        unresolvedScoreInputs: [],
        unknownControls: [],
        requiredCommentCount: 0,
        optionalCommentCount: 0,
        formDigest: '',
        warnings: ['当前页面不在评价路径 (/xspjgl/) 内，拒绝填写'],
        error: '页面路径不符合评价系统要求'
      });
    }

    var state = collectScopedFormState(window);
    var groups = state.radioGroups;
    var keys = Object.keys(groups);

    var scoreableGroups = 0;
    for (var g = 0; g < keys.length; g++) {
      var opts = groups[keys[g]];
      if (opts.length >= 2) {
        for (var j = 0; j < opts.length; j++) {
          if (extractScore(opts[j]) !== null) { scoreableGroups++; break; }
        }
      }
    }

    var validScoreInputs = state.scoreInputs;

    if (scoreableGroups < 3 && validScoreInputs.length < 3) {
      return JSON.stringify({
        radioTotalGroups: keys.length,
        radioCompletedGroups: 0,
        scoreInputCount: validScoreInputs.length,
        scoreInputCompletedCount: 0,
        unresolvedRadioGroups: [],
        unresolvedScoreInputs: [],
        unknownControls: state.unknownControls,
        requiredCommentCount: state.requiredEmptyComments.length,
        optionalCommentCount: state.textareas.length,
        formDigest: buildFormStateDigest(state),
        warnings: ['未检测到足够数量的可评分控件 (需要 ≥3 组单选 或 ≥3 个评分输入框)'],
        error: '页面评价结构不符合填写要求'
      });
    }

    var radioTotalGroups = 0;
    var radioCompletedGroups = 0;
    var unresolvedRadioGroups = [];
    var unresolvedScoreInputs = [];
    var unknownControls = state.unknownControls.slice();
    var warnings = [];

    for (var g3 = 0; g3 < keys.length; g3++) {
      var key = keys[g3];
      var opts = groups[key];
      radioTotalGroups++;

      // Preserve any score option the user already selected (including lower scores).
      var alreadyDone = false;
      for (var ai = 0; ai < opts.length; ai++) {
        if (opts[ai].checked && !opts[ai].disabled) {
          alreadyDone = true; break;
        }
      }
      if (alreadyDone) {
        radioCompletedGroups++;
        continue;
      }

      var enabledOpts = [];
      for (var ej = 0; ej < opts.length; ej++) {
        if (!opts[ej].disabled && isVisible(opts[ej])) {
          enabledOpts.push(opts[ej]);
        }
      }

      if (enabledOpts.length === 0) {
        unresolvedRadioGroups.push(safeStr(key));
        warnings.push('Group "' + safeStr(key) + '" has no enabled visible options');
        continue;
      }

      var best = null;
      var bestScore = null;
      for (var bk = 0; bk < enabledOpts.length; bk++) {
        var score = extractScore(enabledOpts[bk]);
        if (score !== null && (bestScore === null || score > bestScore)) {
          bestScore = score; best = enabledOpts[bk];
        }
      }

      if (best !== null) {
        if (best.checked) {
          radioCompletedGroups++;
          continue;
        }
        var clicked = false;
        try { best.click(); clicked = true; } catch (e) {}
        if (!best.checked && clicked) {
          try { best.checked = true; } catch (e) {}
        }
        if (best.checked) {
          try { best.dispatchEvent(new Event('input', { bubbles: true })); } catch (e) {}
          try { best.dispatchEvent(new Event('change', { bubbles: true })); } catch (e) {}
          if (typeof jQuery !== 'undefined' && jQuery.fn) {
            try { jQuery(best).trigger('change'); } catch (e) {}
          }
        } else {
          if (typeof jQuery !== 'undefined' && jQuery.fn) {
            try {
              jQuery(best).prop('checked', true).trigger('change');
              if (best.checked) clicked = true;
            } catch (e) {}
          }
          if (!best.checked) {
            unresolvedRadioGroups.push(safeStr(key));
            warnings.push('Group "' + safeStr(key) + '": unable to select best option');
            continue;
          }
        }
        radioCompletedGroups++;
      } else {
        // Never silently drop an unscoreable, unselected radio group.
        unresolvedRadioGroups.push(safeStr(key));
        unknownControls.push('单选组「' + safeStr(key) + '」缺少分值属性，需人工选择');
        warnings.push('Group "' + safeStr(key) + '" has no scoreable options');
      }
    }

    var scoreInputCompletedCount = 0;
    for (var i = 0; i < validScoreInputs.length; i++) {
      var item = validScoreInputs[i];
      var inp = item.el;
      // Preserve any score the user already typed.
      if (String(inp.value || '').trim() !== '') {
        scoreInputCompletedCount++;
        continue;
      }
      var valStr = String(item.max);

      var setter = Object.getOwnPropertyDescriptor(HTMLInputElement.prototype, 'value');
      if (setter && setter.set) {
        try { setter.set.call(inp, valStr); } catch (e) { inp.value = valStr; }
      } else {
        inp.value = valStr;
      }

      try { inp.dispatchEvent(new Event('input', { bubbles: true })); } catch(e){}
      try { inp.dispatchEvent(new Event('change', { bubbles: true })); } catch(e){}

      if (inp.value !== valStr && typeof jQuery !== 'undefined' && jQuery.fn) {
        try {
          jQuery(inp).val(valStr).trigger('input').trigger('change');
        } catch(e){}
      }

      if (inp.value === valStr) {
        scoreInputCompletedCount++;
      } else {
        unresolvedScoreInputs.push("评分项 #" + (i + 1));
        warnings.push("无法填写评分项 #" + (i + 1));
      }
    }

    for (var rc = 0; rc < state.requiredEmptyComments.length; rc++) {
      warnings.push('必填评语未填写: ' + state.requiredEmptyComments[rc]);
    }

    var optionalCommentCount = Math.max(0, state.textareas.length - state.requiredEmptyComments.length);
    var formDigest = buildFormStateDigest(state);

    return JSON.stringify({
      radioTotalGroups: radioTotalGroups,
      radioCompletedGroups: radioCompletedGroups,
      scoreInputCount: validScoreInputs.length,
      scoreInputCompletedCount: scoreInputCompletedCount,
      unresolvedRadioGroups: unresolvedRadioGroups,
      unresolvedScoreInputs: unresolvedScoreInputs,
      unknownControls: unknownControls,
      requiredCommentCount: state.requiredEmptyComments.length,
      optionalCommentCount: optionalCommentCount,
      formDigest: formDigest,
      warnings: warnings
    });
  } catch (e) {
    return JSON.stringify({ error: 'Fill script error: ' + (e.message || String(e)) });
  }
})();
''';
}

/// Read-only summary of the currently open evaluation form (scores, comments, digest).
String buildFormSummaryScript() {
  return '''
(function () {
  'use strict';
  try {
    $evaluationOriginGuardJs
    $_sharedJsHelpers

    var identity = readActiveRowIdentity(window);
    var state = collectScopedFormState(window);
    var keys = Object.keys(state.radioGroups);
    var radioChecked = 0;
    var maxCount = 0;
    var unknownControls = state.unknownControls.slice();

    for (var i = 0; i < keys.length; i++) {
      var opts = state.radioGroups[keys[i]];
      var checkedOpt = null;
      var bestScore = null;
      var hasScoreAttr = false;
      for (var j = 0; j < opts.length; j++) {
        var o = opts[j];
        var sc = extractScore(o);
        if (sc !== null) {
          hasScoreAttr = true;
          if (!o.disabled && (bestScore === null || sc > bestScore)) bestScore = sc;
        }
        if (o.checked && !o.disabled) checkedOpt = o;
      }
      if (checkedOpt) {
        radioChecked++;
        var picked = extractScore(checkedOpt);
        if (picked !== null && bestScore !== null && picked === bestScore) {
          maxCount++;
        }
      } else if (!hasScoreAttr) {
        unknownControls.push('单选组「' + safeStr(keys[i]) + '」缺少分值属性，需人工选择');
      }
    }

    var scoreFilled = 0;
    var scoreParts = [];
    for (var s = 0; s < state.scoreInputs.length; s++) {
      var si = state.scoreInputs[s];
      var v = String(si.el.value || '').trim();
      if (v) {
        scoreFilled++;
        scoreParts.push(v + '/' + si.max);
      }
    }

    var filledComments = 0;
    for (var t = 0; t < state.textareas.length; t++) {
      if ((state.textareas[t].el.value || '').trim()) filledComments++;
    }

    var summaryParts = [];
    if (keys.length > 0) {
      summaryParts.push('单选 ' + radioChecked + '/' + keys.length + ' 项（满分 ' + maxCount + ' 项）');
    }
    if (state.scoreInputs.length > 0) {
      summaryParts.push('打分 ' + scoreFilled + '/' + state.scoreInputs.length + ' 项' + (scoreParts.length > 0 ? ' [' + scoreParts.slice(0, 5).join(', ') + ']' : ''));
    }
    if (state.textareas.length > 0) {
      summaryParts.push(filledComments > 0 ? ('已填评语 ' + filledComments + ' 项') : '未填评语');
    }

    return JSON.stringify({
      rowId: identity.rowId,
      fingerprint: identity.fingerprint,
      radioTotalGroups: keys.length,
      radioCheckedGroups: radioChecked,
      scoreInputCount: state.scoreInputs.length,
      scoreInputFilledCount: scoreFilled,
      commentCount: state.textareas.length,
      filledCommentCount: filledComments,
      unknownControls: unknownControls,
      requiredEmptyComments: state.requiredEmptyComments,
      formDigest: buildFormStateDigest(state),
      summaryText: summaryParts.join('，') || '无识别到的评分项'
    });
  } catch (e) {
    return JSON.stringify({ error: 'Form summary error: ' + (e.message || String(e)) });
  }
})();
''';
}
