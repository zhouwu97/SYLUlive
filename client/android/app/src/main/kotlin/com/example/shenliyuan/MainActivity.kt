package com.example.shenliyuan

import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.ActivityManager
import android.appwidget.AppWidgetManager
import android.content.ComponentName
import android.content.ComponentCallbacks2
import android.content.Context
import android.content.Intent
import android.content.res.Configuration
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.provider.OpenableColumns
import android.provider.Settings
import android.icu.text.BreakIterator
import androidx.core.content.FileProvider
import cn.jpush.android.api.JPushInterface
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.android.FlutterActivity
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.MethodCall
import org.json.JSONObject
import java.io.File
import java.io.FileOutputStream
import java.util.Locale
import java.util.UUID
import java.util.concurrent.Executors
import java.util.concurrent.atomic.AtomicLong

class MainActivity : FlutterActivity() {
    private var catPhotoPicker: CatPhotoPicker? = null
    private var liquidGlassGravity: LiquidGlassGravityBridge? = null
    private var pangguaiCaptcha: PangguaiCaptcha? = null

    private var lastWidgetNightMode = Configuration.UI_MODE_NIGHT_UNDEFINED

    companion object {
        private const val WIDGET_CHANNEL = "shenliyuan/widget"
        private const val APP_ICON_CHANNEL = "app_icon"
        private const val DEEPLINK_CHANNEL = "shenliyuan/deeplink"
        private const val FOREGROUND_CHANNEL = "shenliyuan/foreground"
        private const val KEEP_ALIVE_CHANNEL = "shenliyuan/keep_alive"
        private const val PRIVATE_MESSAGE_NOTIFICATION_CHANNEL =
            "shenliyuan/private_message_notifications"
        private const val NOTIFICATION_OPEN_CHANNEL =
            "shenliyuan/notification_open"
        private const val APP_UPDATE_CHANNEL = "shenliyuan/app_update"
        private const val TEXT_SELECTION_CHANNEL = "shenliyuan/text_selection"

        const val ACTION_OPEN_NOTIFICATION =
            "com.example.shenliyuan.OPEN_NOTIFICATION"

        const val EXTRA_NOTIFICATION_OPEN_JSON =
            "notification_open_json"

        // 兼容旧版本创建但尚未点击的私信通知 Intent。
        const val ACTION_OPEN_PRIVATE_MESSAGE =
            "com.example.shenliyuan.OPEN_PRIVATE_MESSAGE"

        const val EXTRA_PRIVATE_MESSAGE_JSON =
            "private_message_json"

        private const val EXTRA_THEME_INTENT_HANDLED =
            "com.example.shenliyuan.THEME_INTENT_HANDLED"
        private const val MAX_THEME_PACKAGE_BYTES = 48L * 1024L * 1024L
        private const val THEME_DIRECTORY_REQUEST = 39241

        private val activityInstanceLock = Any()
        private var liveActivityCount = 0
        private val themeImportExecutor = Executors.newSingleThreadExecutor()
        private val themeImportGeneration = AtomicLong(0)
    }

    private var pendingDeepLink: Any? = null
    
