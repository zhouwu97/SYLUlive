import ActivityKit
import Foundation

/// Flutter 的 projectSchedule 写进 App Group 的课表快照，App、小组件和实时活动共用这一份。
struct WidgetSnapshot: Decodable {
    static let group = "group.app.guga.schedule"
    /// 第一周的周一，yyyy-MM-dd。
    let monday: String
    let weeks: Int
    /// 按日期排好的当天课程，键是 yyyy-MM-dd。
    let days: [String: [Course]]
    let reminders: [Reminder]
    /// 设置页「锁屏实时活动」开关。
    let keepAlive: Bool

    struct Course: Decodable, Hashable {
        let name, start, end, location, teacher, color: String
    }
    struct Reminder: Decodable {
        let time: Double
        let title: String
        let body: String
    }

    static func read() -> WidgetSnapshot? {
        guard let data = UserDefaults(suiteName: group)?.data(forKey: "schedule") else { return nil }
        return try? JSONDecoder().decode(Self.self, from: data)
    }
}

/// 学校墙上时钟固定按北京时间算，和 Flutter、Android 两端一致。
enum SchoolClock {
    static let calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "Asia/Shanghai")!
        c.locale = Locale(identifier: "zh_CN")
        return c
    }()

    static func key(_ day: Date) -> String {
        let d = calendar.dateComponents([.year, .month, .day], from: day)
        return String(format: "%04d-%02d-%02d", d.year!, d.month!, d.day!)
    }

    /// "08:00" 换成当天的时刻；「第 3 节」这类没有钟点的返回 nil。
    static func at(_ clock: String, on day: Date) -> Date? {
        let parts = clock.split(separator: ":")
        guard parts.count == 2,
              let h = Int(parts[0].trimmingCharacters(in: .whitespaces)),
              let m = Int(parts[1].trimmingCharacters(in: .whitespaces)) else { return nil }
        return calendar.date(bySettingHour: h, minute: m, second: 0, of: day)
    }

    static func weekday(_ day: Date) -> String {
        "周" + ["日", "一", "二", "三", "四", "五", "六"][calendar.component(.weekday, from: day) - 1]
    }
}

/// 有钟点的一节课。没写下课时间的按上课时间算结束，和 Android 的 endMinute 一致。
struct Lesson: Hashable {
    let course: WidgetSnapshot.Course
    let start: Date
    let end: Date
}

/// 某一时刻要突出的课：正在上的，否则今天下一节；after 是它下课后的下一节。
struct Focus {
    let lesson: Lesson
    let ongoing: Bool
    let after: Lesson?
    /// 今天还没下课的节数，含这一节。
    let remaining: Int
}

extension WidgetSnapshot {
    func courses(on day: Date) -> [Course] { days[SchoolClock.key(day)] ?? [] }

    func lessons(on day: Date) -> [Lesson] {
        courses(on: day).compactMap { course -> Lesson? in
            guard let start = SchoolClock.at(course.start, on: day) else { return nil }
            return Lesson(course: course, start: start, end: SchoolClock.at(course.end, on: day) ?? start)
        }.sorted { $0.start < $1.start }
    }

    func focus(at now: Date) -> Focus? {
        let today = lessons(on: now)
        let left = today.filter { $0.end > now }
        let ongoing = left.first { $0.start <= now }
        guard let lesson = ongoing ?? left.first(where: { $0.start > now }) else { return nil }
        let after = today.first { $0.start >= lesson.end && $0 != lesson }
        return Focus(lesson: lesson, ongoing: ongoing != nil, after: after, remaining: left.count)
    }

    /// 今天没课了时，两周内最近有课的那天和它的第一节。
    func nextDay(after now: Date) -> (label: String, course: Course)? {
        let cal = SchoolClock.calendar
        for offset in 1...14 {
            guard let day = cal.date(byAdding: .day, value: offset, to: now),
                  let first = courses(on: day).first else { continue }
            let label = offset == 1 ? "明天" : offset == 2 ? "后天" : SchoolClock.weekday(day)
            return (label, first)
        }
        return nil
    }

    /// 第几周；不在学期里返回 nil。
    func week(of day: Date) -> Int? {
        let parts = monday.split(separator: "-").compactMap { Int($0) }
        let cal = SchoolClock.calendar
        guard parts.count == 3,
              let first = cal.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2])),
              let days = cal.dateComponents([.day], from: first, to: cal.startOfDay(for: day)).day,
              days >= 0 else { return nil }
        let week = days / 7 + 1
        return week <= weeks ? week : nil
    }
}

/// 锁屏实时活动和灵动岛。全部内容放在 ContentState 里，换课时原地更新，系统会带过渡动画。
@available(iOS 16.1, *)
struct ClassActivityAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        var name: String
        var location: String
        var teacher: String
        var color: String
        var start: Date
        var end: Date
        var startText: String
        var endText: String
        var nextName: String?
        var nextStart: Date?
        var nextStartText: String?
        var remaining: Int
    }
}

@available(iOS 16.1, *)
extension WidgetSnapshot {
    /// 实时活动只挂有上下课时间的课；今天没有了就返回 nil，由 App 结束活动。
    func activityState(at now: Date) -> ClassActivityAttributes.ContentState? {
        let today = lessons(on: now).filter { $0.end > $0.start }
        let left = today.filter { $0.end > now }
        guard let lesson = left.first else { return nil }
        let after = today.first { $0.start >= lesson.end && $0 != lesson }
        let c = lesson.course
        return .init(
            name: c.name, location: c.location, teacher: c.teacher, color: c.color,
            start: lesson.start, end: lesson.end, startText: c.start, endText: c.end,
            nextName: after?.course.name, nextStart: after?.start, nextStartText: after?.course.start,
            remaining: left.count
        )
    }
}
