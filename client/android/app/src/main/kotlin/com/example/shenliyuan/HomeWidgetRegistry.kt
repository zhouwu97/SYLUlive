package com.example.shenliyuan

import android.app.AlarmManager
import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.appwidget.AppWidgetProvider
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.os.Build
import java.util.Calendar

enum class NativeHomeWidgetSize(val storageName: String) {
    SIZE_2X2("2x2"),
    SIZE_4X2("4x2"),
}

enum class NativeWidgetVariant(
    val kind: NativeHomeWidgetKind,
    val size: NativeHomeWidgetSize,
    val providerClass: Class<out AppWidgetProvider>,
    val layoutResource: Int,
) {
    COURSE_2X2(
        NativeHomeWidgetKind.COURSE,
        NativeHomeWidgetSize.SIZE_2X2,
        TodayCourseWidget2x2Provider::class.java,
        R.layout.widget_course_2x2,
    ),
    COURSE_4X2(
        NativeHomeWidgetKind.COURSE,
        NativeHomeWidgetSize.SIZE_4X2,
        TodayCourseWidget4x2Provider::class.java,
        R.layout.widget_course_4x2,
    ),
    EXAM_2X2(
        NativeHomeWidgetKind.EXAM,
        NativeHomeWidgetSize.SIZE_2X2,
        ExamWidget2x2Provider::class.java,
        R.layout.widget_exam_2x2,
    ),
    EXAM_4X2(
        NativeHomeWidgetKind.EXAM,
        NativeHomeWidgetSize.SIZE_4X2,
        ExamWidget4x2Provider::class.java,
        R.layout.widget_exam_4x2,
    );
}

object HomeWidgetRegistry {
    val variants: List<NativeWidgetVariant> = NativeWidgetVariant.entries

    fun find(kind: String?, size: String?): NativeWidgetVariant? {
        return variants.firstOrNull {
            it.kind.storageName == kind && it.size.storageName == size
        }
    }

    @Synchronized
    fun refreshAll(context: Context): Int {
        val manager = AppWidgetManager.getInstance(context)
        var refreshed = 0
        for (variant in variants) {
            val ids = manager.getAppWidgetIds(ComponentName(context, variant.providerClass))
            for (id in ids) {
                manager.updateAppWidget(id, HomeWidgetRenderer.build(context, id, variant))
                refreshed += 1
            }
        }
        if (refreshed > 0) scheduleNextRefresh(context)
        return refreshed
    }

    /**
     * 到下一个上课、下课或考试结束的时刻再刷新一次，当天没有了就等零点。
     * 用不唤醒手机的闹钟：熄屏时不耗电，亮屏后立即补上。
     */
    fun scheduleNextRefresh(context: Context) {
        val now = Calendar.getInstance()
        val courses = CourseDataReader.read(context).courses
        val exams = ExamDataReader.read(context).exams.filter { it.countdown == "今天" }
        val next = (courses.flatMap { listOf(it.start, it.end) } + exams.map { it.end })
            .mapNotNull(::minutesOfDay)
            .filter { it > now.minutesOfDay() }
            .minOrNull() ?: (24 * 60)
        val at = (now.clone() as Calendar).apply {
            set(Calendar.HOUR_OF_DAY, 0)
            set(Calendar.MINUTE, next)
            set(Calendar.SECOND, 0)
            set(Calendar.MILLISECOND, 0)
        }.timeInMillis
        val intent = PendingIntent.getBroadcast(
            context,
            0,
            Intent(context, WidgetDateChangeReceiver::class.java)
                .setAction("com.example.shenliyuan.ACTION_WIDGET_REFRESH"),
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
        val alarms = context.getSystemService(AlarmManager::class.java)
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.S || alarms.canScheduleExactAlarms()) {
            alarms.setExact(AlarmManager.RTC, at, intent)
        } else {
            alarms.setWindow(AlarmManager.RTC, at, 10 * 60 * 1000L, intent)
        }
    }

    fun installedCounts(context: Context): Map<String, Int> {
        val manager = AppWidgetManager.getInstance(context)
        fun count(variant: NativeWidgetVariant): Int =
            manager.getAppWidgetIds(ComponentName(context, variant.providerClass)).size
        return mapOf(
            "course2x2" to count(NativeWidgetVariant.COURSE_2X2),
            "course4x2" to count(NativeWidgetVariant.COURSE_4X2),
            "exam2x2" to count(NativeWidgetVariant.EXAM_2X2),
            "exam4x2" to count(NativeWidgetVariant.EXAM_4X2),
        )
    }
}
