library;

import 'dart:convert';
import '../evaluation_script_builder.dart';

/// Selects a specific row by its rowId using a native click, falling back to
/// jqGrid's API only when the row does not become highlighted.
String buildSelectNextPendingScript(String rowId) {
  final encodedRowId = jsonEncode(rowId);
  return '''
(function () {
  'use strict';
  try {
    $evaluationOriginGuardJs
    var rowId = $encodedRowId;
    var table = document.querySelector('table.ui-jqgrid-btable');
    if (!table) return JSON.stringify({ error: 'table not found' });

    var row = document.getElementById(rowId);
    if (!row) return JSON.stringify({ error: 'row not found' });

    try { row.scrollIntoView({ block: 'center' }); } catch (e) {}

    row.click();

    if (!row.classList.contains('ui-state-highlight') &&
        typeof jQuery !== 'undefined' && jQuery.fn && jQuery.fn.jqGrid) {
      try {
        jQuery(table).jqGrid('setSelection', rowId, true);
      } catch (e) {}
    }

    return JSON.stringify({ success: true, method: 'click_first' });
  } catch (e) {
    return JSON.stringify({ error: String(e) });
  }
})();
''';
}

/// Script to jump back to page 1 in the jqGrid pager.
String buildGoToFirstPageScript() {
  return '''
(function () {
  'use strict';
  try {
    $evaluationOriginGuardJs
    var candidates = document.querySelectorAll('.ui-pg-button[id^="first_"], [title="第一页"], .ui-icon-seek-first');
    for (var i = 0; i < candidates.length; i++) {
      var c = candidates[i];
      var btn = c.closest ? (c.closest('.ui-pg-button') || c) : c;
      if (btn && !btn.classList.contains('ui-state-disabled')) {
        btn.click();
        return JSON.stringify({ success: true });
      }
    }
    return JSON.stringify({ error: '找不到第一页按钮或已在第一页' });
  } catch (e) {
    return JSON.stringify({ error: String(e) });
  }
})();
''';
}

/// Script to trigger "Next Page" in the jqGrid pager.
String buildGoToNextPageScript() {
  return '''
(function () {
  'use strict';
  try {
    $evaluationOriginGuardJs
    function findNextBtn() {
      var candidates = document.querySelectorAll('.ui-pg-button[id^="next_"], [title="下一页"], .ui-icon-seek-next');
      for (var i = 0; i < candidates.length; i++) {
        var c = candidates[i];
        var btn = c.closest ? (c.closest('.ui-pg-button') || c) : c;
        if (btn && !btn.classList.contains('ui-state-disabled')) {
          return btn;
        }
      }
      return null;
    }

    var target = findNextBtn();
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
