library;

import '../evaluation_script_builder.dart';

/// JavaScript to read the current state of the jqGrid list of evaluations.
String buildGetEvaluationListScript() {
  return '''
(function () {
  'use strict';
  try {
    $evaluationOriginGuardJs
    function traverseDocs(win, cb) {
      var doc = null;
      try { doc = win.document; } catch (e) { return; }
      if (doc) { try { cb(doc); } catch (e) {} }
      try {
        var frames = win.frames || [];
        for (var fi = 0; fi < frames.length; fi++) {
          traverseDocs(frames[fi], cb);
        }
      } catch (e) {}
    }
    var listDoc = null;
    var table = null;
    traverseDocs(window, function(doc) {
      if (table) return;
      var t = doc.querySelector && doc.querySelector('table.ui-jqgrid-btable');
      if (t) { listDoc = doc; table = t; }
    });
    if (!table || !listDoc) {
      return JSON.stringify({ error: '未找到评价列表表格', items: [] });
    }

    var headerCells = listDoc.querySelectorAll('.ui-jqgrid-htable th');
    var statusColIndex = -1;
    var courseColIndex = -1;
    var teacherColIndex = -1;

    for (var i = 0; i < headerCells.length; i++) {
      var ht = (headerCells[i].textContent || '').replace(/\\s+/g, '');
      if (statusColIndex === -1 && ht.indexOf('状态') >= 0) statusColIndex = i;
      if (courseColIndex === -1 && ht.indexOf('课程') >= 0) courseColIndex = i;
      if (teacherColIndex === -1 && ht.indexOf('教师') >= 0) teacherColIndex = i;
    }

    if (statusColIndex === -1) {
      return JSON.stringify({ error: '未找到评价状态列，无法识别课程状态', items: [] });
    }

    var items = [];
    var rows = table.querySelectorAll('tr.jqgrow');
    var currentPage = 1;
    var pageInput = listDoc.querySelector('.ui-pg-input');
    if (pageInput) {
      currentPage = parseInt(pageInput.value, 10) || 1;
    }

    var totalPages = null;
    var totalEl = listDoc.querySelector('[id^="sp_1_"]');
    if (totalEl) {
      var tp = parseInt((totalEl.textContent || '').replace(/[^0-9]/g, ''), 10);
      if (!isNaN(tp) && tp > 0) totalPages = tp;
    }

    var nextEnabled = false;
    var nextBtn = null;
    var nextCandidates = listDoc.querySelectorAll('.ui-pg-button[id^="next_"], [title="下一页"], .ui-icon-seek-next');
    for (var n = 0; n < nextCandidates.length; n++) {
      var btn = nextCandidates[n].closest ? (nextCandidates[n].closest('.ui-pg-button') || nextCandidates[n]) : nextCandidates[n];
      if (btn) {
        nextBtn = btn;
        if (!btn.classList.contains('ui-state-disabled')) {
          nextEnabled = true;
          break;
        }
      }
    }

    for (var i = 0; i < rows.length; i++) {
      var row = rows[i];
      var rowId = row.getAttribute('id') || '';
      var cells = row.querySelectorAll('td');

      var statusText = '';
      if (statusColIndex < cells.length) {
        statusText = cells[statusColIndex].textContent || '';
      }

      var fingerprint = rowId;
      if (courseColIndex >= 0 && courseColIndex < cells.length) {
        fingerprint += '|' + (cells[courseColIndex].textContent || '').trim();
      }
      if (teacherColIndex >= 0 && teacherColIndex < cells.length) {
        fingerprint += '|' + (cells[teacherColIndex].textContent || '').trim();
      }

      var isSelected = row.classList.contains('ui-state-highlight');

      items.push({
        safeId: 'row_' + i,
        rowId: rowId,
        fingerprint: fingerprint.substring(0, 100),
        selected: isSelected,
        status: statusText.trim(),
        page: currentPage
      });
    }

    return JSON.stringify({
      page: currentPage,
      totalPages: totalPages,
      hasNextButton: nextBtn !== null,
      nextEnabled: nextEnabled,
      items: items
    });
  } catch (e) {
    return JSON.stringify({ error: String(e), items: [] });
  }
})();
''';
}
