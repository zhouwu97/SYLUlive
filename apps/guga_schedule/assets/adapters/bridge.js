// All code substitutions come from bundled assets. Native and JS both check the active origin.
((runAdapter) => {
  if (location.origin !== __ORIGIN__) return false;
  // 有的教务页面（如沈理正方）把 Array、Object、String 等内置方法换成了回调参数顺序不同的实现。
  // 采集期间用同源空白 iframe 的原生实现临时替换被改写的方法，结束后还原；未改写的页面不受影响。
  // 这里只用索引循环和 clean 上的 Reflect，避免调用页面改写过的方法。
  const restoreBuiltins = (() => {
    const saved = [];
    try {
      let frame = document.getElementById('__gugaNatives');
      if (!frame) {
        frame = document.createElement('iframe');
        frame.id = '__gugaNatives';
        frame.style.display = 'none';
        document.documentElement.appendChild(frame);
      }
      const clean = frame.contentWindow, R = clean.Reflect, source = clean.Function.prototype.toString;
      const isNative = f => { try { return /\[native code\]\s*\}$/.test(source.call(f)); } catch (_) { return false; } };
      const names = ['Array', 'Object', 'String', 'Number', 'Boolean', 'Function', 'Promise', 'Date',
        'RegExp', 'Map', 'Set', 'JSON', 'Math'];
      for (let i = 0; i < names.length; i++) {
        const pairs = [[globalThis[names[i]], clean[names[i]]],
          [globalThis[names[i]]?.prototype, clean[names[i]]?.prototype]];
        for (let j = 0; j < 2; j++) {
          const [target, native] = pairs[j];
          if (!target || !native) continue;
          const keys = R.ownKeys(native);
          for (let k = 0; k < keys.length; k++) {
            const was = R.getOwnPropertyDescriptor(target, keys[k]);
            const value = R.getOwnPropertyDescriptor(native, keys[k])?.value;
            if (typeof value !== 'function' || typeof was?.value !== 'function' || isNative(was.value)) continue;
            if (R.defineProperty(target, keys[k], {...was, value})) saved.push([target, keys[k], was]);
          }
        }
      }
    } catch (_) { /* 取不到原生实现时按页面现状执行。 */ }
    return () => { for (let i = 0; i < saved.length; i++) Reflect.defineProperty(...saved[i]); };
  })();
  const state = {token: __TOKEN__, result: null, question: null, toast: null};
  globalThis.__gugaCapture = state;
  const options = __OPTIONS__;
  const documents = [document];
  for (let i = 0; i < documents.length && i < 24; i++) {
    for (const frame of documents[i].querySelectorAll('iframe,frame')) {
      try {
        if (frame.contentDocument && frame.contentWindow.origin === location.origin &&
            !documents.includes(frame.contentDocument)) documents.push(frame.contentDocument);
      } catch (_) { /* 只读取同源课表。 */ }
    }
  }
  const page = documents.find(d => d.querySelector('#manualArrangeCourseTable,#dqxnxqkclb') ||
    (d.querySelector('#xnm') && d.querySelector('#xqm'))) || document;
  const realm = page.defaultView;
  const unpack = value => typeof value === 'string' ? JSON.parse(value) : value;
  const captureTools = {
    get presetTimeSlots() {
      return (options.periods || []).map(([startTime, endTime], i) => ({
        number: i + 1, startTime, endTime
      }));
    },
    async waitForLogin(wait) {
      state.waitingForLogin = true;
      try { return await wait(); } finally { state.waitingForLogin = false; }
    },
    // 旧树维学期接口允许单引号、裸键和尾逗号。只解析数据字面量。
    parseSemesterData(text) {
      const tokens = /"(?:\\.|[^"\\])*"|'(?:\\.|[^'\\])*'|([\w$]+)(?=\s*:)|,(?=\s*[}\]])/g;
      const json = text.replace(tokens, (token, key) => {
        if (key !== undefined) return JSON.stringify(key);
        if (token === ',') return '';
        if (token[0] !== "'") return token;
        const value = token.slice(1, -1).replace(/\\.|"/g, ch => {
          if (ch === "\\'") return "'";
          return ch === '"' ? '\\"' : ch;
        });
        return '"' + value + '"';
      });
      try { return JSON.parse(json); }
      catch (_) { throw Error('教务学期列表格式无效，请登录后重试'); }
    }
  };
  let rows = null, slots = [], combo = null, config = {}, term = '', sequence = 0;
  let lastMessage = '';
  const ask = (kind, title, message, value, validator) => new Promise(resolve => {
    const question = {id: ++sequence, kind, title, message, value};
    state.question = question;
    state.answer = answer => {
      if (kind === 'input' && answer != null && validator) {
        const validate = typeof validator === 'function' ? validator : host[validator];
        const error = validate(answer);
        if (typeof error === 'string' && error.length) {
          state.question = {...question, id: ++sequence, value: answer, error};
          return;
        }
      }
      state.question = null;
      state.answer = null;
      if (kind === 'select' && answer != null && /学期/.test(title)) term = String(message[answer]);
      resolve(kind === 'alert' ? answer === true : answer);
    };
  });
  const notices = {
    showToast(message) {
      lastMessage = String(message).slice(0,160);
      const captured = rows !== null && /(?:成功导入|导入成功|已导入|保存成功|已保存)/.test(lastMessage);
      state.toast = {id: ++sequence, message: captured ? '已采集，核对预览后保存' : lastMessage};
    },
    notifyTaskCompletion() { state.done = true; }
  };
  function checkSlots(list) {
    let lastEnd = '';
    if (!Array.isArray(list) || !list.length || list.length > 48 ||
        list.some((s,i) => {
          const bad = !s || Number(s.number) !== i+1 ||
            !/^(?:[01]\d|2[0-3]):[0-5]\d$/.test(s.startTime) ||
            !/^(?:[01]\d|2[0-3]):[0-5]\d$/.test(s.endTime) ||
            s.startTime >= s.endTime || s.startTime < lastEnd;
          lastEnd = s?.endTime;
          return bad;
        })) throw Error('作息节次或钟点无效');
    return list;
  }
  const api = {
    async saveImportedCourses(value) {
      const batch = unpack(value);
      if (!Array.isArray(batch)) throw Error('课程列表格式错误');
      rows = (rows || []).concat(batch);
      return true;
    },
    async savePresetTimeSlots(value) {
      slots = checkSlots(unpack(value));
      combo = null;
      return true;
    },
    async saveComboSchedule(value) {
      if (!slots.length) throw Error('请先保存基础作息');
      const plan = unpack(value);
      if (!Array.isArray(plan?.publicSchedules)) throw Error('组合作息缺少公共模板');
      const schedules = plan.publicSchedules.map(template => {
        const iso = s => typeof s === 'string' && /^\d{4}-\d\d-\d\d$/.test(s) &&
          Number.isFinite(Date.parse(s)) && new Date(s).toISOString().slice(0,10) === s;
        if (!iso(template.startDate) || !iso(template.endDate) || template.startDate > template.endDate)
          throw Error('组合作息日期无效');
        const merged = slots.slice();
        for (const slot of template.timeSlots || []) {
          if (!Number.isInteger(+slot.number) || slot.number < 1 || slot.number > slots.length)
            throw Error('组合作息含未知节次');
          merged[slot.number - 1] = {...merged[slot.number - 1], ...slot};
        }
        return {...template, timeSlots: checkSlots(merged)};
      });
      combo = {name: plan.name || '', publicSchedules: schedules};
      return true;
    },
    async saveCourseConfig(value) { Object.assign(config, unpack(value)); return true; },
    showAlert: (title, message, button) => ask('alert', title, message, button),
    showPrompt: (title, tip, value, validator) => ask('input', title, tip, value, validator),
    showSingleSelection: (title, items, selected) => ask('select', title, unpack(items), selected)
  };
  // Page libraries and read-only browser properties retain their real receiver. The adapter's
  // validators, flags and bridge aliases live only for this capture.
  const quiet = Object.fromEntries(['log','info','warn','error','debug','table','group','groupEnd','time','timeEnd','trace'].map(k => [k, () => {}]));
  const overlay = Object.assign(Object.create(null), {
    console: quiet, shiguangBridge: notices, AndroidBridge: notices,
    shiguangBridgePromise: api, AndroidBridgePromise: api,
    __NJU_SCHEDULE_IMPORT_CONFIG__: {semester_start_monday: options.semesterStart, week_count: options.weekCount}
  });
  const host = new Proxy(overlay, {
    get(target, key) {
      if (Object.prototype.hasOwnProperty.call(target, key)) return target[key];
      if (key === 'location') return /^https?:$/.test(page.location.protocol) ? page.location : location;
      const value = realm[key];
      return typeof value === 'function' && !value.prototype ? value.bind(realm) : value;
    },
    set(target,key,value) {
      if (key === 'location') realm.location.href = value;
      else target[key] = value;
      return true;
    }
  });
  (async () => {
    try {
      if (options.prepareSelection) {
        const btn = page.querySelector('.yxkc-window-btn');
        if (!btn) throw Error('请先打开已选课程页面');
        btn.click();
        page.querySelector('.jqx-tabs-titleContentWrapper')?.click();
      }
      if (options.delayMs) await new Promise(r => setTimeout(r, options.delayMs));
      const returned = await runAdapter(host, page, quiet, notices, notices, api, api, host, captureTools);
      if (typeof returned === 'string') {
        const nju = JSON.parse(decodeURIComponent(returned));
        if (nju.error) throw Error('学校未返回可解析的课表，请检查登录状态');
        rows = unpack(nju.courses);
        if (!Array.isArray(rows)) throw Error('教务页面缺少课程列表');
        term = nju.name || '';
        config.skippedRows = nju.skippedRows || 0;
        config.semesterStartDate = nju.semester_start_monday || options.semesterStart;
        config.semesterTotalWeeks = nju.week_count || options.weekCount;
        if (options.periods) slots = captureTools.presetTimeSlots;
      }
      if (!Array.isArray(rows)) throw Error(lastMessage || '请登录后打开个人课表，再次采集');
      if (!rows.length && config.skippedRows > 0) throw Error('课表有未识别的排课，原课表已保留');
      state.result = {rows, slots, combo, config, term: config.sourceTerm || term};
    } catch (e) {
      const network = e.name === 'NetworkError';
      state.result = {error: network ? '教务请求失败，请检查登录状态和网络连接后重试' :
        String(e.message || '页面未匹配').slice(0,160), type: e.name || 'Error'};
    } finally {
      restoreBuiltins();
    }
  })();
  return true;
})(async function(window, document, console, shiguangBridge, AndroidBridge, shiguangBridgePromise, AndroidBridgePromise, globalThis, captureTools) {
  __ADAPTER__
})
