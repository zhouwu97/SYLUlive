import ActivityKit
import SwiftUI
import UIKit
import WidgetKit

// MARK: - 共用

private let openToday = URL(string: "gugaschedule://timetable")

extension Color {
    /// Flutter 传来的 #rrggbb 课程色。
    init(hex: String) {
        let v = UInt32(hex.dropFirst(), radix: 16) ?? 0x8E8E93
        self.init(red: Double(v >> 16 & 0xFF) / 255, green: Double(v >> 8 & 0xFF) / 255, blue: Double(v & 0xFF) / 255)
    }
}

private func place(_ location: String, _ teacher: String) -> String {
    [location, teacher].filter { !$0.isEmpty }.joined(separator: " · ")
}

private func span(_ start: String, _ end: String) -> String {
    end.isEmpty ? start : "\(start)–\(end)"
}

extension View {
    /// iOS 17 起小组件必须声明容器背景，旧系统自己垫一层并留边距。
    @ViewBuilder func widgetBackground<B: View>(padding: Bool = true, @ViewBuilder _ background: () -> B) -> some View {
        if #available(iOSApplicationExtension 17.0, *) {
            containerBackground(for: .widget, content: background)
        } else if padding {
            self.padding().background(background())
        } else {
            self.background(background())
        }
    }
}

// MARK: - 时间线

struct DayEntry: TimelineEntry {
    let date: Date
    let snapshot: WidgetSnapshot?
}

struct Provider: TimelineProvider {
    func placeholder(in context: Context) -> DayEntry { DayEntry(date: Date(), snapshot: nil) }

    func getSnapshot(in context: Context, completion: @escaping (DayEntry) -> Void) {
        completion(DayEntry(date: Date(), snapshot: WidgetSnapshot.read()))
    }

    /// 每节课上课、下课各换一次内容，跨天再换一次；倒计时数字由系统自己走，不用 App 醒来。
    func getTimeline(in context: Context, completion: @escaping (Timeline<DayEntry>) -> Void) {
        let now = Date(), data = WidgetSnapshot.read(), cal = SchoolClock.calendar
        let midnight = cal.startOfDay(for: now)
        var dates: Set<Date> = [now]
        for offset in 0...7 {
            guard let day = cal.date(byAdding: .day, value: offset, to: midnight) else { continue }
            if offset > 0 { dates.insert(day) }
            if offset <= 2, let data = data {
                for lesson in data.lessons(on: day) {
                    dates.insert(lesson.start)
                    dates.insert(lesson.end)
                }
            }
        }
        let entries = dates.filter { $0 >= now }.sorted().map { DayEntry(date: $0, snapshot: data) }
        completion(Timeline(entries: entries, policy: .atEnd))
    }
}

/// 某个时间点上，小组件主角那一块要显示的内容。
private struct Headline {
    let status: String
    let symbol: String
    let name: String
    let detail: String
    let color: Color
    /// 倒计时目标：上课中是下课时间，等上课时是上课时间。
    let target: Date?
    let ongoing: Bool

    init(_ entry: DayEntry) {
        guard let data = entry.snapshot else {
            self.init("咕嘎课程表", "calendar", "还没有课表", "打开 App 导入", .accentColor)
            return
        }
        if let f = data.focus(at: entry.date) {
            let c = f.lesson.course, room = place(c.location, c.teacher)
            self.init(
                f.ongoing ? "上课中" : "下一节", f.ongoing ? "book.fill" : "clock.fill", c.name,
                room.isEmpty ? span(c.start, c.end) : room, Color(hex: c.color),
                target: f.ongoing ? f.lesson.end : f.lesson.start, ongoing: f.ongoing
            )
            return
        }
        let title = data.courses(on: entry.date).isEmpty ? "今天没有课" : "今天的课上完啦"
        if let next = data.nextDay(after: entry.date) {
            self.init(title, "moon.stars.fill", next.course.name, "\(next.label) \(next.course.start)", Color(hex: next.course.color))
        } else {
            self.init(title, "moon.stars.fill", "好好休息", "接下来两周没有课", .accentColor)
        }
    }

    private init(_ status: String, _ symbol: String, _ name: String, _ detail: String, _ color: Color,
                 target: Date? = nil, ongoing: Bool = false) {
        self.status = status; self.symbol = symbol; self.name = name; self.detail = detail
        self.color = color; self.target = target; self.ongoing = ongoing
    }

    /// 「还剩 42:10」「12:03 后上课」，数字由系统按秒走。
    var countdown: Text? {
        guard let target = target else { return nil }
        return ongoing ? Text("还剩 ") + Text(target, style: .timer) : Text(target, style: .timer) + Text(" 后")
    }
}

// MARK: - 主屏小组件

struct DayView: View {
    @Environment(\.widgetFamily) private var family
    let entry: DayEntry

