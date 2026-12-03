// 咕嘎本地适配：河南工学院（青果 KINGOSOFT，上下文路径 /hngxyjw）。
// 课表解析改编自拾光 shiguang_warehouse 的 resources/TSU/tsu_01.js（MIT），
// 去掉泰山学院的夏冬作息；青果课表页不带钟点，作息在预览里用本表设置。
// 接口：
//   POST /hngxyjw/frame/droplist/getDropLists.action             学期列表(JSON)
//   GET  /hngxyjw/student/xkjg.wdkb.jsp?menucode=S20301          内部学号 xh(GBK HTML)
//   GET  /hngxyjw/student/wsxk.xskcb10319.jsp?params=base64      课表数据(GBK HTML)
//   POST /hngxyjw/frame/desk/showLessonScheduleInfosV14.action   第一周周一日期

const CONTEXT_PATH = window.location.pathname.match(/^\/[^/]+/)?.[0];
const JWXT_BASE = window.location.origin + (CONTEXT_PATH || "");
const COURSE_NOT_FOUND = '没找到课表接口，请确认填写的是教务系统登录页网址';

function formatDate(date) {
    const year = date.getFullYear();
    const month = String(date.getMonth() + 1).padStart(2, "0");
    const day = String(date.getDate()).padStart(2, "0");
    return `${year}-${month}-${day}`;
}

function getMondayOfCurrentWeek() {
    const now = new Date();
    const offset = now.getDay() === 0 ? -6 : 1 - now.getDay();
    now.setDate(now.getDate() + offset);
    return formatDate(now);
}

function validateDateInput(input) {
    if (!/^\d{4}-\d{2}-\d{2}$/.test(input)) return "请输入 YYYY-MM-DD 格式的日期！";
    const date = new Date(input + "T00:00:00");
    if (isNaN(date.getTime()) || formatDate(date) !== input) return "该日期不存在，请检查！";
    return false;
}

// 周次：12-16 / 8 / 1-8单 / 9-17双 / 1,3,5
function parseWeeks(weekStr) {
    const weeks = [];
    weekStr.split(",").forEach(group => {
        const g = group.trim();
        const isSingle = g.includes("单");
        const isDouble = g.includes("双");
        const rangeMatch = g.match(/(\d+)\s*-\s*(\d+)/);
        if (rangeMatch) {
            for (let i = parseInt(rangeMatch[1]); i <= parseInt(rangeMatch[2]); i++) {
                if (isSingle && i % 2 === 0) continue;
                if (isDouble && i % 2 !== 0) continue;
                weeks.push(i);
            }
        } else {
            const num = parseInt(g.replace(/[^\d]/g, ""));
            if (!isNaN(num)) weeks.push(num);
        }
    });
    return Array.from(new Set(weeks)).sort((a, b) => a - b);
}

// 每个星期列是 td.td；每门课一个 padding-bottom:5px 的 div，按 <br> 分行为 课程名/教师/周次[起止节次]/地点。
function parseCourseTableHtml(htmlText) {
    const doc = new DOMParser().parseFromString(htmlText, "text/html");
    const rawItems = [];
    doc.querySelectorAll("tr").forEach(row => {
        row.querySelectorAll("td.td").forEach((cell, dayIndex) => {
            cell.querySelectorAll("div[style*='padding-bottom:5px']").forEach(div => {
                const lines = Array.from(div.childNodes)
                    .map(n => n.textContent.trim())
                    .filter(t => t.length > 0);
                if (lines.length < 3) return;
                const timeMatch = lines[2].match(/^(.+?)\s*\[(\d+)-(\d+)\]\s*$/);
                if (!timeMatch) return;
                rawItems.push({
                    name: lines[0],
                    teacher: lines[1] || "",
                    position: lines[3] || "未知地点",
                    day: dayIndex + 1,
                    startSection: parseInt(timeMatch[2]),
                    endSection: parseInt(timeMatch[3]),
                    weeks: parseWeeks(timeMatch[1])
                });
            });
        });
    });

    // 同(名|师|地|星期)按周次展开为节次矩阵，再按连续节次聚合；青果网格对跨节课程的重复渲染在这里合并。
    const groupMap = new Map();
    rawItems.forEach(item => {
        const key = `${item.name}|${item.teacher}|${item.position}|${item.day}`;
        if (!groupMap.has(key)) groupMap.set(key, {});
        const weekMap = groupMap.get(key);
        item.weeks.forEach(w => {
            if (!weekMap[w]) weekMap[w] = new Set();
            for (let s = item.startSection; s <= item.endSection; s++) weekMap[w].add(s);
        });
    });

    const finalCourses = [];
    groupMap.forEach((weekMap, key) => {
        const [name, teacher, position, day] = key.split("|");
        const patternMap = new Map();
        Object.keys(weekMap).forEach(w => {
            const week = parseInt(w);
            const sections = Array.from(weekMap[week]).sort((a, b) => a - b);
            let start = sections[0];
            for (let i = 0; i < sections.length; i++) {
                if (i === sections.length - 1 || sections[i + 1] !== sections[i] + 1) {
                    const pKey = `${start}-${sections[i]}`;
                    if (!patternMap.has(pKey)) patternMap.set(pKey, new Set());
                    patternMap.get(pKey).add(week);
                    if (i < sections.length - 1) start = sections[i + 1];
                }
            }
        });
        patternMap.forEach((weekSet, pKey) => {
            const [startSection, endSection] = pKey.split("-").map(Number);
            finalCourses.push({
                name, teacher, position,
                day: parseInt(day),
                startSection, endSection,
                weeks: Array.from(weekSet).sort((a, b) => a - b)
            });
        });
    });
    return finalCourses;
}

