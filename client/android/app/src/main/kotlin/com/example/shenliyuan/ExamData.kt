package com.example.shenliyuan

import android.content.Context
import org.json.JSONArray
import org.json.JSONObject
import java.text.SimpleDateFormat
import java.util.Calendar
import java.util.Locale
import java.util.concurrent.TimeUnit

/**
 * 考试小组件数据模型。
 *
 * JSON 结构（由 Flutter 端 shared_preferences 写入）：
 * ```json
 * {
 *   "schema_version": 1,
 *   "updated_at": "2026-06-01T00:00:00.000Z",
 *   "exams": [
 *     {
 *       "name": "高等数学",
 *       "date": "2026-06-24",
 *       "time": "08:00-10:00",
 *       "location": "综合楼A101"
 *     }
 *   ]
 * }
 * ```
 *
 * 仍兼容 schema_version 引入前的顶层数组，避免升级后已缓存的小组件数据失效。
 */
data class WidgetExamData(
    val title: String = "考试日程",
    val exams: List<Exam> = emptyList(),
) {
    data class Exam(
        val name: String,
        val date: String,
        val time: String,
        val location: String,
        val countdown: String,
    ) {
        val start: String get() = time.substringBefore("-").trim()
        val end: String get() = time.substringAfter("-", "").trim()
    }
}

/**
 * 从 Flutter shared_preferences 插件写入的 SharedPreferences 中读取数据。
 *
 * 存储路径：
 *   文件名:  FlutterSharedPreferences
 *   Key:    flutter.widget_exam_data
 */
object ExamDataReader {
    private const val PREFS_NAME = "FlutterSharedPreferences"
    private const val KEY = "flutter.widget_exam_data"

    fun read(context: Context): WidgetExamData {
        return try {
            val prefs = context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
            val raw = prefs.getString(KEY, null)
            if (raw.isNullOrBlank()) return WidgetExamData()
            parse(raw)
        } catch (e: Exception) {
            android.util.Log.e("ExamDataReader", "读取考试数据失败", e)
            WidgetExamData()
        }
    }

    fun parse(raw: String, now: Calendar = Calendar.getInstance()): WidgetExamData {
        val normalized = raw.trim()
        val (title, arr) = if (normalized.startsWith("[")) {
            "考试日程" to JSONArray(normalized)
        } else {
            val root = JSONObject(normalized)
            val version = root.optInt("schema_version", -1)
            if (version < 1 || version > 2) return WidgetExamData()
            root.optString("title", "考试日程") to (root.optJSONArray("exams") ?: JSONArray())
        }
        val exams = mutableListOf<WidgetExamData.Exam>()
        for (i in 0 until arr.length()) {
            val c = arr.getJSONObject(i)
            val dateStr = c.optString("date", "")
            val time = c.optString("time", "")
            val days = daysUntil(dateStr, now)
            // 考完的不再占位置，让下一场顶上来。
            val endMinutes = minutesOfDay(time.substringAfter("-", ""))
            if (days != null && (days < 0 ||
                    days == 0L && endMinutes != null && now.minutesOfDay() >= endMinutes)
            ) {
                continue
            }
            val countdown = when (days) {
                null -> c.optString("countdown", "")
                0L -> "今天"
                1L -> "明天"
                2L -> "后天"
                else -> "${days}天后"
            }

            exams.add(WidgetExamData.Exam(
                name = c.optString("name", ""),
                date = dateStr,
                time = time,
                location = c.optString("location", ""),
                countdown = countdown,
            ))
        }

        return WidgetExamData(title = title, exams = exams.sortedBy { "${it.date} ${it.time}" })
    }

    private fun daysUntil(date: String, now: Calendar): Long? {
        val examDate = try {
            SimpleDateFormat("yyyy-MM-dd", Locale.getDefault()).parse(date) ?: return null
        } catch (_: Exception) {
            return null
        }
        val today = (now.clone() as Calendar).apply {
            set(Calendar.HOUR_OF_DAY, 0)
            set(Calendar.MINUTE, 0)
            set(Calendar.SECOND, 0)
            set(Calendar.MILLISECOND, 0)
        }
        return TimeUnit.MILLISECONDS.toDays(examDate.time - today.timeInMillis)
    }
}
