// 咕嘎自有适配：遵义医科大学（广州乘方教务，https://jwxt.zmu.edu.cn）。
// 乘方有两条产品线，登录后哪一页返回学期下拉 #xnxqdm 就走哪条：
//   新版：GET  /new/student/xsgrkb/week.page              学期下拉 + 作息 businessHours
//         POST /new/student/xsgrkb/getCalendarWeekDatas   整学期课程 {code, data:[...]}
//   旧版：GET  /xsgrkbcx!getXsgrbkList.action             学期下拉
//         GET  /xsgrkbcx!getKbRq.action?xnxqdm=&zc=       [[课次...],[星期→日期...]]，zc 为空时给全学期，
//                                                        每条课次带 zc 周次、jcdm2 节次("04,05")
// 作息只取教务自己给出的 businessHours；取不到时由预览沿用本表作息。

const NEW_WEEK_PAGE = "/new/student/xsgrkb/week.page";
const NEW_COURSE_API = "/new/student/xsgrkb/getCalendarWeekDatas";
const OLD_SEMESTER_PAGE = "/xsgrkbcx!getXsgrbkList.action";
const OLD_COURSE_API = "/xsgrkbcx!getKbRq.action";
const COURSE_NOT_FOUND = '没找到课表接口，请确认填写的是教务系统登录页网址';

const sortedUnique = numbers => [...new Set(numbers)].sort((a, b) => a - b);

// "1-4,7"、"1,2,3"、"3周" 均可。
function parseWeeks(raw) {
    const weeks = [];
    String(raw == null ? "" : raw).replace(/[，、]/g, ",").split(",").forEach(part => {
        const text = part.replace(/周/g, "").trim();
        const range = text.match(/^(\d+)\s*[-~]\s*(\d+)$/);
        if (range) {
            for (let w = +range[1]; w <= +range[2]; w++) weeks.push(w);
        } else if (/^\d+$/.test(text) && +text > 0) {
            weeks.push(+text);
        }
    });
    return sortedUnique(weeks);
}

// jcdm2 为 "04,05"；只有 jcdm 时为两位一组的 "0405"。
function parseSections(item) {
    const list = item.jcdm2 ? String(item.jcdm2).split(/[,，]/) : String(item.jcdm || "").match(/\d{2}/g) || [];
    return sortedUnique(list.map(s => parseInt(s, 10)).filter(n => n > 0));
}

const cleanTeacher = raw => String(raw || "").replace(/\[[^\]]*\]/g, "")
    .split(/[,，、]/).map(s => s.trim()).filter(Boolean).join("、") || "未知";
const cleanPosition = raw => String(raw || "").replace(/\\/g, "/").replace(/\s+/g, " ").trim() || "待定";

function mergeCourse(map, course) {
    const key = [course.name, course.teacher, course.position, course.day, course.startSection, course.endSection].join("|");
    const existing = map.get(key);
    if (existing) existing.weeks = sortedUnique(existing.weeks.concat(course.weeks));
    else map.set(key, course);
}

const sortCourses = map => [...map.values()].sort((a, b) =>
    a.day - b.day || a.startSection - b.startSection || a.name.localeCompare(b.name));

function readSemesters(html) {
    const select = new DOMParser().parseFromString(html, "text/html").getElementById("xnxqdm");
    if (!select) return null;
    const options = [...select.querySelectorAll("option")].filter(o => o.value);
    if (!options.length) return null;
    const selected = Math.max(0, options.findIndex(o => o.selected || o.hasAttribute("selected")));
    return {
        labels: options.map(o => o.textContent.trim() || o.value),
        values: options.map(o => o.value),
        selected
    };
}

function readBusinessHours(html) {
    const match = html.match(/var\s+businessHours\s*=\s*\$\.parseJSON\('(\[.*?\])'\)/);
    if (!match) return [];
    return JSON.parse(match[1])
        .map(item => ({
            number: parseInt(item.jcdm, 10),
            startTime: String(item.qssj || "").slice(0, 5),
            endTime: String(item.jssj || "").slice(0, 5)
        }))
        .filter(slot => slot.number > 0 && slot.startTime && slot.endTime)
        .sort((a, b) => a.number - b.number);
}

async function getText(path) {
    const response = await fetch(path, { credentials: "include" });
    if (!response.ok) return "";
    return response.text();
}

async function fetchCourses(path, options) {
    const response = await fetch(path, options);
    if (response.status === 404) throw new Error(COURSE_NOT_FOUND);
    if (!response.ok) throw new Error(`课表请求失败（HTTP ${response.status}）`);
    return response;
}

function shiftDate(text, days) {
    const [y, m, d] = text.split("-").map(Number);
    const date = new Date(y, m - 1, d + days);
    return [date.getFullYear(), String(date.getMonth() + 1).padStart(2, "0"), String(date.getDate()).padStart(2, "0")].join("-");
}

