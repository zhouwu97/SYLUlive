package com.example.shenliyuan

import java.util.Calendar

/** 小组件要显示的文字，与尺寸、配色无关。左侧是最近一项，[rows] 是后面的。 */
data class HomeWidgetContent(
    val label: String,
    val name: String,
    /** 考试倒计时，数字和单位分开放大，如「3」「天后」。 */
    val count: Pair<String, String>? = null,
    val line1: String = "",
    val line2: String = "",
    val color: String? = null,
    /** 课表左下角的小字；为空则不显示。 */
    val note: String = "",
    /** 2×2 底部改为显示后面第一节课，而不是 [note]。 */
    val footerShowsNextRow: Boolean = false,
    val asideTitle: String = "",
    val rows: List<Row> = emptyList(),
    /** 没有内容可显示：文字居中，不显示右侧。 */
    val empty: Boolean = false,
    /** 今天没有课要上：左侧说明没课，[rows] 是下一次的课或考试。 */
    val resting: Boolean = false,
    /** 后面没有课也没有考试：放大显示几号。 */
    val day: String = "",
) {
    data class Row(
        val name: String,
        val detail: String,
        val trailing: String,
        val trailingDetail: String = "",
        /** 课程的颜色；考试没有自己的颜色，用配色里的强调色。 */
        val color: String? = null,
        /** 2×2 底部两行显示这一项时的第二行。 */
        val footerDetail: String = "",
    )

    companion object {
        fun ofCourses(
            data: WidgetCourseData,
            now: Calendar = Calendar.getInstance(),
            exams: WidgetExamData = WidgetExamData(),
            wide: Boolean = false,
            largeText: Boolean = false,
        ): HomeWidgetContent {
            if (data.missing) {
                return HomeWidgetContent("课表", "还没有课表", line2 = "打开 App 同步", empty = true)
            }
            val next = data.next
            if (data.courses.isNotEmpty()) {
                val course = data.courses.first()
                val started = minutesOfDay(course.start)?.let { now.minutesOfDay() >= it } == true
                val rest = data.courses.drop(1)
                return HomeWidgetContent(
                    label = if (started) "正在上课" else "下一节",
                    name = course.name.ifBlank { "未知课程" },
                    line1 = course.location,
                    line2 = if (started) "到 ${course.end} 下课" else "${course.start} - ${course.end}",
                    color = course.color,
                    note = data.date,
                    footerShowsNextRow = rest.isNotEmpty(),
                    asideTitle = if (rest.isEmpty()) "后面没有课了" else "今天还有 ${rest.size} 节",
                    rows = rest.map(::courseRow),
                )
            }
            val title = if (data.finishedToday) "今天上完了" else "今天没课"
            if (next != null) {
                return HomeWidgetContent(
                    label = data.date,
                    name = title,
                    // 隔得较远时是具体日期，字多，换成短一些的说法。
                    line2 = if ("日" in next.label && "月" in next.label) "${next.label}上课" else "下次上课 ${next.label}",
                    asideTitle = "${next.label} · ${next.courses.size} 节课",
                    rows = next.courses.map(::courseRow),
                    resting = true,
                )
            }
            val exam = exams.exams.firstOrNull()
            if (data.over && exam != null) {
                return HomeWidgetContent(
                    label = data.date,
                    name = "课上完了",
                    line2 = if (wide || exam.countdown.isBlank()) "接下来是考试" else "${exam.countdown.replace("天后", " 天后")}考试",
                    asideTitle = "最近考试",
                    rows = examRows(exams.exams, largeText),
                    resting = true,
                )
            }
            if (data.over) {
                val weekday = data.date.substringBefore(" · ")
                return HomeWidgetContent(
                    label = "${now.get(Calendar.MONTH) + 1} 月 · $weekday",
                    name = "后面没课了",
                    line2 = "好好休息",
                    note = data.date.substringAfter(" · ", ""),
                    day = now.get(Calendar.DAY_OF_MONTH).toString(),
                )
            }
            return HomeWidgetContent(label = data.date, name = title, empty = true)
        }

        private fun courseRow(course: WidgetCourseData.Course) = Row(
            name = course.name.ifBlank { "未知课程" },
            detail = course.location,
            trailing = course.start,
            trailingDetail = course.end,
            color = course.color,
            footerDetail = "${course.start} ${course.location}".trim(),
        )

        /** [largeText] 时日期和时间一行放不下：时间与教室合成一行，后面的考试不显示教室。 */
        fun ofExams(data: WidgetExamData, largeText: Boolean = false): HomeWidgetContent {
            val exam = data.exams.firstOrNull() ?: return HomeWidgetContent(
                "考试", "近期没考试", line2 = "有安排后会显示", empty = true,
            )
            val rest = data.exams.drop(1)
            return HomeWidgetContent(
                label = "最近考试",
                name = exam.name.ifBlank { "未知考试" },
                count = exam.countdown.takeIf { it.isNotBlank() }?.let {
                    if (it.endsWith("天后")) it.removeSuffix("天后") to "天后" else it to ""
                },
                line1 = if (largeText) examDate(exam) else examTime(exam),
                line2 = if (largeText) "${exam.start} ${exam.location}".trim() else exam.location,
                asideTitle = if (rest.isEmpty()) "之后没有考试" else "之后",
                rows = examRows(rest, largeText),
            )
        }

        /** 只有一场时地方够，教室单独一行。 */
        private fun examRows(exams: List<WidgetExamData.Exam>, largeText: Boolean) = exams.map { exam ->
            val single = exams.size == 1
            Row(
                name = exam.name.ifBlank { "未知考试" },
                detail = listOf(examTime(exam), if (largeText && !single) "" else exam.location)
                    .filter(String::isNotBlank).joinToString(if (single) "\n" else " · "),
                trailing = exam.countdown,
                footerDetail = examTime(exam),
            )
        }

        private fun examDate(exam: WidgetExamData.Exam): String {
            val parts = exam.date.split("-").mapNotNull(String::toIntOrNull)
            return if (parts.size == 3) "${parts[1]} 月 ${parts[2]} 日" else exam.date
        }

        private fun examTime(exam: WidgetExamData.Exam) = "${examDate(exam)} ${exam.start}".trim()
    }
}
