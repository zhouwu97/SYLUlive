package com.example.shenliyuan

import org.junit.Assert.assertEquals
import org.junit.Test

class HomeWidgetTypographyTest {
    @Test
    fun `空值和非法字号降级为 standard`() {
        assertEquals(
            NativeHomeWidgetFontSize.STANDARD,
            NativeHomeWidgetFontSize.fromStorage(null),
        )
        assertEquals(
            NativeHomeWidgetFontSize.STANDARD,
            NativeHomeWidgetFontSize.fromStorage("bad"),
        )
    }

    @Test
    fun `字号档位越大，课程名、教室和时间越大`() {
        val sizes = NativeHomeWidgetFontSize.entries.map(HomeWidgetTypography::resolve)
        for (pick in listOf(HomeWidgetTypography::nameSp, HomeWidgetTypography::line1Sp,
            HomeWidgetTypography::bodySp, HomeWidgetTypography::rowDetailSp)) {
            assertEquals(sizes.map(pick).sorted(), sizes.map(pick))
            assertEquals(4, sizes.map(pick).distinct().size)
        }
        assertEquals(21f, HomeWidgetTypography.resolve(NativeHomeWidgetFontSize.STANDARD).nameSp)
    }

    @Test
    fun `课表和考试字号 key 独立映射`() {
        assertEquals(
            "flutter.widget_course_font_size",
            HomeWidgetAppearanceStore.fontSizeStorageKey(NativeHomeWidgetKind.COURSE),
        )
        assertEquals(
            "flutter.widget_exam_font_size",
            HomeWidgetAppearanceStore.fontSizeStorageKey(NativeHomeWidgetKind.EXAM),
        )
    }
}
