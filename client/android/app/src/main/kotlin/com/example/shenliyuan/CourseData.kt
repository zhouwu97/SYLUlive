package com.example.shenliyuan

import android.content.Context
import org.json.JSONArray
import org.json.JSONObject
import java.text.SimpleDateFormat
import java.util.Calendar
import java.util.Locale
import java.util.concurrent.TimeUnit

/**
 * 小组件课程数据模型。
 *
 * Schema v2 JSON 结构（由 Flutter 端 shared_preferences 写入）：
 * ```json
 * {
 *   "schema_version": 2,
 *   "updated_at": "2026-08-28T09:12:00.000Z",
 *   "title": "沈理校园",
 *   "semester_start": "2026-08-24",
 *   "academic_year": "2026-2027",
 *   "semester": 1,
 *   "courses": [
 *     {
 *       "name": "数字图像处理",
 *       "weekday": 5,
 *       "start_section": 2,
 *       "end_section": 3,
 *       "weeks": [1, 2, 3, 4],
 *       "location": "综A101",
 *       "teacher": "王辉宇",
 *       "color": "#3B82F6"
 *     }
 *   ]
 * }
 * ```
 */
data class WidgetCourseData(
    val title: String = "沈理校园",
    /** 形如「周五 · 第 16 周」。 */
    val date: String = "",
    /** 今天还没下课的课程，按上课时间排序。 */
    val courses: List<Course> = emptyList(),
    /** 还没同步过课表，或缓存已经不能用。 */
    val missing: Boolean = false,
    /** 今天有课但都上完了。 */
    val finishedToday: Boolean = false,
    /** 今天没有剩余课程时，下一个有课的日子。 */
    val next: NextDay? = null,
    /** 整张课表后面都没有课了。 */
    val over: Boolean = false,
) {
    data class NextDay(val label: String, val courses: List<Course>)

    data class Course(
        val name: String,
        val time: String,
        val location: String,
        val teacher: String,
        val color: String,
    ) {
        val start: String get() = time.substringBefore("-").trim()
        val end: String get() = time.substringAfter("-", "").trim()
    }
}

/** "08:55" 转成当天的第几分钟，格式不对返回 null。 */
fun minutesOfDay(time: String): Int? {
    val parts = time.split(":").map { it.trim().toIntOrNull() ?: return null }
    return if (parts.size == 2) parts[0] * 60 + parts[1] else null
}

fun Calendar.minutesOfDay(): Int = get(Calendar.HOUR_OF_DAY) * 60 + get(Calendar.MINUTE)

/**
 * 从 Flutter shared_preferences 插件写入的 SharedPreferences 中读取数据。
 *
 * 存储路径：
 *   文件名:  FlutterSharedPreferences
 *   Key:    flutter.widget_course_data
 */
object CourseDataReader {
    private const val PREFS_NAME = "FlutterSharedPreferences"
    private const val KEY = "flutter.widget_course_data"

    private val STARTS = listOf(
        "08:00", "08:55", "10:00", "10:55", "13:00", "13:55",
        "14:50", "15:45", "16:40", "17:35", "19:30", "20:25"
    )
    private val ENDS = listOf(
        "08:45", "09:40", "10:45", "11:40", "13:45", "14:40",
        "15:35", "16:30", "17:25", "18:20", "20:15", "21:10"
    )
    private val WEEKDAY_NAMES = arrayOf("", "一", "二", "三", "四", "五", "六", "日")

    fun read(context: Context): WidgetCourseData {
        return try {
            val prefs = context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
            val raw = prefs.getString(KEY, null)
            if (raw.isNullOrBlank()) return WidgetCourseData(missing = true)
            parse(raw)
        } catch (e: Exception) {
            android.util.Log.e("CourseDataReader", "读取课程数据失败", e)
            WidgetCourseData(missing = true)
        }
    }

    fun hasData(context: Context): Boolean {
        val prefs = context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
        return prefs.contains(KEY)
    }

    fun parse(raw: String, nowCalendar: Calendar = Calendar.getInstance()): WidgetCourseData {
        val obj = JSONObject(raw)
        val version = if (obj.has("schema_version")) obj.optInt("schema_version", 1) else 1
        return when (version) {
            2 -> parseV2(obj, nowCalendar)
            1 -> parseV1(obj, nowCalendar)
            else -> WidgetCourseData(missing = true)
        }
    }

    private fun parseV2(obj: JSONObject, calendar: Calendar): WidgetCourseData {
        val title = obj.optString("title", "沈理校园")
        val week = academicWeek(obj, calendar)
        val date = "周${weekdayName(calendar)}" + if (week != null && week > 0) " · 第 $week 周" else ""
        if ((obj.optJSONArray("courses")?.length() ?: 0) == 0) {
            return WidgetCourseData(title = title, date = date, missing = true)
        }

        val today = coursesOn(obj, calendar)
        val remaining = today.filterNot { hasEnded(it, calendar) }
        val next = if (remaining.isEmpty()) nextDay(obj, calendar) else null
        return WidgetCourseData(
            title = title,
            date = date,
            courses = remaining,
            finishedToday = today.isNotEmpty() && remaining.isEmpty(),
            next = next,
            over = remaining.isEmpty() && next == null,
        )
    }

