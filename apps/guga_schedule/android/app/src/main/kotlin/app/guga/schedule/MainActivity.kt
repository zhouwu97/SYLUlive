package app.guga.schedule

import android.Manifest
import android.app.AlarmManager
import android.app.NotificationManager
import android.appwidget.AppWidgetManager
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.provider.Settings
import android.content.pm.PackageManager
import androidx.webkit.ProfileStore
import androidx.webkit.WebViewFeature
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    private var permission: MethodChannel.Result? = null

    override fun configureFlutterEngine(engine: FlutterEngine) {
        super.configureFlutterEngine(engine)
        val messenger = engine.dartExecutor.binaryMessenger
        engine.platformViewsController.registry.registerViewFactory("guga/school", SchoolViewFactory(messenger))
        MethodChannel(messenger, "guga/platform").setMethodCallHandler { call, result ->
            try {
                when (call.method) {
                    "project" -> {
                        ScheduleSystem.update(this, call.arguments as String)
                        result.success(null)
                    }
                    "permission" -> result.success(notificationsEnabled())
                    "requestPermission" -> {
                        if (Build.VERSION.SDK_INT >= 33 && checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) != PackageManager.PERMISSION_GRANTED) {
                            if (permission != null) result.error("busy", "通知权限对话框已打开", null)
                            else {
                                permission = result
                                requestPermissions(arrayOf(Manifest.permission.POST_NOTIFICATIONS), 724)
                            }
                        } else result.success(notificationsEnabled())
                    }
                    "notificationSettings" -> {
                        startActivity(Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, Uri.parse("package:$packageName")))
                        result.success(null)
                    }
                    "exact" -> result.success(Build.VERSION.SDK_INT < 31 || getSystemService(AlarmManager::class.java).canScheduleExactAlarms())
                    "requestExact" -> {
                        if (Build.VERSION.SDK_INT >= 31 && !getSystemService(AlarmManager::class.java).canScheduleExactAlarms()) {
                            startActivity(Intent(Settings.ACTION_REQUEST_SCHEDULE_EXACT_ALARM, Uri.parse("package:$packageName")))
                        }
                        result.success(null)
                    }
                    "pinWidget" -> {
                        val manager = getSystemService(AppWidgetManager::class.java)
                        result.success(Build.VERSION.SDK_INT >= 26 && manager.isRequestPinAppWidgetSupported &&
                            manager.requestPinAppWidget(ComponentName(this,
                                if (call.arguments == "small") CourseWidgetSmall::class.java else CourseWidget::class.java),null,null))
                    }
                    "forgetProfile" -> {
                        if (WebViewFeature.isFeatureSupported(WebViewFeature.MULTI_PROFILE)) {
                            val store = ProfileStore.getInstance()
                            val name = call.arguments as String
                            if (name in store.allProfileNames) store.deleteProfile(name)
                        } else SchoolView.clearDefaultCookies()
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            } catch (e: Exception) {
                result.error("platform", "系统操作未完成", null)
            }
        }
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        if (intent.action == "app.guga.schedule.OPEN_TIMETABLE") {
            flutterEngine?.dartExecutor?.binaryMessenger?.let {
                MethodChannel(it, "guga/navigation").invokeMethod("timetable", null)
            }
        }
    }

    private fun notificationsEnabled(): Boolean =
        getSystemService(NotificationManager::class.java).areNotificationsEnabled()

    override fun onRequestPermissionsResult(requestCode: Int, permissions: Array<String>, grantResults: IntArray) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode == 724) {
            permission?.success(notificationsEnabled())
            permission = null
        }
    }
}
