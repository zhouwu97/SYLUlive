package com.example.shenliyuan

/** 小组件字号（sp）。标准档即设计稿尺寸，其余三档整体缩放。Flutter 预览用同一张表。 */
data class HomeWidgetTypography(
    val labelSp: Float,
    val nameSp: Float,
    /** 放不下一行的长名称。 */
    val longNameSp: Float,
    val examNameSp: Float,
    val countSp: Float,
    val line1Sp: Float,
    val bodySp: Float,
    val rowNameSp: Float,
    val rowDetailSp: Float,
) {
    /** 桌面给的高度不够时整体缩小。 */
    fun scaled(factor: Float) = HomeWidgetTypography(
        labelSp * factor,
        nameSp * factor,
        longNameSp * factor,
        examNameSp * factor,
        countSp * factor,
        line1Sp * factor,
        bodySp * factor,
        rowNameSp * factor,
        rowDetailSp * factor,
    )

    companion object {
        fun resolve(fontSize: NativeHomeWidgetFontSize): HomeWidgetTypography {
            val factor = when (fontSize) {
                NativeHomeWidgetFontSize.SMALL -> 0.9f
                NativeHomeWidgetFontSize.STANDARD -> 1f
                NativeHomeWidgetFontSize.LARGE -> 1.1f
                NativeHomeWidgetFontSize.EXTRA_LARGE -> 1.2f
            }
            val scaled = HomeWidgetTypography(12f, 21f, 16f, 17f, 42f, 15f, 13f, 15f, 12.5f)
                .scaled(factor)
            // 倒计时数字已经够大，放大字号时把高度让给课程名和时间。
            return if (factor > 1f) scaled.copy(countSp = 42f / factor) else scaled
        }
    }
}
