package app.guga.schedule

import android.app.*
import android.appwidget.AppWidgetManager
import android.appwidget.AppWidgetProvider
import android.content.*
import android.os.Build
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
        val wm = AppWidgetManager.getInstance(c)
        CourseWidget().onUpdate(c, wm, wm.getAppWidgetIds(ComponentName(c, CourseWidget::class.java)))
    }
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
        if (intent.action == "app.guga.schedule.REMIND") ScheduleSystem.notify(context, intent.getIntExtra("index",-1))
        else ScheduleSystem.restore(context)
    }
}

class CourseWidget: AppWidgetProvider() {
    override fun onUpdate(context: Context, manager: AppWidgetManager, ids: IntArray) {
        val data = ScheduleSystem.snapshot(context)
        val date = SimpleDateFormat("yyyy-MM-dd", Locale.ROOT).apply { timeZone = TimeZone.getTimeZone("Asia/Shanghai") }.format(Date())
        val today = data.optJSONObject("days")?.optJSONArray(date)
        val lines = (0 until minOf(today?.length() ?: 0, 5)).map { today!!.getString(it) }
        for (id in ids) {
            val views = RemoteViews(context.packageName, R.layout.course_widget)
            views.setTextViewText(R.id.heading, data.optString("name","咕嘎课程表") + " · 今日")
            views.setTextViewText(R.id.courses, if (lines.isEmpty()) "今天没有课程" else lines.joinToString("\n"))
            views.setOnClickPendingIntent(R.id.widget, ScheduleSystem.open(context))
            manager.updateAppWidget(id, views)
        }
    }
}
