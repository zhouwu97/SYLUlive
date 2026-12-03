// 咕嘎本地版本：移除控制台输出，数据只进入导入预览。
// 衡阳师范学院(hynu.edu.cn) 拾光课程表适配脚本
// 非该大学开发者适配,开发者无法及时发现问题
// 出现问题请提联系开发者或者提交pr更改,这更加快速

// 验证逻辑

/**
 * 年份输入验证函数
 * @param {string} input 用户输入的年份
 * @returns {boolean|string} 验证通过返回false，失败返回错误提示
 */
window.validateYearInput = function(input) {
    return /^[0-9]{4}$/.test(input) ? false : "请输入四位数字的学年！";
};

// 数据解析函数

/**
 * 将周次字符串解析为数字数组
 */
function parseWeeks(weekStr) {
    const weeks = new Set();
    const text = String(weekStr || "").split("[")[0];
    for (const part of text.split(/[,，、]/)) {
        const range = part.match(/(\d+)(?:\s*-\s*(\d+))?/);
        if (!range) continue;
        const first = Number(range[1]), last = Number(range[2] || range[1]);
        for (let w = first; w <= Math.min(last, 60); w++) {
            if (part.includes("单") && w % 2 === 0) continue;
            if (part.includes("双") && w % 2 === 1) continue;
            weeks.add(w);
        }
    }
    return [...weeks].sort((a, b) => a - b);
}

/**
 * 转换课程 HTML 格式为应用模型
 */
function parseTimetableToModel(doc) {
    const timetable = doc.getElementById('timetable');
    if (!timetable) throw new Error("未找到个人课表页面，请确认登录状态");

    const results = [];
    const rows = Array.from(timetable.querySelectorAll('tr')).slice(1);
    if (!rows.some(row => row.querySelectorAll('td').length >= 7)) {
        throw new Error("课表尚未加载或页面结构已变化");
    }

    rows.forEach(row => {
        const cells = row.querySelectorAll('td');
        if (cells.length < 7) return;

        // 遍历周一到周日
        cells.forEach((cell, dayIndex) => {
            const day = dayIndex + 1;
            const detailDiv = cell.querySelector('div.kbcontent[style*="none"]');
            
            if (detailDiv) {
                const rawHtml = detailDiv.innerHTML.trim();
                if (rawHtml === "" || rawHtml === "&nbsp;") return;

                // 拆分可能存在的多个课程块
                const courseBlocks = rawHtml.split(/---------------------|----------------------/);
                
                courseBlocks.forEach(block => {
                    if (block.replace(/&nbsp;|<br\/?>/g, '').trim() === "") return;

                    const tempDiv = document.createElement('div');
                    tempDiv.innerHTML = block;

                    // 提取课程名
                    let name = "";
                    for (let node of tempDiv.childNodes) {
                        if (node.nodeType === 3 && node.textContent.trim() !== "") {
                            name = node.textContent.trim();
                            break;
                        } else if (node.tagName === "BR" && name !== "") {
                            break;
                        } else if (node.nodeType === 3) {
                            name += node.textContent.trim();
                        }
                    }

                    // 提取教师、周次(节次)、地点
                    const teacher = tempDiv.querySelector('font[title="教师"]')?.innerText || "未知教师";
                    const weekStr = tempDiv.querySelector('font[title="周次(节次)"]')?.innerText || "";
                    const position = tempDiv.querySelector('font[title="教室"]')?.innerText || "未知地点";

                    let start = 0, end = 0;
                    if (weekStr) {
                        const secMatch = weekStr.match(/\[(\d+)(?:-(\d+))?节\]/);
                        if (secMatch) {
                            start = parseInt(secMatch[1]);
                            end = secMatch[2] ? parseInt(secMatch[2]) : start;
                        }
                    }

                    // 保留格式变化的行，预览会指出无效节次或周次。
                    results.push({
                        name, teacher, weeks: parseWeeks(weekStr), position, day,
                        startSection: start, endSection: end
                    });
                });
            }
        });
    });

    return results;
}

/**
 * 保存课表全局配置
 */
async function saveAppConfig() {
    const config = {
        "semesterTotalWeeks": 20,
        "firstDayOfWeek": 1
    };
    return await window.shiguangBridgePromise.saveCourseConfig(JSON.stringify(config));
}