    private var notificationOpenChannel: MethodChannel? = null
    private var themeDirectoryResult: MethodChannel.Result? = null

    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (catPhotoPicker?.onResult(requestCode, resultCode, data) == true) return
        if (requestCode != THEME_DIRECTORY_REQUEST) return
        val result = themeDirectoryResult ?: return
        themeDirectoryResult = null
        val uri = if (resultCode == RESULT_OK) data?.data else null
        if (uri == null) {
            result.success(false)
            return
        }
        try {
            ThemeDownloads.grant(this, uri)
            result.success(true)
        } catch (_: Exception) {
            result.error("THEME_DIRECTORY", "请选择 Download/沈理校园/主题", null)
        }
    }

    private val keepAliveHandler = android.os.Handler(android.os.Looper.getMainLooper())

    private var keepAliveVerifyPending = false
    private var activityInstanceRegistered = false
    private var appInForeground = false

    private val keepAliveVerifyRunnable = Runnable {
        if (!keepAliveVerifyPending) return@Runnable
        keepAliveVerifyPending = false

        val status = KeepAliveForegroundService.status(this)

        if (status["enabled"] != true) {
            DiagnosticLogStore.info(
                this,
                source = "保活",
                type = "前台自愈验证取消",
                summary = "用户已关闭后台保活，不再验证服务恢复状态",
                detail = "当前状态: $status",
            )
            return@Runnable
        }

        if (status["serviceRunning"] == true) {
            DiagnosticLogStore.info(
                this,
                source = "保活",
                type = "前台自愈成功",
                summary = "前台服务已恢复运行",
                detail = "当前状态: $status",
            )
        } else {
            DiagnosticLogStore.critical(
                this,
                level = "error",
                source = "保活",
                type = "前台自愈失败",
                summary = "恢复服务后仍未运行",
                detail = "当前状态: $status",
            )
        }
    }

    private val keepAliveHealRunnable = Runnable {
        val status = KeepAliveForegroundService.status(this)
        if (status["enabled"] == true && status["serviceRunning"] != true) {
            DiagnosticLogStore.warning(
                this,
                source = "保活",
                type = "前台自愈",
                summary = "检测到保活服务未运行，正在尝试恢复",
                detail = status.entries.joinToString("\n") {
                    "${it.key}=${it.value}"
                },
            )

            try {
                KeepAliveForegroundService.startIfEnabled(this)
                keepAliveVerifyPending = true
                keepAliveHandler.removeCallbacks(keepAliveVerifyRunnable)
                keepAliveHandler.postDelayed(keepAliveVerifyRunnable, 1500L)
            } catch (e: Exception) {
                DiagnosticLogStore.critical(
                    this,
                    level = "error",
                    source = "保活",
                    type = e.javaClass.simpleName,
                    summary = "前台自动恢复保活服务失败",
                    detail = android.util.Log.getStackTraceString(e),
                )
            }
        }
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        LauncherIconManager.registerLifecycleObserver(application)
        super.onCreate(savedInstanceState)
        lastWidgetNightMode = resources.configuration.uiMode and Configuration.UI_MODE_NIGHT_MASK
        // 清理旧版本成绩提醒任务、状态和通知；新版本不再启用该能力。
        GradeReminderScheduler.disableLegacyFeature(this)

        val hadLiveInstance = synchronized(activityInstanceLock) {
            val existed = liveActivityCount > 0
            liveActivityCount += 1
            activityInstanceRegistered = true
            existed
        }
        recordActivityCreated(savedInstanceState, hadLiveInstance)
        
        handleNotificationOpenIntent(intent)
        handleDeepLink(intent)
        
        createHighPriorityNotificationChannels()
        applyExcludeFromRecents(KeepAliveForegroundService.isHideRecentsEnabled(this))
    }

    override fun onConfigurationChanged(newConfig: Configuration) {
        super.onConfigurationChanged(newConfig)
        val nightMode = newConfig.uiMode and Configuration.UI_MODE_NIGHT_MASK
        if (nightMode == lastWidgetNightMode) return
        lastWidgetNightMode = nightMode
        // MainActivity 声明处理 uiMode，系统不会重建 Activity，需要主动刷新“跟随系统”小组件。
        try {
            HomeWidgetRegistry.refreshAll(this)
        } catch (_: Exception) {
        }
    }

    override fun onResume() {
        super.onResume()
        liquidGlassGravity?.resume()
        appInForeground = true
        UpdateAppForeground.onActivityResumed()
        PrivateMessageNotificationState.setAppForeground(this, true)
        recordActivityTransition("resume", "应用进入前台")
        try {
            HomeWidgetRegistry.refreshAll(this)
        } catch (_: Exception) {
        }
    }

    override fun onPause() {
        liquidGlassGravity?.pause()
        appInForeground = false
        UpdateAppForeground.onActivityPaused()
        // Flutter 生命周期异常时也由 Native 兜底撤销禁止后台运行的更新任务。
        UpdateDownloadScheduler.pauseDisallowedBackground(this)
        PrivateMessageNotificationState.setAppForeground(this, false)
        recordActivityTransition("pause", "应用离开前台")
        super.onPause()
    }

    override fun onStart() {
        super.onStart()
        keepAliveHandler.removeCallbacks(keepAliveHealRunnable)
        keepAliveHandler.removeCallbacks(keepAliveVerifyRunnable)
        keepAliveVerifyPending = false
        keepAliveHandler.postDelayed(keepAliveHealRunnable, 1500L)
    }

    override fun onStop() {
        keepAliveHandler.removeCallbacks(keepAliveHealRunnable)
        keepAliveHandler.removeCallbacks(keepAliveVerifyRunnable)
        keepAliveVerifyPending = false
        super.onStop()
    }

    override fun onDestroy() {
        SchoolSyncJob.detach(flutterEngine)
        catPhotoPicker?.dispose()
        catPhotoPicker = null
        liquidGlassGravity?.dispose()
        liquidGlassGravity = null
        pangguaiCaptcha?.close()
        pangguaiCaptcha = null
        keepAliveHandler.removeCallbacksAndMessages(null)
        val remainingInstances = synchronized(activityInstanceLock) {
            if (activityInstanceRegistered) {
                liveActivityCount = (liveActivityCount - 1).coerceAtLeast(0)
                activityInstanceRegistered = false
            }
            liveActivityCount
        }
        DiagnosticLogStore.info(
            this,
            source = "应用",
            type = "Activity 销毁",
            summary = "应用界面生命周期结束",
            detail = "changingConfigurations=$isChangingConfigurations",
            event = DiagnosticLogStore.EventContext(
                eventCode = "activity_destroyed",
                category = "app",
                operation = "destroy",
                result = "success",
                taskId = taskId,
                isForeground = appInForeground,
                metadata = mapOf(
                    "isTaskRoot" to isTaskRoot,
                    "changingConfigurations" to isChangingConfigurations,
                    "remainingInstances" to remainingInstances,
                ),
            ),
        )
        super.onDestroy()
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)

        DiagnosticLogStore.info(
            this,
            source = "应用",
            type = "任务复用",
            summary = "现有应用任务收到新的启动请求",
            detail = "action=${intent.action}\nflags=${intent.flags}",
            event = DiagnosticLogStore.EventContext(
                eventCode = "activity_new_intent",
                category = "app",
                operation = "reuse",
                result = "success",
                taskId = taskId,
                isForeground = appInForeground,
                metadata = mapOf(
                    "action" to intent.action,
                    "flags" to intent.flags,
                    "isTaskRoot" to isTaskRoot,
                ),
            ),
        )
        
        handleNotificationOpenIntent(intent)
        if (handleDeepLink(intent)) dispatchPendingDeepLink()
    }

    override fun onTrimMemory(level: Int) {
        val uiHidden = level == ComponentCallbacks2.TRIM_MEMORY_UI_HIDDEN
        val event = DiagnosticLogStore.EventContext(
            eventCode = if (uiHidden) "app_ui_hidden" else "app_trim_memory",
            category = "app",
            operation = "trim_memory",
            result = if (uiHidden) "success" else "warning",
            taskId = taskId,
            isForeground = appInForeground,
            metadata = mapOf("level" to level),
        )
        if (uiHidden) {
            DiagnosticLogStore.info(
                this,
                source = "应用",
                type = "界面进入后台",
                summary = "系统通知应用界面已不可见",
                detail = "level=$level",
                event = event,
            )
        } else {
            DiagnosticLogStore.warning(
                this,
                source = "应用",
                type = "系统内存回收提示",
                summary = "系统要求应用释放内存",
                detail = "level=$level",
                event = event,
            )
        }
        super.onTrimMemory(level)
    }

    override fun onLowMemory() {
        DiagnosticLogStore.warning(
            this,
            source = "应用",
            type = "系统内存不足",
            summary = "系统报告设备内存紧张",
            event = DiagnosticLogStore.EventContext(
                eventCode = "app_low_memory",
                category = "app",
                operation = "low_memory",
                result = "warning",
                taskId = taskId,
                isForeground = appInForeground,
            ),
        )
        super.onLowMemory()
    }

    /** Flutter 通道就绪后转发链接；由 Dart 明确确认后再清除队列。 */
    private fun dispatchPendingDeepLink() {
        val link = pendingDeepLink ?: return
        flutterEngine?.let { engine ->
            MethodChannel(engine.dartExecutor.binaryMessenger, DEEPLINK_CHANNEL)
                .invokeMethod("onDeepLink", link)
        }
    }

    private fun handleNotificationOpenIntent(intent: Intent?) {
        when (intent?.action) {
            ACTION_OPEN_NOTIFICATION -> {
                val event = intent.getStringExtra(EXTRA_NOTIFICATION_OPEN_JSON)
                    ?: NotificationOpenStore.peek(this)
                dispatchNotificationOpen(event)
            }
            ACTION_OPEN_PRIVATE_MESSAGE -> {
                val payload = intent.getStringExtra(EXTRA_PRIVATE_MESSAGE_JSON)
                    ?: return
                val event = try {
                    NotificationOpenStore.enqueue(this, JSONObject(payload))
                } catch (_: Exception) {
                    return
                }
                dispatchNotificationOpen(event)
            }
        }
    }

    private fun dispatchNotificationOpen(event: String?) {
        if (event.isNullOrBlank()) return
        notificationOpenChannel?.invokeMethod("onNotificationOpen", event)
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        SchoolSyncJob.attach(this, flutterEngine)
        catPhotoPicker = CatPhotoPicker(this, flutterEngine.dartExecutor.binaryMessenger)
        flutterEngine.platformViewsController.registry.registerViewFactory(
            "sylulive/cats/native_map", CatSightingMapFactory(flutterEngine.dartExecutor.binaryMessenger, lifecycle)
        )
        liquidGlassGravity?.dispose()
        liquidGlassGravity = LiquidGlassGravityBridge(this, flutterEngine.dartExecutor.binaryMessenger)

        val messenger = flutterEngine.dartExecutor.binaryMessenger
        registerLaundryPay(messenger)
        pangguaiCaptcha?.close()
        pangguaiCaptcha = PangguaiCaptcha(this, messenger)
        MethodChannel(
            messenger, "shenliyuan/theme_downloads",
            io.flutter.plugin.common.StandardMethodCodec.INSTANCE, messenger.makeBackgroundTaskQueue(),
        ).setMethodCallHandler { call, result ->
            try {
                when (call.method) {
                    "list" -> result.success(ThemeDownloads.list(this))
                    "read" -> result.success(ThemeDownloads.read(this, call.argument<String>("uri")!!))
                    "save" -> result.success(ThemeDownloads.save(this,
                        call.argument<String>("name")!!, call.argument<ByteArray>("bytes")!!))
                    "selectDirectory" -> runOnUiThread {
                        if (themeDirectoryResult != null) {
                            result.success(false)
                            return@runOnUiThread
                        }
                        val intent = Intent(Intent.ACTION_OPEN_DOCUMENT_TREE).apply {
                            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION or
                                Intent.FLAG_GRANT_PERSISTABLE_URI_PERMISSION)
                            putExtra(android.provider.DocumentsContract.EXTRA_INITIAL_URI,
                                android.provider.DocumentsContract.buildDocumentUri(
                                    "com.android.externalstorage.documents",
                                    "primary:Download/沈理校园/主题"))
                        }
                        try {
                            themeDirectoryResult = result
                            startActivityForResult(intent, THEME_DIRECTORY_REQUEST)
                        } catch (_: android.content.ActivityNotFoundException) {
                            themeDirectoryResult = null
                            result.error("THEME_DIRECTORY", "无法打开系统文件夹选择器", null)
                        }
                    }
                    else -> result.notImplemented()
                }
            } catch (error: Exception) {
                result.error("THEME_DOWNLOADS", error.message, null)
            }
        }

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger,
            "shenliyuan/academic_archive").setMethodCallHandler { call, result ->
            if (call.method != "save") {
                result.notImplemented()
            } else {
                try {
                    result.success(AcademicArchiveStore.save(this,
                        call.argument<String>("fileName") ?: "",
                        call.argument<String>("content") ?: "",
                        call.argument<String>("folder") ?: ""))
                } catch (error: Exception) {
                    result.error("ARCHIVE_EXPORT_FAILED", "无法保存到下载目录，请重试", null)
                }
            }
        }

        // 只为帖子/评论正文提供中文词边界；普通 TextField 不经过此通道，
        // 也不改动系统 PROCESS_TEXT 注册，避免影响输入法和编辑能力。
        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            TEXT_SELECTION_CHANNEL,
        ).setMethodCallHandler { call, result ->
            when (call.method) {
                "resolveWordBoundary" -> {
                    val text = call.argument<String>("text")
                    val offset = call.argument<Number>("offset")?.toInt()
                    if (text.isNullOrEmpty() || offset == null) {
                        result.success(null)
                    } else {
                        result.success(resolveIcuWordBoundary(text, offset))
                    }
                }
                else -> result.notImplemented()
            }
        }

        notificationOpenChannel = MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            NOTIFICATION_OPEN_CHANNEL,
        ).also { channel ->
            channel.setMethodCallHandler { call, result ->
                when (call.method) {
                    "getPendingNotificationOpen" -> {
                        result.success(NotificationOpenStore.peek(this))
                    }
                    "ackNotificationOpen" -> {
                        val eventId = call.argument<String>("id")
                        result.success(
                            eventId != null &&
                                NotificationOpenStore.acknowledge(this, eventId),
                        )
                    }
                    "syncNotificationRead" -> {
                        val receipt = call.arguments as? Map<*, *>
                        if (receipt != null) ReplyNotificationReadStore.record(this, receipt)
                        result.success(true)
                    }
                    "clearPendingNotificationOpen" -> {
                        NotificationOpenStore.clear(this)
                        JPushInterface.clearAllNotifications(this)
                        clearPrivateMessageNotifications(null)
                        result.success(true)
                    }
                    else -> result.notImplemented()
                }
            }
        }
        dispatchNotificationOpen(NotificationOpenStore.peek(this))

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "shenliyuan/app_permissions")
            .setMethodCallHandler { call, result ->
                if (call.method != "openSettings") {
                    result.notImplemented()
                    return@setMethodCallHandler
                }
                try {
                    startActivity(Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, Uri.parse("package:$packageName")))
                    result.success(true)
                } catch (_: android.content.ActivityNotFoundException) {
                    result.success(false)
                }
            }

        // 安装器桥接只接受 cache/app_updates 下已校验的 APK，路径校验同时在
        // Flutter 与原生侧执行，避免任意本地文件被 FileProvider 暴露出去。
        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            APP_UPDATE_CHANNEL
        ).setMethodCallHandler { call, result ->
            try {
                when (call.method) {
                    "canInstallPackages" -> {
                        result.success(canInstallPackages())
                    }
                    "openInstallPermissionSettings" -> {
                        result.success(openInstallPermissionSettings())
                    }
                    "enqueueUpdateDownload" -> {
                        val release = updateReleaseFromCall(call)
                        val wifiOnly = call.argument<Boolean>("wifiOnly") ?: true
                        val userInitiated = call.argument<Boolean>("userInitiated") ?: false
                        val allowBackground = call.argument<Boolean>("allowBackground") ?: true
                        UpdateDownloadScheduler.enqueue(
                            this,
                            release,
                            wifiOnly,
                            userInitiated,
                            allowBackground,
                        )
                        result.success(true)
                    }
                    "queryUpdateDownload" -> {
                        val release = updateReleaseFromCall(call)
                        UpdateDownloadScheduler.clearSuperseded(this, release)
                        result.success(updateDownloadStatus(release))
                    }
                    "cancelUpdateDownload" -> {
                        val release = updateReleaseFromCall(call)
                        UpdateDownloadScheduler.cancel(this, release)
                        result.success(true)
                    }
                    "clearPreparedUpdate" -> {
                        val release = updateReleaseFromCall(call)
                        UpdateDownloadScheduler.cancel(this, release, deleteFiles = true)
                        result.success(true)
                    }
                    "installPreparedUpdate" -> {
                        val release = updateReleaseFromCall(call)
                        val manifest = UpdateManifestStore.read(this, release)
                        if (manifest?.state != "ready") {
                            result.error("UPDATE_NOT_READY", "更新包尚未准备完成", null)
                            return@setMethodCallHandler
                        }
                        startActivity(Intent(this, UpdateInstallActivity::class.java).apply {
                            putExtra(UpdateInstallActivity.EXTRA_VERSION_CODE, release.versionCode)
                            putExtra(UpdateInstallActivity.EXTRA_SHA256, release.sha256)
                        })
                        result.success(true)
                    }
                    "installApk" -> {
                        val path = call.argument<String>("path")
                        val apk = validatedUpdateApk(path)
                        if (apk == null) {
                            result.error("INVALID_APK_PATH", "APK 路径不合法或文件不存在", null)
                            return@setMethodCallHandler
                        }
                        if (!canInstallPackages()) {
                            result.error(
                                "UNKNOWN_SOURCE_NOT_ALLOWED",
                                "请允许本应用安装未知来源应用",
                                null,
                            )
                            return@setMethodCallHandler
                        }
                        val uri = FileProvider.getUriForFile(
                            this,
                            "$packageName.update.fileprovider",
                            apk,
                        )
                        startActivity(
                            Intent(Intent.ACTION_VIEW).apply {
                                setDataAndType(uri, "application/vnd.android.package-archive")
                                addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                            },
                        )
                        result.success(true)
                    }
                    "deleteDownloadedApk" -> {
                        val apk = validatedUpdateApk(call.argument<String>("path"))
                        result.success(apk?.delete() ?: false)
                    }
                    else -> result.notImplemented()
                }
            } catch (e: Exception) {
                result.error("APP_UPDATE_INSTALLER_FAILED", e.message, null)
            }
        }
        handleDeepLink(intent)

        // ── 课程提醒 MethodChannel ──
        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            CourseReminderLiveScheduler.CHANNEL
        ).setMethodCallHandler { call, result ->
            when (call.method) {
                "scheduleAndroidLiveReminders" -> {
                    val reminders = call.argument<List<Any?>>("reminders")
                        ?.mapNotNull { (it as? Map<*, *>)?.let(CourseReminderLiveScheduler.LiveReminder::fromMap) }
                        ?: emptyList()
                    val ids = CourseReminderLiveScheduler.schedule(this, reminders)
                    result.success(ids)
                }
                "cancelAndroidLiveReminders" -> {
                    val ids = call.argument<List<Any?>>("ids")
                        ?.mapNotNull { (it as? Number)?.toInt() }
                        ?: emptyList()
                    CourseReminderLiveScheduler.cancel(this, ids)
                    result.success(null)
                }
                "getAndroidBackgroundStatus" -> {
                    result.success(CourseReminderLiveScheduler.backgroundStatus(this))
                }
                "requestAndroidBatteryOptimizationExemption" -> {
                    result.success(CourseReminderLiveScheduler.requestBatteryOptimizationExemption(this))
                }
                "openAndroidBackgroundKeepAliveSettings" -> {
                    result.success(CourseReminderLiveScheduler.openBackgroundKeepAliveSettings(this))
                }
                "openAndroidExactAlarmSettings" -> {
                    result.success(CourseReminderLiveScheduler.openExactAlarmSettings(this))
                }
                else -> result.notImplemented()
            }
        }

        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            WasherWatchService.CHANNEL
        ).setMethodCallHandler { call, result ->
            if (Build.VERSION.SDK_INT < Build.VERSION_CODES.P) {
                if (call.method == "start") result.error("unsupported", null, null)
                else result.success(null)
                return@setMethodCallHandler
            }
            when (call.method) {
                "start" -> {
                    WasherWatchService.start(
                        this,
                        token = call.argument<String>("token")!!,
                        code = call.argument<String>("code")!!,
                        label = call.argument<String>("label")!!,
                    )
                    result.success(null)
                }
                "stop" -> {
                    WasherWatchService.stop(this)
                    result.success(null)
                }
                "current" -> result.success(WasherWatchService.watching)
                else -> result.notImplemented()
            }
        }

        // ── 桌面图标与自定义快捷方式 MethodChannel ──
        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            APP_ICON_CHANNEL
        ).setMethodCallHandler { call, result ->
            when (call.method) {
                "setDesired" -> {
                    LauncherIconManager.setDesired(
                        context = this,
                        id = call.argument<String>("id"),
                        themed = call.argument<Boolean>("themed") ?: false,
                    )
                    result.success(null)
                }
                "current" -> {
                    result.success(LauncherIconManager.current(this))
                }
                "requestPinThemeShortcut" -> {
                    result.success(
                        LauncherIconManager.requestPinThemeShortcut(
                            context = this,
                            imagePath = call.argument<String>("path"),
                            themeId = call.argument<String>("id"),
                            label = call.argument<String>("label"),
                        )
                    )
                }
                "openShortcutPermissionSettings" -> {
                    result.success(LauncherIconManager.openShortcutPermissionSettings(this))
                }
                else -> result.notImplemented()
            }
        }

        // ── 小组件 MethodChannel ──
        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            WIDGET_CHANNEL
        ).setMethodCallHandler { call, result ->
            when (call.method) {
                "updateWidget" -> {
                    try {
                        HomeWidgetAppearanceStore.synchronize(
                            context = this,
                            courseTheme = call.argument("course_theme"),
                            courseTitle = call.argument("course_title"),
                            courseFontSize = call.argument("course_font_size"),
                            examTheme = call.argument("exam_theme"),
                            examTitle = call.argument("exam_title"),
                            examFontSize = call.argument("exam_font_size"),
                            courseFrostedGlass = call.argument("course_frosted_glass"),
                            examFrostedGlass = call.argument("exam_frosted_glass"),
                            appPalette = call.argument("app_palette"),
                        )
                        refreshWidgets()
                        result.success(true)
                    } catch (e: Exception) {
                        result.error("WIDGET_UPDATE_FAILED", e.message, null)
                    }
                }
                "startPeriodicUpdate" -> {
                    WidgetUpdateWorker.enqueue(this)
                    result.success(true)
                }
                "requestPinWidget" -> {
                    val variant = HomeWidgetRegistry.find(
                        call.argument<String>("kind"),
                        call.argument<String>("size"),
                    )
                    if (variant == null) {
                        result.error("INVALID_WIDGET_VARIANT", "未知的小组件类型或尺寸", null)
                    } else if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) {
                        result.success(
                            mapOf(
                                "status" to "unsupported",
                                "message" to "当前 Android 版本不支持应用内添加",
                            ),
                        )
                    } else {
                        val manager = AppWidgetManager.getInstance(this)
                        if (!manager.isRequestPinAppWidgetSupported) {
                            result.success(
                                mapOf(
                                    "status" to "unsupported",
                                    "message" to "当前桌面不支持应用内添加",
                                ),
                            )
                        } else if (LauncherIconManager.needsXiaomiShortcutPermission(this)) {
                            // 小米默认拒绝且不提示，请求会被静默丢掉。
                            result.success(mapOf("status" to "permissionRequired"))
                        } else {
                            val accepted = manager.requestPinAppWidget(
                                ComponentName(this, variant.providerClass),
                                null,
                                null,
                            )
                            result.success(
                                mapOf(
                                    "status" to if (accepted) "requested" else "rejected",
                                ),
                            )
                        }
                    }
                }
                "getInstalledWidgetCounts" -> {
                    result.success(HomeWidgetRegistry.installedCounts(this))
                }
                else -> result.notImplemented()
            }
        }

        // ── 深度链接 MethodChannel ──
        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            DEEPLINK_CHANNEL
        ).setMethodCallHandler { call, result ->
            when (call.method) {
                "getPendingDeepLink" -> {
                    result.success(pendingDeepLink)
                }
                "ackPendingDeepLink" -> {
                    val link = call.argument<String>("link")
                    val current = pendingDeepLink
                    if (link != null) {
                        val matched = when (current) {
                            is String -> current == link
                            is Map<*, *> -> current["id"]?.toString() == link
                            else -> false
                        }
                        if (matched) {
                            pendingDeepLink = null
                        }
                    }
                    result.success(true)
                }
                else -> result.notImplemented()
            }
        }

        // ── 前台唤醒 MethodChannel ──
        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            FOREGROUND_CHANNEL
        ).setMethodCallHandler { call, result ->
            when (call.method) {
                "bringToForeground" -> {
                    try {
                        val intent = packageManager.getLaunchIntentForPackage(packageName)
                        if (intent != null) {
                            intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_REORDER_TO_FRONT)
                            startActivity(intent)
                        }
                        result.success(true)
                    } catch (e: Exception) {
                        result.error("FOREGROUND_FAILED", e.message, null)
                    }
                }
                else -> result.notImplemented()
            }
        }

        // ── 私信通知清理 MethodChannel ──
        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            PRIVATE_MESSAGE_NOTIFICATION_CHANNEL
        ).setMethodCallHandler { call, result ->
            when (call.method) {
                "clearConversationNotifications" -> {
                    val conversationId = call.argument<Number>("conversationId")?.toLong()
                    clearPrivateMessageNotifications(conversationId)
                    result.success(true)
                }
                "setCurrentConversation" -> {
                    val conversationId = call.argument<Number>("conversationId")?.toLong()
                    PrivateMessageNotificationState.setCurrentConversationId(
                        this,
                        conversationId,
                    )
                    result.success(true)
                }
                "setPushOptIn" -> {
                    val enabled = call.argument<Boolean>("enabled") == true
                    KeepAliveForegroundService.setPushOptIn(this, enabled)
                    result.success(true)
                }
                "clearAlias" -> {
                    val gen = KeepAliveForegroundService.markAliasPendingDelete(this)
                    try {
                        val sequence = PrivateMessageJPushReceiver.deleteSequence(gen)
                        JPushInterface.deleteAlias(this, sequence)
                    } catch (e: Exception) {
                        PrivateMessageJPushReceiver.scheduleDeleteRetry(
                            applicationContext,
                            gen,
                        )
                        DiagnosticLogStore.warning(
                            applicationContext,
                            source = "推送",
                            type = "Alias 删除异常",
                            summary = "退出时未能发起 Alias 删除，已安排重试",
                            detail = "gen=$gen error=${e.message}",
                        )
                    }
                    result.success(true)
                }
                "getPushDiagnostics" -> {
                    result.success(getPushDiagnostics())
                }
                else -> result.notImplemented()
            }
        }

        // ── 后台保活 MethodChannel ──
        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            KEEP_ALIVE_CHANNEL
        ).setMethodCallHandler { call, result ->
            try {
                when (call.method) {
                    "getKeepAliveStatus" -> {
                        result.success(KeepAliveForegroundService.status(this))
                    }
                    "setKeepAliveEnabled" -> {
                        val enabled = call.argument<Boolean>("enabled") ?: false
                        result.success(KeepAliveForegroundService.setEnabled(this, enabled))
                    }
                    "setHideRecentsEnabled" -> {
                        val enabled = call.argument<Boolean>("enabled") ?: false
                        KeepAliveForegroundService.setHideRecentsEnabled(this, enabled)
                        applyExcludeFromRecents(enabled)
                        result.success(KeepAliveForegroundService.status(this))
                    }
                    "openKeepAliveSettings" -> {
                        result.success(
                            CourseReminderLiveScheduler.openBackgroundKeepAliveSettings(this)
                        )
                    }
                    "syncKeepAliveAuthToken" -> {
                        KeepAliveForegroundService.syncAuthToken(
                            this,
                            call.argument<String>("token")
                        )
                        result.success(true)
                    }
                    "getDeviceInfo" -> {
                        result.success(
                            mapOf(
                                "manufacturer" to (Build.MANUFACTURER ?: ""),
                                "model" to (Build.MODEL ?: ""),
                                "sdkInt" to Build.VERSION.SDK_INT,
                                "release" to (Build.VERSION.RELEASE ?: "")
                            )
                        )
                    }
                    "getDiagnosticLogs" -> {
                        DiagnosticLogStore.getLogs(
                            this,
                            onSuccess = { logs ->
                                runOnUiThread {
                                    result.success(logs)
                                }
                            },
                            onError = { error ->
                                runOnUiThread {
                                    result.error(
                                        "DIAGNOSTIC_LOG_READ_FAILED",
                                        error.message,
                                        null
                                    )
                                }
                            }
                        )
                    }
                    "clearDiagnosticLogs" -> {
                        DiagnosticLogStore.clearLogs(
                            this,
                            onSuccess = {
                                runOnUiThread {
                                    result.success(true)
                                }
                            },
                            onError = { error ->
                                runOnUiThread {
                                    result.error(
                                        "DIAGNOSTIC_LOG_CLEAR_FAILED",
                                        error.message,
                                        null
                                    )
                                }
                            }
                        )
                    }
                    "writeDiagnosticLog" -> {
                        val level = call.argument<String>("level") ?: "info"
                        val source = call.argument<String>("source") ?: "Flutter"
                        val type = call.argument<String>("type") ?: "日志"
                        val summary = call.argument<String>("summary") ?: ""
                        val detail = call.argument<String>("detail") ?: ""
                        val metadata =
                            (call.argument<Map<*, *>>("metadata") ?: emptyMap<Any, Any>())
                                .entries
                                .associate { (key, value) -> key.toString() to value }
                        val safeLevel =
                            if (level in listOf("info", "warning", "error")) level else "info"
                        
                        DiagnosticLogStore.writeFromFlutter(
                            this,
                            safeLevel,
                            source,
                            type,
                            summary,
                            detail,
                            DiagnosticLogStore.EventContext(
                                eventCode = call.argument<String>("eventCode").orEmpty(),
                                category = call.argument<String>("category") ?: "app",
                                operation = call.argument<String>("operation").orEmpty(),
                                result = call.argument<String>("result").orEmpty(),
                                traceId = call.argument<String>("traceId").orEmpty(),
                                durationMs =
                                    call.argument<Number>("durationMs")?.toLong(),
                                httpStatus =
                                    call.argument<Number>("httpStatus")?.toInt(),
                                retryCount =
                                    call.argument<Number>("retryCount")?.toInt() ?: 0,
                                route = call.argument<String>("route").orEmpty(),
                                taskId = call.argument<Number>("taskId")?.toInt(),
                                isForeground = call.argument<Boolean>("isForeground"),
                                metadata = metadata,
                            ),
                        )
                        result.success(true)
                    }
                    else -> result.notImplemented()
                }
            } catch (e: Exception) {
                result.error("KEEP_ALIVE_FAILED", e.message, null)
            }
        }

        // ── 一次性初始化：启动 WorkManager 定期刷新 ──
        WidgetUpdateWorker.enqueue(this)
    }

    private fun recordActivityCreated(
        savedInstanceState: Bundle?,
        hadLiveInstance: Boolean,
    ) {
        val launchType = when {
            hadLiveInstance -> "duplicate_instance"
            savedInstanceState != null -> "activity_recreated"
            else -> "cold_start"
        }
        val title = when (launchType) {
            "duplicate_instance" -> "疑似重复 Activity"
            "activity_recreated" -> "Activity 重建"
            else -> "应用冷启动"
        }
        val summary = when (launchType) {
            "duplicate_instance" -> "同一进程中旧界面仍存活时创建了新界面"
            "activity_recreated" -> "系统使用已保存状态重新创建应用界面"
            else -> "应用进程创建了新的主界面"
        }
        val event = DiagnosticLogStore.EventContext(
            eventCode = "activity_created",
            category = "app",
            operation = "create",
            result = if (hadLiveInstance) "warning" else "success",
            taskId = taskId,
            isForeground = false,
            metadata = mapOf(
                "launchType" to launchType,
                "savedInstanceState" to (savedInstanceState != null),
                "intentAction" to intent?.action,
                "intentFlags" to (intent?.flags ?: 0),
                "isTaskRoot" to isTaskRoot,
                "activityInstance" to System.identityHashCode(this),
                "liveActivityCount" to synchronized(activityInstanceLock) {
                    liveActivityCount
                },
            ),
        )
        if (hadLiveInstance) {
            DiagnosticLogStore.warning(
                this,
                source = "应用",
                type = title,
                summary = summary,
                detail = "action=${intent?.action}\nflags=${intent?.flags ?: 0}",
                event = event,
            )
        } else {
            DiagnosticLogStore.info(
                this,
                source = "应用",
                type = title,
                summary = summary,
                detail = "action=${intent?.action}\nflags=${intent?.flags ?: 0}",
                event = event,
            )
        }
    }

    private fun recordActivityTransition(operation: String, summary: String) {
        DiagnosticLogStore.info(
            this,
            source = "应用",
            type = if (operation == "resume") "进入前台" else "进入后台",
            summary = summary,
            event = DiagnosticLogStore.EventContext(
                eventCode = "app_foreground_changed",
                category = "app",
                operation = operation,
                result = "success",
                taskId = taskId,
                isForeground = operation == "resume",
                metadata = mapOf("isTaskRoot" to isTaskRoot),
            ),
        )
    }

    private fun applyExcludeFromRecents(enabled: Boolean): Boolean {
        val result = if (Build.VERSION.SDK_INT < Build.VERSION_CODES.LOLLIPOP) {
            false
        } else {
            val activityManager =
                getSystemService(Context.ACTIVITY_SERVICE) as? ActivityManager
            val currentTask = activityManager?.appTasks?.firstOrNull { appTask ->
                appTask.taskInfo.taskId == taskId
            }
            currentTask?.setExcludeFromRecents(enabled)
            currentTask != null
        }

        val event = DiagnosticLogStore.EventContext(
            eventCode = "task_recents_visibility_changed",
            category = "app",
            operation = if (enabled) "hide" else "show",
            result = if (result) "success" else "failure",
            taskId = taskId,
            isForeground = appInForeground,
            metadata = mapOf(
                "enabled" to enabled,
                "isTaskRoot" to isTaskRoot,
            ),
        )
        if (result) {
            DiagnosticLogStore.info(
                this,
                source = "应用",
                type = "最近任务可见性变更",
                summary = if (enabled) "当前任务已从最近任务中隐藏" else "当前任务已恢复到最近任务",
                event = event,
            )
        } else {
            DiagnosticLogStore.warning(
                this,
                source = "应用",
                type = "最近任务可见性变更失败",
                summary = "未找到当前 Android 任务，设置没有生效",
                detail = "taskId=$taskId\nenabled=$enabled",
                event = event,
            )
        }
        return result
    }

    /** 立即刷新所有桌面 widget 实例 */
    private fun refreshWidgets() {
        HomeWidgetRegistry.refreshAll(this)
    }

    private fun canInstallPackages(): Boolean =
        Build.VERSION.SDK_INT < Build.VERSION_CODES.O || packageManager.canRequestPackageInstalls()

    private fun openInstallPermissionSettings(): Boolean {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return false
        startActivity(
            Intent(
                Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES,
                Uri.parse("package:$packageName"),
            ),
        )
        return true
    }

    private fun validatedUpdateApk(rawPath: String?): File? {
        if (rawPath.isNullOrBlank()) return null
        val root = File(cacheDir, "app_updates").canonicalFile
        val apk = File(rawPath).canonicalFile
        if (!apk.path.startsWith(root.path + File.separator)) return null
        if (!apk.isFile || !apk.name.endsWith(".apk", ignoreCase = true)) return null
        return apk
    }

    private fun updateReleaseFromCall(call: MethodCall): UpdateRelease {
        return UpdateRelease(
            versionCode = call.argument<Number>("versionCode")?.toLong() ?: 0,
            versionName = call.argument<String>("versionName").orEmpty(),
            downloadUrl = call.argument<String>("downloadUrl").orEmpty(),
            fileSize = call.argument<Number>("fileSize")?.toLong() ?: 0,
            sha256 = call.argument<String>("sha256").orEmpty(),
        ).also { it.validate() }
    }

    private fun updateDownloadStatus(release: UpdateRelease): Map<String, Any?> {
        val manifest = UpdateManifestStore.read(this, release)
            ?: return mapOf(
                "state" to "idle",
                "receivedBytes" to 0,
                "totalBytes" to 0,
                "bytesPerSecond" to 0,
            )
        if (manifest.state == "ready") {
            val apk = manifest.apkPath?.let(::File)
            if (apk?.isFile != true || apk.length() != release.fileSize) {
                manifest.state = "failed"
                manifest.errorCode = "prepared_apk_missing"
                manifest.apkPath = null
                UpdateManifestStore.write(this, manifest)
            }
        }
        val received = if (manifest.state == "ready") release.fileSize else manifest.receivedBytes()
        return mapOf(
            "state" to manifest.state,
            "receivedBytes" to received,
            "totalBytes" to release.fileSize,
            "bytesPerSecond" to manifest.bytesPerSecond,
            "apkPath" to manifest.apkPath,
            "errorCode" to manifest.errorCode,
            "wifiOnly" to manifest.wifiOnly,
            "userInitiated" to manifest.userInitiated,
            "allowBackground" to manifest.allowBackground,
        )
    }

    /** Android API 24+ 的确定性中文词边界；低版本返回 null 走 Dart 回退。 */
    private fun resolveIcuWordBoundary(text: String, offset: Int): Map<String, Int>? {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.N) return null
        if (text.isEmpty()) return null

        val safeOffset = offset.coerceIn(0, text.length)
        val iterator = BreakIterator.getWordInstance(Locale.SIMPLIFIED_CHINESE)
        iterator.setText(text)

        var start = iterator.preceding((safeOffset + 1).coerceAtMost(text.length))
        if (start == BreakIterator.DONE) start = iterator.first()
        var end = iterator.following(safeOffset)
        if (end == BreakIterator.DONE) end = iterator.last()

        if (start < 0 || end <= start || end > text.length) return null
        return mapOf("start" to start, "end" to end)
    }

    private fun handleDeepLink(intent: Intent?): Boolean {
        val data = intent?.data
        if (intent?.action == ScanShortcutActivity.ACTION_SCAN) {
            if (intent.flags and Intent.FLAG_ACTIVITY_LAUNCHED_FROM_HISTORY != 0) return false
            intent.action = Intent.ACTION_MAIN
            pendingDeepLink = "shortcut_scan"
            return true
        }
        if (intent?.action == "com.example.shenliyuan.ACTION_WIDGET_TIMETABLE") {
            pendingDeepLink = "widget_timetable"
            return true
        } else if (intent?.action == Intent.ACTION_VIEW && data?.toString() == "campus://timetable") {
            pendingDeepLink = "campus://timetable"
            return true
        } else if (intent?.action == Intent.ACTION_VIEW &&
            data?.scheme == "sylulive" &&
            data.host == "grades") {
            pendingDeepLink = data.toString()
            return true
        } else if (intent?.action == Intent.ACTION_VIEW && isTeamShareLink(data)) {
            pendingDeepLink = data.toString()
            return true
        } else if (intent?.action == Intent.ACTION_VIEW && isAcademicTransferLink(data)) {
            // 二维码参数（会话与一次性公钥）由 Dart 层严格校验后才使用。
            pendingDeepLink = data.toString()
            return true
        } else if (isThemeFileIntent(intent)) {
            if (intent?.getBooleanExtra(EXTRA_THEME_INTENT_HANDLED, false) == true) {
                return false
            }
            intent?.putExtra(EXTRA_THEME_INTENT_HANDLED, true)
            enqueueIncomingThemeFile(intent?.data)
            return false
        } else if (intent?.action == "com.example.shenliyuan.ACTION_WIDGET_EXAM") {
            val examName = intent.getStringExtra("exam_name") ?: ""
            val examDate = intent.getStringExtra("exam_date") ?: ""
            if (examName.isNotEmpty()) {
                pendingDeepLink = "widget_exam?name=${Uri.encode(examName)}&date=${Uri.encode(examDate)}"
            } else {
                pendingDeepLink = "widget_exam"
            }
            return true
        }
        return false
    }

    /** 网页课表「扫码同步」链接：落地页的自定义协议，或已验证域名下的同步二维码。 */
    private fun isAcademicTransferLink(data: Uri?): Boolean {
        if (data == null) return false
        return (data.scheme == "sylulive" && data.host == "academic-transfer") ||
            (data.scheme == "https" && data.host == "sylulive.online" && data.path == "/web/app-scan")
    }

    private fun isThemeFileIntent(intent: Intent?): Boolean {
        if (intent?.action != Intent.ACTION_VIEW) return false
        val data = intent.data ?: return false
        val scheme = data.scheme?.lowercase(Locale.ROOT) ?: return false
        if (scheme != "content" && scheme != "file") return false
        val mime = intent.type?.lowercase(Locale.ROOT)
        if (mime == "application/vnd.sylulive.theme+zip") return true
        if (data.path?.lowercase(Locale.ROOT)?.endsWith(".sltheme") == true) return true
        if (data.lastPathSegment?.lowercase(Locale.ROOT)?.endsWith(".sltheme") == true) return true
        if (scheme == "content") {
            try {
                contentResolver.query(
                    data,
                    arrayOf(OpenableColumns.DISPLAY_NAME),
                    null,
                    null,
                    null,
                )?.use { cursor ->
                    if (cursor.moveToFirst()) {
                        val idx = cursor.getColumnIndex(OpenableColumns.DISPLAY_NAME)
                        if (idx >= 0) {
                            val name = cursor.getString(idx)?.lowercase(Locale.ROOT)
                            if (name?.endsWith(".sltheme") == true) return true
                        }
                    }
                }
            } catch (_: Exception) {
            }
        }
        return false
    }

    private fun enqueueIncomingThemeFile(uri: Uri?) {
        val generation = themeImportGeneration.incrementAndGet()
        val eventId = "theme-${UUID.randomUUID()}"
        if (uri == null) {
            deliverIncomingThemeResult(generation, eventId, null, "read_failed")
            return
        }
        val appContext = applicationContext
        themeImportExecutor.execute {
            if (themeImportGeneration.get() != generation) return@execute
            val incomingDir = File(appContext.cacheDir, "incoming-theme")
            incomingDir.mkdirs()
            incomingDir.listFiles()?.forEach { stale ->
                try {
                    stale.delete()
                } catch (_: Exception) {
                }
            }
            val dest = File(incomingDir, "$eventId.sltheme")
            try {
                if (uri.scheme.equals("file", ignoreCase = true)) {
                    val rawPath = uri.path ?: throw IllegalArgumentException("missing path")
                    val canonicalSource = File(rawPath).canonicalFile
                    val privateDataRoot = File(appContext.applicationInfo.dataDir).canonicalFile
                    val canonicalCache = appContext.cacheDir.canonicalFile
                    if (canonicalSource.path.startsWith(privateDataRoot.path + File.separator) &&
                        !canonicalSource.path.startsWith(canonicalCache.path + File.separator)
                    ) {
                        deliverIncomingThemeResult(generation, eventId, null, "permission_denied")
                        return@execute
                    }
                }
                val input = appContext.contentResolver.openInputStream(uri)
                    ?: throw java.io.FileNotFoundException("null stream")
                var total = 0L
                input.use { stream ->
                    FileOutputStream(dest).use { out ->
                        val buffer = ByteArray(16 * 1024)
                        while (true) {
                            if (themeImportGeneration.get() != generation) {
                                out.close()
                                dest.delete()
                                return@execute
                            }
                            val read = stream.read(buffer)
                            if (read < 0) break
                            total += read
                            if (total > MAX_THEME_PACKAGE_BYTES) {
                                out.close()
                                dest.delete()
                                deliverIncomingThemeResult(
                                    generation,
                                    eventId,
                                    null,
                                    "theme_too_large",
                                )
                                return@execute
                            }
                            out.write(buffer, 0, read)
                        }
                        out.flush()
                    }
                }
                if (themeImportGeneration.get() != generation) {
                    dest.delete()
                    return@execute
                }
                deliverIncomingThemeResult(generation, eventId, dest.absolutePath, null)
            } catch (_: SecurityException) {
                dest.delete()
                deliverIncomingThemeResult(generation, eventId, null, "permission_denied")
            } catch (_: Exception) {
                dest.delete()
                deliverIncomingThemeResult(generation, eventId, null, "read_failed")
            }
        }
    }

    private fun deliverIncomingThemeResult(
        generation: Long,
        eventId: String,
        copiedPath: String?,
        errorCode: String?,
    ) {
        keepAliveHandler.post {
            if (isDestroyed || themeImportGeneration.get() != generation) {
                if (copiedPath != null) {
                    try {
                        File(copiedPath).delete()
                    } catch (_: Exception) {
                    }
                }
                return@post
            }
            val payload = mutableMapOf<String, Any?>(
                "type" to "theme_file",
                "id" to eventId,
            )
            if (copiedPath != null) payload["path"] = copiedPath
            if (errorCode != null) payload["error"] = errorCode
            pendingDeepLink = payload
            dispatchPendingDeepLink()
        }
    }

    /** 仅转发受清单约束且携带正整数编号的组队链接。 */
    private fun isTeamShareLink(data: Uri?): Boolean {
        if (data == null) return false
        return when {
            data.scheme == "https" &&
                data.host == "sylulive.online" &&
                data.pathSegments.size == 2 &&
                data.pathSegments.firstOrNull() == "team" ->
                data.queryParameterNames.isEmpty() &&
                    data.pathSegments[1].toLongOrNull()?.let { it > 0L } == true
            data.scheme == "sylulive" &&
                data.host == "team" &&
                data.pathSegments.size == 1 ->
                data.pathSegments.single().toLongOrNull()?.let { it > 0L } == true
            else -> false
        }
    }

    private fun clearPrivateMessageNotifications(conversationId: Long?) {
        if (conversationId != null) {
            PrivateMessageNotificationStore.clear(
                this,
                conversationId,
            )
        }

        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.M) return

        val manager = getSystemService(NotificationManager::class.java) ?: return

        manager.activeNotifications
            ?.filter { it.packageName == packageName }
            ?.filter { isPrivateMessageNotification(it.notification) }
            ?.filter { notification ->
                conversationId == null ||
                    notificationMatchesConversation(notification.notification, conversationId)
            }
            ?.forEach { notification ->
                if (notification.tag != null) {
                    manager.cancel(notification.tag, notification.id)
                } else {
                    manager.cancel(notification.id)
                }
            }
    }

    private fun isPrivateMessageNotification(notification: android.app.Notification): Boolean {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            return notification.channelId == "private_messages" ||
                notification.channelId == "private_message_push" ||
                notification.channelId == "private_message_channel"
        }
        return true
    }

    private fun notificationMatchesConversation(
        notification: android.app.Notification,
        conversationId: Long
    ): Boolean {
        val extras = notification.extras ?: return false
        val directKeys = listOf(
            "conversation_id",
            "cn.jpush.android.CONVERSATION_ID",
            "cn.jpush.android.EXTRA_CONVERSATION_ID"
        )
        for (key in directKeys) {
            if (extras.get(key)?.toString()?.toLongOrNull() == conversationId) {
                return true
            }
        }

        val jsonKeys = listOf(
            "cn.jpush.android.EXTRA",
            "cn.jpush.android.EXTRA_EXTRA",
            "android.extra.TEXT"
        )
        for (key in jsonKeys) {
            val raw = extras.get(key)?.toString() ?: continue
            try {
                val json = JSONObject(raw)
                if (json.optString("conversation_id").toLongOrNull() == conversationId) {
                    return true
                }
            } catch (_: Exception) {
            }
        }
        return false
    }



    /** 收集推送诊断信息供 Flutter 设置页展示 */
    private fun getPushDiagnostics(): Map<String, Any?> {
        val info = mutableMapOf<String, Any?>()

        // 未主动启用推送时不读取 RegistrationID。
        val pushEnabled = KeepAliveForegroundService.isPushEnabled(this)
        info["pushEnabled"] = pushEnabled
        val rid = if (pushEnabled) {
            JPushInterface.getRegistrationID(this)
        } else {
            ""
        }
        info["registrationId"] = rid.ifBlank { null }

        // 系统通知总权限
        val nm = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        info["notificationsEnabled"] = nm.areNotificationsEnabled()

        // 私信通知渠道状态
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val channel = nm.getNotificationChannel("private_messages")
            info["privateMessageChannelExists"] = channel != null
            if (channel != null) {
                info["privateMessageChannelImportance"] = channel.importance
                info["privateMessageChannelBlocked"] =
                    channel.importance == NotificationManager.IMPORTANCE_NONE
            }
        } else {
            info["privateMessageChannelExists"] = true // pre-Oreo no channels
            info["privateMessageChannelImportance"] = -1
            info["privateMessageChannelBlocked"] = false
        }

        // 保活服务存储的 Alias 及其状态
        info["storedAlias"] = KeepAliveForegroundService.getStoredAlias(this)
        info["storedAliasState"] = KeepAliveForegroundService.getAliasState(this)

        return info
    }

    /** 在 JPush SDK 初始化前创建高优先级通知渠道，实现悬浮弹窗 */
    private fun createHighPriorityNotificationChannels() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
        val manager = getSystemService(NotificationManager::class.java)
        // 默认渠道：评论/系统通知 → 静默（状态栏折叠，不弹窗）
        manager.createNotificationChannel(
            NotificationChannel(
                "developer-default",
                "通知",
                NotificationManager.IMPORTANCE_LOW
            ).apply {
                description = "评论、系统通知等"
            }
        )
        // 私信渠道：悬浮弹窗
        manager.createNotificationChannel(
            NotificationChannel("reply_notifications_v1", "互动回复", NotificationManager.IMPORTANCE_HIGH).apply {
                description = "收到新的帖子和评论回复时提醒"
                enableVibration(true)
            }
        )
        manager.createNotificationChannel(
            NotificationChannel(
                "private_messages",
                "私信通知",
                NotificationManager.IMPORTANCE_HIGH
            ).apply {
                description = "收到新的私信时提醒"
                enableVibration(true)
            }
        )
        // 旧版本曾使用 private_message_push；保留渠道，不再作为新私信推送目标。
        manager.createNotificationChannel(
            NotificationChannel(
                "private_message_push",
                "私信通知",
                NotificationManager.IMPORTANCE_HIGH
            ).apply {
                description = "兼容旧版本私信通知"
                enableVibration(true)
            }
        )
        KeepAliveForegroundService.ensureChannel(this)
    }
}
