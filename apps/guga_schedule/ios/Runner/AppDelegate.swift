import Flutter
import UIKit
import WebKit
import UserNotifications
import WidgetKit

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
    var navigation: FlutterMethodChannel?
    private let reminderDelegate = ReminderNotificationDelegate()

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
            .setMethodCallHandler { call, result in
                let center = UNUserNotificationCenter.current()
                func finish(_ value: Any?) { DispatchQueue.main.async { result(value) } }
                switch call.method {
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
                    if #available(iOS 14.0, *) { WidgetCenter.shared.reloadTimelines(ofKind:"GugaCourseWidget") }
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
                case "exact": result(true)
                case "pinWidget": result(false)
                default: result(FlutterMethodNotImplemented)
                }
            }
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
