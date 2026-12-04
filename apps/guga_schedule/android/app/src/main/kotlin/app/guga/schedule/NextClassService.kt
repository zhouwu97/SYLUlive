package app.guga.schedule

import android.app.*
import android.content.*
import android.content.pm.ServiceInfo
import android.graphics.Color
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import org.json.JSONObject
import java.util.Calendar

/**
 * 设置页「常驻通知栏」：前台服务挂一条低优先级通知，写着正在上 / 下一节课。
 * 有前台服务的进程系统一般不回收，被杀后按 START_STICKY 重启；开机、换包、每次提醒闹钟到点也会把它拉起来。
 * 真正的课前提醒仍走精确闹钟，这里只是让进程常驻、顺带当一张课程卡片。
 */
class NextClassService : Service() {
    private val handler = Handler(Looper.getMainLooper())
    private val tick = Runnable { refresh() }

    // Handler 的计时在深度休眠时不走，亮屏、改时间、跨天时补刷一次，免得卡片停在旧课。
    private val wake = object : BroadcastReceiver() {
        override fun onReceive(context: Context, intent: Intent) = refresh()
    }

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onCreate() {
        super.onCreate()
        val filter = IntentFilter().apply {
            addAction(Intent.ACTION_SCREEN_ON)
            addAction(Intent.ACTION_USER_PRESENT)
            addAction(Intent.ACTION_TIME_CHANGED)
            addAction(Intent.ACTION_TIMEZONE_CHANGED)
            addAction(Intent.ACTION_DATE_CHANGED)
        }
        if (Build.VERSION.SDK_INT >= 33) registerReceiver(wake, filter, RECEIVER_NOT_EXPORTED)
        else registerReceiver(wake, filter)
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        // 前台服务启动后必须尽快 startForeground，哪怕紧接着就要停。
        refresh()
        if (!NextClass.enabled(this)) {
            stopForeground(STOP_FOREGROUND_REMOVE)
            stopSelf()
            return START_NOT_STICKY
        }
        return START_STICKY
    }

    override fun onDestroy() {
        handler.removeCallbacks(tick)
        unregisterReceiver(wake)
        super.onDestroy()
    }

    private fun refresh() {
        handler.removeCallbacks(tick)
        val card = NextClass.card(this)
        val notification = NextClass.notification(this, card)
        if (Build.VERSION.SDK_INT >= 34)
            startForeground(NextClass.ID, notification, ServiceInfo.FOREGROUND_SERVICE_TYPE_SPECIAL_USE)
        else startForeground(NextClass.ID, notification)
        val delay = (card.nextChange - System.currentTimeMillis()).coerceIn(30_000L, 6 * 60 * 60 * 1000L)
        handler.postDelayed(tick, delay)
    }
}

object NextClass {
    const val ID = 0x6E43
    private const val CHANNEL = "next_class"

    /** 课前 [LEAD] 分钟到下课这段升级成 Android 16 的实时更新（状态栏胶囊倒计时）。
     *  更早只是「即将到来的日程」，按 Google 的使用准则保持普通常驻卡片。 */
    private const val LEAD = 15

    /** 编译用的 SDK 36 里还没公开这个常量，值取自 API 36.1 的 Notification.EXTRA_REQUEST_PROMOTED_ONGOING。 */
    private const val REQUEST_PROMOTED = "android.requestPromotedOngoing"

    /** 胶囊倒计时数到 [target]；上课中时 [start]..[end] 画成课程色进度条。 */
    data class Live(val start: Long, val end: Long, val target: Long, val ongoing: Boolean, val color: Int)

    data class Card(val title: String, val text: String, val nextChange: Long, val live: Live? = null)

    fun enabled(c: Context) = ScheduleSystem.snapshot(c).optBoolean("keepAlive", false)

    /** 开关打开就拉起服务、关掉就停；后台拉起被系统拒绝时（如改时间广播）静默放弃，等下次闹钟或打开 App。 */
    fun ensure(c: Context) {
        val intent = Intent(c, NextClassService::class.java)
        if (!enabled(c)) {
            c.stopService(intent)
            return
        }
        try {
            if (Build.VERSION.SDK_INT >= 26) c.startForegroundService(intent) else c.startService(intent)
        } catch (_: Exception) {
        }
    }