    var body: some View {
        Group {
            if family == .systemSmall { hero } else { split }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .widgetURL(openToday)
        .widgetBackground { Color(UIColor.systemBackground) }
    }

    private var dateLine: some View {
        let week = entry.snapshot?.week(of: entry.date).map { " · 第 \($0) 周" } ?? ""
        let d = SchoolClock.calendar.dateComponents([.month, .day], from: entry.date)
        return Text("\(d.month!)月\(d.day!)日 \(SchoolClock.weekday(entry.date))\(week)")
            .font(.caption2.weight(.semibold))
            .foregroundColor(.secondary)
    }

    private var hero: some View {
        let h = Headline(entry)
        return VStack(alignment: .leading, spacing: 4) {
            dateLine
            Spacer(minLength: 0)
            Label(h.status, systemImage: h.symbol)
                .font(.caption.weight(.bold))
                .foregroundColor(h.color)
            Text(h.name)
                .font(.headline)
                .lineLimit(2)
                .minimumScaleFactor(0.85)
            Text(h.detail)
                .font(.caption)
                .foregroundColor(.secondary)
                .lineLimit(1)
            if let countdown = h.countdown {
                countdown
                    .font(.subheadline.weight(.semibold).monospacedDigit())
                    .foregroundColor(h.color)
                    .lineLimit(1)
            }
        }
    }

    /// 中号、大号：左边主角，右边今天的课程列表，已经下课的变淡。
    private var split: some View {
        let today = entry.snapshot?.courses(on: entry.date) ?? []
        let lessons = entry.snapshot?.lessons(on: entry.date) ?? []
        let rows = family == .systemLarge ? 8 : 4
        return HStack(alignment: .top, spacing: 14) {
            hero.frame(maxWidth: .infinity, alignment: .leading)
            VStack(alignment: .leading, spacing: family == .systemLarge ? 10 : 6) {
                if today.isEmpty {
                    Text("今天没有课程").font(.caption).foregroundColor(.secondary)
                }
                ForEach(Array(today.prefix(rows).enumerated()), id: \.offset) { item in
                    let c = item.element
                    let lesson = lessons.first { $0.course == c }
                    let past = lesson.map { $0.end <= entry.date && $0.end > $0.start } ?? false
                    let now = lesson.map { $0.start <= entry.date && $0.end > entry.date } ?? false
                    HStack(spacing: 7) {
                        RoundedRectangle(cornerRadius: 1.5)
                            .fill(Color(hex: c.color))
                            .frame(width: 3, height: 26)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(c.name)
                                .font(.caption.weight(now ? .bold : .medium))
                                .lineLimit(1)
                            Text([c.start, c.location].filter { !$0.isEmpty }.joined(separator: " · "))
                                .font(.caption2.monospacedDigit())
                                .foregroundColor(.secondary)
                                .lineLimit(1)
                        }
                    }
                    .opacity(past ? 0.4 : 1)
                }
                if today.count > rows {
                    Text("还有 \(today.count - rows) 节").font(.caption2).foregroundColor(.secondary)
                }
                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

struct CourseScheduleWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "GugaCourseWidget", provider: Provider()) { DayView(entry: $0) }
            .configurationDisplayName("今日课表")
            .description("查看今天的课程、上课时间和地点。")
            .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
    }
}

// MARK: - 锁屏小组件

@available(iOS 16.0, *)
struct LockView: View {
    @Environment(\.widgetFamily) private var family
    @Environment(\.widgetRenderingMode) private var mode
    let entry: DayEntry

