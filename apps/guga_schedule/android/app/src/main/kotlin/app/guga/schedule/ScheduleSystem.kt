package app.guga.schedule

import android.app.*
import android.appwidget.AppWidgetManager
import android.appwidget.AppWidgetProvider
import android.content.*
import android.graphics.Color
import android.os.Build
import android.view.View
import android.widget.RemoteViews
import org.json.JSONArray
import org.json.JSONObject
import java.text.SimpleDateFormat
import java.util.*

object ScheduleSystem {
    private const val PREF = "guga_projection_v1"
    private const val DATA = "snapshot"
    private const val CHANNEL = "course_reminders"
    private fun prefs(c: Context) = c.getSharedPreferences(PREF, Context.MODE_PRIVATE)
    fun snapshot(c: Context) = JSONObject(prefs(c).getString(DATA, "{}") ?: "{}")
    fun open(c: Context): PendingIntent = PendingIntent.getActivity(c, 0,
        Intent(c, MainActivity::class.java).setAction("app.guga.schedule.OPEN_TIMETABLE").addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP),
        PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT)
    private fun alarm(c: Context, index: Int) = PendingIntent.getBroadcast(c, index,
        Intent(c, ReminderReceiver::class.java).setAction("app.guga.schedule.REMIND").putExtra("index", index),
        PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT)

    fun update(c: Context, json: String) {
        val manager = c.getSystemService(AlarmManager::class.java)
        val previous = snapshot(c).optJSONArray("reminders")
        for (i in 0 until (previous?.length() ?: 0)) manager.cancel(alarm(c, i))
        prefs(c).edit().putString(DATA, json).commit()
        restore(c)
    }
    fun restore(c: Context) {
        val items = snapshot(c).optJSONArray("reminders") ?: JSONArray()
        val manager = c.getSystemService(AlarmManager::class.java)
        for (i in 0 until items.length()) {
            val time = items.getJSONObject(i).getLong("time")
            if (time <= System.currentTimeMillis()) continue
            if (Build.VERSION.SDK_INT < 31 || manager.canScheduleExactAlarms())
                manager.setExactAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, time, alarm(c, i))
            else manager.setAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, time, alarm(c, i))
        }
        refreshWidgets(c)
    }
    fun refreshWidgets(c: Context) {
        val wm = AppWidgetManager.getInstance(c)
        for (provider in listOf(CourseWidget(), CourseWidgetSmall()))
            provider.onUpdate(c, wm, wm.getAppWidgetIds(ComponentName(c, provider.javaClass)))
    }

    /** 小组件只显示没上完的课：在下一节课下课后、或明天零点再刷新一次。不需要精确闹钟权限。 */
    fun scheduleWidgetRefresh(c: Context) {
        val now = Calendar.getInstance(ZONE)
        val minute = now.get(Calendar.HOUR_OF_DAY) * 60 + now.get(Calendar.MINUTE)
        val nextEnd = todayCourses(c, now).map { endMinute(it) }.filter { it >= minute }.minOrNull()
        val at = (now.clone() as Calendar).apply {
            set(Calendar.SECOND, 0); set(Calendar.MILLISECOND, 0)
            if (nextEnd != null && nextEnd < 24 * 60) {
                set(Calendar.HOUR_OF_DAY, nextEnd / 60); set(Calendar.MINUTE, nextEnd % 60); add(Calendar.MINUTE, 1)
            } else {
                set(Calendar.HOUR_OF_DAY, 0); set(Calendar.MINUTE, 0); add(Calendar.DAY_OF_MONTH, 1)
            }
        }
        val refresh = PendingIntent.getBroadcast(c, 0,
            Intent(c, ReminderReceiver::class.java).setAction(REFRESH),
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT)
        c.getSystemService(AlarmManager::class.java).setAndAllowWhileIdle(AlarmManager.RTC, at.timeInMillis, refresh)
    }

    val ZONE: TimeZone = TimeZone.getTimeZone("Asia/Shanghai")
    const val REFRESH = "app.guga.schedule.REFRESH_WIDGETS"
    fun dateKey(day: Calendar): String =
        SimpleDateFormat("yyyy-MM-dd", Locale.ROOT).apply { timeZone = ZONE }.format(day.time)
    fun todayCourses(c: Context, now: Calendar): List<JSONObject> {
        val list = snapshot(c).optJSONObject("days")?.optJSONArray(dateKey(now)) ?: return emptyList()
        // 旧版快照里每天是一行行文字，取不到对象就跳过，等 App 下次打开重写。
        return (0 until list.length()).mapNotNull { list.optJSONObject(it) }
    }
    private fun minuteOf(clock: String): Int? {
        val parts = clock.split(":")
        if (parts.size != 2) return null
        val h = parts[0].trim().toIntOrNull() ?: return null
        val m = parts[1].trim().toIntOrNull() ?: return null
        return h * 60 + m
    }
    /** 下课时间；没有就按上课时间，再没有就当作全天有效。 */
    fun endMinute(course: JSONObject): Int =
        minuteOf(course.optString("end")) ?: minuteOf(course.optString("start")) ?: 24 * 60
    fun notify(c: Context, index: Int) {
        val row = snapshot(c).optJSONArray("reminders")?.optJSONObject(index) ?: return
        if (kotlin.math.abs(row.getLong("time") - System.currentTimeMillis()) > 2*60*60*1000) return
        val manager = c.getSystemService(NotificationManager::class.java)
        if (!manager.areNotificationsEnabled()) return
        val builder = if (Build.VERSION.SDK_INT >= 26) {
            manager.createNotificationChannel(NotificationChannel(CHANNEL,"课前提醒",NotificationManager.IMPORTANCE_HIGH))
            Notification.Builder(c, CHANNEL)
        } else { @Suppress("DEPRECATION") Notification.Builder(c) }
        manager.notify(index, builder.setSmallIcon(android.R.drawable.ic_popup_reminder)
            .setContentTitle(row.getString("title")).setContentText(row.getString("body"))
            .setVisibility(Notification.VISIBILITY_PRIVATE).setContentIntent(open(c)).setAutoCancel(true).build())
    }
}

