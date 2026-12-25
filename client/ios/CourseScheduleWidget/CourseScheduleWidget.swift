import Foundation
import WidgetKit
import SwiftUI

// ── 主题调色板（契约 3.1：支持跟随 App 主题与系统明暗，回退至既有常量） ──

struct WidgetPalette {
    let background: Color
    let primaryText: Color
    let secondaryText: Color
    let mutedText: Color
    let accent: Color
    let divider: Color

    // 三套固定配色与 Android 小组件一致。
    private static let light = WidgetPalette(
        background: Color(hex: "FFFFFF"),
        primaryText: Color(hex: "111827"),
        secondaryText: Color(hex: "4B5563"),
        mutedText: Color(hex: "9CA3AF"),
        accent: Color(hex: "3B82F6"),
        divider: Color(hex: "E5E7EB")
    )
    private static let dark = WidgetPalette(
        background: Color(hex: "1F2937"),
        primaryText: Color(hex: "F9FAFB"),
        secondaryText: Color(hex: "D1D5DB"),
        mutedText: Color(hex: "9CA3AF"),
        accent: Color(hex: "60A5FA"),
        divider: Color(hex: "4B5563")
    )
    private static let campusBlue = WidgetPalette(
        background: Color(hex: "EFF6FF"),
        primaryText: Color(hex: "1E3A8A"),
        secondaryText: Color(hex: "475569"),
        mutedText: Color(hex: "94A3B8"),
        accent: Color(hex: "3B82F6"),
        divider: Color(hex: "BFDBFE")
    )

    /// 按小组件设置里的配色和毛玻璃开关取色。
    static func resolve(kind: String, colorScheme: ColorScheme) -> WidgetPalette {
        let defaults = HomeWidgetSharedStore.open()
        let system = colorScheme == .dark ? dark : light
        let solid: WidgetPalette
        switch defaults?.string(forKey: "widget_\(kind)_theme") {
        case "light": solid = light
        case "dark": solid = dark
        case "campusBlue": solid = campusBlue
        case "appTheme": solid = appTheme(defaults, colorScheme: colorScheme) ?? system
        default: solid = system
        }
        let frosted = defaults?.bool(forKey: "widget_\(kind)_frosted_glass") ?? false
        return frosted ? solid.onGlass() : solid
    }

    /// 半透明底上次要文字加深一档，保证读得清。
    private func onGlass() -> WidgetPalette {
        WidgetPalette(
            background: background.opacity(0.72),
            primaryText: primaryText,
            secondaryText: primaryText.opacity(0.85),
            mutedText: secondaryText,
            accent: accent,
            divider: divider
        )
    }

    private static func appTheme(_ defaults: UserDefaults?, colorScheme: ColorScheme) -> WidgetPalette? {
        guard let raw = defaults?.string(forKey: "widget_app_palette_v1"),
              let data = raw.data(using: .utf8),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let variant = json[colorScheme == .dark ? "dark" : "light"] as? [String: Any],
              let bgHex = variant["background"] as? String,
              let primaryHex = variant["primaryText"] as? String,
              let secondaryHex = variant["secondaryText"] as? String,
              let mutedHex = variant["mutedText"] as? String,
              let accentHex = variant["accent"] as? String,
              let dividerHex = variant["divider"] as? String else {
            return nil
        }
        return WidgetPalette(
            background: Color(hex: bgHex, overrideOpacity: 1.0),
            primaryText: Color(hex: primaryHex),
            secondaryText: Color(hex: secondaryHex),
            mutedText: Color(hex: mutedHex),
            accent: Color(hex: accentHex),
            divider: Color(hex: dividerHex)
        )
    }
}

/// 小组件设置里的字号档位；超大字号只显示 2 条。
struct WidgetFontScale {
    let extraLarge: Bool
    private let delta: CGFloat

    init(kind: String) {
        let raw = HomeWidgetSharedStore.open()?.string(forKey: "widget_\(kind)_font_size")
        extraLarge = raw == "extraLarge"
        switch raw {
        case "small": delta = -1
        case "large": delta = 1
        case "extraLarge": delta = 4
        default: delta = 0
        }
    }

    func primary() -> CGFloat { 13 + delta }
    func secondary() -> CGFloat { 11 + delta * 0.75 }
}

private struct ScheduleWidgetBackground: ViewModifier {
    let palette: WidgetPalette

