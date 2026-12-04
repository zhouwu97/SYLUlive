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
        // 渠道提前建好：第一条提醒之前，用户（或国产系统的「悬浮通知」开关）就能在系统设置里看到它。
        if ((snapshot(c).optJSONArray("reminders")?.length() ?: 0) > 0) channel(c)
        restore(c)
    }
    fun restore(c: Context) {
        val items = snapshot(c).optJSONArray("reminders") ?: JSONArray()
        for (i in 0 until items.length()) {
            val time = items.getJSONObject(i).getLong("time")
            if (time > System.currentTimeMillis()) schedule(c, time, alarm(c, i))
        }
        refreshWidgets(c)
        NextClass.ensure(c)
    }

    /** 精确闹钟：Android 13+ 靠 USE_EXACT_ALARM 默认就有；被系统收回时退回非精确（最多晚约 1 小时）。 */
    private fun schedule(c: Context, time: Long, operation: PendingIntent) {
        val manager = c.getSystemService(AlarmManager::class.java)
        if (exactAllowed(c)) manager.setExactAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, time, operation)
        else manager.setAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, time, operation)
    }
    fun exactAllowed(c: Context) =
        Build.VERSION.SDK_INT < 31 || c.getSystemService(AlarmManager::class.java).canScheduleExactAlarms()

    /** 设置页「测试提醒」：走和真实提醒同一条闹钟 → 广播 → 通知的路，几秒后弹出，App 退到后台也照样来。 */
    fun test(c: Context) {
        val at = System.currentTimeMillis() + 5_000
        prefs(c).edit().putLong(TEST, at).apply()
        channel(c)
        schedule(c, at, PendingIntent.getBroadcast(c, 0,
            Intent(c, ReminderReceiver::class.java).setAction(TEST),
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT))
    }
    const val TEST = "app.guga.schedule.TEST_REMINDER"

    /** 高优先级渠道：原生 Android 直接弹横幅；国产系统还要在渠道里打开「悬浮通知 / 横幅」。 */
    fun channel(c: Context) {
        if (Build.VERSION.SDK_INT < 26) return
        c.getSystemService(NotificationManager::class.java).createNotificationChannel(
            NotificationChannel(CHANNEL, "课前提醒", NotificationManager.IMPORTANCE_HIGH).apply {
                description = "上课前按「提醒时间」弹出的横幅通知"
                enableVibration(true)
                lockscreenVisibility = Notification.VISIBILITY_PRIVATE
            })
    }
    fun channelSettings(c: Context): Intent =
        if (Build.VERSION.SDK_INT >= 26) {
            channel(c)
            Intent(android.provider.Settings.ACTION_CHANNEL_NOTIFICATION_SETTINGS)
                .putExtra(android.provider.Settings.EXTRA_APP_PACKAGE, c.packageName)
                .putExtra(android.provider.Settings.EXTRA_CHANNEL_ID, CHANNEL)
        } else Intent(android.provider.Settings.ACTION_APPLICATION_DETAILS_SETTINGS,
            android.net.Uri.parse("package:${c.packageName}"))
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
    fun minuteOf(clock: String): Int? {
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
        post(c, index, row.getString("title"), row.getString("body"))
    }
    fun notifyTest(c: Context) {
        // 只认最近一次点的测试，过期的旧闹钟（比如改了系统时间）不弹。
        if (kotlin.math.abs(prefs(c).getLong(TEST, 0) - System.currentTimeMillis()) > 10 * 60 * 1000) return
        post(c, TEST_ID, "测试提醒", "能看到这条横幅，上课前的提醒就能正常弹出")
    }
    private const val TEST_ID = 0x7E57
    private fun post(c: Context, id: Int, title: String, body: String) {
        val manager = c.getSystemService(NotificationManager::class.java)
        if (!manager.areNotificationsEnabled()) return
        channel(c)
        val builder = if (Build.VERSION.SDK_INT >= 26) Notification.Builder(c, CHANNEL)
        else @Suppress("DEPRECATION") Notification.Builder(c)
            .setPriority(Notification.PRIORITY_HIGH).setDefaults(Notification.DEFAULT_ALL)
        manager.notify(id, builder.setSmallIcon(android.R.drawable.ic_popup_reminder)
            .setContentTitle(title).setContentText(body)
            .setStyle(Notification.BigTextStyle().bigText(body))
            .setCategory(Notification.CATEGORY_REMINDER)
            .setWhen(System.currentTimeMillis()).setShowWhen(true)
            .setVisibility(Notification.VISIBILITY_PRIVATE)
            // 锁屏只显示「咕嘎课程表」时，给一份不含课名的公开版本。
            .setPublicVersion(
                (if (Build.VERSION.SDK_INT >= 26) Notification.Builder(c, CHANNEL)
                 else @Suppress("DEPRECATION") Notification.Builder(c))
                    .setSmallIcon(android.R.drawable.ic_popup_reminder)
                    .setContentTitle("快上课了").build())
            .setContentIntent(open(c)).setAutoCancel(true).build())
    }
}

class ReminderReceiver: BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        when (intent.action) {
            "app.guga.schedule.REMIND" -> {
                ScheduleSystem.notify(context, intent.getIntExtra("index",-1))
                // 精确闹钟到点时系统允许拉起前台服务：常驻卡片若被杀，借这次提醒恢复。
                NextClass.ensure(context)
            }
            ScheduleSystem.TEST -> ScheduleSystem.notifyTest(context)
            ScheduleSystem.REFRESH -> {
                ScheduleSystem.refreshWidgets(context)
                NextClass.ensure(context)
            }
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
            if (today.isEmpty()) "( ╯' - ')╯\n今天没有课啦" else "ヽ(・∀・)ノ\n今天的课都上完啦")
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
