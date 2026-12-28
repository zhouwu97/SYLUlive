library;

import '../evaluation_script_builder.dart';

/// JavaScript to read the current state of the unambiguous active jqGrid list of evaluations.
String buildGetEvaluationListScript() {
  return '''
(function () {
  'use strict';
  try {
    $evaluationOriginGuardJs
    $sharedEvaluationDomHelpers

    var scope = findActiveListScope(window);
    if (scope.error) {
      return JSON.stringify({ error: scope.error, items: [] });
    }
    var listDoc = scope.doc;
    var table = scope.table;
    var container = scope.container;

    var cols = readHeaderIndices(container);
    if (cols.statusAmbiguous) {
      return JSON.stringify({ error: '检测到多个状态列，无法确定课程状态', items: [] });
    }
    if (cols.status === -1) {
      return JSON.stringify({ error: '未找到评价状态列，无法识别课程状态', items: [] });
    }

    var pageInput = container.querySelector ? container.querySelector('.ui-pg-input') : null;
    if (!pageInput && container === listDoc && listDoc.querySelector) {
      pageInput = listDoc.querySelector('.ui-pg-input');
    }
    var currentPage = null;
    if (pageInput) {
      var parsedPage = parseStrictNumber(pageInput.value);
      if (parsedPage !== null && parsedPage >= 1 && Math.floor(parsedPage) === parsedPage) {
        currentPage = parsedPage;
      }
    }

    var totalPages = null;
    var totalEl = container.querySelector ? container.querySelector('[id^="sp_1_"]') : null;
    if (!totalEl && container === listDoc && listDoc.querySelector) {
      totalEl = listDoc.querySelector('[id^="sp_1_"]');
    }
    if (totalEl) {
      var rawTotal = String(totalEl.textContent || '').trim();
      var pageMatch = /共\\s*(\\d+)\\s*页/.exec(rawTotal);
      if (pageMatch) {
        var tp1 = parseInt(pageMatch[1], 10);
        if (!isNaN(tp1) && tp1 > 0) totalPages = tp1;
      } else if (/^\\d+\$/.test(rawTotal)) {
        var tp2 = parseInt(rawTotal, 10);
        if (!isNaN(tp2) && tp2 > 0) totalPages = tp2;
      }
    }

    var nextEnabled = false;
    var nextBtn = null;
    var nextCandidates = container.querySelectorAll
      ? container.querySelectorAll('.ui-pg-button[id^="next_"], [title="下一页"], .ui-icon-seek-next')
      : [];
    for (var n = 0; n < nextCandidates.length; n++) {
      var btn = nextCandidates[n].closest ? (nextCandidates[n].closest('.ui-pg-button') || nextCandidates[n]) : nextCandidates[n];
      if (btn && isElementVisible(btn)) {
        nextBtn = btn;
        if (!isEffectivelyDisabled(btn) && (!btn.classList || !btn.classList.contains('ui-state-disabled'))) {
          nextEnabled = true;
          break;
        }
      }
    }

    var items = [];
    var rows = table.querySelectorAll ? table.querySelectorAll('tr.jqgrow') : [];
    for (var i = 0; i < rows.length; i++) {
      var row = rows[i];
      var rec = buildRowRecord(row, cols);
      var isSelected = !!(row.classList && row.classList.contains('ui-state-highlight'));

      items.push({
        safeId: 'row_' + i,
        rowId: rec.rowId,
        fingerprint: rec.fingerprint,
        selected: isSelected,
        status: rec.rowStatus || '',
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