    @ViewBuilder
    func body(content: Content) -> some View {
        if #available(iOS 17.0, *) {
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .containerBackground(for: .widget) {
                    palette.background
                }
        } else {
            content
                .padding(12)
                .background(palette.background)
                .cornerRadius(16)
                .overlay(RoundedRectangle(cornerRadius: 16).stroke(palette.divider, lineWidth: 0.5))
        }
    }
}

extension CourseEntry: TimelineEntry {}

struct Provider: TimelineProvider {
    func placeholder(in context: Context) -> CourseEntry {
        CourseEntry(
            date: Date(),
            title: "沈理校园",
            dateInfo: "5.19 第12周 周二",
            courses: [
                CourseItem(name: "高等数学", time: "08:00-09:40", location: "综合楼A201", color: "#448AFF"),
                CourseItem(name: "大学物理", time: "10:00-11:40", location: "综合楼B103", color: "#00C853"),
            ],
            emptyMessage: "今天没有课啦"
        )
    }

    func getSnapshot(in context: Context, completion: @escaping (CourseEntry) -> Void) {
        completion(context.isPreview ? placeholder(in: context)
            : HomeWidgetCourseData.read(defaults: HomeWidgetSharedStore.open()))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<CourseEntry>) -> Void) {
        let defaults = HomeWidgetSharedStore.open()
        let entries = HomeWidgetCourseData.timelineDates(now: Date()).map {
            HomeWidgetCourseData.read(defaults: defaults, now: $0)
        }
        completion(Timeline(entries: entries, policy: .atEnd))
    }
}

// ── 主视图 ──

struct CourseScheduleWidgetEntryView: View {
    var entry: Provider.Entry

    @Environment(\.widgetFamily) var family
    @Environment(\.colorScheme) var colorScheme

    var body: some View {
        let palette = WidgetPalette.resolve(kind: "course", colorScheme: colorScheme)
        let font = WidgetFontScale(kind: "course")
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(entry.title)
                    .font(.system(size: 16, weight: .bold))
                    .foregroundColor(palette.primaryText)
                Spacer()
                Text(entry.dateInfo)
                    .font(.system(size: 11))
                    .foregroundColor(palette.secondaryText)
            }

            Divider()
                .background(palette.divider)

            if entry.isEmpty {
                VStack(spacing: 4) {
                    Spacer()
                    Text("( 〃'▽'〃 )")
                        .font(.system(size: 16))
                        .foregroundColor(palette.mutedText)
                    Text(entry.emptyMessage)
                        .font(.system(size: 13))
                        .foregroundColor(palette.mutedText)
                    Spacer()
                }
                .frame(maxWidth: .infinity)
            } else {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(entry.courses.prefix(family == .systemSmall || font.extraLarge ? 2 : 5)) { course in
                        HStack(spacing: 8) {
                            Rectangle()
                                .fill(Color(hex: course.color))
                                .frame(width: 3)
                                .cornerRadius(1.5)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(course.name)
                                    .font(.system(size: font.primary(), weight: .bold))
                                    .foregroundColor(palette.primaryText)
                                    .lineLimit(1)
                                Text(course.time)
                                    .font(.system(size: font.secondary()))
                                    .foregroundColor(palette.secondaryText)
                            }
                            Spacer()
                            Text(course.location)
                                .font(.system(size: font.secondary()))
                                .foregroundColor(palette.mutedText)
                                .lineLimit(1)
                        }
                    }
                }
            }
        }
        .modifier(ScheduleWidgetBackground(palette: palette))
        .widgetURL(URL(string: "sylulive://schedule"))
    }
}

// ── 考试 Widget ──

struct ExamEntry: TimelineEntry {
    let date: Date
    let exams: [ExamItem]
}

struct ExamItem: Identifiable {
    let id = UUID()
    let name: String
    let date: String
    let time: String
    let location: String
    let countdown: String
}

struct ExamProvider: TimelineProvider {
    func placeholder(in context: Context) -> ExamEntry {
        ExamEntry(date: Date(), exams: [
            ExamItem(name: "高等数学", date: "2026-06-20", time: "08:00-10:00", location: "综合楼A201", countdown: "3天后")
        ])
    }

