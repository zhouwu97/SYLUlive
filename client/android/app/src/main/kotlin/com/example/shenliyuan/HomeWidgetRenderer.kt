package com.example.shenliyuan

import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.content.Context
import android.content.Intent
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
import android.graphics.drawable.Icon
import android.os.Build
import android.util.TypedValue
import android.view.View
import android.widget.RemoteViews

object HomeWidgetRenderer {
    /** 一行放得下的课程名字数，再长就换小字号。 */
    private const val SHORT_NAME_LENGTH = 6
    private const val MAX_ROWS = 2
    /** 「近期没考试」五个字在最窄的 2×2 里也要放得下。 */
    private const val EMPTY_NAME_MAX = 23f
    /** 放大的几号相对考试倒计时数字的倍数。 */
    private const val DAY_SCALE = 1.43f

    fun build(
        context: Context,
        appWidgetId: Int,
        variant: NativeWidgetVariant,
    ): RemoteViews {
        val appearance = HomeWidgetAppearanceStore.read(context, variant.kind)
        val theme = HomeWidgetThemeConfig.resolve(context, appearance.theme, appearance.frostedGlass)
        val wide = variant.size == NativeHomeWidgetSize.SIZE_4X2
        val largeText = appearance.fontSize == NativeHomeWidgetFontSize.EXTRA_LARGE
        val exams = ExamDataReader.read(context)
        val content = if (variant.kind == NativeHomeWidgetKind.COURSE) {
            HomeWidgetContent.ofCourses(
                CourseDataReader.read(context), exams = exams, wide = wide, largeText = largeText,
            )
        } else {
            HomeWidgetContent.ofExams(exams, largeText = largeText)
        }
        val views = RemoteViews(context.packageName, variant.layoutResource)
        applyBackground(views, theme, appearance.frostedGlass)

        val base = HomeWidgetTypography.resolve(appearance.fontSize)
        val height = availableHeight(context, appWidgetId)
        val lineScale = context.resources.configuration.fontScale
        // 高度不够时先去掉底部那行，再整体缩小字号，保证课程名、教室和时间始终完整。
        // 没课时底部是下一次的课，只缩小、不去掉。
        val showFooter = if (content.resting) !wide else !content.empty && content.note.isNotEmpty() &&
            (wide || content.day.isEmpty() && !largeText) &&
            fit(content, base, lineScale, height, wide, footer = true) >= 1f
        val type = base.scaled(
            fit(content, base, lineScale, height, wide, showFooter).coerceIn(0.6f, 1f),
        )

        bindHero(context, views, content, theme, type, wide)
        if (variant.kind == NativeHomeWidgetKind.COURSE) {
            bindDay(views, content, theme, type, wide)
            bindFooter(context, views, content, theme, type, wide, showFooter)
        }
        if (wide) bindAside(context, views, content, theme, type)

        // 默认标题对使用者没有信息量，只显示自己改过的。
        text(
            views,
            R.id.tv_widget_title,
            appearance.title.takeIf { it != variant.kind.defaultTitle }.orEmpty(),
            type.labelSp,
            theme,
        ) { it.mutedTextColor }
        // App 更新后资源编号会变，桌面却可能把新内容套到旧版界面上造成错位，所以每次都整体重建。
        val root = RemoteViews(context.packageName, R.layout.widget_root)
        root.removeAllViews(android.R.id.background)
        root.addView(android.R.id.background, views)
        root.setOnClickPendingIntent(
            android.R.id.background,
            launchIntent(context, appWidgetId, variant),
        )
        return root
    }

    /** 底色画在图片层上：小米桌面刷新时不理会 setBackgroundResource。 */
    private fun applyBackground(
        views: RemoteViews,
        theme: HomeWidgetThemeConfig,
        frostedGlass: Boolean,
    ) {
        val id = R.id.iv_widget_background
        if (theme.resolvedTheme == NativeHomeWidgetTheme.APP_THEME && theme.backgroundTintColor != null) {
            views.setImageViewResource(id, R.drawable.widget_bg_tint_shape)
            theme.applyColor(views, id, "setColorFilter") { checkNotNull(it.backgroundTintColor) }
            views.setInt(id, "setImageAlpha", if (frostedGlass) HomeWidgetThemeConfig.GLASS_ALPHA else 255)
        } else {
            views.setImageViewResource(id, theme.backgroundResource(frostedGlass))
            views.setInt(id, "setColorFilter", Color.TRANSPARENT)
            views.setInt(id, "setImageAlpha", 255)
        }
    }

