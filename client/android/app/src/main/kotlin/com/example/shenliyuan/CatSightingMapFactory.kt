package com.example.shenliyuan

import android.content.Context
import android.view.View
import android.widget.FrameLayout
import androidx.lifecycle.DefaultLifecycleObserver
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.LifecycleOwner
import com.amap.api.maps.AMapOptions
import com.amap.api.maps.CameraUpdateFactory
import com.amap.api.maps.CoordinateConverter
import com.amap.api.maps.MapsInitializer
import com.amap.api.maps.TextureMapView
import com.amap.api.maps.model.CameraPosition
import com.amap.api.maps.model.LatLng
import com.amap.api.maps.model.LatLngBounds
import com.amap.api.maps.model.MarkerOptions
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.StandardMessageCodec
import io.flutter.plugin.platform.PlatformView
import io.flutter.plugin.platform.PlatformViewFactory

internal class CatSightingMapFactory(private val messenger: BinaryMessenger, private val lifecycle: Lifecycle) :
    PlatformViewFactory(StandardMessageCodec.INSTANCE) {
    override fun create(context: Context, viewId: Int, args: Any?): PlatformView {
        val params = args as Map<*, *>
        val events = MethodChannel(messenger, params["events"] as String)
        return CatMapView(context, params, events, lifecycle)
    }
}

private class CatMapView(context: Context, params: Map<*, *>, private val events: MethodChannel,
                         private val lifecycle: Lifecycle) : PlatformView, DefaultLifecycleObserver {
    private val host = FrameLayout(context)
    private var view: TextureMapView? = null
    private var disposed = false
    private var resumed = false

    init {
        // 合规说明和同意动作发生在 Flutter 页面；注册工厂时不初始化 SDK，也不启用定位层。
        val app = context.applicationContext
        val abi = app.applicationInfo.nativeLibraryDir.substringAfterLast('/')
        if (abi == "x86_64" || abi == "x86") {
            host.post { if (!disposed) events.invokeMethod("failed", "abi") }
        } else {
            try {
                MapsInitializer.updatePrivacyShow(app, true, true)
                MapsInitializer.updatePrivacyAgree(app, true)
                MapsInitializer.setApiKey(params["key"] as String)
                MapsInitializer.setProtocol(MapsInitializer.HTTPS)
                val converter = CoordinateConverter(app).from(CoordinateConverter.CoordType.GPS)
                val pins = (params["points"] as List<*>).map { raw ->
                    val row = raw as Map<*, *>
                    val gps = LatLng((row["lat"] as Number).toDouble() / 1000, (row["lon"] as Number).toDouble() / 1000)
                    val title = row["title"] as? String ?: "${row["count"]} 条目击"
                    Triple((row["id"] as Number).toInt(), title, converter.coord(gps).convert())
                }
                val center = pins.firstOrNull()?.third ?: LatLng(41.72732, 123.490978)
                val native = TextureMapView(context, AMapOptions().camera(CameraPosition(center, 16f, 0f, 0f)))
                view = native
                host.addView(native)
                native.onCreate(null)
                val map = native.map
                map.uiSettings.isZoomControlsEnabled = false
                map.isMyLocationEnabled = false
                val bounds = LatLngBounds.Builder()
                for ((id, title, point) in pins) {
                    bounds.include(point)
                    map.addMarker(MarkerOptions().position(point).title(title))?.setObject(id)
                }
                map.setOnMarkerClickListener { marker ->
                    val id = marker.getObject() as? Int
                    if (!disposed && id != null) events.invokeMethod("select", id)
                    true
                }
                map.setOnMapLoadedListener {
                    if (!disposed) {
                        if (pins.size > 1) {
                            val padding = (48 * context.resources.displayMetrics.density).toInt()
                            map.moveCamera(CameraUpdateFactory.newLatLngBounds(bounds.build(), padding))
                        }
                        events.invokeMethod("ready", map.mapContentApprovalNumber)
                    }
                }
                lifecycle.addObserver(this)
            } catch (_: RuntimeException) {
                host.post { if (!disposed) events.invokeMethod("failed", null) }
            } catch (_: LinkageError) {
                host.post { if (!disposed) events.invokeMethod("failed", "abi") }
            }
        }
    }
    override fun getView(): View = host
    override fun onResume(owner: LifecycleOwner) { if (!resumed) { view?.onResume(); resumed = true } }
    override fun onPause(owner: LifecycleOwner) { pauseMap() }
    private fun pauseMap() { if (resumed) { view?.onPause(); resumed = false } }
    override fun dispose() {
        disposed = true
        lifecycle.removeObserver(this)
        pauseMap()
        view?.onDestroy()
        view = null
        host.removeAllViews()
    }
}
