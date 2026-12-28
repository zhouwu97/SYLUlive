import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:shenliyuan/features/campus_data/evaluation/evaluation_models.dart';
import 'package:shenliyuan/features/campus_data/evaluation/evaluation_script_builder.dart';
import 'package:shenliyuan/features/campus_data/evaluation/evaluation_scripts/evaluation_list_script.dart';
import 'package:shenliyuan/features/campus_data/evaluation/evaluation_scripts/evaluation_navigation_script.dart';
import 'package:shenliyuan/features/campus_data/evaluation/evaluation_scripts/evaluation_save_script.dart';

Future<Map<String, dynamic>> _runJsInNode(String code) async {
  final proc = await Process.start('node', []);
  proc.stdin.write(code);
  await proc.stdin.close();
  final stdoutText = await proc.stdout.transform(utf8.decoder).join();
  final stderrText = await proc.stderr.transform(utf8.decoder).join();
  final exitCode = await proc.exitCode;
  expect(
    exitCode,
    0,
    reason: 'Node execution failed:\nstdout: $stdoutText\nstderr: $stderrText',
  );
  return jsonDecode(stdoutText.trim()) as Map<String, dynamic>;
}

const String _domShim = r'''
function matchesSimpleSelector(el, sel) {
  if (!el || !sel) return false;
  sel = sel.trim();
  if (!sel) return false;
  const parts = sel.split(',').map(s => s.trim());
  for (const part of parts) {
    let ok = true;
    const tagMatch = /^([a-zA-Z0-9_-]+)/.exec(part);
    if (tagMatch && String(el.tagName || '').toLowerCase() !== tagMatch[1].toLowerCase()) ok = false;
    const clsMatches = part.match(/\.[a-zA-Z0-9_-]+/g) || [];
    for (const cm of clsMatches) {
      if (!el.classList || !el.classList.contains(cm.slice(1))) ok = false;
    }
    const idMatch = /#([a-zA-Z0-9_-]+)/.exec(part);
    if (idMatch && el.id !== idMatch[1]) ok = false;
    const attrMatches = part.match(/\[[^\]]+\]/g) || [];
    for (const am of attrMatches) {
      const m = /^\[([a-zA-Z0-9_-]+)(?:=(?:"([^"]*)"|'([^']*)'|([^\]]*)))?\]$/.exec(am);
      if (!m) { ok = false; continue; }
      const k = m[1];
      const expected = m[2] != null ? m[2] : (m[3] != null ? m[3] : m[4]);
      if (expected == null) {
        if (!el.hasAttribute || !el.hasAttribute(k)) ok = false;
      } else {
        if (!el.getAttribute || String(el.getAttribute(k)) !== expected) ok = false;
      }
    }
    if (ok) return true;
  }
  return false;
}
function makeEl(tag, opts = {}) {
  const attrs = Object.assign({}, opts.attrs || {});
  const el = {
    tagName: tag.toUpperCase(),
    id: opts.id || attrs.id || '',
    name: opts.name || attrs.name || '',
    type: opts.type || attrs.type || '',
    value: opts.value != null ? String(opts.value) : '',
    className: opts.className || '',
    textContent: opts.textContent || '',
    innerText: opts.innerText || opts.textContent || '',
    disabled: !!opts.disabled,
    readOnly: !!opts.readOnly,
    required: !!opts.required || ('required' in attrs),
    checked: !!opts.checked,
    offsetWidth: opts.hidden ? 0 : 12,
    offsetHeight: opts.hidden ? 0 : 12,
    form: opts.form || null,
    ownerDocument: opts.ownerDocument || null,
    parentElement: opts.parentElement || null,
    _container: opts.container || null,
    _siblings: opts.siblings || null,
    _clicked: 0,
    classList: {
      contains: (cls) => (el.className || '').split(/\s+/).includes(cls),
    },
    hasAttribute: (k) => k in attrs,
    getAttribute: (k) => (k in attrs ? String(attrs[k]) : (k === 'id' && el.id ? el.id : null)),
    closest(sel) {
      let cur = el;
      let depth = 0;
      while (cur && depth < 16) {
        if (matchesSimpleSelector(cur, sel)) return cur;
        cur = cur.parentElement;
        depth++;
      }
      if (el._container && matchesSimpleSelector(el._container, sel)) return el._container;
      if (el._container && !el._container.tagName && !String(sel).includes('fieldset') && !String(sel).includes('bootbox') && !String(sel).includes('layui-layer') && !String(sel).includes('ui-pg-button')) {
        return el._container;
      }
      return null;
    },
    scrollIntoView: () => {},
    dispatchEvent: () => {},
    querySelectorAll: () => [],
    querySelector: () => null,
    click() {
      el._clicked++;
      if (el.tagName === 'INPUT' && el.type === 'radio' && el._siblings) {
        for (const s of el._siblings) {
          if (s.name === el.name) s.checked = false;
        }
        el.checked = true;
      }
      if (opts.onClick) opts.onClick(el);
    },
  };
  return el;
}
''';