    fun card(c: Context): Card {
        val now = Calendar.getInstance(ScheduleSystem.ZONE)
        val minute = now.get(Calendar.HOUR_OF_DAY) * 60 + now.get(Calendar.MINUTE)
        val today = ScheduleSystem.todayCourses(c, now)
        fun start(o: JSONObject) = ScheduleSystem.minuteOf(o.optString("start"))
        fun span(o: JSONObject) = o.optString("start") + o.optString("end").let { if (it.isEmpty()) "" else "-$it" }
        fun place(o: JSONObject) = listOf(o.optString("location"), o.optString("teacher")).filter { it.isNotBlank() }

        fun at(m: Int) = (now.clone() as Calendar).apply {
            set(Calendar.HOUR_OF_DAY, m / 60); set(Calendar.MINUTE, m % 60); set(Calendar.SECOND, 0); set(Calendar.MILLISECOND, 0)
        }.timeInMillis
        fun color(o: JSONObject) = runCatching { Color.parseColor(o.optString("color")) }.getOrDefault(Color.GRAY)

        // 下一次要换内容的时刻：今天下一个上课、下课或开始升级成实时更新的时间，没有就明天零点。
        val boundaries = today.flatMap { o -> listOfNotNull(start(o), start(o)?.minus(LEAD), ScheduleSystem.endMinute(o)) }
            .filter { it > minute && it < 24 * 60 }
        val next = (now.clone() as Calendar).apply {
            set(Calendar.SECOND, 1); set(Calendar.MILLISECOND, 0)
            val at = boundaries.minOrNull()
            if (at != null) { set(Calendar.HOUR_OF_DAY, at / 60); set(Calendar.MINUTE, at % 60) }
            else { set(Calendar.HOUR_OF_DAY, 0); set(Calendar.MINUTE, 0); add(Calendar.DAY_OF_MONTH, 1) }
        }.timeInMillis

        val current = today.firstOrNull { (start(it) ?: Int.MAX_VALUE) <= minute && ScheduleSystem.endMinute(it) > minute }
        if (current != null) {
            val after = today.filter { (start(it) ?: -1) >= ScheduleSystem.endMinute(current) }.minByOrNull { start(it)!! }
            val text = (listOf(span(current)) + place(current)).joinToString(" · ") +
                (after?.let { "\n之后 ${it.optString("start")} ${it.optString("name")}" } ?: "")
            val s = start(current)!!
            val e = ScheduleSystem.endMinute(current)
            // 上课中进度条按分钟走，每分钟刷新一次。
            val live = if (e > s) Live(at(s), at(e), at(e), true, color(current)) else null
            val refresh = if (live != null) minOf(next, System.currentTimeMillis() + 60_000) else next
            return Card("正在上 ${current.optString("name")}", text, refresh, live)
        }
        val upcoming = today.filter { (start(it) ?: -1) > minute }.minByOrNull { start(it)!! }
        if (upcoming != null) {
            val left = today.count { ScheduleSystem.endMinute(it) > minute }
            val text = (listOf(span(upcoming)) + place(upcoming)).joinToString(" · ") +
                if (left > 1) "\n今天还有 $left 节课" else ""
            val s = start(upcoming)!!
            val e = ScheduleSystem.endMinute(upcoming)
            val live = if (s - minute <= LEAD) Live(at(s), at(maxOf(e, s)), at(s), false, color(upcoming)) else null
            return Card("下一节 ${upcoming.optString("start")} ${upcoming.optString("name")}", text, next, live)
        }

        val title = if (today.isEmpty()) "今天没有课" else "今天的课都上完啦"
        for (d in 1..14) {
            val day = (now.clone() as Calendar).apply { add(Calendar.DAY_OF_MONTH, d) }
            val first = ScheduleSystem.todayCourses(c, day).minByOrNull { start(it) ?: Int.MAX_VALUE } ?: continue
            val label = when (d) {
                1 -> "明天"
                2 -> "后天"
                else -> "周" + "日一二三四五六"[day.get(Calendar.DAY_OF_WEEK) - 1] + "（${day.get(Calendar.MONTH) + 1}.${day.get(Calendar.DAY_OF_MONTH)}）"
            }
            return Card(title, "$label ${first.optString("start")} ${first.optString("name")}", next)
        }
        return Card(title, "接下来两周没有课", next)
    }

    fun notification(c: Context, card: Card): Notification {
        val builder = if (Build.VERSION.SDK_INT >= 26) {
            // 低优先级：不响不弹横幅，只在通知栏里挂着。真正的课前提醒走「课前提醒」渠道。
            c.getSystemService(NotificationManager::class.java).createNotificationChannel(
                NotificationChannel(CHANNEL, "常驻课程卡片", NotificationManager.IMPORTANCE_LOW).apply {
                    description = "通知栏常驻显示正在上或下一节课，帮助提醒在后台被清理后照常送达"
                    setShowBadge(false)
                })
            Notification.Builder(c, CHANNEL)
        } else @Suppress("DEPRECATION") Notification.Builder(c).setPriority(Notification.PRIORITY_LOW)
        builder.setSmallIcon(android.R.drawable.ic_menu_my_calendar)
            .setContentTitle(card.title)
            .setContentText(card.text.substringBefore('\n'))
            .setStyle(Notification.BigTextStyle().bigText(card.text))
            .setOngoing(true)
            .setOnlyAlertOnce(true)
            .setShowWhen(false)
            // 和课前提醒一样，锁屏不露课名。
            .setVisibility(Notification.VISIBILITY_PRIVATE)
            .setContentIntent(ScheduleSystem.open(c))
            .apply { if (Build.VERSION.SDK_INT >= 31) setForegroundServiceBehavior(Notification.FOREGROUND_SERVICE_IMMEDIATE) }
        val live = card.live
        if (live != null && Build.VERSION.SDK_INT >= 36) {
            // 实时更新：不能 setColorized、不能自定义视图、渠道不能是 MIN；用户在系统设置里关掉时照常显示为普通通知。
            builder.setWhen(live.target)
                .setShowWhen(true)
                .setUsesChronometer(true)
                .setChronometerCountDown(true)
                .setColor(live.color)
                .addExtras(Bundle().apply { putBoolean(REQUEST_PROMOTED, true) })
            if (live.ongoing) {
                // 上课中倒数到下课要带小时（1:19:52）太长，胶囊改写下课时刻；课前那段倒计时本来就短，保留走秒。
                val end = Calendar.getInstance(ScheduleSystem.ZONE).apply { timeInMillis = live.end }
                builder.setShortCriticalText("%d:%02d 下课".format(end.get(Calendar.HOUR_OF_DAY), end.get(Calendar.MINUTE)))
                val total = ((live.end - live.start) / 60_000).toInt()
                val done = ((System.currentTimeMillis() - live.start) / 60_000).toInt().coerceIn(0, total)
                builder.setStyle(
                    Notification.ProgressStyle()
                        .setStyledByProgress(true)
                        .setProgressSegments(listOf(Notification.ProgressStyle.Segment(total).setColor(live.color)))
                        .setProgress(done)
                )
            }
        }
        return builder.build()
    }
}
