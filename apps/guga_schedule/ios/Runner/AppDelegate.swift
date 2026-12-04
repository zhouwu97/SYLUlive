import ActivityKit
import Flutter
import EventKit
import UIKit
import WebKit
import UserNotifications
import WidgetKit

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
    var navigation: FlutterMethodChannel?
    private let reminderDelegate = ReminderNotificationDelegate()
    private let calendar = CalendarSync()

    func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
        GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
        UNUserNotificationCenter.current().delegate = reminderDelegate
        reminderDelegate.openTimetable = { [weak self] in
            self?.navigation?.invokeMethod("timetable", arguments: nil)
        }
        guard let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "GugaTimetable") else { return }
        let messenger = registrar.messenger()
        navigation = FlutterMethodChannel(name: "guga/navigation", binaryMessenger: messenger)
        registrar.register(SchoolViewFactory(messenger), withId: "guga/school")
        FlutterMethodChannel(name: "guga/platform", binaryMessenger: messenger)
            .setMethodCallHandler { [calendar = self.calendar] call, result in
                let center = UNUserNotificationCenter.current()
                func finish(_ value: Any?) { DispatchQueue.main.async { result(value) } }
                switch call.method {
                case "calendarSync":
                    calendar.handle(call.arguments as? [String: Any] ?? [:], finish)
                case "permission":
                    center.getNotificationSettings { finish([.authorized, .provisional].contains($0.authorizationStatus)) }
                case "requestPermission":
                    center.requestAuthorization(options: [.alert, .sound]) { allowed, _ in finish(allowed) }
                case "notificationSettings":
                    if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
                    result(nil)
                case "forgetProfile":
                    if #available(iOS 17.0, *), let text = call.arguments as? String, let id = UUID(uuidString: text) {
                        WKWebsiteDataStore.remove(forIdentifier: id) { error in
                            finish(error == nil ? nil : FlutterError(code:"profile",message:"学校会话清理失败",details:nil))
                        }
                    } else { result(nil) }
                case "project":
                    guard let json = call.arguments as? String, let data = json.data(using: .utf8),
                          let snapshot = try? JSONDecoder().decode(WidgetSnapshot.self, from:data),
                          let defaults = UserDefaults(suiteName: WidgetSnapshot.group) else {
                        result(FlutterError(code:"snapshot",message:"课表投影无效",details:nil)); return
                    }
                    defaults.set(data, forKey:"schedule")
                    if #available(iOS 14.0, *) { WidgetCenter.shared.reloadAllTimelines() }
                    if #available(iOS 16.2, *) { ClassActivity.sync(snapshot) }
                    center.getPendingNotificationRequests { existing in
                        center.removePendingNotificationRequests(withIdentifiers:existing.map(\.identifier).filter { $0.hasPrefix("guga.") })
                        let group = DispatchGroup()
                        let lock = NSLock()
                        var failed = false
                        for (index, reminder) in snapshot.reminders.prefix(64).enumerated() {
                            let delay = Date(timeIntervalSince1970:reminder.time / 1000).timeIntervalSinceNow
                            guard delay > 0 else { continue }
                            let content = UNMutableNotificationContent()
                            content.title=reminder.title; content.body=reminder.body; content.sound = .default
                            let trigger = UNTimeIntervalNotificationTrigger(timeInterval:max(1,delay),repeats:false)
                            group.enter()
                            center.add(UNNotificationRequest(identifier:"guga.\(index)",content:content,trigger:trigger)) { error in
                                if error != nil { lock.lock(); failed=true; lock.unlock() }
                                group.leave()
                            }
                        }
                        group.notify(queue:.main) {
                            result(failed ? FlutterError(code:"schedule",message:"系统未接受部分提醒",details:nil) : nil)
                        }
                    }
                case "liveActivity":
                    if #available(iOS 16.2, *) { result(ActivityAuthorizationInfo().areActivitiesEnabled) } else { result(false) }
                case "exact": result(true)
                case "pinWidget": result(false)
                default: result(FlutterMethodNotImplemented)
                }
            }
    }
}

