import Foundation

struct WidgetSnapshot: Decodable {
    static let group = "group.app.guga.schedule"
    let name: String
    let days: [String:[String]]
    let reminders: [Reminder]
    struct Reminder: Decodable {
        let time: Double
        let title: String
        let body: String
    }
    static func read() -> WidgetSnapshot? {
        guard let data = UserDefaults(suiteName:group)?.data(forKey:"schedule") else { return nil }
        return try? JSONDecoder().decode(Self.self,from:data)
    }
}