void main() {
  final hasNode = Process.runSync('node', ['--version']).exitCode == 0;

  group('Evaluation Automation Security & Logic Tests', () {
    test('All non-submit scripts strictly forbid submit actions', () {
      final scripts = [
        buildSaveCurrentScript(),
        buildSaveSnapshotScript(),
        buildFormSummaryScript(),
        buildGetEvaluationListScript(),
        buildSelectNextPendingScript('row_id'),
        buildGoToFirstPageScript(),
        buildGoToNextPageScript(),
        buildFillScript(),
        buildProbeScript(),
      ];

      for (var i = 0; i < scripts.length; i++) {
        final script = scripts[i];
        expect(script.contains(RegExp(r'\.submit\(\)')), isFalse,
            reason: 'Script #$i contains .submit()');
        expect(script.contains(RegExp(r'\.requestSubmit\(\)')), isFalse,
            reason: 'Script #$i contains .requestSubmit()');
        expect(
          script.contains(
            RegExp(
                r'querySelector\([^)]*type=["\x27]submit["\x27][^)]*\)\.click\(\)'),
          ),
          isFalse,
          reason: 'Script #$i directly clicks submit query selector',
        );
      }
    });

    test('Scripts enforce origin guard, JSON escaping, and read-only snapshots',
        () {
      final guardedScripts = [
        buildSaveCurrentScript(),
        buildSubmitCurrentScript(opId: 'op1', expectedFingerprint: 'r1|高数'),
        buildSaveSnapshotScript(targetRowId: 'r1', targetFingerprint: 'r1|高数'),
        buildFormSummaryScript(),
        buildGetEvaluationListScript(),
        buildSelectNextPendingScript('row_1'),
        buildGoToFirstPageScript(),
        buildGoToNextPageScript(),
      ];

      for (final script in guardedScripts) {
        expect(script, contains('window.location.origin !=='));
        expect(script, contains('window.location.pathname.startsWith('));
      }

      final selectScript = buildSelectNextPendingScript('a"b\\c\nd');
      expect(selectScript, contains(r'var rowId = "a\"b\\c\nd";'));

      final snapshotScript = buildSaveSnapshotScript();
      expect(snapshotScript, isNot(contains('.click(')));
      expect(snapshotScript, isNot(contains('successMarkerCount')));
      expect(snapshotScript, isNot(contains('savedCount')));
      expect(snapshotScript, isNot(contains('statusColIndex = 6')));

      final listScript = buildGetEvaluationListScript();
      expect(listScript, isNot(contains('statusColIndex = 6')));
      expect(listScript, contains('未找到评价状态列'));
    });

    test('Real JS: iframe and form scopes isolate same-named radio groups',
        () async {
      final probeJs = jsonEncode(buildProbeScript());
      final fillJs = jsonEncode(buildFillScript());
      final output = await _runJsInNode('''
$_domShim
function makeDoc(radios, forms) {
  const doc = {
    title: '教学评价',
    body: { innerText: '课程评价' },
    querySelectorAll(sel) {
      if (sel === 'input[type="radio"]') return radios;
      if (sel === 'form') return forms;
      return [];
    },
    querySelector: () => null,
  };
  for (const r of radios) r.ownerDocument = doc;
  return doc;
}
function makeGroup(name, form, siblings, preselectLow = false) {
  const low = makeEl('input', { name, type: 'radio', value: '6', attrs: { 'data-score': '6' }, form, siblings, checked: preselectLow });
  const high = makeEl('input', { name, type: 'radio', value: '10', attrs: { 'data-score': '10' }, form, siblings });
  siblings.push(low, high);
  return { low, high };
}

const formA = { id: 'formA', name: 'formA', action: '', method: 'post', getAttribute: (k) => k === 'name' ? 'formA' : null };
const formB = { id: 'formB', name: 'formB', action: '', method: 'post', getAttribute: (k) => k === 'name' ? 'formB' : null };
const topRadios = [];
const topFormAGroup = makeGroup('q_same', formA, [], true);
const topFormBGroup = makeGroup('q_same', formB, [], false);
topRadios.push(topFormAGroup.low, topFormAGroup.high, topFormBGroup.low, topFormBGroup.high);

const iframe0Radios = [];
const iframe0Group = makeGroup('q_iframe', null, iframe0Radios, false);
const iframe1Radios = [];
const iframe1Group = makeGroup('q_iframe', null, iframe1Radios, true);

const topDoc = makeDoc(topRadios, [formA, formB]);
const iframe0Win = { document: makeDoc(iframe0Radios, []), frames: [], location: { origin: 'https://jxw.sylu.edu.cn', pathname: '/xspjgl/f0.html' } };
const iframe1Win = { document: makeDoc(iframe1Radios, []), frames: [], location: { origin: 'https://jxw.sylu.edu.cn', pathname: '/xspjgl/f1.html' } };

globalThis.window = {
  location: { origin: 'https://jxw.sylu.edu.cn', pathname: '/xspjgl/xspj_cxXspjIndex.html', href: 'https://jxw.sylu.edu.cn/xspjgl/xspj_cxXspjIndex.html' },
  getComputedStyle: () => ({ display: 'inline', visibility: 'visible' }),
  frames: [iframe0Win, iframe1Win],
  document: topDoc,
};
globalThis.document = topDoc;
globalThis.Event = class { constructor(type) { this.type = type; } };
globalThis.HTMLInputElement = function() {};

const probe = JSON.parse(eval($probeJs));
const fill = JSON.parse(eval($fillJs));
console.log(JSON.stringify({
  probe,
  fill,
  preservedLow: topFormAGroup.low.checked && !topFormAGroup.high.checked && iframe1Group.low.checked && !iframe1Group.high.checked,
  filledBlankMax: topFormBGroup.high.checked && iframe0Group.high.checked,
}));
''');

      final probe =
          EvaluationProbeResult.fromJson(output['probe'] as Map<String, dynamic>);
      expect(probe.radioGroups, hasLength(4));
      final fill =
          EvaluationFillResult.fromJson(output['fill'] as Map<String, dynamic>);
      expect(fill.radioTotalGroups, 4);
      expect(fill.radioCompletedGroups, 4);
      expect(fill.allCompleted, isTrue);
      expect(output['preservedLow'], isTrue);
      expect(output['filledBlankMax'], isTrue);
    }, skip: !hasNode);

    test('Real JS: list, select, snapshot, and save scripts operate inside same-origin iframe',
        () async {
      final listJs = jsonEncode(buildGetEvaluationListScript());
      final selectJs = jsonEncode(buildSelectNextPendingScript('r1'));
      final snapJs = jsonEncode(buildSaveSnapshotScript(
        targetRowId: 'r1',
        targetFingerprint: 'r1|高数|张老师',
      ));
      final saveJs = jsonEncode(buildSaveCurrentScript());
      final output = await _runJsInNode('''
$_domShim
const headers = [{ textContent: '课程' }, { textContent: '教师' }, { textContent: '状态' }];
const row = makeEl('tr', { id: 'r1', className: 'jqgrow' });
row.querySelectorAll = () => [{ textContent: '高数' }, { textContent: '张老师' }, { textContent: '未评' }];
const table = { querySelectorAll: (sel) => sel === 'tr.jqgrow' ? [row] : [] };
const saveBtn = makeEl('button', { textContent: '保存' });
const iframeDoc = {
  defaultView: null,
  querySelector(sel) {
    if (sel === 'table.ui-jqgrid-btable') return table;
    if (sel === 'tr.ui-state-highlight') return row;
    return null;
  },
  querySelectorAll(sel) {
    if (sel === '.ui-jqgrid-htable th') return headers;
    if (sel === 'table.ui-jqgrid-btable tr.jqgrow') return [row];
    if (sel.includes('button')) return [saveBtn];
    return [];
  },
  getElementById: (id) => id === 'r1' ? row : null,
};
const iframeWin = {
  document: iframeDoc,
  frames: [],
  location: { origin: 'https://jxw.sylu.edu.cn', pathname: '/xspjgl/list.html' },
  getComputedStyle: () => ({ display: 'block', visibility: 'visible' }),
};
iframeDoc.defaultView = iframeWin;
const topDoc = {
  querySelector: () => null,
  querySelectorAll: () => [],
  getElementById: () => null,
};
globalThis.window = {
  location: { origin: 'https://jxw.sylu.edu.cn', pathname: '/xspjgl/xspj_cxXspjIndex.html' },
  getComputedStyle: () => ({ display: 'block', visibility: 'visible' }),
  frames: [iframeWin],
  document: topDoc,
};
globalThis.document = topDoc;

const list = JSON.parse(eval($listJs));
const sel = JSON.parse(eval($selectJs));
const snap = JSON.parse(eval($snapJs));
const save = JSON.parse(eval($saveJs));
console.log(JSON.stringify({
  itemCount: (list.items || []).length,
  selectedOk: sel.success === true && row._clicked === 1,
  snapStatus: snap.rowStatus,
  snapMatches: snap.matchCount,
  saveOk: save.success === true && saveBtn._clicked === 1,
}));
''');

      expect(output['itemCount'], 1);
      expect(output['selectedOk'], isTrue);
      expect(output['snapMatches'], 1);
      expect(output['snapStatus'], '未评');
      expect(output['saveOk'], isTrue);
    }, skip: !hasNode);

    test('Real JS: unknown, unsupported, and required empty controls block completion',
        () async {
      final fillJs = jsonEncode(buildFillScript());
      final output = await _runJsInNode('''
$_domShim
const radios = [];
for (let i = 0; i < 3; i++) {
  const low = makeEl('input', { name: 'g' + i, type: 'radio', value: '6', attrs: { 'data-score': '6' }, siblings: radios });
  const high = makeEl('input', { name: 'g' + i, type: 'radio', value: '10', attrs: { 'data-score': '10' }, siblings: radios });
  radios.push(low, high);
}
const unknownRadios = [
  makeEl('input', { name: 'no_score', type: 'radio', value: 'A' }),
  makeEl('input', { name: 'no_score', type: 'radio', value: 'B' }),
];
radios.push(...unknownRadios);

const textareas = [
  makeEl('textarea', { id: 'ta_req', name: 'comment', attrs: { required: '' }, value: '  ', container: { textContent: '* 必填评语' } }),
];
const selects = [
  makeEl('select', { id: 'sel_1', name: 'grade', value: '', required: true, container: { textContent: '* 总体等级' } }),
];
const inputs = [
  makeEl('input', { id: 'inp_unknown', name: 'bonus', type: 'text', value: '', container: { textContent: '加分项' } }),
];

const doc = {
  title: '教学评价',
  body: { innerText: '评价' },
  querySelectorAll(sel) {
    if (sel === 'input[type="radio"]') return radios;
    if (sel === 'textarea') return textareas;
    if (sel === 'select') return selects;
    if (sel.startsWith('input:not(')) return inputs;
    return [];
  },
  querySelector: () => null,
};
globalThis.window = {
  location: { origin: 'https://jxw.sylu.edu.cn', pathname: '/xspjgl/xspj_cxXspjIndex.html' },
  getComputedStyle: () => ({ display: 'inline', visibility: 'visible' }),
  frames: [],
  document: doc,
};
globalThis.document = doc;
globalThis.Event = class { constructor(type) { this.type = type; } };
globalThis.HTMLInputElement = function() {};

console.log(eval($fillJs));
''');

      final fill = EvaluationFillResult.fromJson(output);
      expect(fill.unresolvedRadioGroups, isNotEmpty);
      expect(fill.unknownControls.length, greaterThanOrEqualTo(3));
      expect(fill.requiredCommentCount, 1);
      expect(fill.hasBlockingIssues, isTrue);
      expect(fill.allCompleted, isFalse);
    }, skip: !hasNode);

    test('Real JS: unrelated toast does not affect target row snapshot status',
        () async {
      final snapJs = jsonEncode(buildSaveSnapshotScript(
        targetRowId: 'r1',
        targetFingerprint: 'r1|高数|张老师',
      ));
      final output = await _runJsInNode('''
$_domShim
const headers = [
  { textContent: '课程' },
  { textContent: '教师' },
  { textContent: '状态' },
];
const row1 = {
  getAttribute: (k) => k === 'id' ? 'r1' : null,
  querySelectorAll: () => [{ textContent: '高数' }, { textContent: '张老师' }, { textContent: '未评' }],
};
const row2 = {
  getAttribute: (k) => k === 'id' ? 'r2' : null,
  querySelectorAll: () => [{ textContent: '英语' }, { textContent: '李老师' }, { textContent: '已保存' }],
};
const fakeToast = makeEl('div', { className: 'alert-success', textContent: '保存成功' });
const doc = {
  querySelectorAll(sel) {
    if (sel === '.ui-jqgrid-htable th') return headers;
    if (sel === 'table.ui-jqgrid-btable tr.jqgrow') return [row1, row2];
    if (sel.includes('alert-success')) return [fakeToast];
    return [];
  },
  querySelector: () => null,
};
globalThis.window = {
  location: { origin: 'https://jxw.sylu.edu.cn', pathname: '/xspjgl/xspj_cxXspjIndex.html' },
  getComputedStyle: () => ({ display: 'block', visibility: 'visible' }),
  frames: [],
  document: doc,
};
globalThis.document = doc;

console.log(eval($snapJs));
''');

      expect(output['matchCount'], 1);
      expect(output['rowId'], 'r1');
      expect(output['fingerprint'], 'r1|高数|张老师');
      expect(output['rowStatus'], '未评');
    }, skip: !hasNode);

    test('Real JS: cancelActiveOp stops pending submit confirmation modal click',
        () async {
      final submitJs = jsonEncode(buildSubmitCurrentScript(
        opId: 'op_cancel_test',
        expectedFingerprint: 'r1|高数|张老师',
        expectedFormDigest: '[["R","top|doc|q1",["on",0,"q1_max","10",10]]]',
        opSeq: 10,
      ));
      final cancelJs = jsonEncode(buildCancelActiveOpScript(cancelBeforeSeq: 10));
      final lateSubmitJs = jsonEncode(buildSubmitCurrentScript(
        opId: 'op_late',
        expectedFingerprint: 'r1|高数|张老师',
        expectedFormDigest: '[["R","top|doc|q1",["on",0,"q1_max","10",10]]]',
        opSeq: 10,
      ));
      final mismatchJs = jsonEncode(buildSubmitCurrentScript(
        opId: 'op_mismatch',
        expectedFingerprint: 'r2|物理|王老师',
        expectedFormDigest: '[["R","top|doc|q1",["on",0,"q1_max","10",10]]]',
        opSeq: 9,
      ));
      final emptyDigestJs = jsonEncode(buildSubmitCurrentScript(
        opId: 'op_empty_digest',
        expectedFingerprint: 'r1|高数|张老师',
        expectedFormDigest: '',
        opSeq: 11,
      ));
      final output = await _runJsInNode('''
$_domShim
const timers = [];
globalThis.setTimeout = (fn, ms) => {
  const id = timers.length + 1;
  timers.push({ id, fn, cancelled: false });
  return id;
};
globalThis.clearTimeout = (id) => {
  const t = timers.find(x => x.id === id);
  if (t) t.cancelled = true;
};

const headers = [{ textContent: '课程' }, { textContent: '教师' }, { textContent: '状态' }];
const activeRow = {
  getAttribute: (k) => k === 'id' ? 'r1' : null,
  querySelectorAll: () => [{ textContent: '高数' }, { textContent: '张老师' }, { textContent: '已保存' }],
};
const q1 = makeEl('input', { id: 'q1_max', name: 'q1', type: 'radio', value: '10', checked: true, attrs: { 'data-score': '10' } });
const submitBtn = makeEl('button', { textContent: '提交' });
const preModalBtn = makeEl('button', { className: 'bootbox-accept', textContent: '确定' });
const newModalBtn = makeEl('button', { className: 'bootbox-accept', textContent: '确定' });
let showNewModal = false;
submitBtn.click = () => { submitBtn._clicked++; showNewModal = true; };

const doc = {
  querySelectorAll(sel) {
    if (sel === '.ui-jqgrid-htable th') return headers;
    if (sel === 'input[type="radio"]') return [q1];
    if (sel.startsWith('button,')) return [submitBtn];
    if (sel.includes('bootbox-accept')) return showNewModal ? [preModalBtn, newModalBtn] : [preModalBtn];
    return [];
  },
  querySelector: (sel) => sel === 'tr.ui-state-highlight' ? activeRow : null,
};
q1.ownerDocument = doc;
globalThis.window = {
  location: { origin: 'https://jxw.sylu.edu.cn', pathname: '/xspjgl/xspj_cxXspjIndex.html' },
  getComputedStyle: () => ({ display: 'inline-block', visibility: 'visible' }),
  frames: [],
  document: doc,
};
globalThis.document = doc;

const mismatchRes = JSON.parse(eval($mismatchJs));
const emptyDigestRes = JSON.parse(eval($emptyDigestJs));
const submitRes = JSON.parse(eval($submitJs));
const cancelRes = JSON.parse(eval($cancelJs));
const lateRes = JSON.parse(eval($lateSubmitJs));
for (const t of timers) {
  if (!t.cancelled) t.fn();
}
console.log(JSON.stringify({
  mismatchError: mismatchRes.error || null,
  emptyDigestError: emptyDigestRes.error || null,
  submitOk: submitRes.success === true,
  cancelled: cancelRes.cancelled === true,
  lateError: lateRes.error || null,
  preConfirmClicked: preModalBtn._clicked,
  confirmClicked: newModalBtn._clicked,
}));
''');

      expect(output['mismatchError'], isNotNull);
      expect(output['emptyDigestError'], isNotNull);
      expect(output['submitOk'], isTrue);
      expect(output['cancelled'], isTrue);
      expect(output['lateError'], isNotNull);
      expect(output['preConfirmClicked'], 0);
      expect(output['confirmClicked'], 0);
    }, skip: !hasNode);

    test('Real JS: dual-iframe isolates submit/confirm, rejects fuzzy button text, and skips pre-existing modal',
        () async {
      final submitJs = jsonEncode(buildSubmitCurrentScript(
        opId: 'op_dual',
        expectedFingerprint: 'rA|高数|张老师',
        expectedFormDigest:
            '[["R","top/0|doc|qa",["on",0,"qa_1","10",10]],["R","top/1|doc|qb",["on",0,"qb_1","10",10]]]',
        opSeq: 1,
      ));
      final output = await _runJsInNode('''
$_domShim
const timers = [];
globalThis.setTimeout = (fn) => { timers.push(fn); return timers.length; };
globalThis.clearTimeout = () => {};

function makeCourseIframe(rowId, course, teacher, btnText, radioName, radioId) {
  const headers = [{ textContent: '课程' }, { textContent: '教师' }, { textContent: '状态' }];
  const row = {
    getAttribute: (k) => k === 'id' ? rowId : null,
    querySelectorAll: () => [{ textContent: course }, { textContent: teacher }, { textContent: '已保存' }],
  };
  const r = makeEl('input', { id: radioId, name: radioName, type: 'radio', value: '10', checked: true, attrs: { 'data-score': '10' } });
  const fuzzyBtn = makeEl('button', { textContent: '全部提交' });
  const realBtn = makeEl('button', { textContent: btnText });
  const preModal = makeEl('button', { className: 'bootbox-accept', textContent: '确定', parentElement: makeEl('div', { className: 'bootbox', textContent: '确认提交？' }) });
  const newModal = makeEl('button', { className: 'bootbox-accept', textContent: '确定', parentElement: makeEl('div', { className: 'bootbox', textContent: '确认提交该课程评价？' }) });
  let opened = false;
  realBtn.click = () => { realBtn._clicked++; opened = true; };
  const doc = {
    defaultView: null,
    querySelectorAll(sel) {
      if (sel === '.ui-jqgrid-htable th') return headers;
      if (sel === 'input[type="radio"]') return [r];
      if (sel.startsWith('button,')) return [fuzzyBtn, realBtn];
      if (sel.includes('bootbox-accept')) return opened ? [preModal, newModal] : [preModal];
      return [];
    },
    querySelector: (sel) => sel === 'tr.ui-state-highlight' ? row : null,
  };
  const win = {
    document: doc,
    frames: [],
    location: { origin: 'https://jxw.sylu.edu.cn', pathname: '/xspjgl/detail.html' },
    getComputedStyle: () => ({ display: 'block', visibility: 'visible' }),
    fuzzyBtn, realBtn, preModal, newModal,
  };
  doc.defaultView = win;
  r.ownerDocument = doc;
  return win;
}

const fA = makeCourseIframe('rA', '高数', '张老师', '提交评价', 'qa', 'qa_1');
const fB = makeCourseIframe('rB', '英语', '李老师', '提交', 'qb', 'qb_1');
const topDoc = { querySelector: () => null, querySelectorAll: () => [] };
globalThis.window = {
  location: { origin: 'https://jxw.sylu.edu.cn', pathname: '/xspjgl/xspj_cxXspjIndex.html' },
  getComputedStyle: () => ({ display: 'block', visibility: 'visible' }),
  frames: [fA, fB],
  document: topDoc,
};
globalThis.document = topDoc;

const res = JSON.parse(eval($submitJs));
for (const fn of timers) fn();
console.log(JSON.stringify({
  res,
  aClicked: fA.realBtn._clicked,
  aFuzzy: fA.fuzzyBtn._clicked,
  aPreModal: fA.preModal._clicked,
  aNewModal: fA.newModal._clicked,
  bClicked: fB.realBtn._clicked,
  bNewModal: fB.newModal._clicked,
}));
''');

      expect((output['res'] as Map)['success'], isTrue, reason: output.toString());
      expect(output['aClicked'], 1);
      expect(output['aFuzzy'], 0);
      expect(output['aPreModal'], 0);
      expect(output['aNewModal'], 1);
      expect(output['bClicked'], 0);
      expect(output['bNewModal'], 0);
    }, skip: !hasNode);

    test('Real JS: same-name forms, hidden iframe, digest distinction, out-of-range score, and summary previews',
        () async {
      final fillJs = jsonEncode(buildFillScript());
      final summaryJs = jsonEncode(buildFormSummaryScript());
      final output = await _runJsInNode('''
$_domShim
function makeForm(name) {
  return { id: name, name, getAttribute: (k) => k === 'name' ? name : null };
}
const f1 = makeForm('dup');
const f2 = makeForm('dup');
const s1 = [], s2 = [];
const f1Low = makeEl('input', { id: 'f1_l', name: 'q', type: 'radio', value: 'A', attrs: { 'data-score': '10' }, form: f1, siblings: s1, checked: true });
const f1Alt = makeEl('input', { id: 'f1_a', name: 'q', type: 'radio', value: 'B', attrs: { 'data-score': '10' }, form: f1, siblings: s1 });
s1.push(f1Low, f1Alt);
const f2Low = makeEl('input', { id: 'f2_l', name: 'q', type: 'radio', value: '6', attrs: { 'data-score': '6' }, form: f2, siblings: s2 });
const f2Max = makeEl('input', { id: 'f2_m', name: 'q', type: 'radio', value: '10', attrs: { 'data-score': '10' }, form: f2, siblings: s2 });
s2.push(f2Low, f2Max);

const extraGroups = [];
for (let i = 0; i < 2; i++) {
  const sib = [];
  const lo = makeEl('input', { id: 'g' + i + '_l', name: 'g' + i, type: 'radio', value: '5', attrs: { 'data-score': '5' }, siblings: sib });
  const hi = makeEl('input', { id: 'g' + i + '_h', name: 'g' + i, type: 'radio', value: '10', attrs: { 'data-score': '10' }, siblings: sib });
  sib.push(lo, hi);
  extraGroups.push(lo, hi);
}

const outOfRange = makeEl('input', { id: 'sc_bad', name: 'research_score', type: 'number', value: '99', attrs: { min: '0', max: '10' } });
const optComment = makeEl('textarea', { id: 'ta_opt', name: 'comment', value: '讲课很清楚，节奏正好', container: { textContent: '非必填 评语' } });
const multiSel = {
  tagName: 'SELECT', id: 'ms', name: 'homepage_tags', multiple: true, value: 'a',
  options: [
    { value: 'a', text: '认真', selected: true },
    { value: 'b', text: '严谨', selected: true },
  ],
  offsetWidth: 10, offsetHeight: 10, disabled: false,
  classList: { contains: () => false },
  hasAttribute: () => false, getAttribute: () => null, closest: () => null,
};

const allRadios = [f1Low, f1Alt, f2Low, f2Max, ...extraGroups];
const doc = {
  querySelectorAll(sel) {
    if (sel === 'form') return [f1, f2];
    if (sel === 'input[type="radio"]') return allRadios;
    if (sel === 'textarea') return [optComment];
    if (sel === 'select') return [multiSel];
    if (sel.startsWith('input:not(')) return [outOfRange];
    return [];
  },
  querySelector: () => null,
};
for (const r of allRadios) r.ownerDocument = doc;
outOfRange.ownerDocument = doc;
optComment.ownerDocument = doc;
multiSel.ownerDocument = doc;

const hiddenFrame = {
  frameElement: { offsetWidth: 0, offsetHeight: 0 },
  document: { querySelectorAll: () => [makeEl('input', { name: 'hidden_q', type: 'radio', value: '1' })], querySelector: () => null },
  frames: [],
};

globalThis.window = {
  location: { origin: 'https://jxw.sylu.edu.cn', pathname: '/xspjgl/xspj_cxXspjIndex.html' },
  getComputedStyle: () => ({ display: 'inline', visibility: 'visible' }),
  frames: [hiddenFrame],
  document: doc,
};
globalThis.document = doc;
globalThis.Event = class { constructor(type) { this.type = type; } };
globalThis.HTMLInputElement = function() {};

const fill = JSON.parse(eval($fillJs));
const sum1 = JSON.parse(eval($summaryJs));
// Switch same-score option f1Low -> f1Alt and multi-select option b -> false
f1Low.checked = false;
f1Alt.checked = true;
multiSel.options[1].selected = false;
const sum2 = JSON.parse(eval($summaryJs));

console.log(JSON.stringify({
  fill,
  f2MaxChecked: f2Max.checked,
  scorePreserved: outOfRange.value === '99',
  digestChanged: sum1.formDigest !== sum2.formDigest,
  summaryText: sum1.summaryText,
  requiredEmpty: sum1.requiredEmptyComments,
}));
''');

      final fill = EvaluationFillResult.fromJson(output['fill'] as Map<String, dynamic>);
      expect(fill.radioTotalGroups, 4); // hidden iframe skipped, same-name forms separated
      expect(output['f2MaxChecked'], isTrue);
      expect(output['scorePreserved'], isTrue);
      expect(fill.unresolvedScoreInputs, isNotEmpty);
      expect(fill.allCompleted, isFalse);
      expect(output['digestChanged'], isTrue);
      expect(output['summaryText'], contains('讲课很清楚'));
      expect(output['summaryText'], contains('99/10'));
      expect(output['requiredEmpty'], isEmpty); // '非必填' did not false-positive
    }, skip: !hasNode);

    test('Real JS: list pager parses 共2页/25条, flags missing page, and navigation scripts stay scoped',
        () async {
      final listJs = jsonEncode(buildGetEvaluationListScript());
      final firstJs = jsonEncode(buildGoToFirstPageScript());
      final nextJs = jsonEncode(buildGoToNextPageScript());
      final output = await _runJsInNode('''
$_domShim
const headers = [{ textContent: '课程' }, { textContent: '教师' }, { textContent: '状态' }];
const row = makeEl('tr', { id: 'r1', className: 'jqgrow' });
row.querySelectorAll = () => [{ textContent: '高数' }, { textContent: '张老师' }, { textContent: '未评' }];
const table = { querySelectorAll: (sel) => sel === 'tr.jqgrow' ? [row] : [], closest: () => wrapper };
const firstBtn = makeEl('td', { id: 'first_p', className: 'ui-pg-button' });
const nextBtn = makeEl('td', { id: 'next_p', className: 'ui-pg-button' });
const totalEl = { textContent: '共 2 页 / 25 条' };
const wrapper = {
  querySelector(sel) {
    if (sel === '[id^="sp_1_"]') return totalEl;
    return null;
  },
  querySelectorAll(sel) {
    if (sel === '.ui-jqgrid-htable th') return headers;
    if (sel.includes('first_')) return [firstBtn];
    if (sel.includes('next_')) return [nextBtn];
    return [];
  },
};
const doc = {
  querySelectorAll: (sel) => sel === 'table.ui-jqgrid-btable' ? [table] : [],
  querySelector: () => null,
};
globalThis.window = {
  location: { origin: 'https://jxw.sylu.edu.cn', pathname: '/xspjgl/xspj_cxXspjIndex.html' },
  getComputedStyle: () => ({ display: 'block', visibility: 'visible' }),
  frames: [],
  document: doc,
};
globalThis.document = doc;

const list = JSON.parse(eval($listJs));
const firstRes = JSON.parse(eval($firstJs));
const nextRes = JSON.parse(eval($nextJs));
console.log(JSON.stringify({
  list,
  firstOk: firstRes.success === true && firstBtn._clicked === 1,
  nextOk: nextRes.success === true && nextBtn._clicked === 1,
}));
''');

      final list = output['list'] as Map<String, dynamic>;
      expect(list['totalPages'], 2);
      expect(list['page'], isNull);
      expect(output['firstOk'], isTrue);
      expect(output['nextOk'], isTrue);
    }, skip: !hasNode);

    test('Real JS: round-2 guards (no cross-iframe button fallback, hidden checked radio preserved, contenteditable plaintext-only, old cancel ignores new op)',
        () async {
      final submitCrossJs = jsonEncode(buildSubmitCurrentScript(
        opId: 'op_cross',
        expectedFingerprint: 'rA|高数|张老师',
        expectedFormDigest:
            '[["R","top/0|doc|qa",["on",0,"qa_1","10",10]],["R","top/1|doc|qb",["on",0,"qb_1","10",10]]]',
        requireSaved: true,
        opSeq: 1,
      ));
      final cancelOldJs = jsonEncode(
        buildCancelActiveOpScript(cancelBeforeSeq: 5, targetOpId: 'op_old'),
      );
      final fillHiddenLowJs = jsonEncode(buildFillScript());
      final summaryCeJs = jsonEncode(buildFormSummaryScript());
      final output = await _runJsInNode('''
$_domShim
// 1. Cross-iframe disabled button in A must NOT click enabled button in B.
const headers = [{ textContent: '课程' }, { textContent: '教师' }, { textContent: '状态' }];
function makeFrame(rowId, course, teacher, disabledBtn, radioName, radioId) {
  const row = { getAttribute: (k) => k === 'id' ? rowId : null, querySelectorAll: () => [{ textContent: course }, { textContent: teacher }, { textContent: '已保存' }] };
  const r = makeEl('input', { id: radioId, name: radioName, type: 'radio', value: '10', checked: true, attrs: { 'data-score': '10' } });
  const btn = makeEl('button', { textContent: '提交', disabled: disabledBtn });
  const doc = {
    querySelectorAll(sel) {
      if (sel === '.ui-jqgrid-htable th') return headers;
      if (sel === 'input[type="radio"]') return [r];
      if (sel.startsWith('button,')) return [btn];
      return [];
    },
    querySelector: (sel) => sel === 'tr.ui-state-highlight' ? row : null,
  };
  r.ownerDocument = doc;
  return { document: doc, frames: [], btn };
}
const fA = makeFrame('rA', '高数', '张老师', true, 'qa', 'qa_1');
const fB = makeFrame('rB', '英语', '李老师', false, 'qb', 'qb_1');
const topDoc = { querySelector: () => null, querySelectorAll: () => [] };
globalThis.window = {
  location: { origin: 'https://jxw.sylu.edu.cn', pathname: '/xspjgl/xspj_cxXspjIndex.html' },
  getComputedStyle: () => ({ display: 'block', visibility: 'visible' }),
  frames: [fA, fB],
  document: topDoc,
};
globalThis.document = topDoc;
const crossRes = JSON.parse(eval($submitCrossJs));

// 2. Old task cancel (op_old, seq 5) must NOT clear active task (op_new, seq 12).
let timerCleared = false;
globalThis.clearTimeout = () => { timerCleared = true; };
globalThis.window.__syluEvalActiveOpId = 'op_new';
globalThis.window.__syluEvalActiveOpSeq = 12;
globalThis.window.__syluEvalConfirmTimer = 99;
const cancelRes = JSON.parse(eval($cancelOldJs));
const newOpStillAlive = globalThis.window.__syluEvalActiveOpId === 'op_new' && !timerCleared;

// 3. Hidden checked low-score radio preserved; contenteditable="plaintext-only" included in digest.
const radios = [];
const hidLow = makeEl('input', { id: 'h_low', name: 'g0', type: 'radio', value: '2', hidden: true, checked: true, attrs: { 'data-score': '2' }, siblings: radios });
const visMax = makeEl('input', { id: 'h_max', name: 'g0', type: 'radio', value: '10', checked: false, attrs: { 'data-score': '10' }, siblings: radios });
radios.push(hidLow, visMax);
for (let i = 1; i <= 2; i++) {
  const s = [];
  const lo = makeEl('input', { id: 'g' + i + '_l', name: 'g' + i, type: 'radio', value: '5', attrs: { 'data-score': '5' }, siblings: s });
  const hi = makeEl('input', { id: 'g' + i + '_h', name: 'g' + i, type: 'radio', value: '10', attrs: { 'data-score': '10' }, siblings: s });
  s.push(lo, hi);
  radios.push(lo, hi);
}
const ce = makeEl('div', { id: 'ce_note', textContent: '原始评语', attrs: { contenteditable: 'plaintext-only' } });
const formDoc = {
  querySelectorAll(sel) {
    if (sel === 'input[type="radio"]') return radios;
    if (sel === '[contenteditable]') return [ce];
    return [];
  },
  querySelector: () => null,
};
for (const r of radios) r.ownerDocument = formDoc;
ce.ownerDocument = formDoc;
globalThis.window.frames = [];
globalThis.window.document = formDoc;
globalThis.document = formDoc;
globalThis.Event = class { constructor(type) { this.type = type; } };
globalThis.HTMLInputElement = function() {};

const fillRes = JSON.parse(eval($fillHiddenLowJs));
const s1 = JSON.parse(eval($summaryCeJs));
ce.textContent = '修改后的评语';
const s2 = JSON.parse(eval($summaryCeJs));

console.log(JSON.stringify({
  crossError: crossRes.error || null,
  bClicked: fB.btn._clicked,
  cancelRes,
  newOpStillAlive,
  lowPreserved: hidLow.checked && !visMax.checked,
  ceDigestChanged: s1.formDigest !== s2.formDigest,
  fillRadioTotal: fillRes.radioTotalGroups,
}));
''');

      expect(output['crossError'], isNotNull);
      expect(output['bClicked'], 0);
      expect(output['newOpStillAlive'], isTrue);
      expect(output['lowPreserved'], isTrue);
      expect(output['ceDigestChanged'], isTrue);
      expect(output['fillRadioTotal'], 3);
    }, skip: !hasNode);

    test('Real JS: round-3 guards (sync click throw dispatched:true, off-path iframe, unrelated modal, JSON digest, seq-only cancel, ARIA/range/select)',
        () async {
      final saveThrowJs = jsonEncode(buildSaveCurrentScript(
        expectedFingerprint: 'r1|高数|张老师',
        expectedFormDigest: '[["R","top|doc|q1",["on",0,"q1_1","10",10]]]',
        requirePending: true,
        opSeq: 2,
      ));
      final submitThrowJs = jsonEncode(buildSubmitCurrentScript(
        opId: 'op_throw',
        expectedFingerprint: 'r1|高数|张老师',
        expectedFormDigest: '[["R","top|doc|q1",["on",0,"q1_1","10",10]]]',
        requireSaved: true,
        opSeq: 3,
      ));
      final submitBadModalJs = jsonEncode(buildSubmitCurrentScript(
        opId: 'op_modal',
        expectedFingerprint: 'r1|高数|张老师',
        expectedFormDigest: '[["R","top/0|doc|q1",["on",0,"q1_1","10",10]]]',
        requireSaved: true,
        opSeq: 6,
      ));
      final cancelOldSeqOnlyJs = jsonEncode(
        buildCancelActiveOpScript(cancelBeforeSeq: 5, targetOpId: ''),
      );
      final summaryCollisionJs = jsonEncode(buildFormSummaryScript());
      final output = await _runJsInNode('''
$_domShim
// 1. Save & submit sync click throw -> dispatched:true
const headers = [{ textContent: '课程' }, { textContent: '教师' }, { textContent: '状态' }];
let rowStatus = '未评';
const row = { getAttribute: (k) => k === 'id' ? 'r1' : null, querySelectorAll: () => [{ textContent: '高数' }, { textContent: '张老师' }, { textContent: rowStatus }] };
const q1 = makeEl('input', { id: 'q1_1', name: 'q1', type: 'radio', value: '10', checked: true, attrs: { 'data-score': '10' } });
const saveBtn = makeEl('button', { textContent: '保存', onClick: () => { throw new Error('boom save'); } });
const submitBtn = makeEl('button', { textContent: '提交', onClick: () => { throw new Error('boom submit'); } });
const doc1 = {
  defaultView: null,
  querySelectorAll(sel) {
    if (sel === '.ui-jqgrid-htable th') return headers;
    if (sel === 'input[type="radio"]') return [q1];
    if (sel.startsWith('button,')) return [saveBtn, submitBtn];
    return [];
  },
  querySelector: (sel) => sel === 'tr.ui-state-highlight' ? row : null,
};
globalThis.window = {
  location: { origin: 'https://jxw.sylu.edu.cn', pathname: '/xspjgl/index.html' },
  getComputedStyle: () => ({ display: 'block', visibility: 'visible' }),
  frames: [],
  document: doc1,
};
doc1.defaultView = globalThis.window;
q1.ownerDocument = doc1;
globalThis.document = doc1;
const saveThrowRes = JSON.parse(eval($saveThrowJs));
rowStatus = '已保存';
const submitThrowRes = JSON.parse(eval($submitThrowJs));
const submitClearedOnThrow = globalThis.window.__syluEvalActiveOpId === null;

// 2. Seq-only cancel (5) must NOT kill newer op (12)
let clearedNew = false;
globalThis.clearTimeout = () => { clearedNew = true; };
globalThis.window.__syluEvalActiveOpId = 'op_new';
globalThis.window.__syluEvalActiveOpSeq = 12;
globalThis.window.__syluEvalConfirmTimer = 42;
eval($cancelOldSeqOnlyJs);
const seqCancelPreservedNew = globalThis.window.__syluEvalActiveOpId === 'op_new' && !clearedNew;

// 3. Unrelated modal ("尚未提交，确定退出？" / "清空筛选？") must NOT be clicked; destroyed iframe aborts.
const timers = [];
globalThis.setTimeout = (fn) => { timers.push(fn); return timers.length; };
globalThis.clearTimeout = () => {};
const badParentModal = makeEl('div', { className: 'bootbox', textContent: '当前尚未提交，确定退出吗？' });
const badParentBtn = makeEl('button', { className: 'bootbox-accept', textContent: '确定', parentElement: badParentModal });
const goodIframeBtn = makeEl('button', { textContent: '提交' });
const badSameModal = makeEl('div', { className: 'bootbox', textContent: '清空筛选条件？' });
const badSameBtn = makeEl('button', { className: 'bootbox-accept', textContent: '确定', parentElement: badSameModal });
let showBadModals = false;
goodIframeBtn.click = () => { goodIframeBtn._clicked++; showBadModals = true; };
const subRow = { getAttribute: (k) => k === 'id' ? 'r1' : null, querySelectorAll: () => [{ textContent: '高数' }, { textContent: '张老师' }, { textContent: '已保存' }] };
const subDoc = {
  defaultView: null,
  querySelectorAll(sel) {
    if (sel === '.ui-jqgrid-htable th') return headers;
    if (sel === 'input[type="radio"]') return [q1];
    if (sel.startsWith('button,')) return [goodIframeBtn];
    if (sel.includes('bootbox-accept')) return showBadModals ? [badSameBtn] : [];
    return [];
  },
  querySelector: (sel) => sel === 'tr.ui-state-highlight' ? subRow : null,
};
const subWin = {
  document: subDoc,
  frames: [],
  location: { origin: 'https://jxw.sylu.edu.cn', pathname: '/xspjgl/sub.html' },
  getComputedStyle: () => ({ display: 'block', visibility: 'visible' }),
};
subDoc.defaultView = subWin;
q1.ownerDocument = subDoc;
const topDoc = {
  defaultView: globalThis.window,
  querySelectorAll: (sel) => (showBadModals && sel.includes('bootbox-accept')) ? [badParentBtn] : [],
  querySelector: () => null,
};
globalThis.window.frames = [subWin];
globalThis.window.document = topDoc;
globalThis.document = topDoc;
const modalRes = JSON.parse(eval($submitBadModalJs));
for (const fn of timers) fn();

// 4. JSON digest collision check (multi-select & aria checkbox & dual-range placeholder & value=-1 '无意见')
const ms = {
  tagName: 'SELECT', id: 'ms', name: 'tags', multiple: true, value: 'alpha,1:beta',
  options: [{ value: 'alpha,1:beta', text: 'A', selected: true }],
  offsetWidth: 10, offsetHeight: 10, disabled: false,
  classList: { contains: () => false }, hasAttribute: () => false, getAttribute: () => null, closest: () => null,
};
const validNeg1 = {
  tagName: 'SELECT', id: 's_neg', name: 'choice', multiple: false, selectedIndex: 0, value: '-1', required: true,
  options: [{ value: '-1', text: '无意见', selected: true }],
  offsetWidth: 10, offsetHeight: 10, disabled: false,
  classList: { contains: () => false }, hasAttribute: (k) => k === 'required', getAttribute: () => null, closest: () => null,
};
const ariaChk = makeEl('div', { id: 'ac', attrs: { role: 'checkbox', 'aria-required': 'true', 'aria-checked': 'false' } });
const dualPh = makeEl('input', { id: 'dp', name: 'score', type: 'text', value: '5', attrs: { placeholder: '范围0-5或范围0-10' } });
const dDoc = {
  defaultView: globalThis.window,
  querySelectorAll(sel) {
    if (sel === 'select') return [ms, validNeg1];
    if (sel.includes('role="checkbox"')) return [ariaChk];
    if (sel.startsWith('input:not(')) return [dualPh];
    return [];
  },
  querySelector: () => null,
};
ms.ownerDocument = dDoc; validNeg1.ownerDocument = dDoc; ariaChk.ownerDocument = dDoc; dualPh.ownerDocument = dDoc;
globalThis.window.frames = [];
globalThis.window.document = dDoc;
globalThis.document = dDoc;
const sumA = JSON.parse(eval($summaryCollisionJs));
ms.options = [{ value: 'alpha', text: 'A', selected: true }, { value: 'beta', text: 'B', selected: true }];
const sumB = JSON.parse(eval($summaryCollisionJs));

console.log(JSON.stringify({
  saveThrowDispatched: saveThrowRes.dispatched === true && !!saveThrowRes.error,
  submitThrowDispatched: submitThrowRes.dispatched === true && !!submitThrowRes.error,
  submitClearedOnThrow,
  seqCancelPreservedNew,
  modalResOk: modalRes.success === true,
  badParentClicked: badParentBtn._clicked,
  badSameClicked: badSameBtn._clicked,
  digestDistinct: sumA.formDigest !== sumB.formDigest,
  unknownControls: sumA.unknownControls,
}));
''');

      expect(output['saveThrowDispatched'], isTrue, reason: output.toString());
      expect(output['submitThrowDispatched'], isTrue, reason: output.toString());
      expect(output['submitClearedOnThrow'], isTrue, reason: output.toString());
      expect(output['seqCancelPreservedNew'], isTrue, reason: output.toString());
      expect(output['modalResOk'], isTrue, reason: output.toString());
      expect(output['badParentClicked'], 0, reason: output.toString());
      expect(output['badSameClicked'], 0, reason: output.toString());
      expect(output['digestDistinct'], isTrue, reason: output.toString());
      final unknowns = (output['unknownControls'] as List).join(' | ');
      expect(unknowns, contains('自定义勾选'));
      expect(unknowns, contains('范围不明确'));
      expect(unknowns, isNot(contains('choice')));
    }, skip: !hasNode);

    test('Real JS: round-4 guards (off-path iframe skipped by fill, destroyed iframe aborts confirm, draft modal rejected, checkbox value digest, dual bare range, whitespace negation)',
        () async {
      final fillJs = jsonEncode(buildFillScript());
      final submitJs = jsonEncode(buildSubmitCurrentScript(
        opId: 'op_r4',
        expectedFingerprint: 'r1|高数|张老师',
        expectedFormDigest: '[["R","top/0|doc|q1",["on",0,"q1_1","10",10]]]',
        requireSaved: true,
        opSeq: 1,
      ));
      final saveDraftModalJs = jsonEncode(buildSubmitCurrentScript(
        opId: 'op_draft',
        expectedFingerprint: 'r1|高数|张老师',
        expectedFormDigest: '[["R","top|doc|q1",["on",0,"q1_1","10",10]]]',
        requireSaved: true,
        opSeq: 2,
      ));
      final saveNegPendingJs = jsonEncode(buildSaveCurrentScript(
        expectedFingerprint: 'r1|高数|张老师',
        requirePending: true,
        opSeq: 3,
      ));
      final summaryJs = jsonEncode(buildFormSummaryScript());
      final output = await _runJsInNode('''
$_domShim
// 1. Off-path iframe skipped by buildFillScript
const offInput = makeEl('input', { id: 'off_r', name: 'off_q', type: 'radio', value: '1', attrs: { 'data-score': '10' } });
const offDoc = { querySelectorAll: (s) => s === 'input[type="radio"]' ? [offInput] : [], querySelector: () => null };
const offWin = { document: offDoc, frames: [], location: { origin: 'https://jxw.sylu.edu.cn', pathname: '/xtgl/other.html' }, getComputedStyle: () => ({ display: 'block', visibility: 'visible' }) };
offDoc.defaultView = offWin; offInput.ownerDocument = offDoc;

const evalRadios = [];
for (let i = 0; i < 3; i++) {
  const s = [];
  const lo = makeEl('input', { id: 'g'+i+'l', name: 'g'+i, type: 'radio', value: '5', attrs: { 'data-score': '5' }, siblings: s });
  const hi = makeEl('input', { id: 'g'+i+'h', name: 'g'+i, type: 'radio', value: '10', attrs: { 'data-score': '10' }, siblings: s });
  s.push(lo, hi); evalRadios.push(lo, hi);
}
const dualBare = makeEl('input', { id: 'db', name: 'sc', type: 'text', value: '', container: { textContent: '评分范围 0-5 或 0-10' } });
const chk = makeEl('input', { id: 'c1', name: 'ck', type: 'checkbox', value: 'good', checked: true });
const topDoc = {
  defaultView: null,
  querySelectorAll(sel) {
    if (sel === 'input[type="radio"]') return evalRadios;
    if (sel.startsWith('input:not(')) return [dualBare];
    if (sel === 'input[type="checkbox"]') return [chk];
    return [];
  },
  querySelector: () => null,
};
globalThis.window = {
  location: { origin: 'https://jxw.sylu.edu.cn', pathname: '/xspjgl/index.html' },
  getComputedStyle: () => ({ display: 'block', visibility: 'visible' }),
  frames: [offWin],
  document: topDoc,
};
topDoc.defaultView = globalThis.window;
for (const r of evalRadios) r.ownerDocument = topDoc;
dualBare.ownerDocument = topDoc; chk.ownerDocument = topDoc;
globalThis.document = topDoc;
globalThis.Event = class { constructor(type) { this.type = type; } };
globalThis.HTMLInputElement = function() {};

const fillRes = JSON.parse(eval($fillJs));
const s1 = JSON.parse(eval($summaryJs));
chk.value = 'poor';
const s2 = JSON.parse(eval($summaryJs));

// 2. Destroyed iframe aborts tryConfirm
const timers = [];
globalThis.setTimeout = (fn) => { timers.push(fn); return timers.length; };
globalThis.clearTimeout = () => {};
const headers = [{ textContent: '课程' }, { textContent: '教师' }, { textContent: '状态' }];
const q1 = makeEl('input', { id: 'q1_1', name: 'q1', type: 'radio', value: '10', checked: true, attrs: { 'data-score': '10' } });
const subBtn = makeEl('button', { textContent: '提交' });
const parentConfirm = makeEl('button', { className: 'bootbox-accept', textContent: '确定', parentElement: makeEl('div', { className: 'bootbox', textContent: '确认提交评价？' }) });
let opened = false;
subBtn.click = () => { subBtn._clicked++; opened = true; };
const subRow = { getAttribute: (k) => k === 'id' ? 'r1' : null, querySelectorAll: () => [{ textContent: '高数' }, { textContent: '张老师' }, { textContent: '已保存' }] };
const subDoc = {
  defaultView: null,
  querySelectorAll(sel) {
    if (sel === '.ui-jqgrid-htable th') return headers;
    if (sel === 'input[type="radio"]') return [q1];
    if (sel.startsWith('button,')) return [subBtn];
    return [];
  },
  querySelector: (sel) => sel === 'tr.ui-state-highlight' ? subRow : null,
};
const subWin = { document: subDoc, frames: [], location: { origin: 'https://jxw.sylu.edu.cn', pathname: '/xspjgl/sub.html' }, getComputedStyle: () => ({ display: 'block', visibility: 'visible' }) };
subDoc.defaultView = subWin; q1.ownerDocument = subDoc;
globalThis.window.frames = [subWin];
globalThis.window.document = { defaultView: globalThis.window, querySelector: () => null, querySelectorAll: (s) => (opened && s.includes('bootbox-accept')) ? [parentConfirm] : [] };
globalThis.document = globalThis.window.document;
const subRes = JSON.parse(eval($submitJs));
// Destroy iframe before timer runs
subDoc.defaultView = null;
for (const fn of timers) fn();

// 3. Same-doc draft modal rejected + not\tpending rejected
const draftModalBtn = makeEl('button', { className: 'bootbox-accept', textContent: '确定', parentElement: makeEl('div', { className: 'bootbox', textContent: '是否保存为草稿？' }) });
const mainSubmit = makeEl('button', { textContent: '提交' });
const mainSave = makeEl('button', { textContent: '保存' });
let showDraft = false;
mainSubmit.click = () => { mainSubmit._clicked++; showDraft = true; };
const timers2 = [];
globalThis.setTimeout = (fn) => { timers2.push(fn); return timers2.length; };
let curSt = '已保存';
const mRow = { getAttribute: (k) => k === 'id' ? 'r1' : null, querySelectorAll: () => [{ textContent: '高数' }, { textContent: '张老师' }, { textContent: curSt }] };
const mDoc = {
  defaultView: globalThis.window,
  querySelectorAll(sel) {
    if (sel === '.ui-jqgrid-htable th') return headers;
    if (sel === 'input[type="radio"]') return [q1];
    if (sel.startsWith('button,')) return [mainSubmit, mainSave];
    if (sel.includes('bootbox-accept')) return showDraft ? [draftModalBtn] : [];
    return [];
  },
  querySelector: (sel) => sel === 'tr.ui-state-highlight' ? mRow : null,
};
q1.ownerDocument = mDoc;
globalThis.window.frames = [];
globalThis.window.document = mDoc;
globalThis.document = mDoc;
eval($saveDraftModalJs);
for (const fn of timers2) fn();
curSt = 'not\tpending';
const negPendRes = JSON.parse(eval($saveNegPendingJs));

console.log(JSON.stringify({
  offInputUntouched: !offInput.checked,
  dualBareFlagged: (fillRes.unknownControls || []).join(' ').includes('范围不明确'),
  chkDigestChanged: s1.formDigest !== s2.formDigest,
  subOk: subRes.success === true,
  parentConfirmAfterDestroy: parentConfirm._clicked,
  draftClicked: draftModalBtn._clicked,
  negPendBlocked: !!negPendRes.error && mainSave._clicked === 0,
}));
''');

      expect(output['offInputUntouched'], isTrue, reason: output.toString());
      expect(output['dualBareFlagged'], isTrue, reason: output.toString());
      expect(output['chkDigestChanged'], isTrue, reason: output.toString());
      expect(output['subOk'], isTrue, reason: output.toString());
      expect(output['parentConfirmAfterDestroy'], 0, reason: output.toString());
      expect(output['draftClicked'], 0, reason: output.toString());
      expect(output['negPendBlocked'], isTrue, reason: output.toString());
    }, skip: !hasNode);

    test('Real JS: round-5 guards (multi-form doc refuses button click, requireSelected ignores unhighlighted row, off-path list iframe rejected)',
        () async {
      final submitMultiFormJs = jsonEncode(buildSubmitCurrentScript(
        opId: 'op_mf',
        expectedFingerprint: 'rA|高数|张老师',
        expectedFormDigest: '[["R","top|form:#0|qa",["on",0,"qa_1","10",10]],["R","top|form:#1|qb",["on",0,"qb_1","10",10]]]',
        requireSaved: true,
        opSeq: 1,
      ));
      final snapSelectedJs = jsonEncode(buildSaveSnapshotScript(
        targetRowId: 'rB',
        targetFingerprint: 'rB|英语|李老师',
        requireSelected: true,
      ));
      final selectOffPathJs = jsonEncode(buildSelectNextPendingScript('r_off'));
      final output = await _runJsInNode('''
$_domShim
const headers = [{ textContent: '课程' }, { textContent: '教师' }, { textContent: '状态' }];
// 1. Two forms with controls in same doc -> refuse button click even if only form B's button is enabled.
const rA = makeEl('input', { id: 'qa_1', name: 'qa', type: 'radio', value: '10', checked: true, attrs: { 'data-score': '10' } });
const rB = makeEl('input', { id: 'qb_1', name: 'qb', type: 'radio', value: '10', checked: true, attrs: { 'data-score': '10' } });
const btnA = makeEl('button', { textContent: '提交', disabled: true });
const btnB = makeEl('button', { textContent: '提交', disabled: false });
const formA = { querySelectorAll: (s) => s.includes('input') ? [rA] : [btnA] };
const formB = { querySelectorAll: (s) => s.includes('input') ? [rB] : [btnB] };
rA.form = formA; rB.form = formB;
const rowA = { getAttribute: (k) => k === 'id' ? 'rA' : null, classList: { contains: (c) => c === 'ui-state-highlight' }, querySelectorAll: () => [{ textContent: '高数' }, { textContent: '张老师' }, { textContent: '已保存' }] };
const rowB = { getAttribute: (k) => k === 'id' ? 'rB' : null, classList: { contains: () => false }, querySelectorAll: () => [{ textContent: '英语' }, { textContent: '李老师' }, { textContent: '未评' }] };
const table = { querySelectorAll: (s) => s === 'tr.jqgrow' ? [rowA, rowB] : (s === 'tr.ui-state-highlight' ? [rowA] : []) };
const doc = {
  defaultView: null,
  querySelectorAll(s) {
    if (s === 'table.ui-jqgrid-btable') return [table];
    if (s === '.ui-jqgrid-htable th') return headers;
    if (s === 'form') return [formA, formB];
    if (s === 'input[type="radio"]') return [rA, rB];
    if (s === 'input, textarea, select, [contenteditable]') return [rA, rB];
    if (s.startsWith('button,')) return [btnA, btnB];
    return [];
  },
  querySelector: (s) => s === 'tr.ui-state-highlight' ? rowA : null,
};
globalThis.window = {
  location: { origin: 'https://jxw.sylu.edu.cn', pathname: '/xspjgl/index.html' },
  getComputedStyle: () => ({ display: 'block', visibility: 'visible' }),
  frames: [],
  document: doc,
};
doc.defaultView = globalThis.window; rA.ownerDocument = doc; rB.ownerDocument = doc;
globalThis.document = doc;
const mfRes = JSON.parse(eval($submitMultiFormJs));
const snapSelRes = JSON.parse(eval($snapSelectedJs));

// 2. Off-path list iframe rejected by buildSelectNextPendingScript
const offRow = makeEl('tr', { id: 'r_off', className: 'jqgrow' });
offRow.querySelectorAll = () => [{ textContent: '其他' }, { textContent: '王' }, { textContent: '未评' }];
const offTable = { querySelectorAll: (s) => s === 'tr.jqgrow' ? [offRow] : [] };
const offDoc = { querySelectorAll: (s) => s === 'table.ui-jqgrid-btable' ? [offTable] : [], querySelector: () => null, getElementById: () => offRow };
const offWin = { document: offDoc, frames: [], location: { origin: 'https://jxw.sylu.edu.cn', pathname: '/xtgl/other.html' } };
globalThis.window.frames = [offWin];
globalThis.window.document = { defaultView: globalThis.window, querySelectorAll: () => [], querySelector: () => null };
globalThis.document = globalThis.window.document;
const offSelRes = JSON.parse(eval($selectOffPathJs));

console.log(JSON.stringify({
  mfBlocked: !!mfRes.error && btnB._clicked === 0,
  snapUnselectedCount: snapSelRes.matchCount,
  offSelBlocked: !!offSelRes.error && offRow._clicked === 0,
}));
''');

      expect(output['mfBlocked'], isTrue, reason: output.toString());
      expect(output['snapUnselectedCount'], 0, reason: output.toString());
      expect(output['offSelBlocked'], isTrue, reason: output.toString());
    }, skip: !hasNode);

    test('Real JS: multi-form guard counts disabled and external form= controls',
        () async {
      final submitJs = jsonEncode(buildSubmitCurrentScript(
        opId: 'op_mf_ext',
        expectedFingerprint: 'rA|高数|张老师',
        expectedFormDigest: '[["R","top|form:#0|qa",["dis",0,"qa_1","10",10]],["R","top|form:#1|qb",["on",0,"qb_1","10",10]]]',
        requireSaved: true,
        opSeq: 1,
      ));
      final output = await _runJsInNode('''
$_domShim
const headers = [{ textContent: '课程' }, { textContent: '教师' }, { textContent: '状态' }];
const formA = { id: 'fA', querySelectorAll: () => [] };
const formB = { id: 'fB', querySelectorAll: () => [] };
// Control for formA is disabled and attached via .form (external to formA DOM subtree).
const rA = makeEl('input', { id: 'qa_1', name: 'qa', type: 'radio', value: '10', checked: true, disabled: true, form: formA, attrs: { 'data-score': '10' } });
const rB = makeEl('input', { id: 'qb_1', name: 'qb', type: 'radio', value: '10', checked: true, form: formB, attrs: { 'data-score': '10' } });
const btnB = makeEl('button', { textContent: '提交', disabled: false });
const rowA = { getAttribute: (k) => k === 'id' ? 'rA' : null, classList: { contains: (c) => c === 'ui-state-highlight' }, querySelectorAll: () => [{ textContent: '高数' }, { textContent: '张老师' }, { textContent: '已保存' }] };
const table = { querySelectorAll: (s) => s === 'tr.jqgrow' ? [rowA] : (s === 'tr.ui-state-highlight' ? [rowA] : []) };
const doc = {
  defaultView: null,
  querySelectorAll(s) {
    if (s === 'table.ui-jqgrid-btable') return [table];
    if (s === '.ui-jqgrid-htable th') return headers;
    if (s === 'form') return [formA, formB];
    if (s === 'input[type="radio"]') return [rA, rB];
    if (s === 'input, textarea, select, [contenteditable]') return [rA, rB];
    if (s.startsWith('button,')) return [btnB];
    return [];
  },
  querySelector: (s) => s === 'tr.ui-state-highlight' ? rowA : null,
};
globalThis.window = {
  location: { origin: 'https://jxw.sylu.edu.cn', pathname: '/xspjgl/index.html' },
  getComputedStyle: () => ({ display: 'block', visibility: 'visible' }),
  frames: [],
  document: doc,
};
doc.defaultView = globalThis.window; rA.ownerDocument = doc; rB.ownerDocument = doc;
globalThis.document = doc;
const res = JSON.parse(eval($submitJs));
console.log(JSON.stringify({ blocked: !!res.error && btnB._clicked === 0 }));
''');
      expect(output['blocked'], isTrue, reason: output.toString());
    }, skip: !hasNode);
  });
}
