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

/// Shared DOM, visibility, iframe/form scoping, header/row identity, and cancellation helpers.
String get sharedEvaluationDomHelpers => _sharedEvaluationDomHelpersRaw
    .replaceAll('__ORIGIN__', EvaluationUrls.jxwBase)
    .replaceAll('__PATH_PREFIX__', EvaluationUrls.evaluationPathPrefix);

const String _sharedEvaluationDomHelpersRaw = r'''
    var MAX_TEXT_LENGTH = 120;
    var MAX_FINGERPRINT_LENGTH = 180;
    function safeStr(s) {
      if (s == null) return '';
      return String(s).substring(0, MAX_TEXT_LENGTH);
    }
    function safeText(n) {
      if (!n) return '';
      var t = (n.textContent || '').replace(/\s+/g, ' ').trim();
      return t.substring(0, MAX_TEXT_LENGTH);
    }
    function cssEscape(s) {
      try {
        if (window.CSS && typeof window.CSS.escape === 'function') {
          return window.CSS.escape(String(s));
        }
      } catch (e) {}
      return String(s).replace(/([^\w-])/g, '\\$1');
    }
    function getComputedStyleFor(el) {
      try {
        var view = (el.ownerDocument && el.ownerDocument.defaultView) || window;
        if (view && typeof view.getComputedStyle === 'function') {
          return view.getComputedStyle(el);
        }
      } catch (e) {}
      try { return window.getComputedStyle(el); } catch (e) { return null; }
    }
    function isElementVisible(el) {
      if (!el) return false;
      try {
        var style = getComputedStyleFor(el);
        if (style && (style.display === 'none' || style.visibility === 'hidden' || style.visibility === 'collapse')) {
          return false;
        }
        var cur = el.parentElement;
        var depth = 0;
        while (cur && depth < 16) {
          var ps = getComputedStyleFor(cur);
          if (ps && (ps.display === 'none' || ps.visibility === 'hidden' || ps.visibility === 'collapse')) {
            return false;
          }
          cur = cur.parentElement;
          depth++;
        }
        if (el.offsetWidth === 0 && el.offsetHeight === 0) return false;
        return true;
      } catch (e) { return false; }
    }
    function isVisible(el) {
      if (!el) return false;
      if (isElementVisible(el)) return true;
      try {
        var tag = (el.tagName || '').toLowerCase();
        var type = ((el.getAttribute && el.getAttribute('type')) || el.type || '').toLowerCase();
        if (tag === 'input' && (type === 'radio' || type === 'checkbox')) {
          var doc = el.ownerDocument || document;
          var label = null;
          if (el.id && doc.querySelector) {
            label = doc.querySelector('label[for="' + cssEscape(el.id) + '"]');
          }
          if (!label && el.closest) label = el.closest('label');
          if (label && isElementVisible(label)) return true;
        }
      } catch (e) {}
      return false;
    }
    function isEffectivelyDisabled(el) {
      if (!el) return true;
      if (el.disabled === true) return true;
      try {
        if (el.hasAttribute && el.hasAttribute('disabled')) return true;
        if (el.getAttribute && el.getAttribute('aria-disabled') === 'true') return true;
        if (el.hasAttribute && el.hasAttribute('inert')) return true;
        var cur = el.parentElement;
        var depth = 0;
        while (cur && depth < 32) {
          if (cur.tagName && cur.tagName.toUpperCase() === 'FIELDSET') {
            if (cur.disabled === true || (cur.hasAttribute && cur.hasAttribute('disabled'))) {
              return true;
            }
          }
          if ((cur.getAttribute && cur.getAttribute('aria-disabled') === 'true') ||
              (cur.hasAttribute && cur.hasAttribute('inert'))) {
            return true;
          }
          cur = cur.parentElement;
          depth++;
        }
        if (typeof el.closest === 'function') {
          var fs = el.closest('fieldset[disabled]');
          if (fs && (fs.disabled === true || (fs.hasAttribute && fs.hasAttribute('disabled')))) {
            return true;
          }
        }
      } catch (e) {}
      return false;
    }
    function isOpCancelled(opSeq) {
      return opSeq > 0 && opSeq <= (window.__syluEvalCancelBeforeSeq || 0);
    }
    function isAllowedEvalLocation(loc) {
      return !!(loc && loc.origin === '__ORIGIN__' &&
          String(loc.pathname || '').indexOf('__PATH_PREFIX__') === 0);
    }
    function traverseFramesWithScope(win, framePath, callback, evalPathOnly) {
      var doc = null;
      try { doc = win.document; } catch (e) { return; }
      if (evalPathOnly && framePath !== 'top') {
        try {
          if (!isAllowedEvalLocation(win.location)) return;
        } catch (e) {
          return;
        }
      }
      if (doc) {
        try { callback(doc, framePath, win); } catch (e) {}
      }
      try {
        var frames = win.frames || [];
        for (var i = 0; i < frames.length; i++) {
          var fw = frames[i];
          var skip = false;
          try {
            if (fw.frameElement && !isElementVisible(fw.frameElement)) {
              skip = true;
            }
          } catch (e) {
            skip = true;
          }
          if (!skip) {
            traverseFramesWithScope(fw, framePath + '/' + i, callback, evalPathOnly);
          }
        }
      } catch (e) {}
    }
    function findMatchingDocs(rootWin, predicate) {
      var found = [];
      traverseFramesWithScope(rootWin, 'top', function(doc, framePath, win) {
        try {
          if (predicate(doc, framePath, win)) {
            found.push({ doc: doc, framePath: framePath, win: win });
          }
        } catch (e) {}
      });
      return found;
    }
    function parseStrictNumber(raw) {
      if (raw == null) return null;
      var s = String(raw).trim();
      if (!/^-?\d+(?:\.\d+)?$/.test(s)) return null;
      var v = Number(s);
      return isFinite(v) ? v : null;
    }
    function readHeaderIndices(container) {
      var headerCells = (container && container.querySelectorAll)
        ? container.querySelectorAll('.ui-jqgrid-htable th')
        : [];
      var statusCandidates = [];
      var exactStatusCandidates = [];
      var courseColIndex = -1, teacherColIndex = -1;
      for (var i = 0; i < headerCells.length; i++) {
        var ht = (headerCells[i].textContent || '').replace(/\s+/g, '');
        if (ht.indexOf('状态') >= 0) {
          statusCandidates.push(i);
          if (ht === '状态' || ht === '评价状态' || ht === '评教状态') {
            exactStatusCandidates.push(i);
          }
        }
        if (courseColIndex === -1 && ht.indexOf('课程') >= 0) courseColIndex = i;
        if (teacherColIndex === -1 && ht.indexOf('教师') >= 0) teacherColIndex = i;
      }
      var statusColIndex = -1;
      var statusAmbiguous = false;
      if (statusCandidates.length === 1) {
        statusColIndex = statusCandidates[0];
      } else if (statusCandidates.length > 1) {
        if (exactStatusCandidates.length === 1) {
          statusColIndex = exactStatusCandidates[0];
        } else {
          statusAmbiguous = true;
        }
      }
      return {
        status: statusColIndex,
        statusAmbiguous: statusAmbiguous,
        course: courseColIndex,
        teacher: teacherColIndex
      };
    }
    function buildRowRecord(row, cols) {
      var rowId = row.getAttribute ? (row.getAttribute('id') || '') : '';
      var cells = row.querySelectorAll ? row.querySelectorAll('td') : [];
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
      return {
        rowId: rowId,
        fingerprint: fp.trim().substring(0, MAX_FINGERPRINT_LENGTH),
        rowStatus: status
      };
    }
    function findActiveListScope(rootWin) {
      var tables = [];
      traverseFramesWithScope(rootWin, 'top', function(doc, framePath, win) {
        if (!doc.querySelectorAll) return;
        var list = doc.querySelectorAll('table.ui-jqgrid-btable');
        if (list && list.length > 0) {
          for (var i = 0; i < list.length; i++) {
            var t = list[i];
            if (!isElementVisible(t)) continue;
            var container = (t.closest && t.closest('.ui-jqgrid')) || doc;
            tables.push({ doc: doc, win: win, table: t, container: container, framePath: framePath });
          }
        } else if (doc.querySelector) {
          var single = doc.querySelector('table.ui-jqgrid-btable');
          if (single && isElementVisible(single)) {
            var sc = (single.closest && single.closest('.ui-jqgrid')) || doc;
            tables.push({ doc: doc, win: win, table: single, container: sc, framePath: framePath });
          }
        }
      }, true);
      if (tables.length === 0) {
        return { error: '未找到评价列表表格', count: 0 };
      }
      if (tables.length > 1) {
        return { error: '检测到多个评价列表表格，无法确定操作范围', count: tables.length };
      }
      return tables[0];
    }
    function findActiveRowMatches(rootWin) {
      var matches = [];
      traverseFramesWithScope(rootWin, 'top', function(doc, framePath, win) {
        var tables = doc.querySelectorAll ? doc.querySelectorAll('table.ui-jqgrid-btable') : [];
        if (tables && tables.length > 0) {
          for (var t = 0; t < tables.length; t++) {
            var table = tables[t];
            if (!isElementVisible(table)) continue;
            var container = (table.closest && table.closest('.ui-jqgrid')) || doc;
            var cols = readHeaderIndices(container);
            var activeRows = table.querySelectorAll ? table.querySelectorAll('tr.ui-state-highlight') : [];
            if (activeRows.length === 0 && doc.querySelector) {
              var ar = doc.querySelector('tr.ui-state-highlight');
              if (ar && (!table.contains || table.contains(ar))) activeRows = [ar];
            }
            for (var r = 0; r < activeRows.length; r++) {
              var rec = buildRowRecord(activeRows[r], cols);
              matches.push({ doc: doc, win: win, table: table, container: container, framePath: framePath, row: activeRows[r], rec: rec });
            }
          }
        } else if (doc.querySelectorAll) {
          var arList = doc.querySelectorAll('tr.ui-state-highlight');
          if (arList && arList.length > 0) {
            var cols2 = readHeaderIndices(doc);
            for (var ai2 = 0; ai2 < arList.length; ai2++) {
              matches.push({ doc: doc, win: win, table: null, container: doc, framePath: framePath, row: arList[ai2], rec: buildRowRecord(arList[ai2], cols2) });
            }
          } else if (doc.querySelector) {
            var row = doc.querySelector('tr.ui-state-highlight');
            if (row) {
              var cols3 = readHeaderIndices(doc);
              matches.push({ doc: doc, win: win, table: null, container: doc, framePath: framePath, row: row, rec: buildRowRecord(row, cols3) });
            }
          }
        }
      }, true);
      return matches;
    }
    function readActiveRowIdentity(rootWin) {
      var matches = findActiveRowMatches(rootWin);
      if (matches.length !== 1) return { rowId: '', fingerprint: '', matchCount: matches.length };
      return {
        rowId: matches[0].rec.rowId,
        fingerprint: matches[0].rec.fingerprint,
        matchCount: 1
      };
    }
    function findActiveRowScope(rootWin, expectedFingerprint) {
      if (!expectedFingerprint) return null;
      var all = findActiveRowMatches(rootWin);
      var matched = [];
      for (var i = 0; i < all.length; i++) {
        if (all[i].rec.fingerprint === expectedFingerprint) {
          matched.push(all[i]);
        }
      }
      return matched.length === 1 ? matched[0] : null;
    }
    function getFormScope(el, doc, formRefs) {
      try {
        var form = el.form || (el.closest ? el.closest('form') : null);
        if (!form) return 'doc';
        var forms = doc.querySelectorAll ? doc.querySelectorAll('form') : [];
        for (var i = 0; i < forms.length; i++) {
          if (forms[i] === form) return 'form:#' + i;
        }
        if (formRefs) {
          var idx = formRefs.indexOf(form);
          if (idx === -1) {
            idx = formRefs.length;
            formRefs.push(form);
          }
          return 'form:ref#' + idx;
        }
        return 'form:anon';
      } catch (e) { return 'doc'; }
    }
    function getLabelTextForControl(el) {
      var texts = [];
      try {
        var doc = el.ownerDocument || document;
        if (el.id && doc.querySelector) {
          var lb = doc.querySelector('label[for="' + cssEscape(el.id) + '"]');
          if (lb && lb.textContent) texts.push(lb.textContent);
        }
        if (typeof el.closest === 'function') {
          var wrapLabel = el.closest('label');
          if (wrapLabel && wrapLabel.textContent) texts.push(wrapLabel.textContent);
        }
        var cell = el.closest ? el.closest('td, th') : null;
        if (cell && cell.previousElementSibling && cell.previousElementSibling.textContent) {
          texts.push(cell.previousElementSibling.textContent);
        }
      } catch (e) {}
      return texts.join(' ');
    }
    function getControlLabel(el, fallback) {
      try {
        var lt = getLabelTextForControl(el).replace(/\s+/g, ' ').trim();
        if (lt) return lt.substring(0, MAX_TEXT_LENGTH);
        var container = el.closest ? el.closest('tr, td, li, div.form-group, .question') : null;
        if (container) {
          var t = safeText(container);
          if (t) return t;
        }
      } catch (e) {}
      return safeStr(el.name || el.id || fallback || '未命名控件');
    }
    var rangeRegex = /(?:打分|评分)?范围\s*[:：]?\s*(-?\d+(?:\.\d+)?)\s*(?:-|－|–|—|~|～|至)\s*(-?\d+(?:\.\d+)?)/gi;
    var bareRangeRegex = /(-?\d+(?:\.\d+)?)\s*(?:-|－|–|—|~|～|至)\s*(-?\d+(?:\.\d+)?)/g;
    function hasConflictingRange(text, match1) {
      if (!text || !match1) return false;
      var rest = text.substring(match1.index + match1[0].length);
      bareRangeRegex.lastIndex = 0;
      var nextMatch;
      while ((nextMatch = bareRangeRegex.exec(rest)) !== null) {
        if (nextMatch[1] !== match1[1] || nextMatch[2] !== match1[2]) return true;
      }
      return false;
    }
    function extractRange(el) {
      var minOnly = el.hasAttribute && el.hasAttribute('min') ? parseStrictNumber(el.getAttribute('min')) : null;
      var maxOnly = el.hasAttribute && el.hasAttribute('max') ? parseStrictNumber(el.getAttribute('max')) : null;
      if (minOnly !== null && maxOnly !== null) {
        return { min: minOnly, max: maxOnly, source: 'minMax', ambiguous: false };
      }
      if (minOnly !== null || maxOnly !== null) {
        return { min: minOnly, max: maxOnly, source: 'minMaxPartial', ambiguous: false };
      }
      if (el.hasAttribute && el.hasAttribute('data-min') && el.hasAttribute('data-max')) {
        var min2 = parseStrictNumber(el.getAttribute('data-min'));
        var max2 = parseStrictNumber(el.getAttribute('data-max'));
        if (min2 !== null && max2 !== null) {
          return { min: min2, max: max2, source: 'dataAttr', ambiguous: false };
        }
      }
      var ph = (el.getAttribute && el.getAttribute('placeholder')) || '';
      rangeRegex.lastIndex = 0;
      var m = rangeRegex.exec(ph);
      if (m !== null) {
        var min3 = parseStrictNumber(m[1]);
        var max3 = parseStrictNumber(m[2]);
        if (min3 !== null && max3 !== null) {
          if (hasConflictingRange(ph, m)) {
            return { min: min3, max: max3, source: 'placeholder', ambiguous: true };
          }
          return { min: min3, max: max3, source: 'placeholder', ambiguous: false };
        }
      }
      var container = el.closest ? el.closest('td, li, div.form-group, .question, tr') : null;
      if (container) {
        var text = container.textContent || '';
        rangeRegex.lastIndex = 0;
        var match1 = rangeRegex.exec(text);
        if (match1) {
          var min4 = parseStrictNumber(match1[1]);
          var max4 = parseStrictNumber(match1[2]);
          if (min4 !== null && max4 !== null) {
            if (hasConflictingRange(text, match1)) {
              return { min: min4, max: max4, source: 'text', ambiguous: true };
            }
            return { min: min4, max: max4, source: 'text', ambiguous: false };
          }
        }
      }
      return null;
    }
    function isSearchControlName(nameId) {
      return /(?:^|[_-])(search|kw|keyword|query)(?:$|[_-])/i.test(nameId || '');
    }
    function isPagerSelect(el, nameId) {
      if (el.classList && el.classList.contains('ui-pg-selbox')) return true;
      return /(?:^|[_-])(page|pager|pagesize|rows)(?:$|[_-])/i.test(nameId || '');
    }
    function isOptionalCommentField(el) {
      if (el.tagName && el.tagName.toLowerCase() === 'textarea') return true;
      if (el.isContentEditable) return true;
      var cell = el.closest ? el.closest('td, li, div.form-group') : null;
      if (cell) {
        var text = cell.textContent || '';
        if (cell.previousElementSibling && cell.previousElementSibling.textContent) {
          text += ' ' + cell.previousElementSibling.textContent;
        }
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
        var labelText = getLabelTextForControl(el);
        var container = el.closest ? el.closest('td, li, div.form-group, .question, tr') : null;
        var rawText = (labelText + ' ' + (container ? (container.textContent || '') : '')).replace(/\s+/g, '');
        var stripped = rawText.replace(/不是必填|非必填|选填/g, '');
        if (stripped.indexOf('必填') >= 0 || stripped.indexOf('*') >= 0 || stripped.indexOf('＊') >= 0) {
          return true;
        }
      } catch (e) {}
      return false;
    }
    function isPlaceholderOption(sel) {
      var val = String(sel.value == null ? '' : sel.value).trim();
      var optText = '';
      try {
        var idx = typeof sel.selectedIndex === 'number' ? sel.selectedIndex : -1;
        if (idx >= 0 && sel.options && sel.options[idx]) {
          optText = String(sel.options[idx].text || sel.options[idx].textContent || '').trim();
        }
      } catch (e) {}
      if (/^(请选择|please\s+select|select\b|--|——)/i.test(optText)) return true;
      if (val === '') return true;
      if (val === '-1' && !optText) return true;
      return false;
    }
    function readSelectValueDigest(sel) {
      try {
        if (sel.multiple && sel.options) {
          var picked = [];
          for (var i = 0; i < sel.options.length; i++) {
            if (sel.options[i].selected) {
              picked.push([i, String(sel.options[i].value == null ? '' : sel.options[i].value)]);
            }
          }
          return { multi: true, picked: picked };
        }
        var idx = typeof sel.selectedIndex === 'number' ? sel.selectedIndex : -1;
        return { multi: false, idx: idx, val: String(sel.value == null ? '' : sel.value) };
      } catch (e) {
        return { multi: false, idx: -1, val: String(sel.value == null ? '' : sel.value) };
      }
    }
    function readSelectDisplayText(sel) {
      try {
        if (sel.multiple && sel.options) {
          var out = [];
          for (var i = 0; i < sel.options.length; i++) {
            if (sel.options[i].selected) {
              out.push(String(sel.options[i].text || sel.options[i].textContent || sel.options[i].value || '').trim());
            }
          }
          return out.join('/');
        }
        var idx = typeof sel.selectedIndex === 'number' ? sel.selectedIndex : -1;
        if (idx >= 0 && sel.options && sel.options[idx]) {
          return String(sel.options[idx].text || sel.options[idx].textContent || sel.options[idx].value || '').trim();
        }
        return String(sel.value || '').trim();
      } catch (e) {
        return String(sel.value || '').trim();
      }
    }
    function extractScore(opt) {
      var candidates = [opt.getAttribute('data-dyf'), opt.getAttribute('data-score'), opt.getAttribute('data-fz')];
      for (var i = 0; i < candidates.length; i++) {
        var v = parseStrictNumber(candidates[i]);
        if (v !== null && v >= 0) return v;
      }
      return null;
    }
    function buildFormStateDigest(state) {
      var records = [];
      var radioKeys = Object.keys(state.radioGroups).sort();
      for (var i = 0; i < radioKeys.length; i++) {
        var k = radioKeys[i];
        var opts = state.radioGroups[k];
        var picked = null;
        for (var j = 0; j < opts.length; j++) {
          if (opts[j].checked) {
            picked = [
              isEffectivelyDisabled(opts[j]) ? 'dis' : 'on',
              j,
              String(opts[j].id || ''),
              String(opts[j].value == null ? '' : opts[j].value),
              extractScore(opts[j])
            ];
            break;
          }
        }
        records.push(['R', k, picked]);
      }
      var scoreSorted = state.scoreInputs.slice().sort(function(a, b) { return a.key < b.key ? -1 : (a.key > b.key ? 1 : 0); });
      for (var s = 0; s < scoreSorted.length; s++) {
        var si = scoreSorted[s];
        records.push(['I', si.key, String(si.el.value == null ? '' : si.el.value).trim()]);
      }
      var taSorted = state.textareas.slice().sort(function(a, b) { return a.key < b.key ? -1 : (a.key > b.key ? 1 : 0); });
      for (var t = 0; t < taSorted.length; t++) {
        var ta = taSorted[t];
        var tv = ta.isContentEditable ? (ta.el.textContent || '') : (ta.el.value || '');
        records.push(['T', ta.key, tv.trim()]);
      }
      var ocSorted = state.otherControls.slice().sort(function(a, b) { return a.key < b.key ? -1 : (a.key > b.key ? 1 : 0); });
      for (var u = 0; u < ocSorted.length; u++) {
        var oc = ocSorted[u];
        records.push(['O', oc.key, oc.value]);
      }
      return JSON.stringify(records);
    }
    function collectScopedFormState(rootWin) {
      var radioGroups = {};
      var scoreInputs = [];
      var textareas = [];
      var selectedSelects = [];
      var otherControls = [];
      var unknownControls = [];
      var invalidScoreInputs = [];
      var requiredEmptyComments = [];
      var optionalComments = [];
      var formRefs = [];

      traverseFramesWithScope(rootWin, 'top', function(doc, framePath) {
        var radios = doc.querySelectorAll('input[type="radio"]');
        for (var i = 0; i < radios.length; i++) {
          var r = radios[i];
          var formScope = getFormScope(r, doc, formRefs);
          var scopeKey = framePath + '|' + formScope;
          var name = r.name || r.id || ('__anon_' + i);
          var gKey = scopeKey + '|' + name;
          if (!radioGroups[gKey]) radioGroups[gKey] = [];
          radioGroups[gKey].push(r);
        }

        var tas = doc.querySelectorAll('textarea');
        for (var ti = 0; ti < tas.length; ti++) {
          var ta = tas[ti];
          if (isEffectivelyDisabled(ta) || ta.readOnly || !isVisible(ta)) continue;
          var taScope = framePath + '|' + getFormScope(ta, doc, formRefs);
          var taKey = taScope + '|' + safeStr(ta.name || ta.id || ('ta_' + ti));
          var taReq = isRequiredField(ta);
          textareas.push({ el: ta, key: taKey, isContentEditable: false, required: taReq });
          if (taReq) {
            if (!(ta.value || '').trim()) {
              requiredEmptyComments.push(getControlLabel(ta, '必填评语 #' + (ti + 1)));
            }
          } else {
            optionalComments.push(ta);
          }
        }

        var editables = doc.querySelectorAll('[contenteditable]');
        var editableSet = [];
        for (var ei = 0; ei < editables.length; ei++) {
          var ce = editables[ei];
          var ceAttr = String(ce.getAttribute ? (ce.getAttribute('contenteditable') || '') : '').toLowerCase().trim();
          if (ceAttr === 'false' || ceAttr === 'inherit') continue;
          if (isEffectivelyDisabled(ce) || !isVisible(ce)) continue;
          var nestedEditable = false;
          var ceParent = ce.parentElement;
          while (ceParent) {
            if (editableSet.indexOf(ceParent) >= 0) { nestedEditable = true; break; }
            ceParent = ceParent.parentElement;
          }
          if (nestedEditable) continue;
          editableSet.push(ce);
          var ceScope = framePath + '|' + getFormScope(ce, doc, formRefs);
          var ceKey = ceScope + '|' + safeStr(ce.id || ce.getAttribute('name') || ('ce_' + ei));
          var ceReq = isRequiredField(ce);
          textareas.push({ el: ce, key: ceKey, isContentEditable: true, required: ceReq });
          if (ceReq) {
            if (!(ce.textContent || '').trim()) {
              requiredEmptyComments.push(getControlLabel(ce, '必填评语 #' + (ei + 1)));
            }
          } else {
            optionalComments.push(ce);
          }
        }

        var inputs = doc.querySelectorAll('input:not([type="radio"]):not([type="checkbox"]):not([type="submit"]):not([type="button"]):not([type="hidden"])');
        for (var ii = 0; ii < inputs.length; ii++) {
          var inp = inputs[ii];
          if (inp.classList && inp.classList.contains('ui-pg-input')) continue;
          var type = ((inp.getAttribute && inp.getAttribute('type')) || '').toLowerCase();
          if (type === 'search' || type === 'password' || type === 'reset' || type === 'image') continue;
          var nameId = (inp.name || inp.id || '').toLowerCase();
          if (isSearchControlName(nameId)) continue;
          var inpScope = framePath + '|' + getFormScope(inp, doc, formRefs);
          var inpKey = inpScope + '|' + safeStr(inp.name || inp.id || ('inp_' + ii));

          if (type === 'file') {
            if (!isEffectivelyDisabled(inp) && isVisible(inp) && isRequiredField(inp)) {
              var fv = String(inp.value == null ? '' : inp.value).trim();
              otherControls.push({ key: inpKey, value: fv });
              if (!fv) {
                unknownControls.push('必填附件「' + getControlLabel(inp, '附件 #' + (ii + 1)) + '」需人工上传');
              }
            }
            continue;
          }

          if (type === 'range') {
            var rv = String(inp.value == null ? '' : inp.value);
            otherControls.push({ key: inpKey, value: rv });
            var moved = inp.defaultValue !== undefined && inp.defaultValue !== '' && rv !== String(inp.defaultValue);
            if (!isEffectivelyDisabled(inp) && isVisible(inp) && !moved) {
              unknownControls.push('滑块控件「' + getControlLabel(inp, '滑块 #' + (ii + 1)) + '」需人工设置');
            }
            continue;
          }

          if (isEffectivelyDisabled(inp) || inp.readOnly || !isVisible(inp)) continue;

          if (type !== 'text' && type !== 'number' && type !== 'tel' && type !== '') {
            var ov = String(inp.value == null ? '' : inp.value).trim();
            otherControls.push({ key: inpKey, value: ov });
            if (isRequiredField(inp) && !ov) {
              unknownControls.push('必填输入框「' + getControlLabel(inp, '输入框 #' + (ii + 1)) + '」需人工填写');
            }
            continue;
          }

          var rng = extractRange(inp);
          if (rng && !rng.ambiguous && rng.min !== null && rng.max !== null && rng.max > rng.min) {
            scoreInputs.push({ el: inp, key: inpKey, max: rng.max, min: rng.min });
            var curScoreStr = String(inp.value == null ? '' : inp.value).trim();
            if (curScoreStr !== '') {
              var parsedScore = parseStrictNumber(curScoreStr);
              if (parsedScore === null || parsedScore < rng.min || parsedScore > rng.max) {
                var lbl = getControlLabel(inp, '评分项 #' + (ii + 1));
                invalidScoreInputs.push(lbl);
                unknownControls.push('评分框「' + lbl + '」当前值 ' + curScoreStr + ' 超出范围 ' + rng.min + '–' + rng.max);
              }
            }
          } else if (rng && !rng.ambiguous && (rng.min !== null || rng.max !== null)) {
            var curBoundStr = String(inp.value == null ? '' : inp.value).trim();
            otherControls.push({ key: inpKey, value: curBoundStr });
            if (curBoundStr !== '') {
              var pb = parseStrictNumber(curBoundStr);
              var tooLow = rng.min !== null && (pb === null || pb < rng.min);
              var tooHigh = rng.max !== null && (pb === null || pb > rng.max);
              if (tooLow || tooHigh) {
                var lblB = getControlLabel(inp, '评分项 #' + (ii + 1));
                invalidScoreInputs.push(lblB);
                unknownControls.push('评分框「' + lblB + '」当前值 ' + curBoundStr + ' 不符合范围要求');
              }
            } else {
              unknownControls.push('未知评分框「' + getControlLabel(inp, '输入框 #' + (ii + 1)) + '」缺少完整分值范围');
            }
          } else if (rng && rng.ambiguous) {
            var ambVal = String(inp.value == null ? '' : inp.value).trim();
            otherControls.push({ key: inpKey, value: ambVal });
            unknownControls.push('评分框「' + getControlLabel(inp, '输入框 #' + (ii + 1)) + '」分值范围不明确，需人工确认');
          } else if (isOptionalCommentField(inp)) {
            var iReq = isRequiredField(inp);
            textareas.push({ el: inp, key: inpKey, isContentEditable: false, required: iReq });
            if (iReq) {
              if (!(inp.value || '').trim()) {
                requiredEmptyComments.push(getControlLabel(inp, '必填评语 #' + (ii + 1)));
              }
            } else {
              optionalComments.push(inp);
            }
          } else {
            var curVal = String(inp.value == null ? '' : inp.value).trim();
            otherControls.push({ key: inpKey, value: curVal });
            if (!curVal) {
              unknownControls.push('未知评分框「' + getControlLabel(inp, '输入框 #' + (ii + 1)) + '」缺少明确分值范围');
            }
          }
        }

        var selects = doc.querySelectorAll('select');
        for (var si = 0; si < selects.length; si++) {
          var sel = selects[si];
          if (isEffectivelyDisabled(sel) || !isVisible(sel)) continue;
          var selNameId = (sel.name || sel.id || '').toLowerCase();
          if (isSearchControlName(selNameId) || isPagerSelect(sel, selNameId)) continue;
          var selScope = framePath + '|' + getFormScope(sel, doc, formRefs);
          var selKey = selScope + '|' + safeStr(sel.name || sel.id || ('sel_' + si));
          otherControls.push({ key: selKey, value: readSelectValueDigest(sel) });
          if (isPlaceholderOption(sel)) {
            if (isRequiredField(sel)) {
              unknownControls.push('下拉框「' + getControlLabel(sel, '下拉项 #' + (si + 1)) + '」需人工选择');
            }
          } else {
            selectedSelects.push({
              label: getControlLabel(sel, '下拉项 #' + (si + 1)),
              valueText: readSelectDisplayText(sel)
            });
          }
        }

        var checks = doc.querySelectorAll('input[type="checkbox"]');
        for (var ci = 0; ci < checks.length; ci++) {
          var chk = checks[ci];
          if (isEffectivelyDisabled(chk) || !isVisible(chk)) continue;
          var chkScope = framePath + '|' + getFormScope(chk, doc, formRefs);
          var chkKey = chkScope + '|' + safeStr(chk.name || chk.id || ('chk_' + ci));
          otherControls.push({ key: chkKey, value: [chk.checked ? 1 : 0, String(chk.value == null ? '' : chk.value)] });
          if (isRequiredField(chk) && !chk.checked) {
            unknownControls.push('必填复选框「' + getControlLabel(chk, '复选框 #' + (ci + 1)) + '」需人工勾选');
          }
        }

        var ariaWidgets = doc.querySelectorAll('[role="radiogroup"], [role="slider"], [role="radio"], [role="checkbox"], [role="switch"], [role="combobox"], [role="listbox"], [role="textbox"]');
        for (var ai = 0; ai < ariaWidgets.length; ai++) {
          var aw = ariaWidgets[ai];
          if (isEffectivelyDisabled(aw) || !isVisible(aw)) continue;
          var hasNative = aw.querySelector && aw.querySelector('input, select, textarea');
          if (hasNative) continue;
          var role = String(aw.getAttribute('role') || '').toLowerCase();
          var awScope = framePath + '|' + getFormScope(aw, doc, formRefs);
          var awKey = awScope + '|aria_' + role + '_' + safeStr(aw.id || ai);
          var ariaChecked = aw.getAttribute('aria-checked');
          var awVal = String(aw.getAttribute('aria-valuenow') || ariaChecked || aw.textContent || '').trim();
          otherControls.push({ key: awKey, value: awVal });
          if (role === 'radiogroup' || role === 'slider' || role === 'radio') {
            unknownControls.push('自定义控件「' + getControlLabel(aw, role + ' #' + (ai + 1)) + '」暂不支持自动填写，需人工处理');
          } else if ((role === 'checkbox' || role === 'switch') && isRequiredField(aw) && ariaChecked !== 'true') {
            unknownControls.push('必填自定义勾选「' + getControlLabel(aw, role + ' #' + (ai + 1)) + '」需人工勾选');
          } else if ((role === 'combobox' || role === 'listbox' || role === 'textbox') && isRequiredField(aw)) {
            if (!awVal || /^(请选择|please\s+select|select\b|--|——)/i.test(awVal)) {
              unknownControls.push('必填自定义控件「' + getControlLabel(aw, role + ' #' + (ai + 1)) + '」需人工填写');
            }
          }
        }
      }, true);

      return {
        radioGroups: radioGroups,
        scoreInputs: scoreInputs,
        textareas: textareas,
        selectedSelects: selectedSelects,
        otherControls: otherControls,
        unknownControls: unknownControls,
        invalidScoreInputs: invalidScoreInputs,
        requiredEmptyComments: requiredEmptyComments,
        optionalComments: optionalComments
      };
    }
''';

