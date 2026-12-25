package com.example.shenliyuan

import android.app.job.JobInfo
import android.app.job.JobParameters
import android.app.job.JobScheduler
import android.app.job.JobService
import android.content.ComponentName
import android.content.Context
import io.flutter.FlutterInjector
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.engine.dart.DartExecutor
import io.flutter.plugin.common.MethodChannel

class SchoolSyncJob : JobService() {
    companion object {
        private const val CHANNEL = "shenliyuan/school_sync"
        private const val JOB = 781240
        private var foreground: FlutterEngine? = null
        private var running: SchoolSyncJob? = null

        fun attach(context: Context, engine: FlutterEngine) {
            running?.stopWorker()
            foreground = engine
            val app = context.applicationContext
            val scheduler = app.getSystemService(Context.JOB_SCHEDULER_SERVICE) as JobScheduler
            MethodChannel(engine.dartExecutor.binaryMessenger, CHANNEL).setMethodCallHandler { call, result ->
                if (call.method != "enable") {
                    result.notImplemented()
                } else if (call.arguments != true) {
                    scheduler.cancel(JOB)
                    result.success(null)
                } else {
                    val exists = scheduler.allPendingJobs.any { it.id == JOB }
                    val info = JobInfo.Builder(JOB, ComponentName(app, SchoolSyncJob::class.java))
                        .setRequiredNetworkType(JobInfo.NETWORK_TYPE_ANY)
                        .setPeriodic(6L * 60 * 60 * 1000)
                        .setPersisted(true).build()
                    if (exists || scheduler.schedule(info) == JobScheduler.RESULT_SUCCESS) result.success(null)
                    else result.error("schedule", "后台任务注册失败", null)
                }
            }
        }

        fun detach(engine: FlutterEngine?) {
            if (foreground === engine) foreground = null
        }
    }

    private var worker: FlutterEngine? = null
    private var active: JobParameters? = null

    override fun onStartJob(params: JobParameters): Boolean {
        active = params
        val app = foreground
        if (app != null) {
            MethodChannel(app.dartExecutor.binaryMessenger, CHANNEL).invokeMethod("refresh", null,
                object : MethodChannel.Result {
                    override fun success(result: Any?) = finish(params)
                    override fun error(code: String, message: String?, details: Any?) = finish(params)
                    override fun notImplemented() = finish(params)
                })
        } else {
            running = this
            val engine = FlutterEngine(applicationContext)
            worker = engine
            MethodChannel(engine.dartExecutor.binaryMessenger, CHANNEL).setMethodCallHandler { call, result ->
                if (call.method == "finished") {
                    result.success(null)
                    if (call.arguments == true) HomeWidgetRegistry.refreshAll(applicationContext)
                    finish(params)
                } else result.notImplemented()
            }
            val bundle = FlutterInjector.instance().flutterLoader().findAppBundlePath()
            engine.dartExecutor.executeDartEntrypoint(DartExecutor.DartEntrypoint(bundle, "schoolSyncWorker"))
        }
        return true
    }

    private fun stopWorker() {
        active?.let { finish(it) }
    }

    private fun finish(params: JobParameters) {
        if (active !== params) return
        onStopJob(params)
        jobFinished(params, false)
    }

    override fun onStopJob(params: JobParameters): Boolean {
        active = null
        if (running === this) running = null
        worker?.destroy()
        worker = null
        return false
    }
}