// 新版：每条课程给出 xq 星期、ps/pe 起止节次、zc 周次列表，jxcdmc2 为 "教室-周次" 逐周场地。
async function importNewLine(xnxqdm) {
    const year = parseInt(xnxqdm.slice(0, 4), 10);
    const body = new URLSearchParams({
        xnxqdm, zc: "", d1: `${year}-08-01 00:00:00`, d2: `${year + 1}-08-31 23:59:59`
    });
    const response = await fetchCourses(NEW_COURSE_API, {
        method: "POST",
        credentials: "include",
        headers: { "Content-Type": "application/x-www-form-urlencoded; charset=UTF-8", "X-Requested-With": "XMLHttpRequest" },
        body: body.toString()
    });
    const json = await response.json();
    if (json.code !== 0 || !Array.isArray(json.data)) throw new Error(String(json.message || "课表接口返回格式不正确"));

    const map = new Map();
    let startDate = null;
    json.data.forEach(item => {
        const day = parseInt(item.xq, 10);
        const startSection = parseInt(item.ps, 10);
        const endSection = parseInt(item.pe, 10);
        const weeks = parseWeeks(item.zc);
        if (!item.kcmc || !weeks.length || !(day >= 1 && day <= 7) || !(startSection <= endSection)) return;
        const date = String(item.rq || item.qssj || "").match(/^\d{4}-\d{2}-\d{2}/);
        if (!startDate && date && weeks.length === 1) startDate = shiftDate(date[0], -7 * (weeks[0] - 1) - (day - 1));

        // 逐周场地 "A101-1,A101-2,B203-3"，教室为空的段沿用上一段教室。
        const byRoom = new Map();
        let last = "";
        String(item.jxcdmc2 || "").split(",").forEach(part => {
            const m = part.trim().match(/^(.*?)-(\d+)$/);
            if (!m) return;
            last = m[1].trim() || last;
            if (last) byRoom.set(last, (byRoom.get(last) || []).concat(+m[2]));
        });
        const rooms = byRoom.size ? [...byRoom] : [[item.jxcdmc, weeks]];
        rooms.forEach(([room, roomWeeks]) => mergeCourse(map, {
            name: String(item.kcmc).trim(),
            teacher: cleanTeacher(item.teaxms || item.pkr),
            position: cleanPosition(room),
            day, startSection, endSection,
            weeks: sortedUnique(roomWeeks)
        }));
    });
    return { courses: sortCourses(map), startDate };
}

// 旧版：全学期课次逐条带周次；第 1 周的日期行给出开学周一。
async function importOldLine(xnxqdm) {
    const request = async zc => {
        const response = await fetchCourses(`${OLD_COURSE_API}?xnxqdm=${encodeURIComponent(xnxqdm)}&zc=${zc}`, { credentials: "include" });
        const payload = JSON.parse(await response.text());
        if (!Array.isArray(payload)) throw new Error("课表接口返回格式不正确，请重新登录后再试");
        return payload;
    };
    const payload = await request("");
    const map = new Map();
    (Array.isArray(payload[0]) ? payload[0] : []).forEach(item => {
        const day = parseInt(item.xq, 10);
        const sections = parseSections(item);
        const weeks = parseWeeks(item.zc);
        if (!item.kcmc || !sections.length || !weeks.length || !(day >= 1 && day <= 7)) return;
        mergeCourse(map, {
            name: String(item.kcmc).trim(),
            teacher: cleanTeacher(item.teaxms),
            position: cleanPosition(item.jxcdmc),
            day,
            startSection: sections[0],
            endSection: sections[sections.length - 1],
            weeks
        });
    });

    const firstWeek = await request("1").catch(() => []);
    const dates = Array.isArray(firstWeek[1]) ? firstWeek[1] : [];
    const monday = dates.find(row => parseInt(row.xqmc, 10) === 1) || dates[0];
    const date = monday && String(monday.rq || "").match(/^\d{4}-\d{2}-\d{2}/);
    return { courses: sortCourses(map), startDate: date ? date[0] : null };
}

async function runImportFlow() {
    const confirmed = await window.shiguangBridgePromise.showAlert(
        "乘方教务导入",
        "请先在网页中登录教务系统（密码登录需填写验证码），再继续导入。",
        "我已登录"
    );
    if (!confirmed) {
        window.shiguangBridge.showToast("导入已取消");
        return;
    }

    const weekPage = await getText(NEW_WEEK_PAGE);
    let semesters = readSemesters(weekPage);
    const newLine = semesters !== null;
    if (!newLine) semesters = readSemesters(await getText(OLD_SEMESTER_PAGE));
    if (!semesters) throw new Error("未读到学期列表，请先在网页中登录教务系统");

    const index = await window.shiguangBridgePromise.showSingleSelection(
        "选择学期", JSON.stringify(semesters.labels), semesters.selected);
    if (index === null || index < 0) {
        window.shiguangBridge.showToast("导入已取消");
        return;
    }
    const label = semesters.labels[index];
    await window.shiguangBridgePromise.saveCourseConfig(JSON.stringify({ sourceTerm: label }));
    window.shiguangBridge.showToast(`正在获取 ${label} 的课表...`);

    const { courses, startDate } = newLine
        ? await importNewLine(semesters.values[index])
        : await importOldLine(semesters.values[index]);
    if (!courses.length) throw new Error("该学期没有获取到课程，请确认所选学期有课");

    const slots = readBusinessHours(weekPage);
    await window.shiguangBridgePromise.saveCourseConfig(JSON.stringify({
        semesterStartDate: startDate,
        semesterTotalWeeks: Math.max(20, ...courses.flatMap(c => c.weeks)),
        firstDayOfWeek: 1
    }));
    // 作息不完整时只导课程，不因作息放弃整张课表。
    if (slots.length) await window.shiguangBridgePromise.savePresetTimeSlots(JSON.stringify(slots))
        .catch(() => window.shiguangBridge.showToast("教务作息不完整，沿用本表作息"));
    await window.shiguangBridgePromise.saveImportedCourses(JSON.stringify(courses));
    window.shiguangBridge.showToast(`导入成功：${courses.length} 门`);
    window.shiguangBridge.notifyTaskCompletion();
}

return runImportFlow().catch(async error => {
    if (error.message === COURSE_NOT_FOUND) {
        await window.shiguangBridgePromise.showAlert('导入失败', COURSE_NOT_FOUND, '知道了');
    }
    throw error;
});