/**
 * 保存时间段配置
 */
async function saveAppTimeSlots() {
    const timeSlots = [
        { "number": 1, "startTime": "08:30", "endTime": "09:15" },
        { "number": 2, "startTime": "09:25", "endTime": "10:10" },
        { "number": 3, "startTime": "10:30", "endTime": "11:15" },
        { "number": 4, "startTime": "11:25", "endTime": "12:10" },
        { "number": 5, "startTime": "14:30", "endTime": "15:15" },
        { "number": 6, "startTime": "15:25", "endTime": "16:10" },
        { "number": 7, "startTime": "16:30", "endTime": "17:15" },
        { "number": 8, "startTime": "17:25", "endTime": "18:10" },
        { "number": 9, "startTime": "19:30", "endTime": "20:15" },
        { "number": 10, "startTime": "20:25", "endTime": "21:10" },
        { "number": 11, "startTime": "21:20", "endTime": "22:05" },
        { "number": 12, "startTime": "22:15", "endTime": "23:00" }
    ];
    return await window.shiguangBridgePromise.savePresetTimeSlots(JSON.stringify(timeSlots));
}

/**
 * 获取并让用户选择学期 ID
 */
async function getSelectedSemesterId() {
    const currentYear = new Date().getFullYear();
    // 绑定验证函数 validateYearInput
    const year = await window.shiguangBridgePromise.showPrompt(
        "选择学年", "请输入要导入课程的起始学年（例如 2025-2026 应输入2025）:", String(currentYear), "validateYearInput"
    );
    if (!year) return null;
    const error = window.validateYearInput(year);
    if (error) throw new Error(error);
    
    const semesterIndex = await window.shiguangBridgePromise.showSingleSelection(
        "选择学期", JSON.stringify(["第一学期", "第二学期"]), 0
    );
    if (semesterIndex === null) return null;
    
    return `${year}-${parseInt(year) + 1}-${semesterIndex + 1}`;
}

// 流程控制

const COURSE_NOT_FOUND = '没找到课表接口，请确认填写的是教务系统登录页网址';

async function runImportFlow() {
    try {
        const path = window.location.pathname;
        const prefixEnd = path.search(/\/jsxsd(?:\/|$)/);
        if (prefixEnd === -1) throw new Error(COURSE_NOT_FOUND);
        const confirmed = await window.shiguangBridgePromise.showAlert(
            "公告",
            "请确保您已在当前页面成功登录教务系统，否则无法获取数据。是否继续？",
            "确认已登录"
        );
        if (!confirmed) {
            window.shiguangBridge.showToast("导入已取消");
            return;
        }

        const semesterId = await getSelectedSemesterId();
        await window.shiguangBridgePromise.saveCourseConfig(JSON.stringify({ sourceTerm: String(semesterId) }));
        if (!semesterId) {
            window.shiguangBridge.showToast("导入已取消");
            return;
        }

        window.shiguangBridge.showToast("正在获取教务数据...");
        
        const response = await fetch(window.location.origin + path.slice(0, prefixEnd) + "/jsxsd/xskb/xskb_list.do", {
            method: "POST",
            headers: { "Content-Type": "application/x-www-form-urlencoded" },
            body: `cj0701id=&zc=&demo=&xnxq01id=${semesterId}`,
            credentials: "include"
        });
        
        if (response.status === 404) throw new Error(COURSE_NOT_FOUND);
        if (!response.ok) throw new Error("学校请求失败: " + response.status);
        const html = await response.text();
        const finalCourses = parseTimetableToModel(new DOMParser().parseFromString(html, "text/html"));

        // 保存数据
        window.shiguangBridge.showToast("正在保存配置...");
        await saveAppConfig();
        await saveAppTimeSlots();
        await window.shiguangBridgePromise.saveImportedCourses(JSON.stringify(finalCourses));
        
        window.shiguangBridge.showToast(`成功导入 ${finalCourses.length} 门课程`);
        window.shiguangBridge.notifyTaskCompletion();

    } catch (error) {
        if (error.message === COURSE_NOT_FOUND) {
            await window.shiguangBridgePromise.showAlert('导入失败', COURSE_NOT_FOUND, '知道了');
            throw error;
        }
        window.shiguangBridge.showToast("异常: " + error.message);
    }
}

// 启动导入流程
return await runImportFlow();
