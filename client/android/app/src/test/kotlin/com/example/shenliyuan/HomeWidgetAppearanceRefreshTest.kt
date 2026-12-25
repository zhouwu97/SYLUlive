package com.example.shenliyuan

import android.app.AlarmManager
import android.appwidget.AppWidgetHostView
import android.appwidget.AppWidgetManager
import android.content.Context
import android.graphics.Color
import android.graphics.drawable.BitmapDrawable
import android.graphics.drawable.GradientDrawable
import android.os.Bundle
import android.view.View
import android.view.ViewGroup
import android.widget.ImageView
import android.widget.TextView
import androidx.test.core.app.ApplicationProvider
import org.junit.Assert.*
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.Shadows.shadowOf
import org.robolectric.annotation.Config
import org.robolectric.annotation.GraphicsMode

/** 实际应用每次刷新生成的 RemoteViews，检查桌面上看到的结果。 */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [34])
class HomeWidgetAppearanceRefreshTest {
    private val context = ApplicationProvider.getApplicationContext<Context>()
    private val prefs get() = context.getSharedPreferences("FlutterSharedPreferences", Context.MODE_PRIVATE)
    private val appPalette = """{
        "light":{"background":"#FFF5F9FF","primaryText":"#FF102030","secondaryText":"#FF405060","mutedText":"#FF708090","accent":"#FF2F7FD8","divider":"#FFD0E0F0"},
        "dark":{"background":"#FF0E1113","primaryText":"#FFF0F4F8","secondaryText":"#FFA0B0C0","mutedText":"#FF8090A0","accent":"#FF84BAFF","divider":"#FF253038"}
    }"""

    @Before fun seed() {
        prefs.edit().clear()
            // 不带 date_key 的旧格式不按时间过滤，测试结果与运行时刻无关。
            .putString("flutter.widget_course_data", """{"schema_version":1,"courses":[
                {"name":"课程一","time":"00:00-23:58","location":"A310","teacher":"教师","color":"#3B82F6"},
                {"name":"课程二","time":"23:58-23:59","location":"A410","teacher":"教师","color":"#E3770E"}]}""")
            .putString("flutter.widget_exam_data", """{"schema_version":1,"exams":[
                {"name":"考试一","date":"2099-12-01","time":"08:00-10:00","location":"A310"},
                {"name":"考试二","date":"2099-12-02","time":"08:00-10:00","location":"A410"}]}""")
            .commit()
    }

    private fun save(
        theme: NativeHomeWidgetTheme,
        font: NativeHomeWidgetFontSize = NativeHomeWidgetFontSize.STANDARD,
        glass: Boolean = false,
    ) = HomeWidgetAppearanceStore.synchronize(context,
        theme.storageName, "课表", font.storageName,
        theme.storageName, "考试", font.storageName, glass, glass)

    private fun build(variant: NativeWidgetVariant) =
        HomeWidgetRenderer.build(context, 40 + variant.ordinal, variant)

    private fun View.text(id: Int): TextView = findViewById(id)

    private fun View.backgroundColor(): Int =
        (findViewById<ImageView>(R.id.iv_widget_background).drawable as GradientDrawable).color!!.defaultColor

    private fun assertColors(root: View, variant: NativeWidgetVariant, palette: HomeWidgetThemeConfig) {
        assertEquals(palette.primaryTextColor, root.text(R.id.tv_widget_name).currentTextColor)
        assertEquals(palette.secondaryTextColor, root.text(R.id.tv_widget_line2).currentTextColor)
        assertEquals(palette.mutedTextColor, root.text(R.id.tv_widget_title).currentTextColor)
        if (variant.size == NativeHomeWidgetSize.SIZE_4X2) {
            val rows = root.findViewById<ViewGroup>(R.id.widget_rows)
            assertEquals("重复刷新不能叠加条目", 1, rows.childCount)
            assertEquals(palette.primaryTextColor, rows.text(R.id.tv_row_name).currentTextColor)
            assertEquals(palette.secondaryTextColor, rows.text(R.id.tv_row_detail).currentTextColor)
        }
    }