/// 锁屏实时活动：只在 App 前台时开始和更新（App 每次回到前台或课表变化都会调用 project）。
/// 同一时间只保留一个活动，换到下一节课时原地更新，灵动岛和锁屏会带过渡动画。
@available(iOS 16.2, *)
private enum ClassActivity {
    static func sync(_ snapshot: WidgetSnapshot) {
        let now = Date()
        let live = Activity<ClassActivityAttributes>.activities.filter {
            $0.activityState == .active || $0.activityState == .stale
        }
        guard snapshot.keepAlive, let state = snapshot.activityState(at: now) else {
            Task { for activity in live { await activity.end(nil, dismissalPolicy: .immediate) } }
            return
        }
        // 系统在 staleDate 重新渲染一次：还没上课时定在上课时刻，上课中定在下课时刻。
        let content = ActivityContent(state: state, staleDate: now < state.start ? state.start : state.end)
        Task {
            guard let current = live.first else {
                // 后台调用或用户在系统设置里关了实时活动时系统会拒绝，等下次回到前台再试。
                _ = try? Activity.request(attributes: ClassActivityAttributes(), content: content, pushType: nil)
                return
            }
            for extra in live.dropFirst() { await extra.end(nil, dismissalPolicy: .immediate) }
            if current.content.state != state || current.content.staleDate != content.staleDate {
                await current.update(content)
            }
        }
    }
}

private final class CalendarSync {
    private struct Registry: Codable {
        let calendar: String
        var events: [String: String]
    }

    private let store = EKEventStore()
    private var file: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("guga-calendar-events.json")
    }

    private var allowed: Bool {
        let status = EKEventStore.authorizationStatus(for: .event)
        if #available(iOS 17.0, *) { return status == .fullAccess }
        return status == .authorized
    }

    func handle(_ args: [String: Any], _ finish: @escaping (Any?) -> Void) {
        let action = args["action"] as? String
        if action == "permission" {
            if allowed { finish(true); return }
            if #available(iOS 17.0, *) {
                store.requestFullAccessToEvents { granted, _ in finish(granted) }
            } else {
                store.requestAccess(to: .event) { granted, _ in finish(granted) }
            }
            return
        }
        guard allowed else {
            finish(FlutterError(code: "calendar_permission", message: "日历权限已关闭", details: nil))
            return
        }
        do {
            let reg = FileManager.default.fileExists(atPath: file.path)
                ? try JSONDecoder().decode(Registry.self, from: Data(contentsOf: file))
                : nil
            let id = args["id"] as? String
            let owned = reg?.calendar == id ? id.flatMap { store.calendar(withIdentifier: $0) } : nil
            switch action {
            case "snapshot":
                let fields = owned.map { calendar in
                    (reg?.events ?? [:]).compactMapValues { identifier -> [String: Any]? in
                        guard let event = store.event(withIdentifier: identifier),
                              event.calendar.calendarIdentifier == calendar.calendarIdentifier else { return nil }
                        return [
                            "title": event.title ?? "",
                            "location": event.location ?? "",
                            "teacher": event.notes ?? "",
                            "start": Int64((event.startDate.timeIntervalSince1970 * 1000).rounded()),
                            "end": Int64((event.endDate.timeIntervalSince1970 * 1000).rounded()),
                            "hasAlarm": event.hasAlarms,
                        ]
                    }
                } ?? [:]
                finish(["id": owned?.calendarIdentifier as Any? ?? NSNull(), "events": fields])
            case "apply":
                guard let calendar = try (owned ?? createCalendar()) else {
                    let permitted = allowed
                    finish(FlutterError(
                        code: permitted ? "calendar_source" : "calendar_permission",
                        message: permitted ? "系统没有可创建课表日历的账户" : "日历权限已关闭",
                        details: nil
                    ))
                    return
                }
                do {
                    try apply(args, to: calendar, known: owned == nil ? [:] : reg?.events ?? [:])
                } catch {
                    let createdId = owned == nil ? calendar.calendarIdentifier : nil
                    store.reset()
                    if let createdId = createdId, let created = store.calendar(withIdentifier: createdId) {
                        try? store.removeCalendar(created, commit: true)
                    }
                    throw error
                }
                finish(calendar.calendarIdentifier)
            case "remove":
                if let owned = owned { try store.removeCalendar(owned, commit: true) }
                if let reg = reg, reg.calendar == id { try FileManager.default.removeItem(at: file) }
                finish(nil)
            default: finish(FlutterMethodNotImplemented)
            }
        } catch {
            finish(FlutterError(
                code: allowed ? "calendar" : "calendar_permission", message: "系统日历同步失败", details: nil
            ))
        }
    }

    private func createCalendar() throws -> EKCalendar? {
        let sources = store.sources
        var candidates = sources.filter { $0.sourceType == .local }
        candidates += sources.filter { $0.sourceType == .calDAV && $0.title == "iCloud" }
        if let fallback = store.defaultCalendarForNewEvents?.source {
            candidates.append(fallback)
        }

        // 保存失败后重置 EventKit，下一次用标识重新取得来源。
        let identifiers = candidates.map(\.sourceIdentifier)
        var tried = Set<String>()
        for identifier in identifiers {
            guard tried.insert(identifier).inserted,
                  let source = store.source(withIdentifier: identifier) else { continue }
            let calendar = EKCalendar(for: .event, eventStore: store)
            calendar.title = "咕嘎课程表"
            calendar.source = source
            calendar.cgColor = UIColor.systemBlue.cgColor
            do {
                try store.saveCalendar(calendar, commit: true)
            } catch {
                store.reset()
                continue
            }
            if calendar.allowsContentModifications { return calendar }
            try store.removeCalendar(calendar, commit: true)
        }
        return nil
    }

    private func apply(_ args: [String: Any], to calendar: EKCalendar, known: [String: String]) throws {
        var registry = Registry(calendar: calendar.calendarIdentifier, events: known)
        func event(_ key: String) -> EKEvent? {
            guard let identifier = known[key], let event = store.event(withIdentifier: identifier),
                  event.calendar.calendarIdentifier == calendar.calendarIdentifier else { return nil }
            return event
        }
        for key in args["delete"] as? [String] ?? [] {
            if let old = event(key) { try store.remove(old, span: .thisEvent, commit: false) }
            registry.events.removeValue(forKey: key)
        }
        var updated: [String: EKEvent] = [:]
        for (key, data) in args["upsert"] as? [String: [String: Any]] ?? [:] {
            guard let start = data["start"] as? NSNumber, let end = data["end"] as? NSNumber else { continue }
            let item = event(key) ?? EKEvent(eventStore: store)
            item.calendar = calendar
            item.title = data["title"] as? String
            item.location = data["location"] as? String
            item.notes = data["teacher"] as? String
            item.timeZone = TimeZone(identifier: "Asia/Shanghai")
            item.startDate = Date(timeIntervalSince1970: start.doubleValue / 1000)
            item.endDate = Date(timeIntervalSince1970: end.doubleValue / 1000)
            item.alarms = nil
            try store.save(item, span: .thisEvent, commit: false)
            updated[key] = item
        }
        try store.commit()
        for (key, item) in updated { registry.events[key] = item.eventIdentifier }
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(registry).write(to: file, options: .atomic)
    }
}

