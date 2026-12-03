// 沈阳理工大学本科正方教务。仅使用当前学校页面的本人会话。
const portal = 'https://jxw.sylu.edu.cn';
const loginPath = '/xtgl/login_slogin.html';
const bridge = window.shiguangBridgePromise;
const loginRequired = '请在沈理本科教务重新登录后再采集';
const text = value => typeof value === 'string' ? value.trim() : '';

if (location.origin !== portal || location.pathname === loginPath ||
    document.querySelector('form input[type="password"]')) throw Error(loginRequired);

const yearValue = value => /^(?:20\d{2}|2100)$/.test(value);
const labels = {'3': '第一学期', '12': '第二学期', '16': '第三学期（短学期）'};
const now = new Date();
// 与客户端 CourseTermCatalog 使用相同月份边界。
const inferredYear = now.getFullYear() - (now.getMonth() + 1 <= 7 ? 1 : 0);
const inferredTerm = now.getMonth() + 1 >= 2 && now.getMonth() + 1 <= 7 ? '12' : '3';
const pageYear = document.querySelector('#xnm,[name=xnm]')?.value;
const pageTerm = document.querySelector('#xqm,[name=xqm]')?.value;
window.validateSyluAcademicYear = value => yearValue(value) ? null : '请输入四位学年起始年份';
const year = await bridge.showPrompt(
  '选择学年', '输入学年的起始年份，例如 2026–2027 学年输入 2026',
  yearValue(pageYear) ? pageYear : String(inferredYear), 'validateSyluAcademicYear');
if (year == null) throw Error('已取消采集');
const codes = Object.keys(labels);
const index = await bridge.showSingleSelection(
  '选择学期', JSON.stringify(Object.values(labels)),
  codes.indexOf(codes.includes(pageTerm) ? pageTerm : inferredTerm));
if (index == null) throw Error('已取消采集');
const term = codes[index];

async function request(path, fields, signal) {
  const response = await fetch(portal + path, {
    method: 'POST',
    mode: 'same-origin',
    credentials: 'same-origin',
    headers: {
      'Content-Type': 'application/x-www-form-urlencoded;charset=UTF-8',
      'X-Requested-With': 'XMLHttpRequest',
    },
    body: new URLSearchParams({xnm: year, xqm: term, ...fields}),
    signal,
  });
  const body = await response.text();
  if (response.status === 401 || response.status === 403 || response.url.includes(loginPath) ||
      (/^\s*</.test(body) && /login_slogin|用户登录|统一身份认证|type=["']password/i.test(body))) {
    throw Error(loginRequired);
  }
  if (!response.ok) throw Error('沈理教务请求失败，请重试');
  try { return JSON.parse(body); }
  catch (_) { throw Error('沈理教务未返回可识别的课表数据'); }
}

function weeksFor(expression) {
  const weeks = new Set();
  for (const part of text(expression).split(/[,，、;；]/)) {
    const match = part.trim().match(/^(\d+)\s*(?:[-~～至到—–]\s*(\d+))?\s*周?\s*[（(]?\s*([单双])?\s*[）)]?\s*周?$/);
    if (!match) return [];
    const start = Number(match[1]), end = Number(match[2] ?? match[1]);
    if (start < 1 || end < start || end > 60) return [];
    for (let week = start; week <= end; week++) {
      if (match[3] === '单' && week % 2 === 0 || match[3] === '双' && week % 2 === 1) continue;
      weeks.add(week);
    }
  }
  return [...weeks].sort((a, b) => a - b);
}

function dateOnly(value) {
  const match = text(value).match(/^(\d{4})[-/年](\d{1,2})[-/月](\d{1,2})(?=$|[ T日/至])/);
  if (!match) return null;
  const iso = [match[1], match[2].padStart(2, '0'), match[3].padStart(2, '0')].join('-');
  const date = new Date(iso + 'T00:00:00Z');
  return Number.isFinite(date.valueOf()) && date.toISOString().slice(0, 10) === iso ? iso : null;
}

async function semesterStart(payload) {
  const reported = dateOnly(payload.xqksrq);
  if (reported) return reported;
  const controller = new AbortController();
  const timer = setTimeout(() => controller.abort(), 5000);
  try {
    const calendar = await request('/kbcx/xskbcxZccx_cxZcByXnxq.html?gnmkdm=N2154', {}, controller.signal);
    const first = Array.isArray(calendar) ? calendar.find(week =>
      /^(?:第)?1(?:周)?$/.test(String(week?.zs ?? week?.zsmc ?? '').trim())) : null;
    return dateOnly(first?.rq ?? first?.zcrq ?? first?.ksrq);
  } catch (_) {
    return null;
  } finally {
    clearTimeout(timer);
  }
}

window.shiguangBridge.showToast('正在读取沈理本科课表…');
const payload = await request('/kbcx/xskbcx_cxXsKb.html', {kblx: '1'});
if (!Array.isArray(payload?.kbList)) throw Error('沈理教务未返回课表列表，请确认登录后重试');

const slots = captureTools.presetTimeSlots;
const courses = [];
// 跳过的排课带上课名和原文，预览里直接告诉用户是哪门课、哪里没认出来。
const skipped = [];
const skip = (row, reason) => skipped.push(
  `「${text(row?.kcmc) || '未命名课程'}」${reason}，未导入，可在课表里手动补上`);
for (const row of payload.kbList) {
  const name = text(row?.kcmc);
  const day = Number(row?.xqj);
  const sections = String(row?.jc ?? '').trim().match(/^(\d+)\s*(?:[-~～至到—–]\s*(\d+))?\s*节?$/);
  if (!name) { skip(row, '缺少课程名'); continue; }
  if (!Number.isInteger(day) || day < 1 || day > 7) { skip(row, '没有上课星期'); continue; }
  if (!sections) { skip(row, `节次「${text(row?.jc) || '空'}」无法识别`); continue; }
  const startSection = Number(sections[1]), endSection = Number(sections[2] ?? sections[1]);
  const weeks = weeksFor(row.zcd);
  if (startSection < 1 || endSection < startSection || endSection > slots.length) {
    skip(row, `节次「${text(row.jc)}」超出 ${slots.length} 节作息`); continue;
  }
  if (!weeks.length) { skip(row, `周次「${text(row.zcd) || '空'}」无法识别`); continue; }
  courses.push({
    name, day, startSection, endSection, weeks,
    teacher: text(row.xm), position: text(row.cdmc),
    courseCode: text(row.kch_id ?? row.kch), teachingClassId: text(row.jxb_id),
  });
}

const start = await semesterStart(payload);
await bridge.savePresetTimeSlots(JSON.stringify(slots));
await bridge.saveCourseConfig(JSON.stringify({
  sourceTerm: year + '-' + (Number(year) + 1) + ' ' + labels[term],
  skippedRows: skipped.length,
  skippedCourses: skipped,
  semesterStartDate: start,
  confirmSemesterStart: start == null,
}));
await bridge.saveImportedCourses(JSON.stringify(courses));
window.shiguangBridge.notifyTaskCompletion();
