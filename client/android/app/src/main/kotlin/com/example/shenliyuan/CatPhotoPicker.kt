package com.example.shenliyuan

import android.app.Activity
import android.content.Intent
import android.net.Uri
import android.provider.OpenableColumns
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import java.io.ByteArrayOutputStream
import java.io.File
import java.util.concurrent.Executors

/** 原图通过用户当次授予的 URI 读取，不给 Android 文件选择器创建整份缓存副本。 */
internal class CatPhotoPicker(private val activity: Activity, messenger: BinaryMessenger) {
    private val channel = MethodChannel(messenger, "shenliyuan/cat_photo")
    private val reader = Executors.newSingleThreadExecutor()
    private var pending: MethodChannel.Result? = null
    private var closed = false
    private val maxBytes = 20 * 1024 * 1024
    init {
        channel.setMethodCallHandler { call, result ->
            when (call.method) {
                "pickOriginal" -> {
                    if (pending != null) { result.error("BUSY", "正在选图", null); return@setMethodCallHandler }
                    pending = result
                    try {
                        activity.startActivityForResult(Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
                            addCategory(Intent.CATEGORY_OPENABLE)
                            type = "image/*"
                            putExtra(Intent.EXTRA_MIME_TYPES, arrayOf("image/jpeg", "image/png", "image/webp"))
                        }, REQUEST)
                    } catch (_: android.content.ActivityNotFoundException) {
                        pending = null; result.error("UNAVAILABLE","没有可用的文件选择器",null)
                    }
                }
                "releasePickerCopy" -> {
                    // 只处理 image_picker 当次返回、确实位于本 App 缓存内的文件；用户相册不在这里。
                    val raw = call.arguments as? String
                    if (raw != null) {
                        try {
                            val root = activity.cacheDir.canonicalFile
                            val f = File(raw).canonicalFile
                            if (f.path.startsWith(root.path + File.separator) && f.isFile && !f.delete()) {
                                result.error("CACHE_CLEANUP", "未能清理本次缓存", null)
                                return@setMethodCallHandler
                            }
                        } catch (_: java.io.IOException) {
                            result.error("CACHE_CLEANUP", "未能读取本次缓存路径", null)
                            return@setMethodCallHandler
                        }
                    }
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }
    }
    fun onResult(code: Int, resultCode: Int, data: Intent?): Boolean {
        if (code != REQUEST) return false
        val result = pending ?: return true
        val uri = data?.data
        if (resultCode != Activity.RESULT_OK || uri == null) {
            pending = null; result.success(null); return true
        }
        reader.execute {
            val outcome = runCatching { readOriginal(uri) }
            activity.runOnUiThread {
                if (!closed) {
                    pending = null
                    outcome.fold({ result.success(it) }, { result.error(if (it is TooLarge) "TOO_LARGE" else "UNAVAILABLE", "无法读取原图", null) })
                }
            }
        }
        return true
    }
    private class TooLarge : Exception()
    private fun readOriginal(uri: Uri): ByteArray {
        val resolver = activity.contentResolver
        resolver.query(uri, arrayOf(OpenableColumns.SIZE), null, null, null)?.use { c ->
            val size = c.getColumnIndex(OpenableColumns.SIZE)
            if (size >= 0 && c.moveToFirst() && !c.isNull(size) && c.getLong(size) > maxBytes) throw TooLarge()
        }
        return requireNotNull(resolver.openInputStream(uri)).use { input ->
            val out = ByteArrayOutputStream()
            val buf = ByteArray(32768)
            while (true) {
                val n = input.read(buf)
                if (n < 0) break
                if (n > maxBytes - out.size()) throw TooLarge()
                out.write(buf, 0, n)
            }
            out.toByteArray()
        }
    }
    fun dispose() {
        closed = true
        pending?.success(null)
        pending = null
        channel.setMethodCallHandler(null)
        reader.shutdown()
    }
    companion object { private const val REQUEST = 0x63A2 }
}
