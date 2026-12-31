package com.example.shenliyuan

import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import java.util.Calendar

class CourseDataReaderTest {

    @Test
    fun `Schema v2 在第三周周一十点仍显示第三节课程`() {
        val json = """
        {
          "schema_version": 2,
          "semester_start": "2026-08-24",
          "courses": [
            {
              "name": "数学",
              "weekday": 1,
              "start_section": 3,
              "end_section": 3,
              "weeks": [3],
              "location": "综A101",
              "teacher": "张老师"
            }
          ]
        }
        """.trimIndent()
        val cal = Calendar.getInstance().apply {
            set(2026, Calendar.SEPTEMBER, 7, 10, 1, 0)
        }

        val data = CourseDataReader.parse(json, cal)

        assertEquals("周一 · 第 3 周", data.date)
        assertEquals(1, data.courses.size)
        assertEquals("数学", data.courses.single().name)
    }

    @Test
    fun `Schema v2 动态根据开学日期计算教学周并过滤当天课程`() {
        val json = """
        {
          "schema_version": 2,
          "title": "沈理院课表",
          "semester_start": "2026-08-24",
          "academic_year": "2026-2027",
          "semester": 1,
          "courses": [
            {
              "name": "数字图像处理",
              "weekday": 5,
              "start_section": 2,
              "end_section": 3,
              "weeks": [1, 2, 3, 4],
              "location": "综A427",
              "teacher": "王辉宇",
              "color": "#3B82F6"
            },
            {
              "name": "大学物理",
              "weekday": 5,
              "start_section": 6,
              "end_section": 7,
              "weeks": [2, 3, 4],
              "location": "综B101",
              "teacher": "李老师",
              "color": "#10B981"
            },
            {
              "name": "高等数学",
              "weekday": 4,
              "start_section": 1,
              "end_section": 2,
              "weeks": [1, 2, 3],
              "location": "综A101",
              "teacher": "张老师",
              "color": "#EF4444"
            }
          ]
        }
        """.trimIndent()

        // 2026-08-28 08:00 (周五，第1周，08:00 在第2节 08:55-09:40 之前)
        val cal = Calendar.getInstance().apply {
            set(2026, Calendar.AUGUST, 28, 8, 0, 0)
        }

        val data = CourseDataReader.parse(json, cal)
        assertEquals("沈理院课表", data.title)
        assertEquals("周五 · 第 1 周", data.date)
        // 只有“数字图像处理”匹配第1周周五，“大学物理”为第2-4周，“高等数学”为周四
        assertEquals(1, data.courses.size)
        assertEquals("数字图像处理", data.courses[0].name)
        assertEquals("08:55-10:45", data.courses[0].time)
        assertEquals("综A427", data.courses[0].location)
        assertEquals("王辉宇", data.courses[0].teacher)
    }

    @Test
    fun `Schema v2 当天已结束的课程节次自动过滤`() {
        val json = """
        {
          "schema_version": 2,
          "title": "沈理院课表",
          "semester_start": "2026-08-24",
          "courses": [
            {
              "name": "早八课程",
              "weekday": 5,
              "start_section": 1,
              "end_section": 1,
              "weeks": [1],
              "location": "综A101",
              "teacher": "张老师",
              "color": "#3B82F6"
            },
            {
              "name": "下午课程",
              "weekday": 5,
              "start_section": 5,
              "end_section": 6,
              "weeks": [1],
              "location": "综A102",
              "teacher": "李老师",
              "color": "#10B981"
            }
          ]
        }
        """.trimIndent()

        // 2026-08-28 10:00 (第1节 08:00-08:45 已结束，第5-6节 13:00-14:40 未结束)
        val cal = Calendar.getInstance().apply {
            set(2026, Calendar.AUGUST, 28, 10, 0, 0)
        }

        val data = CourseDataReader.parse(json, cal)
        assertEquals(1, data.courses.size)
        assertEquals("下午课程", data.courses[0].name)
        assertEquals("13:00-14:40", data.courses[0].time)
    }