    @Test fun `四种小组件换配色、毛玻璃和主题时，底色与文字一起变且不残留`() {
        prefs.edit().putString("flutter.widget_app_palette_v1", appPalette).commit()
        for (variant in NativeWidgetVariant.entries) {
            val host = AppWidgetHostView(context)
            var root: View? = null
            for (glass in listOf(false, true)) {
                for (theme in listOf(NativeHomeWidgetTheme.LIGHT, NativeHomeWidgetTheme.APP_THEME,
                    NativeHomeWidgetTheme.DARK, NativeHomeWidgetTheme.CAMPUS_BLUE, NativeHomeWidgetTheme.LIGHT)) {
                    save(theme, glass = glass)
                    val views = build(variant)
                    if (root == null) {
                        root = views.apply(context, host)
                        host.addView(root)
                    } else views.reapply(context, root)
                    val alpha = if (glass) HomeWidgetThemeConfig.GLASS_ALPHA else 255
                    val background = root!!.findViewById<ImageView>(R.id.iv_widget_background)
                    assertEquals("根布局不设底色，小米桌面不会刷新它", null, root.background)
                    if (theme == NativeHomeWidgetTheme.APP_THEME) {
                        assertEquals(alpha, background.imageAlpha)
                    } else {
                        assertEquals(255, background.imageAlpha)
                        assertEquals(alpha, Color.alpha(root.backgroundColor()))
                    }
                    assertColors(root, variant, HomeWidgetThemeConfig.resolve(context, theme, glass))
                }
            }
        }
    }

    /** 只构建一次，再让桌面在另一种深浅色下应用，等同于 App 没在运行时系统切换。 */
    @Test fun `系统切换深浅色时不用App刷新，已提交的小组件整体跟着变`() {
        prefs.edit().putString("flutter.widget_app_palette_v1", appPalette).commit()
        for (variant in NativeWidgetVariant.entries) {
            for (theme in listOf(NativeHomeWidgetTheme.SYSTEM, NativeHomeWidgetTheme.APP_THEME)) {
                for (glass in listOf(false, true)) {
                    RuntimeEnvironment.setQualifiers("+notnight")
                    save(theme, glass = glass)
                    val submitted = build(variant)

                    RuntimeEnvironment.setQualifiers("+night")
                    val root = submitted.apply(context, AppWidgetHostView(context))
                    assertColors(root, variant, HomeWidgetThemeConfig.resolve(context, theme, glass))
                    if (theme == NativeHomeWidgetTheme.SYSTEM) {
                        assertEquals(Color.parseColor(if (glass) "#B81E2126" else "#1E2126"), root.backgroundColor())
                    }
                }
            }
        }
    }

    @Test @Config(sdk = [28, 31])
    fun `Android9和12正常应用，数据损坏时显示提示，恢复后显示内容`() {
        save(NativeHomeWidgetTheme.DARK)
        for (variant in NativeWidgetVariant.entries) {
            val course = variant.kind == NativeHomeWidgetKind.COURSE
            val key = if (course) "flutter.widget_course_data" else "flutter.widget_exam_data"
            val original = prefs.getString(key, null)!!
            prefs.edit().putString(key, "{invalid").commit()
            val broken = build(variant).apply(context, AppWidgetHostView(context))
            assertEquals(if (course) "还没有课表" else "近期没考试", broken.text(R.id.tv_widget_name).text.toString())
            prefs.edit().putString(key, original).commit()
            val root = build(variant).apply(context, AppWidgetHostView(context))
            assertEquals(if (course) "课程一" else "考试一", root.text(R.id.tv_widget_name).text.toString())
            assertEquals(Color.parseColor("#1E2126"), root.backgroundColor())
        }
    }

    @Test fun `没有App配色时跟随App主题退回系统配色，默认标题不显示`() {
        save(NativeHomeWidgetTheme.APP_THEME)
        prefs.edit().putString("flutter.widget_course_title", "沈理校园").commit()
        val root = build(NativeWidgetVariant.COURSE_2X2).apply(context, AppWidgetHostView(context))
        assertEquals(Color.WHITE, root.backgroundColor())
        assertEquals("", root.text(R.id.tv_widget_title).text.toString())
        val exam = build(NativeWidgetVariant.EXAM_2X2).apply(context, AppWidgetHostView(context))
        assertEquals("考试", exam.text(R.id.tv_widget_title).text.toString())
    }

