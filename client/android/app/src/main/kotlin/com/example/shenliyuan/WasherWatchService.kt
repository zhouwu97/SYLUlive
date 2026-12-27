package com.example.shenliyuan

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.graphics.drawable.Icon
import android.os.Build
import android.os.IBinder
import android.os.PowerManager
import androidx.annotation.RequiresApi
import org.json.JSONObject
import java.net.HttpURLConnection
import java.net.URL
import java.util.concurrent.Executors
import java.util.concurrent.ScheduledExecutorService
import java.util.concurrent.TimeUnit

/**
 * 预约空闲：每分钟查一次指定洗衣机，空出来通知一次后结束，最长两小时。
 * U净 令牌只随启动参数留在内存，不落盘；进程被系统结束后不自动恢复。
 */
@RequiresApi(Build.VERSION_CODES.P)
class WasherWatchService : Service() {
    private var worker: ScheduledExecutorService? = null
    private var wakeLock: PowerManager.WakeLock? = null

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        val token = intent?.getStringExtra("token")
        val code = intent?.getStringExtra("code")
        val label = intent?.getStringExtra("label")
        if (token == null || code == null || label == null) {
            finish()
            return START_NOT_STICKY
        }
        ensureChannels()
        val ongoing = ongoing(label)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            startForeground(ONGOING_ID, ongoing, ServiceInfo.FOREGROUND_SERVICE_TYPE_DATA_SYNC)
        } else {
            startForeground(ONGOING_ID, ongoing)
        }
        watching = code
        worker?.shutdownNow()
        // 熄屏后仍要按时查询，和服务同时释放。
        if (wakeLock == null) {
            wakeLock = getSystemService(PowerManager::class.java)
                .newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "shenliyuan:washer")
                .apply {
                    setReferenceCounted(false)
                    acquire(TimeUnit.MINUTES.toMillis(LIMIT_MINUTES + 5))
                }
        }
        var rounds = 0
        val next = Executors.newSingleThreadScheduledExecutor()
        worker = next
        next.scheduleWithFixedDelay({
            rounds++
            when (query(token, code)) {
                Answer.FREE -> end(next, "$label 空出来了", "提醒不会替你占住机器，去之前再看一眼。")
                Answer.EXPIRED -> end(next, "没能继续等 $label", "U净 登录已失效，请重新绑定。")
                Answer.WAIT -> if (rounds >= LIMIT_MINUTES) {
                    end(next, "$label 还没空出来", "已经等了两小时，需要的话再约一次。")
                }
            }
        }, 1, 1, TimeUnit.MINUTES)
        return START_NOT_STICKY
    }

    private enum class Answer { FREE, WAIT, EXPIRED }

    // 单次断网或返回异常按还没空处理，等下一分钟。
    private fun query(token: String, code: String): Answer {
        var connection: HttpURLConnection? = null
        return try {
            connection = URL(SCAN_URL).openConnection() as HttpURLConnection
            connection.requestMethod = "POST"
            connection.connectTimeout = 10_000
            connection.readTimeout = 12_000
            connection.instanceFollowRedirects = false
            connection.doOutput = true
            connection.setRequestProperty("Content-Type", "application/json; charset=utf-8")
            connection.setRequestProperty("x-app-code", "BA")
            connection.setRequestProperty("Authorization", "Bearer $token")
            val link = "https://q.ujing.com.cn/ucqrc/index.html?cd=$code"
            connection.outputStream.use {
                it.write(JSONObject().put("qrCode", link).toString().toByteArray())
            }
            if (connection.responseCode == 401) return Answer.EXPIRED
            val json = JSONObject(connection.inputStream.bufferedReader().use { it.readText() })
            if (json.optInt("code", -1) == 401) return Answer.EXPIRED
            val free = json.optJSONObject("data")?.optJSONObject("result")?.opt("createOrderEnabled")
            if (free.toString() == "true" || free.toString() == "1") Answer.FREE else Answer.WAIT
        } catch (_: Exception) {
            Answer.WAIT
        } finally {
            connection?.disconnect()
        }
    }

    // 取消或改约后，旧查询即使刚返回也不再通知。
    private fun end(from: ScheduledExecutorService, title: String, text: String) {
        mainExecutor.execute {
            if (worker !== from) return@execute
            getSystemService(NotificationManager::class.java).notify(
                RESULT_ID,
                Notification.Builder(this, RESULT_CHANNEL)
                    .setSmallIcon(R.drawable.ic_notification_course_reminder)
                    .setContentTitle(title)
                    .setContentText(text)
                    .setContentIntent(openApp())
                    .setAutoCancel(true)
                    .build(),
            )
            finish()
        }
    }

    private fun finish() {
        watching = null
        worker?.shutdownNow()
        worker = null
        stopSelf()
    }

    override fun onDestroy() {
        watching = null
        worker?.shutdownNow()
        worker = null
        wakeLock?.let { if (it.isHeld) it.release() }
        wakeLock = null
        super.onDestroy()
    }

    private fun ongoing(label: String): Notification {
        val cancel = PendingIntent.getService(
            this, 0, Intent(this, WasherWatchService::class.java),
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
        return Notification.Builder(this, ONGOING_CHANNEL)
            .setSmallIcon(R.drawable.ic_notification_course_reminder)
            .setContentTitle("正在等 $label 空出来")
            .setContentText("空了会通知你，最多等两小时")
            .setContentIntent(openApp())
            .setOngoing(true)
            .setShowWhen(false)
            .addAction(Notification.Action.Builder(null as Icon?, "取消预约", cancel).build())
            .build()
    }

    private fun openApp(): PendingIntent? = packageManager.getLaunchIntentForPackage(packageName)?.let {
        PendingIntent.getActivity(this, 0, it, PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE)
    }

    private fun ensureChannels() {
        getSystemService(NotificationManager::class.java).createNotificationChannels(
            listOf(
                NotificationChannel(ONGOING_CHANNEL, "洗衣机等待中", NotificationManager.IMPORTANCE_LOW),
                NotificationChannel(RESULT_CHANNEL, "洗衣机空闲提醒", NotificationManager.IMPORTANCE_HIGH),
            ),
        )
    }

    companion object {
        const val CHANNEL = "shenliyuan/washer_watch"
        private const val SCAN_URL = "https://phoenix.ujing.online/api/v1/devices/scanWasherCode"
        private const val ONGOING_CHANNEL = "washer_watch"
        private const val RESULT_CHANNEL = "washer_free"
        private const val ONGOING_ID = 1500000002
        private const val RESULT_ID = 1500000003
        private const val LIMIT_MINUTES = 120L

        /** 正在等的机身码，没有预约时为空。 */
        @Volatile
        var watching: String? = null
            private set

        fun start(context: Context, token: String, code: String, label: String) {
            context.startForegroundService(
                Intent(context, WasherWatchService::class.java)
                    .putExtra("token", token)
                    .putExtra("code", code)
                    .putExtra("label", label),
            )
        }

        fun stop(context: Context) {
            context.stopService(Intent(context, WasherWatchService::class.java))
        }
    }
}
