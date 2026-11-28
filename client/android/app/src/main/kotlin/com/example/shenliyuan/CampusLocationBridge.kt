package com.example.shenliyuan

import android.Manifest.permission.ACCESS_COARSE_LOCATION
import android.Manifest.permission.ACCESS_FINE_LOCATION
import android.annotation.SuppressLint
import android.app.Activity
import android.content.Context
import android.content.pm.PackageManager.PERMISSION_GRANTED
import android.location.Location
import android.location.LocationManager
import android.os.CancellationSignal
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import androidx.core.content.ContextCompat
import androidx.core.location.LocationManagerCompat
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel

internal class CampusLocationBridge(
    private val activity: Activity,
    messenger: BinaryMessenger,
) {
    companion object {
        const val PERMISSION_REQUEST = 39242
    }

    private val channel = MethodChannel(messenger, "shenliyuan/campus_location")
    private val manager = activity.getSystemService(Context.LOCATION_SERVICE) as LocationManager
    private val handler = Handler(Looper.getMainLooper())
    private var pending: MethodChannel.Result? = null
    private var signals: MutableList<CancellationSignal>? = null
    private var best: Location? = null
    private val timeout = Runnable { finish() }

    init {
        channel.setMethodCallHandler { call, result ->
            when (call.method) {
                "locate" -> locate(result)
                "cancel" -> {
                    cancel()
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }
    }

    private fun has(permission: String): Boolean =
        ContextCompat.checkSelfPermission(activity, permission) == PERMISSION_GRANTED

    private fun locate(result: MethodChannel.Result) {
        if (pending != null) {
            result.error("busy", null, null)
            return
        }
        if (!LocationManagerCompat.isLocationEnabled(manager)) {
            result.error("disabled", null, null)
            return
        }
        pending = result
        if (has(ACCESS_COARSE_LOCATION) || has(ACCESS_FINE_LOCATION)) {
            start()
        } else {
            activity.requestPermissions(
                arrayOf(ACCESS_FINE_LOCATION, ACCESS_COARSE_LOCATION),
                PERMISSION_REQUEST,
            )
        }
    }

    fun onPermissionResult() {
        if (pending == null || signals != null) return
        if (has(ACCESS_COARSE_LOCATION) || has(ACCESS_FINE_LOCATION)) {
            start()
        } else {
            finish("denied")
        }
    }

    @SuppressLint("MissingPermission")
    private fun start() {
        val fine = has(ACCESS_FINE_LOCATION)
        val providers = listOf("fused", LocationManager.NETWORK_PROVIDER, LocationManager.GPS_PROVIDER)
            .filter {
                (fine || it != LocationManager.GPS_PROVIDER) &&
                    it in manager.allProviders && manager.isProviderEnabled(it)
            }
        if (providers.isEmpty()) {
            finish("unavailable")
            return
        }

        val request = mutableListOf<CancellationSignal>()
        signals = request
        var remaining = providers.size
        handler.postDelayed(timeout, 12_000)
        val executor = ContextCompat.getMainExecutor(activity)
        for (provider in providers) {
            val signal = CancellationSignal()
            request.add(signal)
            try {
                LocationManagerCompat.getCurrentLocation(manager, provider, signal, executor) { location ->
                    if (signals !== request) return@getCurrentLocation
                    val previous = best
                    val age = if (location == null) Long.MAX_VALUE
                        else (SystemClock.elapsedRealtimeNanos() - location.elapsedRealtimeNanos) / 1_000_000
                    if (location != null && location.hasAccuracy() && age in 0..30_000 &&
                        (previous == null || location.accuracy < previous.accuracy)
                    ) {
                        best = location
                    }
                    remaining--
                    val current = best
                    if (remaining == 0 || (current != null && (!fine || current.accuracy <= 50f))) {
                        finish()
                    }
                }
            } catch (_: IllegalArgumentException) {
                remaining--
                if (remaining == 0) finish()
            } catch (_: SecurityException) {
                finish("denied")
                return
            }
        }
    }

    private fun finish(error: String? = null) {
        val result = pending ?: return
        val location = best
        pending = null
        best = null
        handler.removeCallbacks(timeout)
        val request = signals
        signals = null
        request?.forEach { it.cancel() }
        when {
            error != null -> result.error(error, null, null)
            location == null -> result.error("unavailable", null, null)
            else -> result.success(
                mapOf("latitude" to location.latitude, "longitude" to location.longitude,
                    "accuracy" to location.accuracy.toDouble())
            )
        }
    }

    fun cancel() = finish("cancelled")

    fun dispose() {
        cancel()
        channel.setMethodCallHandler(null)
    }
}