    var body: some View {
        let h = Headline(entry)
        // 锁屏和着色、透明模式下系统只认单色，课程色退回强调色。
        let tint = mode == .fullColor ? h.color : .primary
        Group {
            switch family {
            case .accessoryInline:
                // 上课中「C语言 · 实验楼301」，等上课「下一节 C语言」，今天没课「明天 08:00 高数」。
                Label(
                    h.ongoing ? "\(h.name) · \(h.detail)" : h.target != nil ? "\(h.status) \(h.name)" : "\(h.detail) \(h.name)",
                    systemImage: h.symbol
                )
            case .accessoryCircular:
                circular(h, tint)
            default:
                VStack(alignment: .leading, spacing: 1) {
                    Label(h.status, systemImage: h.symbol)
                        .font(.caption2.weight(.bold))
                        .foregroundColor(tint)
                        .widgetAccentable()
                    Text(h.name).font(.headline).lineLimit(1).privacySensitive()
                    Text(h.detail).font(.caption).lineLimit(1).privacySensitive()
                    if let countdown = h.countdown {
                        countdown.font(.caption.monospacedDigit()).lineLimit(1)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .widgetURL(openToday)
        .widgetBackground(padding: false) { Color.clear }
    }

    /// 圆形：上课中是一圈走动的进度，等上课时是首字加上课时间。
    @ViewBuilder private func circular(_ h: Headline, _ tint: Color) -> some View {
        let first = Text(String(h.name.prefix(1))).font(.system(size: 18, weight: .bold))
        if h.ongoing, let f = entry.snapshot?.focus(at: entry.date), f.lesson.end > f.lesson.start {
            ProgressView(timerInterval: f.lesson.start...f.lesson.end, countsDown: false) {
                EmptyView()
            } currentValueLabel: {
                first.privacySensitive()
            }
            .progressViewStyle(.circular)
            .tint(tint)
        } else {
            ZStack {
                AccessoryWidgetBackground()
                VStack(spacing: 0) {
                    first.privacySensitive()
                    if let f = entry.snapshot?.focus(at: entry.date) {
                        Text(f.lesson.course.start).font(.system(size: 10, weight: .semibold).monospacedDigit())
                    }
                }
            }
        }
    }
}

@available(iOS 16.0, *)
struct LockScreenWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "GugaLockWidget", provider: Provider()) { LockView(entry: $0) }
            .configurationDisplayName("下一节课")
            .description("在锁屏上查看正在上或下一节课。")
            .supportedFamilies([.accessoryRectangular, .accessoryInline, .accessoryCircular])
    }
}

// MARK: - 实时活动与灵动岛

/// 实时活动只在 App 前台时由 App 开始和更新。系统会在 staleDate（上课或下课时刻）重新渲染一次，
/// 所以界面按渲染时的时间判断阶段，到点能从「下一节」切到「上课中」。
@available(iOS 16.2, *)
private struct Stage {
    enum Phase { case upcoming, ongoing, done }
    let state: ClassActivityAttributes.ContentState
    let now: Date

    /// 过期重绘可能比上下课时刻早一点点，离边界不到一分钟就按已经跨过算，免得停在 0:00。
    init(_ context: ActivityViewContext<ClassActivityAttributes>) {
        let s = context.state, clock = Date()
        let edge = [s.start, s.end].first { $0 > clock && $0.timeIntervalSince(clock) < 60 }
        state = s
        now = context.isStale ? edge ?? clock : clock
    }
    var phase: Phase { now < state.start ? .upcoming : now < state.end ? .ongoing : .done }
    var tint: Color { Color(hex: state.color) }
    /// 下课后主角换成下一节。
    var title: String { phase == .done ? (state.nextName ?? state.name) : state.name }
    var initial: String { String(title.prefix(1)) }
    var venue: String { place(state.location, state.teacher) }
    var range: String { span(state.startText, state.endText) }

    var status: String {
        switch phase {
        case .upcoming: return "下一节 · \(state.startText)"
        case .ongoing: return "上课中"
        case .done: return state.nextName == nil ? "今天的课上完啦" : "下课啦"
        }
    }
    var symbol: String {
        switch phase {
        case .upcoming: return "clock.fill"
        case .ongoing: return "book.fill"
        case .done: return "checkmark.circle.fill"
        }
    }
    /// 倒计时目标；下课后改成数到下一节上课。
    var target: Date? {
        switch phase {
        case .upcoming: return state.start
        case .ongoing: return state.end
        case .done: return state.nextStart.flatMap { $0 > now ? $0 : nil }
        }
    }
    var targetLabel: String { phase == .ongoing ? "后下课" : "后上课" }
}

@available(iOS 16.2, *)
private struct Countdown: View {
    let stage: Stage
    var body: some View {
        if let target = stage.target {
            Text(timerInterval: min(stage.now, target)...target, countsDown: true)
                .monospacedDigit()
                .multilineTextAlignment(.trailing)
        } else {
            Image(systemName: "checkmark")
        }
    }
}

@available(iOS 16.2, *)
private struct Badge: View {
    let stage: Stage
    var size: CGFloat = 22
    var body: some View {
        Text(stage.initial)
            .font(.system(size: size * 0.52, weight: .heavy, design: .rounded))
            .foregroundColor(.white)
            .frame(width: size, height: size)
            .background(Circle().fill(stage.tint))
            .id(stage.title)
            .transition(.scale.combined(with: .opacity))
    }
}

@available(iOS 16.2, *)
private struct LessonProgress: View {
    let stage: Stage
    var body: some View {
        ProgressView(timerInterval: stage.state.start...stage.state.end, countsDown: false) {
            EmptyView()
        } currentValueLabel: {
            EmptyView()
        }
        .tint(stage.tint)
    }
}

/// 锁屏横幅：状态和大号倒计时一行，课名一行，地点和时间段一行，底下一根进度条。
@available(iOS 16.2, *)
private struct LockBanner: View {
    let stage: Stage
    var body: some View {
        let s = stage.state
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                // 课程色里有亮绿、明黄，浅色横幅上写小字看不清：颜色只给图标，文字用正文色。
                Label {
                    Text(stage.status).foregroundColor(.primary)
                } icon: {
                    Image(systemName: stage.symbol).foregroundColor(stage.tint)
                }
                .font(.footnote.weight(.bold))
                .contentTransition(.opacity)
                Spacer(minLength: 8)
                Countdown(stage: stage)
                    .font(.system(size: 26, weight: .semibold, design: .rounded))
                    .frame(maxWidth: 120, alignment: .trailing)
            }
            HStack(spacing: 10) {
                Badge(stage: stage, size: 30)
                VStack(alignment: .leading, spacing: 2) {
                    Text(stage.title)
                        .font(.title3.weight(.bold))
                        .lineLimit(1)
                        .id(stage.title)
                        .transition(.push(from: .bottom))
                    Text(stage.phase == .done ? (s.nextStartText.map { "\($0) 上课" } ?? "明天见")
                         : [stage.venue, stage.range].filter { !$0.isEmpty }.joined(separator: "  ·  "))
                        .font(.subheadline)
                        .foregroundColor(.secondary)
                        .lineLimit(1)
                        .contentTransition(.numericText())
                }
            }
            if stage.phase != .done {
                LessonProgress(stage: stage)
                HStack {
                    Text(s.startText)
                    Spacer()
                    if let next = s.nextName, let at = s.nextStartText {
                        Text("之后 \(at) \(next)").lineLimit(1)
                        Spacer()
                    }
                    Text(s.endText)
                }
                .font(.caption2.monospacedDigit())
                .foregroundColor(.secondary)
            }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 14)
        .animation(.spring(response: 0.5, dampingFraction: 0.82), value: s)
    }
}

