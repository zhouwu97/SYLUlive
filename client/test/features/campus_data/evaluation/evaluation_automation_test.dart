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
    _container: opts.container || null,
    _siblings: opts.siblings || null,
    _clicked: 0,
    classList: {
      contains: (cls) => (el.className || '').split(/\s+/).includes(cls),
    },
    hasAttribute: (k) => k in attrs,
    getAttribute: (k) => (k in attrs ? String(attrs[k]) : (k === 'id' && el.id ? el.id : null)),
    closest: (sel) => el._container || null,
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
const iframe0Win = { document: makeDoc(iframe0Radios, []), frames: [] };
const iframe1Win = { document: makeDoc(iframe1Radios, []), frames: [] };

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
const topDoc = {
  querySelector: () => null,
  querySelectorAll: () => [],
  getElementById: () => null,
};
globalThis.window = {
  location: { origin: 'https://jxw.sylu.edu.cn', pathname: '/xspjgl/xspj_cxXspjIndex.html' },
  getComputedStyle: () => ({ display: 'block', visibility: 'visible' }),
  frames: [{ document: iframeDoc, frames: [] }],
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
  makeEl('select', { id: 'sel_1', name: 'grade', value: '', container: { textContent: '总体等级' } }),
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
      ));
      final cancelJs = jsonEncode(buildCancelActiveOpScript());
      final mismatchJs = jsonEncode(buildSubmitCurrentScript(
        opId: 'op_mismatch',
        expectedFingerprint: 'r2|物理|王老师',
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
const submitBtn = makeEl('button', { textContent: '提交' });
const confirmBtn = makeEl('button', { className: 'bootbox-accept', textContent: '确定' });
let showModal = false;
submitBtn.click = () => { submitBtn._clicked++; showModal = true; };

const doc = {
  querySelectorAll(sel) {
    if (sel === '.ui-jqgrid-htable th') return headers;
    if (sel.includes('button')) return [submitBtn];
    if (sel.includes('bootbox-accept')) return showModal ? [confirmBtn] : [];
    return [];
  },
  querySelector: (sel) => sel === 'tr.ui-state-highlight' ? activeRow : null,
};
globalThis.window = {
  location: { origin: 'https://jxw.sylu.edu.cn', pathname: '/xspjgl/xspj_cxXspjIndex.html' },
  getComputedStyle: () => ({ display: 'inline-block', visibility: 'visible' }),
  frames: [],
  document: doc,
};
globalThis.document = doc;

const mismatchRes = JSON.parse(eval($mismatchJs));
const submitRes = JSON.parse(eval($submitJs));
const cancelRes = JSON.parse(eval($cancelJs));
// Flush any uncancelled timers.
for (const t of timers) {
  if (!t.cancelled) t.fn();
}
console.log(JSON.stringify({
  mismatchError: mismatchRes.error || null,
  submitOk: submitRes.success === true,
  cancelled: cancelRes.cancelled === true,
  confirmClicked: confirmBtn._clicked,
}));
''');

      expect(output['mismatchError'], isNotNull);
      expect(output['submitOk'], isTrue);
      expect(output['cancelled'], isTrue);
      expect(output['confirmClicked'], 0);
    }, skip: !hasNode);
  });
}
