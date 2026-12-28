library;

import 'dart:convert';
import '../evaluation_script_builder.dart';

const String _traverseDocsJs = r'''
    function traverseDocs(win, cb) {
      var doc = null;
      try { doc = win.document; } catch (e) { return; }
      if (doc) { try { cb(doc, win); } catch (e) {} }
      try {
        var frames = win.frames || [];
        for (var fi = 0; fi < frames.length; fi++) {
          traverseDocs(frames[fi], cb);
        }
      } catch (e) {}
    }
''';

/// Selects a specific row by its rowId across top document and same-origin iframes.
String buildSelectNextPendingScript(String rowId) {
  final encodedRowId = jsonEncode(rowId);
  return '''
(function () {
  'use strict';
  try {
    $evaluationOriginGuardJs
    $_traverseDocsJs
    var rowId = $encodedRowId;
    var foundDoc = null;
    var foundTable = null;
    var foundRow = null;
    var foundWin = null;
    traverseDocs(window, function(doc, win) {
      if (foundRow) return;
      var table = doc.querySelector && doc.querySelector('table.ui-jqgrid-btable');
      if (!table) return;
      var row = doc.getElementById ? doc.getElementById(rowId) : null;
      if (row) {
        foundDoc = doc;
        foundTable = table;
        foundRow = row;
        foundWin = win;
      }
    });
    if (!foundDoc || !foundTable) return JSON.stringify({ error: 'table or row not found' });

    try { foundRow.scrollIntoView({ block: 'center' }); } catch (e) {}

    foundRow.click();

    var jq = (foundWin && foundWin.jQuery) || (typeof jQuery !== 'undefined' ? jQuery : null);
    if (!foundRow.classList.contains('ui-state-highlight') && jq && jq.fn && jq.fn.jqGrid) {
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

/// Script to jump back to page 1 in the jqGrid pager (supports same-origin iframes).
String buildGoToFirstPageScript() {
  return '''
(function () {
  'use strict';
  try {
    $evaluationOriginGuardJs
    $_traverseDocsJs
    var target = null;
    traverseDocs(window, function(doc) {
      if (target) return;
      var candidates = doc.querySelectorAll('.ui-pg-button[id^="first_"], [title="第一页"], .ui-icon-seek-first');
      for (var i = 0; i < candidates.length; i++) {
        var c = candidates[i];
        var btn = c.closest ? (c.closest('.ui-pg-button') || c) : c;
        if (btn && !btn.classList.contains('ui-state-disabled')) {
          target = btn;
          return;
        }
      }
    });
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

/// Script to trigger "Next Page" in the jqGrid pager (supports same-origin iframes).
String buildGoToNextPageScript() {
  return '''
(function () {
  'use strict';
  try {
    $evaluationOriginGuardJs
    $_traverseDocsJs
    var target = null;
    traverseDocs(window, function(doc) {
      if (target) return;
      var candidates = doc.querySelectorAll('.ui-pg-button[id^="next_"], [title="下一页"], .ui-icon-seek-next');
      for (var i = 0; i < candidates.length; i++) {
        var c = candidates[i];
        var btn = c.closest ? (c.closest('.ui-pg-button') || c) : c;
        if (btn && !btn.classList.contains('ui-state-disabled')) {
          target = btn;
          return;
        }
      }
    });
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