    @Test
    fun `Schema v2 无开学日期或开学前正常回退`() {
        val json = """
        {
          "schema_version": 2,
          "title": "沈理院课表",
          "courses": [
            {
              "name": "常驻课程",
              "weekday": 5,
              "start_section": 1,
              "end_section": 2,
              "weeks": [],
              "location": "综A101",
              "teacher": "张老师",
              "color": "#3B82F6"
            }
          ]
        }
        """.trimIndent()

        val cal = Calendar.getInstance().apply {
            set(2026, Calendar.AUGUST, 28, 7, 0, 0)
        }

        val data = CourseDataReader.parse(json, cal)
        assertEquals("周五", data.date)
        assertEquals(1, data.courses.size)
        assertEquals("常驻课程", data.courses[0].name)
    }

    @Test
    fun `切到还没开学的学期时不把课算进这几天，显示开学后第一次课`() {
        val json = """
        {
          "schema_version": 2,
          "semester_start": "2027-02-22",
          "courses": [
            {"name": "微机原理", "weekday": 5, "start_section": 1, "end_section": 2, "weeks": [1, 2], "location": "XX-228"},
            {"name": "移动通信", "weekday": 1, "start_section": 3, "end_section": 4, "weeks": [1, 2], "location": "XX-429"},
            {"name": "不限周次", "weekday": 1, "start_section": 5, "end_section": 6, "weeks": [], "location": "XX-428"}
          ]
        }
        """.trimIndent()
        fun at(year: Int, month: Int, day: Int) = CourseDataReader.parse(
            json,
            Calendar.getInstance().apply { set(year, month, day, 7, 0, 0) },
        )

        for (data in listOf(at(2026, Calendar.DECEMBER, 31), at(2027, Calendar.JANUARY, 1))) {
            assertTrue(data.courses.isEmpty())
            assertEquals(false, data.over)
            assertEquals("2 月 22 日", data.next?.label)
            assertEquals(listOf("移动通信", "不限周次"), data.next?.courses?.map { it.name })
        }
        assertEquals("周五", at(2027, Calendar.JANUARY, 1).date)
        assertEquals("明天", at(2027, Calendar.FEBRUARY, 21).next?.label)
        assertEquals("周一 · 第 1 周", at(2027, Calendar.FEBRUARY, 22).date)
        assertEquals(2, at(2027, Calendar.FEBRUARY, 22).courses.size)
    }

    @Test
    fun `Schema v1 兼容性 跨日返回暂无今日数据，当天正常解析`() {
        val jsonYesterday = """
        {
          "schema_version": 1,
          "title": "沈理院课表",
          "date": "8.27 第1周 周四",
          "date_key": "2026-08-27",
          "courses": [
            {
              "name": "旧课程",
              "time": "08:00-08:45",
              "location": "综A101",
              "teacher": "张老师",
              "color": "#3B82F6"
            }
          ]
        }
        """.trimIndent()

        val calToday = Calendar.getInstance().apply {
            set(2026, Calendar.AUGUST, 28, 8, 0, 0)
        }

        val staleData = CourseDataReader.parse(jsonYesterday, calToday)
        assertTrue(staleData.missing)
        assertTrue(staleData.courses.isEmpty())

        val jsonToday = """
        {
          "schema_version": 1,
          "title": "沈理院课表",
          "date": "8.28 第1周 周五",
          "date_key": "2026-08-28",
          "courses": [
            {
              "name": "今日课程",
              "time": "08:55-09:40",
              "location": "综A101",
              "teacher": "张老师",
              "color": "#3B82F6"
            }
          ]
        }
        """.trimIndent()

        val todayData = CourseDataReader.parse(jsonToday, calToday)
        assertEquals("周五", todayData.date)
        assertEquals(1, todayData.courses.size)
        assertEquals("今日课程", todayData.courses[0].name)
    }

    private val week = """{"schema_version":2,"semester_start":"2026-08-24","courses":[
        {"name":"高等数学","weekday":4,"start_section":3,"end_section":4,"weeks":[],"location":"A310"},
        {"name":"大学物理","weekday":4,"start_section":5,"end_section":6,"weeks":[],"location":"B204"},
        {"name":"大学英语","weekday":5,"start_section":1,"end_section":2,"weeks":[],"location":"C105"}]}"""

    /** 2026-08-27 是周四。 */
    private fun content(day: Int, hour: Int, minute: Int): HomeWidgetContent {
        val now = Calendar.getInstance().apply { set(2026, Calendar.AUGUST, day, hour, minute, 0) }
        return HomeWidgetContent.ofCourses(CourseDataReader.parse(week, now), now)
    }

