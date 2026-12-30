package com.example.shenliyuan

import android.app.Activity
import android.content.Intent
import android.os.Bundle

// 静态快捷方式的首个 Intent 会清空任务栈，由独立入口承接，保留 Flutter 当前页面。
class ScanShortcutActivity : Activity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        startActivity(Intent(this, MainActivity::class.java).apply {
            action = ACTION_SCAN
            flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP
        })
        finish()
    }

    companion object {
        const val ACTION_SCAN = "com.example.shenliyuan.ACTION_SCAN"
    }
}
