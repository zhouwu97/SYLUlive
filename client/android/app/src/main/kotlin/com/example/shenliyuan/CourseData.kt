package com.example.shenliyuan

import android.content.Context
import org.json.JSONArray
import org.json.JSONObject
import java.util.Calendar
import java.util.GregorianCalendar
import java.util.Locale
import java.util.TimeZone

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
 *   "max_week": 20,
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
    val date: String = "",
    val courses: List<Course> = emptyList(),
    val emptyMessage: String = DEFAULT_EMPTY_MESSAGE,
) {
    data class Course(
        val name: String,
        val time: String,
        val location: String,
        val teacher: String,
        val color: String,
    )

    companion object {
        const val DEFAULT_EMPTY_MESSAGE = "( ╯' - ')╯ \n今天没有课啦"
    }
}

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
    private const val DEFAULT_MAX_WEEK = 20
    private const val MILLIS_PER_DAY = 86_400_000L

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
            if (raw.isNullOrBlank()) return WidgetCourseData()
            parse(raw)
        } catch (e: Exception) {
            android.util.Log.e("CourseDataReader", "读取课程数据失败", e)
            WidgetCourseData()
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
            else -> WidgetCourseData(
                date = "课表格式需更新",
                emptyMessage = "请更新 App 后重新同步课表",
            )
        }
    }

    private fun JSONObject.optCleanString(key: String, fallback: String = ""): String {
        if (!has(key) || isNull(key)) return fallback
        return optString(key, fallback)
    }

    private fun parseIsoDateUtcMillis(raw: String): Long? {
        val parts = raw.trim().split("-")
        if (parts.size != 3) return null
        val year = parts[0].toIntOrNull() ?: return null
        val month = parts[1].toIntOrNull() ?: return null
        val day = parts[2].toIntOrNull() ?: return null
        if (month !in 1..12 || day !in 1..31) return null
        return try {
            val cal = GregorianCalendar(TimeZone.getTimeZone("UTC")).apply {
                isLenient = false
                clear()
                set(year, month - 1, day, 0, 0, 0)
            }
            cal.timeInMillis
        } catch (_: Exception) {
            null
        }
    }

    private fun toUtcDayMillis(calendar: Calendar): Long {
        val cal = GregorianCalendar(TimeZone.getTimeZone("UTC")).apply {
            clear()
            set(
                calendar.get(Calendar.YEAR),
                calendar.get(Calendar.MONTH),
                calendar.get(Calendar.DAY_OF_MONTH),
                0,
                0,
                0,
            )
        }
        return cal.timeInMillis
    }

    private fun parseV2(obj: JSONObject, calendar: Calendar): WidgetCourseData {
        val title = obj.optCleanString("title", "沈理校园").ifBlank { "沈理校园" }
        val semesterStartStr = obj.optCleanString("semester_start", "").trim()

        val dayOfWeek = calendar.get(Calendar.DAY_OF_WEEK)
        val currentWeekday = if (dayOfWeek == Calendar.SUNDAY) 7 else dayOfWeek - 1

        val arr = obj.optJSONArray("courses") ?: JSONArray()
        var hasWeekBoundCourse = false
        var maxCourseWeek = 0
        for (i in 0 until arr.length()) {
            val c = arr.optJSONObject(i) ?: continue
            val weeksArr = c.optJSONArray("weeks") ?: continue
            for (w in 0 until weeksArr.length()) {
                val week = weeksArr.optInt(w, 0)
                if (week > 0) {
                    hasWeekBoundCourse = true
                    if (week > maxCourseWeek) maxCourseWeek = week
                }
            }
        }

        val startUtcMillis = if (semesterStartStr.isNotEmpty()) {
            parseIsoDateUtcMillis(semesterStartStr)
        } else {
            null
        }

        var academicWeek: Int? = null
        if (startUtcMillis != null) {
            val diffDays = (toUtcDayMillis(calendar) - startUtcMillis) / MILLIS_PER_DAY
            if (diffDays < 0) {
                return WidgetCourseData(
                    title = title,
                    date = "尚未开学",
                    courses = emptyList(),
                    emptyMessage = "本学期尚未开始",
                )
            }
            val computedWeek = (diffDays / 7).toInt() + 1
            val payloadMaxWeek = obj.optInt("max_week", 0)
            val baseMaxWeek = if (payloadMaxWeek > 0) payloadMaxWeek else DEFAULT_MAX_WEEK
            val effectiveMaxWeek = maxOf(baseMaxWeek, maxCourseWeek)
            if (computedWeek > effectiveMaxWeek) {
                return WidgetCourseData(
                    title = title,
                    date = "本学期已结束",
                    courses = emptyList(),
                    emptyMessage = "本学期已结束",
                )
            }
            academicWeek = computedWeek
        } else if (hasWeekBoundCourse) {
            // 有按周次排课的课程但未设置开学日期时，不能跳过周次过滤将所有周次的课混在一起显示。
            return WidgetCourseData(
                title = title,
                date = "未设开学日",
                courses = emptyList(),
                emptyMessage = "请打开 App 设置开学日期",
            )
        }

        val currentMonth = calendar.get(Calendar.MONTH) + 1
        val currentDay = calendar.get(Calendar.DAY_OF_MONTH)
        val weekName = WEEKDAY_NAMES.getOrElse(currentWeekday) { "" }
        val weekText = if (academicWeek != null) "第${academicWeek}周 " else ""
        val dateStr = "$currentMonth.$currentDay ${weekText}周$weekName"

        val currentMinutes = calendar.get(Calendar.HOUR_OF_DAY) * 60 + calendar.get(Calendar.MINUTE)
        val candidateCourses = mutableListOf<Pair<Int, WidgetCourseData.Course>>()

        for (i in 0 until arr.length()) {
            val c = arr.optJSONObject(i) ?: continue
            val weekday = c.optInt("weekday", 0)
            if (weekday != currentWeekday) continue

            val weeksArr = c.optJSONArray("weeks")
            if (academicWeek != null && weeksArr != null && weeksArr.length() > 0) {
                var containsWeek = false
                for (w in 0 until weeksArr.length()) {
                    if (weeksArr.optInt(w, -1) == academicWeek) {
                        containsWeek = true
                        break
                    }
                }
                if (!containsWeek) continue
            }

            val startSection = c.optInt("start_section", 1).coerceAtLeast(1)
            val endSection = c.optInt("end_section", startSection).coerceAtLeast(startSection)

            val timeStr: String
            val showCourse: Boolean
            if (startSection <= STARTS.size && endSection <= ENDS.size) {
                val startIdx = startSection - 1
                val endIdx = endSection - 1
                timeStr = "${STARTS[startIdx]}-${ENDS[endIdx]}"
                val endParts = ENDS[endIdx].split(":")
                val endMinutes = endParts[0].toInt() * 60 + endParts[1].toInt()
                showCourse = currentMinutes <= endMinutes
            } else {
                // 超出本科作息表的有效节次只显示编号，不强行截断到第 12 节。
                timeStr = if (startSection == endSection) {
                    "第${startSection}节"
                } else {
                    "第${startSection}-${endSection}节"
                }
                showCourse = true
            }

            if (showCourse) {
                val course = WidgetCourseData.Course(
                    name = c.optCleanString("name", ""),
                    time = timeStr,
                    location = c.optCleanString("location", ""),
                    teacher = c.optCleanString("teacher", ""),
                    color = c.optCleanString("color", "#6366F1").ifBlank { "#6366F1" },
                )
                candidateCourses.add(startSection to course)
            }
        }

        candidateCourses.sortBy { it.first }
        val courses = candidateCourses.map { it.second }

        return WidgetCourseData(title = title, date = dateStr, courses = courses)
    }

    private fun parseV1(obj: JSONObject, calendar: Calendar): WidgetCourseData {
        val title = obj.optCleanString("title", "沈理校园").ifBlank { "沈理校园" }
        val date = obj.optCleanString("date", "")
        val dateKey = obj.optCleanString("date_key", "")
        val arr = obj.optJSONArray("courses") ?: JSONArray()

        val currentMonth = calendar.get(Calendar.MONTH) + 1
        val currentDay = calendar.get(Calendar.DAY_OF_MONTH)
        val datePrefix = "$currentMonth.$currentDay"
        val todayKey = "%04d-%02d-%02d".format(
            Locale.ROOT,
            calendar.get(Calendar.YEAR),
            currentMonth,
            currentDay,
        )
        val isToday = if (dateKey.isNotEmpty()) {
            dateKey == todayKey
        } else {
            date.startsWith(datePrefix) || date.startsWith("0$currentMonth.$currentDay")
        }
        if (dateKey.isNotEmpty() && !isToday) {
            return WidgetCourseData(
                title = title,
                date = "暂无今日数据",
                emptyMessage = "请打开 App 同步今日课表",
            )
        }
        val currentMinutes = calendar.get(Calendar.HOUR_OF_DAY) * 60 + calendar.get(Calendar.MINUTE)

        val courses = mutableListOf<WidgetCourseData.Course>()
        for (i in 0 until arr.length()) {
            val c = arr.optJSONObject(i) ?: continue
            val timeStr = c.optCleanString("time", "")

            var hasEnded = false
            if (isToday) {
                try {
                    if (timeStr.contains("-")) {
                        val endTimeStr = timeStr.split("-")[1].trim()
                        val parts = endTimeStr.split(":")
                        if (parts.size == 2) {
                            val endHour = parts[0].toInt()
                            val endMinute = parts[1].toInt()
                            val endMinutes = endHour * 60 + endMinute
                            if (currentMinutes > endMinutes) {
                                hasEnded = true
                            }
                        }
                    }
                } catch (_: Exception) {
                }
            }

            if (!hasEnded) {
                courses.add(WidgetCourseData.Course(
                    name = c.optCleanString("name", ""),
                    time = timeStr,
                    location = c.optCleanString("location", ""),
                    teacher = c.optCleanString("teacher", ""),
                    color = c.optCleanString("color", "#6366F1").ifBlank { "#6366F1" },
                ))
            }
        }
        return WidgetCourseData(title = title, date = date, courses = courses)
    }
}