@available(iOS 16.2, *)
struct ClassLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: ClassActivityAttributes.self) { context in
            let stage = Stage(context)
            LockBanner(stage: stage)
                .activitySystemActionForegroundColor(stage.tint)
                .widgetURL(openToday)
        } dynamicIsland: { context in
            let stage = Stage(context)
            let s = context.state
            return DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    HStack(spacing: 8) {
                        Badge(stage: stage, size: 34)
                        VStack(alignment: .leading, spacing: 0) {
                            Text(stage.phase == .ongoing ? "上课中" : stage.phase == .upcoming ? "下一节" : "下课啦")
                                .font(.caption2.weight(.bold))
                                .foregroundColor(stage.tint)
                            Text(stage.range).font(.caption2.monospacedDigit()).foregroundColor(.secondary)
                        }
                    }
                    .padding(.leading, 4)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    VStack(alignment: .trailing, spacing: 0) {
                        Countdown(stage: stage)
                            .font(.system(size: 22, weight: .semibold, design: .rounded))
                            .foregroundColor(stage.tint)
                        if stage.target != nil {
                            Text(stage.targetLabel).font(.caption2).foregroundColor(.secondary)
                        }
                    }
                    .frame(maxWidth: 96, alignment: .trailing)
                    .padding(.trailing, 4)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(alignment: .firstTextBaseline) {
                            Text(stage.title)
                                .font(.headline)
                                .lineLimit(1)
                                .id(stage.title)
                                .transition(.push(from: .bottom))
                            Spacer(minLength: 8)
                            Text(stage.venue).font(.caption).foregroundColor(.secondary).lineLimit(1)
                        }
                        if stage.phase != .done { LessonProgress(stage: stage) }
                    }
                    .padding(.horizontal, 4)
                    .animation(.spring(response: 0.5, dampingFraction: 0.82), value: s)
                }
            } compactLeading: {
                Badge(stage: stage)
            } compactTrailing: {
                Countdown(stage: stage)
                    .font(.system(size: 15, weight: .semibold, design: .rounded))
                    .foregroundColor(stage.tint)
                    // 倒计时文字默认占满宽度，按是否超过一小时给固定宽度。
                    .frame(width: (stage.target?.timeIntervalSince(stage.now) ?? 0) >= 3600 ? 60 : 44)
            } minimal: {
                ProgressView(timerInterval: s.start...s.end, countsDown: false) {
                    EmptyView()
                } currentValueLabel: {
                    Text(stage.initial).font(.system(size: 11, weight: .heavy, design: .rounded))
                }
                .progressViewStyle(.circular)
                .tint(stage.tint)
            }
            .widgetURL(openToday)
            .keylineTint(stage.tint)
        }
    }
}

// MARK: - 入口

@main
struct GugaWidgets: WidgetBundle {
    var body: some Widget {
        CourseScheduleWidget()
        if #available(iOS 16.0, *) { LockScreenWidget() }
        if #available(iOS 16.2, *) { ClassLiveActivity() }
    }
}