    func getSnapshot(in context: Context, completion: @escaping (ExamEntry) -> Void) {
        completion(context.isPreview ? placeholder(in: context) : readEntry())
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<ExamEntry>) -> Void) {
        completion(Timeline(entries: [readEntry()], policy: .after(nextMidnight())))
    }

    private func nextMidnight() -> Date {
        let calendar = Calendar.current
        let tomorrow = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: Date()))
        return tomorrow ?? Date().addingTimeInterval(24 * 60 * 60)
    }

    private func readEntry() -> ExamEntry {
        let defaults = HomeWidgetSharedStore.open()
        guard let raw = defaults?.string(forKey: "widget_exam_data"),
              let data = raw.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data),
              let payload = object as? [String: Any],
              let version = (payload["schema_version"] as? Int),
              version >= 1 && version <= 2 else {
            return ExamEntry(date: Date(), exams: [])
        }
        let rawExams = payload["exams"] as? [[String: Any]] ?? []
        let exams = rawExams.compactMap { item -> ExamItem? in
            guard let name = item["name"] as? String else { return nil }
            return ExamItem(
                name: name,
                date: item["date"] as? String ?? "",
                time: item["time"] as? String ?? "",
                location: item["location"] as? String ?? "",
                countdown: item["countdown"] as? String ?? ""
            )
        }
        return ExamEntry(date: Date(), exams: exams)
    }
}

struct ExamScheduleWidgetEntryView: View {
    var entry: ExamProvider.Entry

    @Environment(\.colorScheme) var colorScheme

    var body: some View {
        let palette = WidgetPalette.resolve(kind: "exam", colorScheme: colorScheme)
        let font = WidgetFontScale(kind: "exam")
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(HomeWidgetSharedStore.open()?.string(forKey: "widget_exam_title") ?? "考试日程")
                    .font(.system(size: 16, weight: .bold))
                    .foregroundColor(palette.primaryText)
                Spacer()
                Text("沈理校园")
                    .font(.system(size: 11))
                    .foregroundColor(palette.accent)
            }
            Divider()
                .background(palette.divider)
            if entry.exams.isEmpty {
                Spacer()
                Text("近期没有考试")
                    .font(.system(size: 13))
                    .foregroundColor(palette.mutedText)
                    .frame(maxWidth: .infinity)
                Spacer()
            } else {
                ForEach(entry.exams.prefix(font.extraLarge ? 2 : 3)) { exam in
                    HStack(spacing: 8) {
                        Rectangle()
                            .fill(palette.accent)
                            .frame(width: 3)
                            .cornerRadius(1.5)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(exam.name)
                                .font(.system(size: font.primary(), weight: .bold))
                                .foregroundColor(palette.primaryText)
                                .lineLimit(1)
                            Text([exam.date, exam.time].filter { !$0.isEmpty }.joined(separator: " "))
                                .font(.system(size: font.secondary()))
                                .foregroundColor(palette.secondaryText)
                        }
                        Spacer()
                        Text(exam.countdown)
                            .font(.system(size: font.secondary()))
                            .foregroundColor(palette.mutedText)
                    }
                }
            }
        }
        .modifier(ScheduleWidgetBackground(palette: palette))
        .widgetURL(URL(string: "sylulive://exam"))
    }
}

struct ExamScheduleWidget: Widget {
    let kind: String = "ExamScheduleWidget"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: ExamProvider()) { entry in
            ExamScheduleWidgetEntryView(entry: entry)
        }
        .configurationDisplayName("沈理考试")
        .description("显示近期考试安排")
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}

// ── Widget 入口 ──

struct CourseScheduleWidget: Widget {
    let kind: String = "CourseScheduleWidget"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: Provider()) { entry in
            CourseScheduleWidgetEntryView(entry: entry)
        }
        .configurationDisplayName("沈理课表")
        .description("显示当天课程安排")
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}

@main
struct SYLUliveWidgetBundle: WidgetBundle {
    var body: some Widget {
        CourseScheduleWidget()
        ExamScheduleWidget()
    }
}

// ── 辅助：十六进制颜色 ──

extension Color {
    init(hex: String, overrideOpacity: Double? = nil) {
        let hex = hex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        var int: UInt64 = 0
        Scanner(string: hex).scanHexInt64(&int)
        let a, r, g, b: UInt64
        switch hex.count {
        case 6:
            (a, r, g, b) = (255, (int >> 16) & 0xFF, (int >> 8) & 0xFF, int & 0xFF)
        case 8:
            (a, r, g, b) = ((int >> 24) & 0xFF, (int >> 16) & 0xFF, (int >> 8) & 0xFF, int & 0xFF)
        default:
            (a, r, g, b) = (255, 0, 0, 0)
        }
        self.init(
            .sRGB,
            red: Double(r) / 255,
            green: Double(g) / 255,
            blue: Double(b) / 255,
            opacity: overrideOpacity ?? (Double(a) / 255)
        )
    }
}