    private fun bindHero(
        context: Context,
        views: RemoteViews,
        content: HomeWidgetContent,
        theme: HomeWidgetThemeConfig,
        type: HomeWidgetTypography,
        wide: Boolean,
    ) {
        val exam = content.count != null
        colorMark(context, views, R.id.iv_widget_bar, content.color, theme, heightDp = 12) {
            if (content.empty || content.resting) it.mutedTextColor else it.accentColor
        }
        text(views, R.id.tv_widget_label, content.label, type.labelSp, theme) { it.secondaryTextColor }
        text(views, R.id.tv_widget_name, content.name, nameSize(content, type), theme) { it.primaryTextColor }
        text(
            views, R.id.tv_widget_line1, content.line1, if (exam) type.bodySp else type.line1Sp, theme,
        ) { if (exam) it.secondaryTextColor else it.primaryTextColor }
        text(views, R.id.tv_widget_line2, content.line2, type.bodySp, theme) { it.secondaryTextColor }
        visible(views, R.id.tv_widget_line1, content.line1.isNotEmpty())
        visible(views, R.id.tv_widget_line2, content.line2.isNotEmpty())
        visible(views, R.id.widget_top_space, content.empty)
        views.setInt(R.id.tv_widget_line2, "setMaxLines", if (content.empty) 2 else 1)

        visible(views, R.id.widget_count_row, exam)
        content.count?.let { (value, unit) ->
            // 「今天」「明天」是两个汉字，比数字宽，收小一档。
            val size = if (unit.isEmpty()) type.countSp * 0.75f else type.countSp
            text(views, R.id.tv_widget_count, value, size, theme) { it.accentColor }
            text(views, R.id.tv_widget_count_unit, unit, type.bodySp, theme) { it.secondaryTextColor }
        }
        if (wide) visible(views, R.id.widget_aside, !content.empty)
    }

    /** 后面没课也没考试时放大显示几号；4×2 的说明移到右侧。 */
    private fun bindDay(
        views: RemoteViews,
        content: HomeWidgetContent,
        theme: HomeWidgetThemeConfig,
        type: HomeWidgetTypography,
        wide: Boolean,
    ) {
        val show = content.day.isNotEmpty()
        visible(views, R.id.iv_widget_bar, !show)
        visible(views, R.id.tv_widget_day, show)
        text(views, R.id.tv_widget_day, content.day, type.countSp * DAY_SCALE, theme) { it.primaryTextColor }
        if (!wide) return
        visible(views, R.id.tv_widget_name, !show)
        if (show) visible(views, R.id.tv_widget_line2, false)
        visible(views, R.id.widget_aside_list, !show)
        visible(views, R.id.widget_aside_rest, show)
        text(views, R.id.tv_widget_rest_name, content.name, type.nameSp, theme) { it.primaryTextColor }
        text(views, R.id.tv_widget_rest_hint, content.line2, type.bodySp, theme) { it.secondaryTextColor }
    }

    private fun bindFooter(
        context: Context,
        views: RemoteViews,
        content: HomeWidgetContent,
        theme: HomeWidgetThemeConfig,
        type: HomeWidgetTypography,
        wide: Boolean,
        show: Boolean,
    ) {
        if (wide) {
            visible(views, R.id.tv_widget_note, show)
            text(views, R.id.tv_widget_note, content.note, type.labelSp, theme) { it.mutedTextColor }
            return
        }
        visible(views, R.id.widget_footer, show)
        visible(views, R.id.widget_footer_line, !content.resting)
        visible(views, R.id.widget_footer_next, content.resting)
        if (content.resting) {
            val item = content.rows.first()
            theme.applyColor(views, R.id.widget_divider, "setBackgroundColor") { it.dividerColor }
            colorMark(context, views, R.id.iv_widget_footer_bar, item.color, theme, heightDp = 28) { it.accentColor }
            text(views, R.id.tv_widget_footer_name, item.name, type.bodySp, theme) { it.primaryTextColor }
            text(views, R.id.tv_widget_footer_detail, item.footerDetail, type.labelSp, theme) { it.secondaryTextColor }
            return
        }
        val next = content.rows.firstOrNull().takeIf { content.footerShowsNextRow }
        visible(views, R.id.iv_widget_footer_dot, next != null)
        visible(views, R.id.tv_widget_footer_time, next != null)
        colorMark(context, views, R.id.iv_widget_footer_dot, next?.color, theme, heightDp = 6, widthDp = 6) { it.accentColor }
        theme.applyColor(views, R.id.widget_divider, "setBackgroundColor") { it.dividerColor }
        text(views, R.id.tv_widget_note, next?.name ?: content.note, type.rowDetailSp, theme) {
            if (next != null) it.secondaryTextColor else it.mutedTextColor
        }
        text(views, R.id.tv_widget_footer_time, next?.trailing.orEmpty(), type.rowDetailSp, theme) {
            it.secondaryTextColor
        }
    }