    @Test @GraphicsMode(GraphicsMode.Mode.NATIVE)
    fun `桌面格子较矮时，各档字号的内容都放得下`() {
        val density = context.resources.displayMetrics.density
        for (height in listOf(130, 168)) for (variant in NativeWidgetVariant.entries) {
            for (font in NativeHomeWidgetFontSize.entries) {
                save(NativeHomeWidgetTheme.LIGHT, font)
                val manager = AppWidgetManager.getInstance(context)
                val id = shadowOf(manager).createWidget(variant.providerClass, variant.layoutResource)
                manager.updateAppWidgetOptions(id, Bundle().apply {
                    putInt(AppWidgetManager.OPTION_APPWIDGET_MAX_HEIGHT, height)
                })
                val root = HomeWidgetRenderer.build(context, id, variant).apply(context, AppWidgetHostView(context))
                val width = if (variant.size == NativeHomeWidgetSize.SIZE_4X2) 352 else 168
                root.measure(
                    View.MeasureSpec.makeMeasureSpec((width * density).toInt(), View.MeasureSpec.EXACTLY),
                    View.MeasureSpec.makeMeasureSpec((height * density).toInt(), View.MeasureSpec.EXACTLY),
                )
                root.layout(0, 0, root.measuredWidth, root.measuredHeight)
                assertNotClipped(root, "$variant $font $height")
            }
        }
    }

    @Test @GraphicsMode(GraphicsMode.Mode.NATIVE)
    fun `每个色条各用一张图，颜色互不影响`() {
        fun View.markColor(id: Int): Int {
            val bitmap = (findViewById<ImageView>(id).drawable as BitmapDrawable).bitmap
            return bitmap.getPixel(bitmap.width / 2, bitmap.height / 2)
        }
        save(NativeHomeWidgetTheme.SYSTEM)
        val wide = build(NativeWidgetVariant.COURSE_4X2).apply(context, AppWidgetHostView(context))
        assertEquals(Color.parseColor("#3B82F6"), wide.markColor(R.id.iv_widget_bar))
        assertEquals(Color.parseColor("#E3770E"), wide.markColor(R.id.iv_row_bar))
        val compact = build(NativeWidgetVariant.COURSE_2X2).apply(context, AppWidgetHostView(context))
        assertEquals(Color.parseColor("#E3770E"), compact.markColor(R.id.iv_widget_footer_dot))
        val submitted = build(NativeWidgetVariant.EXAM_4X2)
        RuntimeEnvironment.setQualifiers("+night")
        assertEquals(
            HomeWidgetThemeConfig.resolve(context, NativeHomeWidgetTheme.DARK).accentColor,
            submitted.apply(context, AppWidgetHostView(context)).markColor(R.id.iv_row_bar),
        )
    }

    @Test @GraphicsMode(GraphicsMode.Mode.NATIVE)
    fun `窄的2×2在超大字号下，没有内容时的提示也完整`() {
        prefs.edit().remove("flutter.widget_course_data").remove("flutter.widget_exam_data").commit()
        val density = context.resources.displayMetrics.density
        for (variant in listOf(NativeWidgetVariant.COURSE_2X2, NativeWidgetVariant.EXAM_2X2)) {
            save(NativeHomeWidgetTheme.LIGHT, NativeHomeWidgetFontSize.EXTRA_LARGE)
            val root = build(variant).apply(context, AppWidgetHostView(context))
            val size = View.MeasureSpec.makeMeasureSpec((153 * density).toInt(), View.MeasureSpec.EXACTLY)
            root.measure(size, size)
            root.layout(0, 0, root.measuredWidth, root.measuredHeight)
            for (id in listOf(R.id.tv_widget_name, R.id.tv_widget_line2)) {
                val layout = root.text(id).layout
                assertEquals("${root.text(id).text}", 0, layout.getEllipsisCount(layout.lineCount - 1))
            }
        }
    }

    @Test fun `桌面沿用旧版界面时，刷新后内容整体重建`() {
        save(NativeHomeWidgetTheme.LIGHT)
        for (variant in NativeWidgetVariant.entries) {
            val stale = View.inflate(context, variant.layoutResource, null) as ViewGroup
            val old = stale.findViewById<View>(R.id.tv_widget_name)
            build(variant).reapply(context, stale)
            val name = stale.text(R.id.tv_widget_name)
            assertNotSame(old, name)
            assertEquals(1, stale.childCount)
            assertEquals(if (variant.kind == NativeHomeWidgetKind.COURSE) "课程一" else "考试一", name.text.toString())
        }
    }