    private fun nextDay(obj: JSONObject, calendar: Calendar): WidgetCourseData.NextDay? {
        val lastWeek = lastCourseWeek(obj)
        var offset = 0
        while (true) {
            offset++
            val day = (calendar.clone() as Calendar).apply { add(Calendar.DAY_OF_MONTH, offset) }
            // 不限周次的课一周内必然遇到，再往后只需找到最后一个有课的周。
            if (offset > 6 && (academicWeek(obj, day) ?: Int.MAX_VALUE) > lastWeek) return null
            val courses = coursesOn(obj, day)
            if (courses.isNotEmpty()) {
                val label = when {
                    offset == 1 -> "明天"
                    offset <= 6 -> "周${weekdayName(day)}"
                    else -> "${day.get(Calendar.MONTH) + 1} 月 ${day.get(Calendar.DAY_OF_MONTH)} 日"
                }
                return WidgetCourseData.NextDay(label, courses)
            }
        }
    }

    private fun lastCourseWeek(obj: JSONObject): Int {
        val courses = obj.optJSONArray("courses") ?: return 0
        return (0 until courses.length()).maxOfOrNull { i ->
            val weeks = courses.getJSONObject(i).optJSONArray("weeks")
            (0 until (weeks?.length() ?: 0)).maxOfOrNull { weeks!!.optInt(it, 0) } ?: 0
        } ?: 0
    }

    private fun weekday(calendar: Calendar): Int {
        val dayOfWeek = calendar.get(Calendar.DAY_OF_WEEK)
        return if (dayOfWeek == Calendar.SUNDAY) 7 else dayOfWeek - 1
    }

    private fun weekdayName(calendar: Calendar): String = WEEKDAY_NAMES[weekday(calendar)]

    private fun hasEnded(course: WidgetCourseData.Course, calendar: Calendar): Boolean {
        val end = minutesOfDay(course.end) ?: return false
        return calendar.minutesOfDay() >= end
    }

    private fun startOfDay(calendar: Calendar): Calendar = (calendar.clone() as Calendar).apply {
        set(Calendar.HOUR_OF_DAY, 0)
        set(Calendar.MINUTE, 0)
        set(Calendar.SECOND, 0)
        set(Calendar.MILLISECOND, 0)
    }

    /** 教学周。没有开学日期时返回 null，还没开学时返回 0 或负数。 */
    private fun academicWeek(obj: JSONObject, calendar: Calendar): Int? {
        val raw = obj.optString("semester_start", "")
        if (raw.isBlank()) return null
        val start = try {
            SimpleDateFormat("yyyy-MM-dd", Locale.getDefault()).parse(raw) ?: return null
        } catch (_: Exception) {
            return null
        }
        val startDay = startOfDay(Calendar.getInstance().apply { time = start })
        val days = TimeUnit.MILLISECONDS.toDays(
            startOfDay(calendar).timeInMillis - startDay.timeInMillis,
        )
        return Math.floorDiv(days, 7L).toInt() + 1
    }

    /** 某一天的全部课程，按上课节次排序。 */
    private fun coursesOn(obj: JSONObject, calendar: Calendar): List<WidgetCourseData.Course> {
        val week = academicWeek(obj, calendar)
        if (week != null && week < 1) return emptyList()
        val arr = obj.optJSONArray("courses") ?: JSONArray()
        val matches = mutableListOf<Pair<Int, WidgetCourseData.Course>>()
        for (i in 0 until arr.length()) {
            val c = arr.getJSONObject(i)
            if (c.optInt("weekday", 0) != weekday(calendar)) continue
            val weeks = c.optJSONArray("weeks")
            if (week != null && weeks != null && weeks.length() > 0 &&
                (0 until weeks.length()).none { weeks.optInt(it, -1) == week }
            ) {
                continue
            }
            val startSection = c.optInt("start_section", 1).coerceIn(1, STARTS.size)
            val endSection = c.optInt("end_section", startSection).coerceIn(1, ENDS.size)
            matches += startSection to WidgetCourseData.Course(
                name = c.optString("name", ""),
                time = "${STARTS[startSection - 1]}-${ENDS[endSection - 1]}",
                location = c.optString("location", ""),
                teacher = c.optString("teacher", ""),
                color = c.optString("color", "#6366F1"),
            )
        }
        return matches.sortedBy { it.first }.map { it.second }
    }

    private fun parseV1(obj: JSONObject, calendar: Calendar): WidgetCourseData {
        val title = obj.optString("title", "沈理校园")
        val dateKey = obj.optString("date_key", "")
        val todayKey = "%04d-%02d-%02d".format(
            Locale.ROOT,
            calendar.get(Calendar.YEAR),
            calendar.get(Calendar.MONTH) + 1,
            calendar.get(Calendar.DAY_OF_MONTH),
        )
        // 旧缓存只有写入当天的课程，隔天就不能再当成今天的课表。
        if (dateKey.isNotEmpty() && dateKey != todayKey) {
            return WidgetCourseData(title = title, missing = true)
        }
        val arr = obj.optJSONArray("courses") ?: JSONArray()
        val today = (0 until arr.length()).map { i ->
            val c = arr.getJSONObject(i)
            WidgetCourseData.Course(
                name = c.optString("name", ""),
                time = c.optString("time", ""),
                location = c.optString("location", ""),
                teacher = c.optString("teacher", ""),
                color = c.optString("color", "#6366F1"),
            )
        }
        val remaining = today.filterNot { dateKey.isNotEmpty() && hasEnded(it, calendar) }
        return WidgetCourseData(
            title = title,
            date = "周${weekdayName(calendar)}",
            courses = remaining,
            finishedToday = today.isNotEmpty() && remaining.isEmpty(),
        )
    }
}