    private fun bindAside(
        context: Context,
        views: RemoteViews,
        content: HomeWidgetContent,
        theme: HomeWidgetThemeConfig,
        type: HomeWidgetTypography,
    ) {
        theme.applyColor(views, R.id.widget_aside_divider, "setBackgroundColor") { it.dividerColor }
        text(views, R.id.tv_widget_aside_title, content.asideTitle, type.labelSp, theme) {
            it.secondaryTextColor
        }
        views.removeAllViews(R.id.widget_rows)
        for (item in content.rows.take(MAX_ROWS)) {
            val exam = item.color == null
            val layout = if (exam) R.layout.widget_exam_row else R.layout.widget_course_row
            val row = RemoteViews(context.packageName, layout)
            colorMark(context, row, R.id.iv_row_bar, item.color, theme, heightDp = 36) { it.accentColor }
            // 只有一项时右侧很空，名字和地点可以占两行。
            val lines = if (content.rows.size == 1) 2 else 1
            row.setInt(R.id.tv_row_name, "setMaxLines", lines)
            row.setInt(R.id.tv_row_detail, "setMaxLines", lines)
            text(row, R.id.tv_row_name, item.name, type.rowNameSp, theme) { it.primaryTextColor }
            text(row, R.id.tv_row_detail, item.detail, type.rowDetailSp, theme) { it.secondaryTextColor }
            text(row, R.id.tv_row_trailing, item.trailing, type.rowNameSp * 0.93f, theme) {
                if (exam) it.accentColor else it.primaryTextColor
            }
            text(row, R.id.tv_row_trailing_detail, item.trailingDetail, type.rowDetailSp, theme) {
                it.mutedTextColor
            }
            views.addView(R.id.widget_rows, row)
        }
    }

    private fun nameSize(content: HomeWidgetContent, type: HomeWidgetTypography): Float = when {
        content.name.length > SHORT_NAME_LENGTH -> type.longNameSp
        content.day.isNotEmpty() -> type.rowNameSp
        content.resting -> (type.nameSp * 1.1f).coerceAtMost(EMPTY_NAME_MAX)
        content.empty -> type.nameSp.coerceAtMost(EMPTY_NAME_MAX)
        content.count != null -> type.examNameSp
        else -> type.nameSp
    }

    /** 桌面分给小组件的高度（dp）；拿不到时按两格的常见高度算。 */
    private fun availableHeight(context: Context, appWidgetId: Int): Float {
        val height = AppWidgetManager.getInstance(context)
            .getAppWidgetOptions(appWidgetId)
            .getInt(AppWidgetManager.OPTION_APPWIDGET_MAX_HEIGHT)
        return if (height > 0) height.toFloat() else DEFAULT_HEIGHT
    }

