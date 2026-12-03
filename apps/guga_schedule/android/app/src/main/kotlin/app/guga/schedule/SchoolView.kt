package app.guga.schedule

import android.content.Context
import android.net.Uri
import android.view.View
import android.webkit.*
import androidx.webkit.WebViewCompat
import androidx.webkit.WebViewFeature
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.StandardMessageCodec
import io.flutter.plugin.platform.PlatformView
import io.flutter.plugin.platform.PlatformViewFactory
import org.json.JSONTokener

class SchoolViewFactory(private val messenger: BinaryMessenger):
    PlatformViewFactory(StandardMessageCodec.INSTANCE) {
    override fun create(context: Context, viewId: Int, args: Any?) =
        SchoolView(context, viewId, args as Map<*, *>, messenger)
}

class SchoolView(context: Context, id: Int, args: Map<*, *>, messenger: BinaryMessenger): PlatformView {
    private val channel = MethodChannel(messenger, "guga/school/$id")
    private val origins = (args["origins"] as List<*>).toSet()
    private val capture = (args["captureOrigins"] as List<*>).toSet()
    private val redirect = args["redirectUrl"] as? String
    private val target = args["targetUrl"] as? String
    private val prepare = args["prepareUrl"] as? String
    private val start = args["url"] as String
    private val web = WebView(context)
    private val separate = WebViewFeature.isFeatureSupported(WebViewFeature.MULTI_PROFILE)
    private var closed = false

    private fun origin(uri: Uri): String? {
        val host = uri.host?.lowercase() ?: return null
        val scheme = uri.scheme?.lowercase()
        if (scheme !in setOf("http", "https") || uri.userInfo != null) return null
        val port = uri.port
        val suffix = if (port == -1 || port == (if (scheme == "https") 443 else 80)) "" else ":$port"
        return "$scheme://$host$suffix"
    }
    private fun allowed(uri: Uri) = origin(uri) in origins
    init {
        if (separate) WebViewCompat.setProfile(web, args["profile"] as String)
        web.settings.apply {
            javaScriptEnabled = true
            domStorageEnabled = true
            allowFileAccess = false
            allowContentAccess = false
            mixedContentMode = WebSettings.MIXED_CONTENT_NEVER_ALLOW
            setSupportMultipleWindows(false)
        }
        web.webViewClient = object: WebViewClient() {
            override fun shouldOverrideUrlLoading(view: WebView, request: WebResourceRequest): Boolean {
                if (!request.isForMainFrame && request.url.toString() in setOf("about:blank", "about:srcdoc")) return false
                val denied = !allowed(request.url)
                if (denied && request.isForMainFrame) channel.invokeMethod("error", "当前链接超出此学校登记的认证域名")
                return denied
            }
            override fun onPageStarted(view: WebView, url: String?, icon: android.graphics.Bitmap?) {
                channel.invokeMethod("loading", null)
            }
            override fun onPageFinished(view: WebView, url: String?) {
                val next = when {
                    url != null && redirect != null && target != null && url.startsWith(redirect) && url != target -> target
                    url != null && prepare != null && target != null && url.startsWith(target) -> prepare
                    else -> null
                }
                if (next != null && allowed(Uri.parse(next))) web.loadUrl(next)
                else channel.invokeMethod("page", origin(Uri.parse(url ?: "")))
            }
            override fun onReceivedError(view: WebView, request: WebResourceRequest, error: WebResourceError) {
                if (!request.isForMainFrame) return
                val connectivity = error.errorCode in setOf(ERROR_TIMEOUT, ERROR_CONNECT, ERROR_HOST_LOOKUP)
                channel.invokeMethod("pageLoadError", connectivity)
            }
            override fun onReceivedHttpError(view: WebView, request: WebResourceRequest, response: WebResourceResponse) {
                if (request.isForMainFrame) channel.invokeMethod("pageLoadError", false)
            }
        }
        channel.setMethodCallHandler { call, result ->
            when (call.method) {
                "origin" -> result.success(origin(Uri.parse(web.url ?: "")))
                "reload" -> { if (allowed(Uri.parse(start))) web.loadUrl(start); result.success(null) }
                "back" -> { val can = web.canGoBack(); if (can) web.goBack(); result.success(can) }
                "evaluate" -> {
                    val url = Uri.parse(web.url ?: "")
                    if (origin(url) !in capture) result.error("origin", "请先进入学校课表页面", null)
                    else web.evaluateJavascript(call.arguments as String) { raw ->
                        try { result.success(if (raw == null || raw == "null") null else JSONTokener(raw).nextValue().toString()) }
                        catch (_: Exception) { result.error("result","学校页面返回格式错误",null) }
                    }
                }
                else -> result.notImplemented()
            }
        }
        if (allowed(Uri.parse(start))) {
            if (separate) web.loadUrl(start) else {
                web.clearCache(true)
                clearDefaultCookies { if (!closed) web.loadUrl(start) }
            }
        }
    }
    override fun getView(): View = web
    override fun dispose() {
        closed = true
        channel.setMethodCallHandler(null)
        web.stopLoading()
        web.destroy()
        if (!separate) clearDefaultCookies()
    }
    companion object {
        fun clearDefaultCookies(done: () -> Unit = {}) {
            WebStorage.getInstance().deleteAllData()
            CookieManager.getInstance().removeAllCookies { CookieManager.getInstance().flush(); done() }
        }
    }
}