    @Test
    fun `小组件随时间显示下一节、正在上课和没课`() {
        content(27, 9, 59).let {
            assertEquals("下一节", it.label)
            assertEquals("高等数学", it.name)
            assertEquals("10:00 - 11:40", it.line2)
            assertEquals("今天还有 1 节", it.asideTitle)
            assertTrue(it.footerShowsNextRow)
        }
        content(27, 10, 0).let {
            assertEquals("正在上课", it.label)
            assertEquals("到 11:40 下课", it.line2)
        }
        content(27, 11, 40).let {
            assertEquals("下一节", it.label)
            assertEquals("大学物理", it.name)
            assertEquals("后面没有课了", it.asideTitle)
        }
        content(27, 14, 40).let {
            assertEquals("今天上完了", it.name)
            assertEquals("下次上课 明天", it.line2)
            assertEquals("明天 · 1 节课", it.asideTitle)
            assertEquals("08:00 C105", it.rows.single().footerDetail)
        }
        content(28, 12, 0).let {
            assertEquals("今天上完了", it.name)
            assertEquals("下次上课 周四", it.line2)
            assertEquals("周四 · 2 节课", it.asideTitle)
            assertEquals(listOf("高等数学", "大学物理"), it.rows.map { row -> row.name })
        }
        assertEquals("今天没课", content(29, 12, 0).name)
    }

    @Test
    fun `隔几周才有课时显示日期，课全部上完后显示考试，都没有就显示几号`() {
        val raw = """{"schema_version":2,"semester_start":"2026-08-24","courses":[
            {"name":"高等数学","weekday":4,"start_section":3,"end_section":4,"weeks":[1,4],"location":"A310"}]}"""
        fun at(month: Int, day: Int, exams: String? = null): HomeWidgetContent {
            val now = Calendar.getInstance().apply { set(2026, month, day, 12, 0, 0) }
            val examData = exams?.let { ExamDataReader.parse(it, now) } ?: WidgetExamData()
            return HomeWidgetContent.ofCourses(CourseDataReader.parse(raw, now), now, examData)
        }
        at(Calendar.AUGUST, 28).let {
            assertEquals("今天没课", it.name)
            assertEquals("9 月 17 日上课", it.line2)
        }
        val exams = """{"schema_version":2,"exams":[
            {"name":"大学英语","date":"2026-09-21","time":"13:30-15:30","location":"B204"}]}"""
        at(Calendar.SEPTEMBER, 18, exams).let {
            assertEquals("课上完了", it.name)
            assertEquals("3 天后考试", it.line2)
            assertEquals("9 月 21 日 13:30", it.rows.single().footerDetail.replace("09", "9"))
        }
        at(Calendar.SEPTEMBER, 18).let {
            assertEquals("18", it.day)
            assertEquals("9 月 · 周五", it.label)
            assertEquals("第 4 周", it.note)
            assertEquals("后面没课了", it.name)
        }
    }

    @Test
    fun `考试按时间取最近一场，考完的自动让位`() {
        val raw = """{"schema_version":2,"exams":[
            {"name":"大学英语","date":"2026-12-30","time":"13:30-15:30","location":"B204"},
            {"name":"高等数学","date":"2026-12-25","time":"08:00-10:00","location":"A310"}]}"""
        fun at(hour: Int): HomeWidgetContent {
            val now = Calendar.getInstance().apply { set(2026, Calendar.DECEMBER, 25, hour, 0, 0) }
            return HomeWidgetContent.ofExams(ExamDataReader.parse(raw, now))
        }
        assertEquals("高等数学", at(9).name)
        assertEquals("今天" to "", at(9).count)
        assertEquals("12 月 30 日 13:30\nB204", at(9).rows.single().detail)
        assertEquals("大学英语", at(10).name)
        assertEquals("5" to "天后", at(10).count)
        val large = HomeWidgetContent.ofExams(
            ExamDataReader.parse(raw, Calendar.getInstance().apply { set(2026, Calendar.DECEMBER, 25, 7, 0, 0) }),
            largeText = true,
        )
        assertEquals("12 月 25 日", large.line1)
        assertEquals("08:00 A310", large.line2)
        assertEquals("12 月 30 日 13:30\nB204", large.rows.single().detail)
    }
}