    /** 文字最多能用原字号的几倍而不超出高度；左右两列取较小的。间距固定，与布局一致。 */
    private fun fit(
        content: HomeWidgetContent,
        type: HomeWidgetTypography,
        fontScale: Float,
        height: Float,
        wide: Boolean,
        footer: Boolean,
    ): Float {
        fun ratio(textSp: Float, gaps: Float) =
            (height - PADDING - gaps) / (textSp * LINE_HEIGHT * fontScale)

        val twoLineName = wide && content.count == null && content.name.length > SHORT_NAME_LENGTH
        val name = nameSize(content, type) * if (twoLineName) 2 else 1
        if (content.day.isNotEmpty()) {
            val daySp = type.countSp * DAY_SCALE
            return ratio(type.labelSp + daySp + if (wide) type.labelSp else name + type.bodySp, 14f)
        }
        val heroText = when {
            content.count != null -> type.labelSp + type.countSp + name + type.bodySp * 2
            content.resting -> type.labelSp + name + type.bodySp
            else -> type.labelSp + name + type.line1Sp + type.bodySp
        }
        val hero = when {
            !footer -> ratio(heroText, 21f)
            wide -> ratio(heroText + type.labelSp, 24f)
            content.resting -> ratio(heroText + type.bodySp + type.labelSp, 34f)
            else -> ratio(heroText + type.rowDetailSp, 38f)
        }
        val rows = content.rows.take(MAX_ROWS).size
        if (!wide || rows == 0) return hero
        return minOf(hero, ratio(type.labelSp + 2 * (type.rowNameSp + type.rowDetailSp), rows * 19f))
    }

    private fun text(
        views: RemoteViews,
        viewId: Int,
        value: String,
        sizeSp: Float,
        theme: HomeWidgetThemeConfig,
        color: (HomeWidgetThemeConfig) -> Int,
    ) {
        views.setTextViewText(viewId, value)
        views.setTextViewTextSize(viewId, TypedValue.COMPLEX_UNIT_SP, sizeSp)
        theme.applyTextColor(views, viewId, color)
    }

    /**
     * 课程用自己的颜色；没有或格式不对时用配色里的颜色。
     *
     * 每个色条各画一张小图：小米桌面上，多个 ImageView 对同一资源 setColorFilter 会互相染色。
     */
    private fun colorMark(
        context: Context,
        views: RemoteViews,
        viewId: Int,
        hex: String?,
        theme: HomeWidgetThemeConfig,
        heightDp: Int,
        widthDp: Int = 4,
        fallback: (HomeWidgetThemeConfig) -> Int,
    ) {
        val density = context.resources.displayMetrics.density
        val width = (widthDp * density).toInt().coerceAtLeast(1)
        val height = (heightDp * density).toInt().coerceAtLeast(1)
        fun mark(color: Int): Bitmap {
            val bitmap = Bitmap.createBitmap(width, height, Bitmap.Config.ARGB_8888)
            val paint = Paint(Paint.ANTI_ALIAS_FLAG).apply { this.color = color }
            val radius = width / 2f
            Canvas(bitmap).drawRoundRect(0f, 0f, width.toFloat(), height.toFloat(), radius, radius, paint)
            return bitmap
        }
        val color = hex?.let { runCatching { Color.parseColor(it) }.getOrNull() }
        val dayNight = theme.dayNight
        if (color == null && dayNight != null && Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            views.setIcon(
                viewId,
                "setImageIcon",
                Icon.createWithBitmap(mark(fallback(dayNight.first))),
                Icon.createWithBitmap(mark(fallback(dayNight.second))),
            )
        } else {
            views.setImageViewBitmap(viewId, mark(color ?: fallback(theme)))
        }
    }

    private fun visible(views: RemoteViews, viewId: Int, show: Boolean) =
        views.setViewVisibility(viewId, if (show) View.VISIBLE else View.GONE)

    private fun launchIntent(
        context: Context,
        appWidgetId: Int,
        variant: NativeWidgetVariant,
    ): PendingIntent {
        val intent = Intent(context, MainActivity::class.java).apply {
            action = if (variant.kind == NativeHomeWidgetKind.COURSE) {
                "com.example.shenliyuan.ACTION_WIDGET_TIMETABLE"
            } else {
                "com.example.shenliyuan.ACTION_WIDGET_EXAM"
            }
            flags = Intent.FLAG_ACTIVITY_NEW_TASK
        }
        return PendingIntent.getActivity(
            context,
            appWidgetId * 10 + variant.ordinal * 2,
            intent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
    }

    private const val PADDING = 32f
    private const val DEFAULT_HEIGHT = 168f
    /** 去掉额外留白后的行高倍数，按常见系统字体里偏高的取。 */
    private const val LINE_HEIGHT = 1.3f
}