class ReminderReceiver: BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        when (intent.action) {
            "app.guga.schedule.REMIND" -> ScheduleSystem.notify(context, intent.getIntExtra("index",-1))
            ScheduleSystem.REFRESH -> ScheduleSystem.refreshWidgets(context)
            else -> ScheduleSystem.restore(context)
        }
    }
}

/** 大号 4×2「今日课程」。类名沿用首版，已经放在桌面上的小组件升级后照常加载。 */
open class CourseWidget: AppWidgetProvider() {
    open val small = false

    override fun onUpdate(context: Context, manager: AppWidgetManager, ids: IntArray) {
        if (ids.isEmpty()) return
        for (id in ids) manager.updateAppWidget(id, render(context, manager, id))
        ScheduleSystem.scheduleWidgetRefresh(context)
    }

    override fun onAppWidgetOptionsChanged(context: Context, manager: AppWidgetManager, id: Int, options: android.os.Bundle) {
        manager.updateAppWidget(id, render(context, manager, id))
    }

    /** 版式照沈理校园：标题＋日期周次，彩条课程列表，只列还没下课的课。 */
    private fun render(c: Context, manager: AppWidgetManager, id: Int): RemoteViews {
        val now = Calendar.getInstance(ScheduleSystem.ZONE)
        val minute = now.get(Calendar.HOUR_OF_DAY) * 60 + now.get(Calendar.MINUTE)
        val today = ScheduleSystem.todayCourses(c, now)
        val left = today.filter { ScheduleSystem.endMinute(it) >= minute }
        val views = RemoteViews(c.packageName, if (small) R.layout.course_widget_small else R.layout.course_widget)
        views.setTextViewText(R.id.date, dateLabel(c, now))
        views.setOnClickPendingIntent(R.id.widget, ScheduleSystem.open(c))

        // RemoteViews 不会按高度裁掉放不下的行，按桌面给的高度算能完整放几节。
        val height = manager.getAppWidgetOptions(id).getInt(AppWidgetManager.OPTION_APPWIDGET_MAX_HEIGHT)
        val rows = if (height <= 0) 2 else if (small) (height - 42) / 42 else (height - 51) / 48
        views.removeAllViews(R.id.list)
        for (course in left.take(rows.coerceIn(1, 6))) {
            val row = RemoteViews(c.packageName, if (small) R.layout.course_widget_item_small else R.layout.course_widget_item)
            row.setTextViewText(R.id.name, course.optString("name"))
            val end = course.optString("end")
            row.setTextViewText(R.id.time, course.optString("start") + if (end.isEmpty()) "" else "-$end")
            val location = course.optString("location")
            val teacher = course.optString("teacher")
            row.setTextViewText(R.id.location, location)
            row.setTextViewText(R.id.teacher, teacher)
            row.setViewVisibility(R.id.location, if (small || location.isBlank()) View.GONE else View.VISIBLE)
            row.setViewVisibility(R.id.teacher, if (small || teacher.isBlank()) View.GONE else View.VISIBLE)
            val color = runCatching { Color.parseColor(course.optString("color")) }.getOrDefault(0xFF448AFF.toInt())
            row.setInt(R.id.bar, "setColorFilter", color)
            views.addView(R.id.list, row)
        }
        views.setViewVisibility(R.id.empty, if (left.isEmpty()) View.VISIBLE else View.GONE)
        views.setTextViewText(R.id.empty,
            if (today.isEmpty()) "( ╯' - ')╯\n今天没有课啦" else "ヽ(✿ﾟ▽ﾟ)ノ\n今天的课都上完啦")
        return views
    }

    /** 「12.3 第15周 周四」；小号放不下周次，只写日期和星期。 */
    private fun dateLabel(c: Context, now: Calendar): String {
        val weekday = "日一二三四五六"[now.get(Calendar.DAY_OF_WEEK) - 1]
        val day = "${now.get(Calendar.MONTH) + 1}.${now.get(Calendar.DAY_OF_MONTH)}"
        if (small) return "$day 周$weekday"
        val data = ScheduleSystem.snapshot(c)
        val week = runCatching {
            // 两个日期都按 UTC 零点解析，相减就是整天数。
            val utc = SimpleDateFormat("yyyy-MM-dd", Locale.ROOT).apply { timeZone = TimeZone.getTimeZone("UTC") }
            val days = (utc.parse(ScheduleSystem.dateKey(now))!!.time - utc.parse(data.getString("monday"))!!.time) / 86_400_000
            if (days < 0) null else (days / 7 + 1).toInt()
        }.getOrNull()?.takeIf { it <= data.optInt("weeks", 0) }
        return if (week == null) "$day 周$weekday" else "$day 第${week}周 周$weekday"
    }
}

/** 小号 2×2：只显示课名和时间。 */
class CourseWidgetSmall: CourseWidget() {
    override val small = true
}