private final class ReminderNotificationDelegate: NSObject, UNUserNotificationCenterDelegate {
    var openTimetable: (() -> Void)?

    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                withCompletionHandler completion: @escaping (UNNotificationPresentationOptions) -> Void) {
        if #available(iOS 14.0, *) {
            completion([.banner, .list, .sound])
        } else {
            completion([.alert, .sound])
        }
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                withCompletionHandler completion: @escaping () -> Void) {
        DispatchQueue.main.async {
            self.openTimetable?()
            completion()
        }
    }
}

final class SchoolViewFactory: NSObject, FlutterPlatformViewFactory {
    let messenger: FlutterBinaryMessenger
    init(_ messenger: FlutterBinaryMessenger) { self.messenger = messenger }
    func createArgsCodec() -> FlutterMessageCodec & NSObjectProtocol { FlutterStandardMessageCodec.sharedInstance() }
    func create(withFrame frame: CGRect, viewIdentifier viewId: Int64, arguments args: Any?) -> FlutterPlatformView {
        SchoolBrowser(frame:frame, id:viewId, args:args as? [String:Any] ?? [:], messenger:messenger)
    }
}

final class SchoolBrowser: NSObject, FlutterPlatformView, WKNavigationDelegate {
    let web: WKWebView
    let channel: FlutterMethodChannel
    var origins: Set<String>
    let capture: Set<String>
    let askOrigins: Bool
    var pendingOrigin: URL?
    let redirect, target, prepare: String?
    let entry: URL?
    init(frame:CGRect,id:Int64,args:[String:Any],messenger:FlutterBinaryMessenger) {
        origins = Set(args["origins"] as? [String] ?? [])
        capture = Set(args["captureOrigins"] as? [String] ?? [])
        askOrigins = args["askOrigins"] as? Bool == true
        redirect = args["redirectUrl"] as? String
        target = args["targetUrl"] as? String
        prepare = args["prepareUrl"] as? String
        entry = URL(string:args["url"] as? String ?? "")
        let config = WKWebViewConfiguration()
        if #available(iOS 17.0, *), let id = UUID(uuidString:args["profile"] as? String ?? "") {
            config.websiteDataStore = WKWebsiteDataStore(forIdentifier:id)
        } else { config.websiteDataStore = .nonPersistent() }
        web = WKWebView(frame:frame, configuration:config)
        channel = FlutterMethodChannel(name:"guga/school/\(id)",binaryMessenger:messenger)
        super.init()
        web.navigationDelegate=self
        channel.setMethodCallHandler { [weak self] call,result in
            guard let self = self else { result(nil); return }
            switch call.method {
            case "origin": result(self.origin(self.web.url))
            case "start": if self.askOrigins { self.load() }; result(nil)
            case "allowOrigin":
                guard self.askOrigins, let url = self.pendingOrigin, let approved = self.origin(url),
                      approved == call.arguments as? String else { result(false); return }
                self.pendingOrigin = nil
                self.origins.insert(approved)
                self.web.load(URLRequest(url: url))
                result(true)
            case "back": let can = self.web.canGoBack; if can { self.web.goBack() }; result(can)
            case "reload": self.load(); result(nil)
            case "evaluate":
                guard let current = self.origin(self.web.url), self.capture.contains(current), let script = call.arguments as? String else {
                    result(FlutterError(code:"origin",message:"请先进入学校课表页面",details:nil)); return
                }
                self.web.evaluateJavaScript(script) { value,error in
                    if error != nil { result(FlutterError(code:"page",message:"学校页面已变化",details:nil)) }
                    else if let value = value as? String { result(value) }
                    else if let value = value as? NSNumber { result(value.stringValue) }
                    else { result(nil) }
                }
            default: result(FlutterMethodNotImplemented)
            }
        }
        if !askOrigins { load() }
    }
    func view() -> UIView { web }
    func origin(_ url:URL?) -> String? {
        guard let url = url, let scheme = url.scheme?.lowercased(), ["http","https"].contains(scheme),
              let host = url.host?.lowercased(), !host.isEmpty, url.user == nil, url.password == nil else { return nil }
        let port = url.port.flatMap { $0 == (scheme == "https" ? 443 : 80) ? nil : String($0) }
        return scheme + "://" + host + (port.map { ":" + $0 } ?? "")
    }
    func allowed(_ url:URL?) -> Bool { origin(url).map { origins.contains($0) } ?? false }
    func load() { if allowed(entry), let url = entry { web.load(URLRequest(url:url)) } }
    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        let url = action.request.url
        let inlineFrame = action.targetFrame?.isMainFrame == false &&
            (url?.absoluteString == "about:blank" || url?.absoluteString == "about:srcdoc")
        let ok = inlineFrame || allowed(url)
        decisionHandler(ok ? .allow : .cancel)
        if !ok && action.targetFrame?.isMainFrame == true {
            guard askOrigins else {
                channel.invokeMethod("error", arguments: "当前链接超出此学校登记的认证域名")
                return
            }
            guard let url = url, let target = origin(url), target.hasPrefix("https://") else {
                channel.invokeMethod("error", arguments: "教务认证跳转只支持 HTTPS 链接")
                return
            }
            guard action.request.httpMethod == "GET" else {
                channel.invokeMethod("error", arguments: "无法打开跨域教务认证请求，请返回学校登录页重试")
                return
            }
            guard pendingOrigin == nil else { return }
            pendingOrigin = url
            channel.invokeMethod("askOrigin", arguments: ["origin": target, "url": url.absoluteString]) { [weak self] _ in
                if self?.pendingOrigin == url { self?.pendingOrigin = nil }
            }
        }
    }
    func webView(_ webView:WKWebView,didStartProvisionalNavigation navigation:WKNavigation!) {
        pendingOrigin = nil
        channel.invokeMethod("loading",arguments:nil)
    }
    func webView(_ webView:WKWebView,didFinish navigation:WKNavigation!) { let current = webView.url?.absoluteString ?? ""
        var next: String?
        if let redirect = redirect, current.hasPrefix(redirect), current != target { next = target }
        else if let target = target, current.hasPrefix(target) { next = prepare }
        if let next = next, let url = URL(string:next), allowed(url) { webView.load(URLRequest(url:url)) }
        else { channel.invokeMethod("page",arguments:origin(webView.url)) }
    }
    func webView(_ webView:WKWebView,didFailProvisionalNavigation navigation:WKNavigation!,withError error:Error) {
        reportPageLoadFailure(error)
    }
    func webView(_ webView:WKWebView,didFail navigation:WKNavigation!,withError error:Error) {
        reportPageLoadFailure(error)
    }
    private func reportPageLoadFailure(_ error: Error) {
        let failure = error as NSError
        if failure.domain == NSURLErrorDomain && failure.code == NSURLErrorCancelled { return }
        let connectivity = failure.domain == NSURLErrorDomain &&
            [NSURLErrorTimedOut, NSURLErrorCannotFindHost, NSURLErrorDNSLookupFailed,
             NSURLErrorCannotConnectToHost].contains(failure.code)
        channel.invokeMethod("pageLoadError", arguments: connectivity)
    }
    deinit { channel.setMethodCallHandler(nil); web.stopLoading() }
}
