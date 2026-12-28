library;

import 'dart:convert';
import '../evaluation_script_builder.dart';

/// Selects a specific row strictly inside the unambiguous active jqGrid table.
String buildSelectNextPendingScript(
  String rowId, {
  String expectedFingerprint = '',
  int opSeq = 0,
}) {
  final encodedRowId = jsonEncode(rowId);
  final encodedExpectedFp = jsonEncode(expectedFingerprint);
  return '''
(function () {
  'use strict';
  try {
    $evaluationOriginGuardJs
    $sharedEvaluationDomHelpers
    var opSeq = $opSeq;
    if (opSeq > 0) {
      window.__syluEvalLastSeenSeq = Math.max(window.__syluEvalLastSeenSeq || 0, opSeq);
    }
    if (isOpCancelled(opSeq)) {
      return JSON.stringify({ error: '操作已取消', cancelled: true });
    }

    var rowId = $encodedRowId;
    var expectedFingerprint = $encodedExpectedFp;
    var scope = findActiveListScope(window);
    if (scope.error) {
      return JSON.stringify({ error: scope.error });
    }

    var foundTable = scope.table;
    var foundWin = scope.win;
    var container = scope.container;
    var cols = readHeaderIndices(container);

    if (!rowId) {
      return JSON.stringify({ error: '目标课程行标识为空，已取消选择' });
    }
    var matchedRows = [];
    var rows = foundTable.querySelectorAll ? foundTable.querySelectorAll('tr.jqgrow') : [];
    for (var i = 0; i < rows.length; i++) {
      var r = rows[i];
      if ((r.getAttribute ? r.getAttribute('id') : '') === rowId) {
        matchedRows.push(r);
      }
    }
    if (matchedRows.length === 0 && scope.doc.getElementById) {
      var byId = scope.doc.getElementById(rowId);
      if (byId && (!foundTable.contains || foundTable.contains(byId))) {
        matchedRows.push(byId);
      }
    }
    if (matchedRows.length !== 1) {
      return JSON.stringify({ error: matchedRows.length === 0 ? 'table or row not found' : '目标课程行不唯一，已取消选择' });
    }
    var foundRow = matchedRows[0];
    if (!isElementVisible(foundRow) || isEffectivelyDisabled(foundRow)) {
      return JSON.stringify({ error: '目标课程行不可见或已禁用，已取消选择' });
    }
    if (expectedFingerprint) {
      var rec = buildRowRecord(foundRow, cols);
      if (rec.fingerprint !== expectedFingerprint) {
        return JSON.stringify({ error: '目标课程行内容已变化，已取消选择' });
      }
    }

    try { foundRow.scrollIntoView({ block: 'center' }); } catch (e) {}

    foundRow.click();

    var jq = (foundWin && foundWin.jQuery) || (typeof jQuery !== 'undefined' ? jQuery : null);
    if ((!foundRow.classList || !foundRow.classList.contains('ui-state-highlight')) && jq && jq.fn && jq.fn.jqGrid) {
      try {
        jq(foundTable).jqGrid('setSelection', rowId, true);
      } catch (e) {}
    }

    return JSON.stringify({ success: true, method: 'click_first' });
  } catch (e) {
    return JSON.stringify({ error: String(e) });
  }
})();
''';
}

/// Script to jump back to page 1 in the active jqGrid table's own pager.
String buildGoToFirstPageScript({int opSeq = 0}) {
  return '''
(function () {
  'use strict';
  try {
    $evaluationOriginGuardJs
    $sharedEvaluationDomHelpers
    var firstOpSeq = $opSeq;
    if (firstOpSeq > 0) {
      window.__syluEvalLastSeenSeq = Math.max(window.__syluEvalLastSeenSeq || 0, firstOpSeq);
    }
    if (isOpCancelled(firstOpSeq)) {
      return JSON.stringify({ error: '操作已取消', cancelled: true });
    }

    var scope = findActiveListScope(window);
    if (scope.error) {
      return JSON.stringify({ error: scope.error });
    }
    var container = scope.container;
    var candidates = container.querySelectorAll
      ? container.querySelectorAll('.ui-pg-button[id^="first_"], [title="第一页"], .ui-icon-seek-first')
      : [];
    var target = null;
    for (var i = 0; i < candidates.length; i++) {
      var c = candidates[i];
      var btn = c.closest ? (c.closest('.ui-pg-button') || c) : c;
      if (btn && isElementVisible(btn) && !isEffectivelyDisabled(btn) && (!btn.classList || !btn.classList.contains('ui-state-disabled'))) {
        target = btn;
        break;
      }
    }
    if (!target) {
      return JSON.stringify({ error: '找不到第一页按钮或已在第一页' });
    }
    target.click();
    return JSON.stringify({ success: true });
  } catch (e) {
    return JSON.stringify({ error: String(e) });
  }
})();
''';
}

/// Script to trigger "Next Page" in the active jqGrid table's own pager.
String buildGoToNextPageScript({int opSeq = 0}) {
  return '''
(function () {
  'use strict';
  try {
    $evaluationOriginGuardJs
    $sharedEvaluationDomHelpers
    var nextOpSeq = $opSeq;
    if (nextOpSeq > 0) {
      window.__syluEvalLastSeenSeq = Math.max(window.__syluEvalLastSeenSeq || 0, nextOpSeq);
    }
    if (isOpCancelled(nextOpSeq)) {
      return JSON.stringify({ error: '操作已取消', cancelled: true });
    }

    var scope = findActiveListScope(window);
    if (scope.error) {
      return JSON.stringify({ error: scope.error });
    }
    var container = scope.container;
    var candidates = container.querySelectorAll
      ? container.querySelectorAll('.ui-pg-button[id^="next_"], [title="下一页"], .ui-icon-seek-next')
      : [];
    var target = null;
    for (var i = 0; i < candidates.length; i++) {
      var c = candidates[i];
      var btn = c.closest ? (c.closest('.ui-pg-button') || c) : c;
      if (btn && isElementVisible(btn) && !isEffectivelyDisabled(btn) && (!btn.classList || !btn.classList.contains('ui-state-disabled'))) {
        target = btn;
        break;
      }
    }
    if (!target) {
      return JSON.stringify({ error: '已到达最后一页或找不到下一页按钮' });
    }

    target.click();
    return JSON.stringify({ success: true });
  } catch (e) {
    return JSON.stringify({ error: String(e) });
  }
})();
''';
}