String buildProbeScript() {
  return '''
(function () {
  'use strict';
  try {
    $sharedEvaluationDomHelpers
    var MAX_TEXT_SAMPLE = 300;

    var bodyParts = [];
    var allRadios = [];
    var allScoreInputs = [];
    var textareaCount = 0;
    var optionalCommentCount = 0;
    var allForms = [];
    var allButtons = [];
    var possibleCourseRows = [];
    var hasLoginForm = false;
    var hasAccessDeniedText = false;
    var formRefs = [];

    traverseFramesWithScope(window, 'top', function(doc, framePath) {
      try {
        if (doc.body && doc.body.innerText) {
          bodyParts.push(doc.body.innerText);
        }
      } catch (e) {}

      if (!hasAccessDeniedText) {
        try {
          var tTitle = (doc.title || '').toLowerCase();
          if (tTitle.indexOf('无权限') >= 0 || tTitle.indexOf('禁止访问') >= 0 ||
              tTitle.indexOf('access denied') >= 0 || tTitle.indexOf('forbidden') >= 0) {
            hasAccessDeniedText = true;
          }
          if (!hasAccessDeniedText) {
            var errs = doc.querySelectorAll('.error-page, .error-message, #error, .alert-danger');
            for (var ei = 0; ei < errs.length; ei++) {
              var et = (errs[ei].textContent || '').toLowerCase();
              if (et.indexOf('无权限') >= 0 || et.indexOf('禁止访问') >= 0 || et.indexOf('access denied') >= 0) {
                hasAccessDeniedText = true; break;
              }
            }
          }
        } catch (e) {}
      }

      if (!hasLoginForm) {
        try {
          var pwds = doc.querySelectorAll('input[type="password"]');
          if (pwds.length > 0) {
            hasLoginForm = true;
          } else {
            var tInputs = doc.querySelectorAll('input[type="text"]');
            var hasUser = false, hasPwd = false;
            for (var li = 0; li < tInputs.length; li++) {
              var ph = (tInputs[li].placeholder || '').toLowerCase();
              var nm = (tInputs[li].name || '').toLowerCase();
              var id = (tInputs[li].id || '').toLowerCase();
              var combined = ph + ' ' + nm + ' ' + id;
              if (combined.indexOf('用户') >= 0 || combined.indexOf('学号') >= 0 ||
                  combined.indexOf('username') >= 0 || combined.indexOf('account') >= 0) {
                hasUser = true;
              }
              if (combined.indexOf('密码') >= 0 || combined.indexOf('password') >= 0) {
                hasPwd = true;
              }
            }
            if (hasUser && hasPwd) hasLoginForm = true;
          }
        } catch (e) {}
      }

      var radios = doc.querySelectorAll('input[type="radio"]');
      for (var i = 0; i < radios.length; i++) {
        var r = radios[i];
        var formScope = getFormScope(r, doc, formRefs);
        allRadios.push({
          name: safeStr(r.name),
          id: safeStr(r.id),
          value: safeStr(r.value),
          className: safeStr(r.className),
          data_dyf: safeStr(r.getAttribute('data-dyf')),
          data_score: safeStr(r.getAttribute('data-score')),
          data_fz: safeStr(r.getAttribute('data-fz')),
          checked: !!r.checked,
          disabled: isEffectivelyDisabled(r),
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
        if (isSearchControlName(nameId)) continue;

        var visible = isVisible(inp);
        var disabled = isEffectivelyDisabled(inp);
        var rng = extractRange(inp);
        var skipReason = null;
        var isOptionalComment = false;

        if (rng && !rng.ambiguous && rng.min !== null && rng.max !== null && rng.max > rng.min) {
          // valid range
        } else if (isOptionalCommentField(inp)) {
          if (!isRequiredField(inp)) optionalCommentCount++;
          continue;
        } else {
          if (!visible) skipReason = 'invisible';
          else if (disabled) skipReason = 'disabled';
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
          disabled: disabled,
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

    var fullBody = bodyParts.join('\\n');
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
    var hasMaintenanceText = bodyContainsAny([
      '系统维护','正在维护','暂未开放','系统升级'
    ]);
    var hasAlreadyEvaluatedText = bodyContainsAny([
      '已评价','已完成','已提交','查看评价'
    ]);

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
          if (!s.disabled && !s.readOnly && s.isVisible && !s.rangeIsAmbiguous && s.minScore !== null && s.maxScore !== null && s.maxScore > s.minScore) {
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
      hasLoginForm: hasLoginForm,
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

String buildFillScript({int opSeq = 0}) {
  return '''
(function () {
  'use strict';
  try {
    $sharedEvaluationDomHelpers
    var fillOpSeq = $opSeq;
    if (fillOpSeq > 0) {
      window.__syluEvalLastSeenSeq = Math.max(window.__syluEvalLastSeenSeq || 0, fillOpSeq);
    }
    if (isOpCancelled(fillOpSeq)) {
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
        warnings: ['操作已取消'],
        error: '操作已取消'
      });
    }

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
    var unresolvedScoreInputs = state.invalidScoreInputs.slice();
    var unknownControls = state.unknownControls.slice();
    var warnings = [];

    for (var g3 = 0; g3 < keys.length; g3++) {
      var key = keys[g3];
      var opts = groups[key];
      var allDisabled = true;
      for (var di = 0; di < opts.length; di++) {
        if (!isEffectivelyDisabled(opts[di])) {
          allDisabled = false;
          break;
        }
      }
      if (allDisabled) continue;

      radioTotalGroups++;

      // Preserve any score option the user already selected (even if the radio input is CSS-hidden).
      var alreadyDone = false;
      for (var ai = 0; ai < opts.length; ai++) {
        if (opts[ai].checked && !isEffectivelyDisabled(opts[ai])) {
          alreadyDone = true; break;
        }
      }
      if (alreadyDone) {
        radioCompletedGroups++;
        continue;
      }

      var enabledOpts = [];
      for (var ej = 0; ej < opts.length; ej++) {
        if (!isEffectivelyDisabled(opts[ej]) && isVisible(opts[ej])) {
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
        try { best.click(); } catch (e) {}
        if (!best.checked) {
          unresolvedRadioGroups.push(safeStr(key));
          warnings.push('Group "' + safeStr(key) + '": click did not select option');
          continue;
        }
        var elWin = (best.ownerDocument && best.ownerDocument.defaultView) || window;
        try { best.dispatchEvent(new elWin.Event('input', { bubbles: true })); } catch (e) {
          try { best.dispatchEvent(new Event('input', { bubbles: true })); } catch (_) {}
        }
        try { best.dispatchEvent(new elWin.Event('change', { bubbles: true })); } catch (e) {
          try { best.dispatchEvent(new Event('change', { bubbles: true })); } catch (_) {}
        }
        var jq = elWin.jQuery || (typeof jQuery !== 'undefined' ? jQuery : null);
        if (jq && jq.fn) {
          try { jq(best).trigger('change'); } catch (e) {}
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
      var curStr = String(inp.value == null ? '' : inp.value).trim();
      // Preserve any score the user already typed; only count valid in-range numbers as completed.
      if (curStr !== '') {
        var existing = parseStrictNumber(curStr);
        if (existing !== null && existing >= item.min && existing <= item.max) {
          scoreInputCompletedCount++;
        } else {
          warnings.push('评分项 #' + (i + 1) + ' 已有值 "' + curStr + '" 不在允许范围 ' + item.min + '–' + item.max + ' 内，已保留原值');
        }
        continue;
      }
      var valStr = String(item.max);
      var iWin = (inp.ownerDocument && inp.ownerDocument.defaultView) || window;
      var InputCtor = (iWin && iWin.HTMLInputElement) || (typeof HTMLInputElement !== 'undefined' ? HTMLInputElement : null);
      var setter = InputCtor && InputCtor.prototype ? Object.getOwnPropertyDescriptor(InputCtor.prototype, 'value') : null;
      if (setter && setter.set) {
        try { setter.set.call(inp, valStr); } catch (e) { inp.value = valStr; }
      } else {
        inp.value = valStr;
      }

      try { inp.dispatchEvent(new iWin.Event('input', { bubbles: true })); } catch (e) {
        try { inp.dispatchEvent(new Event('input', { bubbles: true })); } catch (_) {}
      }
      try { inp.dispatchEvent(new iWin.Event('change', { bubbles: true })); } catch (e) {
        try { inp.dispatchEvent(new Event('change', { bubbles: true })); } catch (_) {}
      }

      var ijq = iWin.jQuery || (typeof jQuery !== 'undefined' ? jQuery : null);
      if (inp.value !== valStr && ijq && ijq.fn) {
        try {
          ijq(inp).val(valStr).trigger('input').trigger('change');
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

    var optionalCommentCount = state.optionalComments.length;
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
    $sharedEvaluationDomHelpers

    var identity = readActiveRowIdentity(window);
    var state = collectScopedFormState(window);
    var keys = Object.keys(state.radioGroups);
    var radioChecked = 0;
    var radioTotalActive = 0;
    var maxCount = 0;
    var nonMaxRadios = [];
    var unknownControls = state.unknownControls.slice();

    for (var i = 0; i < keys.length; i++) {
      var opts = state.radioGroups[keys[i]];
      var allDisabled = true;
      for (var di = 0; di < opts.length; di++) {
        if (!isEffectivelyDisabled(opts[di])) {
          allDisabled = false;
          break;
        }
      }
      if (allDisabled) continue;
      radioTotalActive++;

      var checkedOpt = null;
      var bestScore = null;
      var hasScoreAttr = false;
      for (var j = 0; j < opts.length; j++) {
        var o = opts[j];
        var sc = extractScore(o);
        if (sc !== null) {
          hasScoreAttr = true;
          if (!isEffectivelyDisabled(o) && isVisible(o) && (bestScore === null || sc > bestScore)) {
            bestScore = sc;
          }
        }
        if (o.checked && !isEffectivelyDisabled(o)) checkedOpt = o;
      }
      if (checkedOpt) {
        radioChecked++;
        var picked = extractScore(checkedOpt);
        if (picked !== null && (bestScore === null || picked >= bestScore)) {
          maxCount++;
        } else {
          var qLabel = getControlLabel(checkedOpt, keys[i]);
          nonMaxRadios.push(qLabel.substring(0, 24) + ':' + (picked !== null ? (bestScore !== null ? picked + '/' + bestScore : String(picked)) : safeStr(checkedOpt.value || '已选')));
        }
      } else {
        unknownControls.push(hasScoreAttr
            ? ('单选组「' + safeStr(keys[i]) + '」尚未选择')
            : ('单选组「' + safeStr(keys[i]) + '」缺少分值属性，需人工选择'));
      }
    }

    var scoreFilled = 0;
    var scoreParts = [];
    for (var s = 0; s < state.scoreInputs.length; s++) {
      var si = state.scoreInputs[s];
      var v = String(si.el.value == null ? '' : si.el.value).trim();
      if (v) {
        var parsed = parseStrictNumber(v);
        if (parsed !== null && parsed >= si.min && parsed <= si.max) {
          scoreFilled++;
        }
        scoreParts.push((s + 1) + ':' + v + '/' + si.max);
      }
    }

    var commentPreviews = [];
    var filledComments = 0;
    for (var t = 0; t < state.textareas.length; t++) {
      var ta = state.textareas[t];
      var txt = (ta.isContentEditable ? (ta.el.textContent || '') : (ta.el.value || '')).replace(/\\s+/g, ' ').trim();
      if (txt) {
        filledComments++;
        commentPreviews.push(txt.length > 40 ? txt.substring(0, 40) + '…' : txt);
      }
    }

    var summaryParts = [];
    if (radioTotalActive > 0) {
      var radioLine = '单选 ' + radioChecked + '/' + radioTotalActive + ' 项（满分 ' + maxCount + ' 项）';
      if (nonMaxRadios.length > 0) {
        radioLine += '，非满分: ' + nonMaxRadios.join('、');
      }
      summaryParts.push(radioLine);
    }
    if (state.scoreInputs.length > 0) {
      summaryParts.push('打分 ' + scoreFilled + '/' + state.scoreInputs.length + ' 项' + (scoreParts.length > 0 ? ' [' + scoreParts.join(', ') + ']' : ''));
    }
    if (state.selectedSelects.length > 0) {
      var selParts = [];
      for (var sl = 0; sl < state.selectedSelects.length; sl++) {
        selParts.push(state.selectedSelects[sl].label.substring(0, 16) + ':' + state.selectedSelects[sl].valueText);
      }
      summaryParts.push('下拉 ' + selParts.join('、'));
    }
    if (state.textareas.length > 0) {
      summaryParts.push(filledComments > 0 ? ('评语 ' + filledComments + ' 项: 「' + commentPreviews.join('」「') + '」') : '未填评语');
    }

    return JSON.stringify({
      rowId: identity.rowId,
      fingerprint: identity.fingerprint,
      matchCount: identity.matchCount,
      radioTotalGroups: radioTotalActive,
      radioCheckedGroups: radioChecked,
      scoreInputCount: state.scoreInputs.length,
      scoreInputFilledCount: scoreFilled,
      commentCount: state.textareas.length,
      filledCommentCount: filledComments,
      unknownControls: unknownControls,
      requiredEmptyComments: state.requiredEmptyComments,
      formDigest: buildFormStateDigest(state),
      summaryText: summaryParts.join('；') || '无识别到的评分项'
    });
  } catch (e) {
    return JSON.stringify({ error: 'Form summary error: ' + (e.message || String(e)) });
  }
})();
''';
}