    @Test @GraphicsMode(GraphicsMode.Mode.NATIVE)
    fun `没课时的各种情况，各档字号都放得下`() {
        val today = java.time.LocalDate.now()
        val monday = today.with(java.time.DayOfWeek.MONDAY)
        fun courses(weeks: String) = """{"schema_version":2,"semester_start":"$monday","courses":[
            {"name":"高等数学","weekday":${today.dayOfWeek.value},"start_section":1,"end_section":2,"weeks":$weeks,"location":"综A310","color":"#3A7AED"},
            {"name":"大学物理","weekday":${today.dayOfWeek.value},"start_section":3,"end_section":4,"weeks":$weeks,"location":"综B204","color":"#E3770E"}]}"""
        // 往后推几周，课表里今天之后才有课，或者早已上完。
        val over = courses("[99]").replace("$monday", "${monday.minusWeeks(120)}")
        val exam = prefs.getString("flutter.widget_exam_data", null)
        val density = context.resources.displayMetrics.density
        // 长考试名、只有一场：名字和教室都要完整。
        val single = """{"schema_version":1,"exams":[
            {"name":"毛泽东思想和中国特色社会主义理论体系概论","date":"2099-12-01","time":"08:00-10:00","location":"综合楼A310"}]}"""
        for ((name, course, exams) in listOf(
            Triple("课上完了", over, single),
            Triple("今天没课", courses("[3]"), exam), Triple("课上完了", over, exam), Triple("后面没课了", over, null),
        )) {
            for (font in NativeHomeWidgetFontSize.entries) {
                save(NativeHomeWidgetTheme.LIGHT, font)
                prefs.edit().putString("flutter.widget_course_data", course)
                    .putString("flutter.widget_exam_data", exams).commit()
                for ((variant, width) in listOf(NativeWidgetVariant.COURSE_2X2 to 153, NativeWidgetVariant.COURSE_4X2 to 341)) {
                    val root = build(variant).apply(context, AppWidgetHostView(context))
                    root.measure(
                        View.MeasureSpec.makeMeasureSpec((width * density).toInt(), View.MeasureSpec.EXACTLY),
                        View.MeasureSpec.makeMeasureSpec((168 * density).toInt(), View.MeasureSpec.EXACTLY),
                    )
                    root.layout(0, 0, root.measuredWidth, root.measuredHeight)
                    assertEquals(name, root.text(R.id.tv_widget_name).text.toString())
                    assertNotClipped(root, "$name $variant $font")
                    root.findViewById<TextView>(R.id.tv_row_detail)?.let { detail ->
                        val layout = detail.layout
                        if (exams == single) {
                            assertEquals("$font 教室", "综合楼A310", detail.text.lines().last())
                            assertEquals(2, layout.lineCount)
                            assertEquals(0, layout.getEllipsisCount(1))
                        }
                    }
                    for (id in listOf(R.id.tv_widget_name, R.id.tv_widget_line2)) {
                        val view = root.text(id)
                        if (view.visibility == View.VISIBLE) {
                            assertEquals("$font ${view.text}", 0, view.layout.getEllipsisCount(0))
                        }
                    }
                }
            }
        }
    }

    private fun assertNotClipped(view: View, where: String) {
        if (view.visibility != View.VISIBLE) return
        if (view is TextView && view.text.isNotEmpty()) {
            assertTrue("$where「${view.text}」被裁掉：${view.height} < ${view.layout.height}", view.height >= view.layout.height)
        }
        if (view is ViewGroup) for (i in 0 until view.childCount) assertNotClipped(view.getChildAt(i), where)
    }

    @Test fun `刷新后约好下一次自动刷新`() {
        HomeWidgetRegistry.scheduleNextRefresh(context)
        val alarms = shadowOf(context.getSystemService(AlarmManager::class.java)).scheduledAlarms
        assertEquals(1, alarms.size)
        assertTrue(alarms.single().triggerAtTime > System.currentTimeMillis())
        assertEquals("不为刷新小组件唤醒手机", AlarmManager.RTC, alarms.single().type)
    }
}
