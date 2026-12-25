package com.example.shenliyuan

import android.appwidget.AppWidgetManager
import android.appwidget.AppWidgetProvider
import android.content.Context
import android.os.Bundle

abstract class BaseHomeWidgetProvider(
    private val variant: NativeWidgetVariant,
) : AppWidgetProvider() {
    override fun onUpdate(
        context: Context,
        appWidgetManager: AppWidgetManager,
        appWidgetIds: IntArray,
    ) {
        for (appWidgetId in appWidgetIds) {
            appWidgetManager.updateAppWidget(
                appWidgetId,
                HomeWidgetRenderer.build(context, appWidgetId, variant),
            )
        }
        HomeWidgetRegistry.scheduleNextRefresh(context)
    }

    /** 桌面调整格子大小后，按新的高度重新决定字号。 */
    override fun onAppWidgetOptionsChanged(
        context: Context,
        appWidgetManager: AppWidgetManager,
        appWidgetId: Int,
        newOptions: Bundle,
    ) {
        appWidgetManager.updateAppWidget(
            appWidgetId,
            HomeWidgetRenderer.build(context, appWidgetId, variant),
        )
    }
}

class TodayCourseWidget2x2Provider :
    BaseHomeWidgetProvider(NativeWidgetVariant.COURSE_2X2)

class TodayCourseWidget4x2Provider :
    BaseHomeWidgetProvider(NativeWidgetVariant.COURSE_4X2)

class ExamWidget2x2Provider :
    BaseHomeWidgetProvider(NativeWidgetVariant.EXAM_2X2)

class ExamWidget4x2Provider :
    BaseHomeWidgetProvider(NativeWidgetVariant.EXAM_4X2)