async function fetchSemesters() {
    const resp = await fetch(JWXT_BASE + "/frame/droplist/getDropLists.action", {
        method: "POST",
        headers: { "Content-Type": "application/x-www-form-urlencoded; charset=UTF-8" },
        body: "comboBoxName=StMsXnxqDxDesc&paramValue=&isYXB=0&isCDDW=0&isXQ=0&isDJKSLB=0&isZY=0",
        credentials: "include"
    });
    if (resp.status === 404) throw new Error(COURSE_NOT_FOUND);
    const text = await resp.text();
    let list;
    try { list = JSON.parse(text); } catch (_) { list = null; }
    // 未登录时青果返回「凭证已失效」脚本页而不是 JSON。
    if (!Array.isArray(list) || list.length === 0) throw new Error("未读到学期列表，请先在网页中登录教务系统");
    return list;
}

// 内部学号（≠登录账号）在 wdkb.jsp 的隐藏域里；取不到时课表接口按当前会话查询。
async function getInternalStudentId() {
    const resp = await fetch(JWXT_BASE + "/student/xkjg.wdkb.jsp?menucode=S20301", { credentials: "include" });
    const html = new TextDecoder("gbk").decode(await resp.arrayBuffer());
    const tag = html.match(/<input[^>]*id=["']xh["'][^>]*>/i);
    const value = tag && tag[0].match(/value=["']([^"']+)["']/i);
    return value ? value[1] : "";
}

async function fetchCourseHtml(xn, xq, xh) {
    const params = btoa(`xn=${xn}&xq=${xq}` + (xh ? `&xh=${xh}` : ""));
    const resp = await fetch(`${JWXT_BASE}/student/wsxk.xskcb10319.jsp?params=${params}`, { credentials: "include" });
    if (resp.status === 404) throw new Error(COURSE_NOT_FOUND);
    return new TextDecoder("gbk").decode(await resp.arrayBuffer());
}

// 教学日历第 1 周的周一列头为 MM-DD。青果 xq=0 为秋季（学年起始年），xq=1 为春季（次年）。
async function fetchSemesterStartDate(xn, xq) {
    const resp = await fetch(`${JWXT_BASE}/frame/desk/showLessonScheduleInfosV14.action?xn=${xn}&xq=${xq}&jxz=1`, {
        method: "POST",
        headers: { "x-requested-with": "XMLHttpRequest" },
        credentials: "include"
    });
    const bytes = await resp.arrayBuffer();
    const utf8 = new TextDecoder("utf-8").decode(bytes);
    const html = utf8.includes("�") ? new TextDecoder("gbk").decode(bytes) : utf8;
    const match = html.match(/<br\s*\/?>\s*(\d{2})-(\d{2})/);
    if (!match) return null;
    const year = xq === "1" ? String(parseInt(xn) + 1) : xn;
    return `${year}-${match[1]}-${match[2]}`;
}

async function runImportFlow() {
    if (!CONTEXT_PATH) throw new Error(COURSE_NOT_FOUND);
    const confirmed = await window.shiguangBridgePromise.showAlert(
        "青果教务导入",
        "请先在网页中登录教务系统，再继续导入。",
        "开始导入"
    );
    if (!confirmed) {
        window.shiguangBridge.showToast("导入已取消。");
        return;
    }

    const list = await fetchSemesters();
    const names = list.map(item => item.name);
    const selectedIndex = await window.shiguangBridgePromise.showSingleSelection("选择导入学期", JSON.stringify(names), 0);
    if (selectedIndex === null || selectedIndex < 0) {
        window.shiguangBridge.showToast("导入已取消。");
        return;
    }
    const [xn, xq] = String(list[selectedIndex].code).split("-");
    await window.shiguangBridgePromise.saveCourseConfig(JSON.stringify({ sourceTerm: names[selectedIndex] }));

    window.shiguangBridge.showToast(`正在抓取「${names[selectedIndex]}」课表数据...`);
    const studentId = await getInternalStudentId().catch(() => "");
    const courses = parseCourseTableHtml(await fetchCourseHtml(xn, xq, studentId));
    if (courses.length === 0) throw new Error("所选学期没有解析到课程，请确认学期有课或稍后重试");

    const apiStartDate = await fetchSemesterStartDate(xn, xq).catch(() => null);
    const startDate = await window.shiguangBridgePromise.showPrompt(
        "确认开学日期",
        "请确认本学期第一周周一的日期（用于校准周数）",
        apiStartDate || getMondayOfCurrentWeek(),
        validateDateInput
    );
    if (startDate === null) {
        window.shiguangBridge.showToast("导入已取消。");
        return;
    }
    const allWeeks = courses.flatMap(course => course.weeks);
    await window.shiguangBridgePromise.saveCourseConfig(JSON.stringify({
        semesterStartDate: startDate,
        semesterTotalWeeks: Math.max(20, ...allWeeks)
    }));
    await window.shiguangBridgePromise.saveImportedCourses(JSON.stringify(courses));
    window.shiguangBridge.showToast(`导入成功，共 ${courses.length} 门课程`);
    window.shiguangBridge.notifyTaskCompletion();
}

return runImportFlow().catch(async error => {
    if (error.message === COURSE_NOT_FOUND) {
        await window.shiguangBridgePromise.showAlert('导入失败', COURSE_NOT_FOUND, '知道了');
    }
    throw error;
});
