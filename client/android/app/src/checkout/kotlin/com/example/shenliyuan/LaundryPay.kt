package com.example.shenliyuan

import com.alipay.sdk.app.PayTask
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import kotlin.concurrent.thread

internal fun MainActivity.registerLaundryPay(messenger: BinaryMessenger) {
    var paying = false
    MethodChannel(messenger, "shenliyuan/laundry_pay").setMethodCallHandler { call, result ->
        if (call.method != "pay") {
            result.notImplemented()
            return@setMethodCallHandler
        }
        val order = call.arguments as? String
        if (order.isNullOrBlank() || paying || isFinishing || isDestroyed) {
            result.error("unavailable", "无法打开收银台", null)
            return@setMethodCallHandler
        }
        paying = true
        thread(name = "laundry-alipay") {
            // 只交给支付宝 SDK，不保存订单串或将回执内容写入日志。
            val status = try {
                PayTask(this).payV2(order, true)["resultStatus"]
            } catch (_: Exception) {
                null
            }
            runOnUiThread {
                paying = false
                if (!isDestroyed) result.success(status)
            }
        }
    }
}
