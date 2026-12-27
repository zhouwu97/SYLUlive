package com.example.shenliyuan

import android.app.Activity
import android.util.Log
import com.netease.nis.captcha.Captcha
import com.netease.nis.captcha.CaptchaConfiguration
import com.netease.nis.captcha.CaptchaListener
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel

// 胖乖登录前的人机验证。校验串只回传给 Dart，不在本机日志中记录。
internal class PangguaiCaptcha(
    private val activity: Activity,
    messenger: io.flutter.plugin.common.BinaryMessenger,
) : MethodChannel.MethodCallHandler {
    private var pending: MethodChannel.Result? = null
    private var started = false

    init {
        MethodChannel(messenger, "shenliyuan/pangguai_captcha")
            .setMethodCallHandler(this)
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        if (call.method != "verify") return result.notImplemented()
        val captchaId = call.argument<String>("captchaId")
            ?: return result.error("ARGUMENT", "captchaId", null)
        finish { it.success(null) }
        pending = result
        val configuration = CaptchaConfiguration.Builder()
            .captchaId(captchaId)
            .timeout(15000)
            .disableReport(true)
            .theme(
                if (call.argument<Boolean>("dark") == true)
                    CaptchaConfiguration.Theme.DARK
                else
                    CaptchaConfiguration.Theme.LIGHT
            )
            .listener(object : CaptchaListener {
                override fun onCaptchaShow() = Unit

                override fun onValidate(
                    result: String?,
                    validate: String?,
                    message: String?,
                    captchaType: String?,
                    errorValidate: String?,
                ) {
                    if (!validate.isNullOrEmpty()) finish { it.success(validate) }
                }

                override fun onError(code: Int, message: String?) {
                    Log.w("PangguaiCaptcha", "action=error code=$code")
                    finish { it.error("CAPTCHA_$code", "captcha error", null) }
                }

                override fun onClose(type: Captcha.CloseType?) {
                    if (type != Captcha.CloseType.VERIFY_SUCCESS_CLOSE) {
                        finish { it.success(null) }
                    }
                }
            })
            .build(activity)
        started = true
        Captcha.getInstance().apply {
            init(configuration)
            validate()
        }
    }

    private fun finish(reply: (MethodChannel.Result) -> Unit) {
        val result = pending ?: return
        pending = null
        reply(result)
    }

    fun close() {
        finish { it.success(null) }
        if (started) {
            Captcha.getInstance().destroy()
            started = false
        }
    }
}
