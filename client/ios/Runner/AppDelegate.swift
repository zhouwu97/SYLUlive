import Flutter
import Foundation
import UIKit
import UserNotifications
import WidgetKit

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  private var schoolSync: FlutterMethodChannel?
  private var stopSchoolWorker: (() -> Void)?
  private static let widgetChannel = "shenliyuan/widget"
  private static let appIconChannel = "app_icon"
  private static let deepLinkChannel = "shenliyuan/deeplink"
  private static let pushChannel = "shenliyuan/private_message_notifications"
  private static let maxThemePackageBytes = 48 * 1024 * 1024

  private var deepLinkChannelInstance: FlutterMethodChannel?
  private var pendingDeepLink: Any?
  private var themeImportGeneration: Int = 0
  private let themeImportQueue = DispatchQueue(label: "online.sylulive.theme.import", qos: .userInitiated)

  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    if let url = launchOptions?[.url] as? URL {
      handleIncomingURL(url)
    }
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  override func application(
    _ app: UIApplication,
    open url: URL,
    options: [UIApplication.OpenURLOptionsKey: Any] = [:]
  ) -> Bool {
    handleIncomingURL(url)
    return true
  }

  override func application(
    _ application: UIApplication,
    continue userActivity: NSUserActivity,
    restorationHandler: @escaping ([UIUserActivityRestoring]?) -> Void
  ) -> Bool {
    if userActivity.activityType == NSUserActivityTypeBrowsingWeb,
       let webpageURL = userActivity.webpageURL {
      handleIncomingURL(webpageURL)
      return true
    }
    return super.application(application, continue: userActivity, restorationHandler: restorationHandler)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    stopSchoolWorker?()
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    let messenger = engineBridge.applicationRegistrar.messenger()
    engineBridge.applicationRegistrar.register(CatSightingMapFactory(messenger: messenger),
                                               withId: "sylulive/cats/native_map")
    let channel = FlutterMethodChannel(name: "shenliyuan/school_sync", binaryMessenger: messenger)
    schoolSync = channel
    channel.setMethodCallHandler { call, result in
      guard call.method == "enable" else { result(FlutterMethodNotImplemented); return }
      let enabled = call.arguments as? Bool == true
      UIApplication.shared.setMinimumBackgroundFetchInterval(enabled ? 6 * 3600 : UIApplication.backgroundFetchIntervalNever)
      result(nil)
    }
    registerWidgetChannel(messenger)
    registerAppIconChannel(messenger)
    registerDeepLinkChannel(messenger)
    registerPushChannel(messenger)
    dispatchPendingDeepLink()
  }

  override func application(
    _ application: UIApplication,
    performFetchWithCompletionHandler completionHandler: @escaping (UIBackgroundFetchResult) -> Void
  ) {
    guard stopSchoolWorker == nil else { completionHandler(.noData); return }
    var worker: FlutterEngine?
    var finished = false
    func finish(_ value: UIBackgroundFetchResult) {
      guard !finished else { return }
      finished = true
      self.stopSchoolWorker = nil
      worker?.destroyContext()
      worker = nil
      completionHandler(value)
    }
    DispatchQueue.main.asyncAfter(deadline: .now() + 25) { finish(.failed) }
    if let channel = schoolSync {
      channel.invokeMethod("refresh", arguments: nil) { value in
        finish(value as? Bool == true ? .newData : .noData)
      }
      return
    }
    let engine = FlutterEngine(name: "school-sync", project: nil, allowHeadlessExecution: true)
    worker = engine
    stopSchoolWorker = { finish(.noData) }
    guard engine.run(withEntrypoint: "schoolSyncWorker") else { finish(.failed); return }
    GeneratedPluginRegistrant.register(with: engine)
    registerWidgetChannel(engine.binaryMessenger)
    let channel = FlutterMethodChannel(name: "shenliyuan/school_sync", binaryMessenger: engine.binaryMessenger)
    channel.setMethodCallHandler { call, result in
      guard call.method == "finished" else { result(FlutterMethodNotImplemented); return }
      result(nil)
      DispatchQueue.main.async { finish(call.arguments as? Bool == true ? .newData : .noData) }
    }
  }

  func handleIncomingURL(_ url: URL) {
    if url.isFileURL && url.pathExtension.lowercased() == "sltheme" {
      enqueueIncomingThemeFile(url)
      return
    }
    receiveDeepLink(url.absoluteString)
  }

  func receiveDeepLink(_ rawValue: String) {
    pendingDeepLink = rawValue
    dispatchPendingDeepLink()
  }

  private func enqueueIncomingThemeFile(_ url: URL) {
    themeImportGeneration += 1
    let generation = themeImportGeneration
    let eventId = "theme-\(UUID().uuidString)"
    themeImportQueue.async { [weak self] in
      guard let self else { return }
      let accessed = url.startAccessingSecurityScopedResource()
      defer {
        if accessed {
          url.stopAccessingSecurityScopedResource()
        }
      }
      let fm = FileManager.default
      let incomingDir = fm.temporaryDirectory.appendingPathComponent("incoming-theme", isDirectory: true)
      try? fm.createDirectory(at: incomingDir, withIntermediateDirectories: true)
      if let items = try? fm.contentsOfDirectory(at: incomingDir, includingPropertiesForKeys: nil) {
        for item in items {
          try? fm.removeItem(at: item)
        }
      }
      let dest = incomingDir.appendingPathComponent("\(eventId).sltheme")
      do {
        guard let input = InputStream(url: url) else {
          self.deliverIncomingThemeResult(generation: generation, eventId: eventId, path: nil, error: "permission_denied")
          return
        }
        guard let output = OutputStream(url: dest, append: false) else {
          self.deliverIncomingThemeResult(generation: generation, eventId: eventId, path: nil, error: "read_failed")
          return
        }
        input.open()
        output.open()
        defer {
          input.close()
          output.close()
        }
        var total = 0
        var buffer = [UInt8](repeating: 0, count: 16 * 1024)
        while true {
          let read = input.read(&buffer, maxLength: buffer.count)
          if read < 0 {
            try? fm.removeItem(at: dest)
            self.deliverIncomingThemeResult(generation: generation, eventId: eventId, path: nil, error: "read_failed")
            return
          }
          if read == 0 { break }
          total += read
          if total > Self.maxThemePackageBytes {
            try? fm.removeItem(at: dest)
            self.deliverIncomingThemeResult(generation: generation, eventId: eventId, path: nil, error: "theme_too_large")
            return
          }
          let completed = buffer.withUnsafeBufferPointer { ptr in
            let base = ptr.baseAddress!
            var offset = 0
            while offset < read {
              let written = output.write(base.advanced(by: offset), maxLength: read - offset)
              guard written > 0 else { return false }
              offset += written
            }
            return true
          }
          if !completed {
            try? fm.removeItem(at: dest)
            self.deliverIncomingThemeResult(generation: generation, eventId: eventId, path: nil, error: "read_failed")
            return
          }
        }
        self.deliverIncomingThemeResult(generation: generation, eventId: eventId, path: dest.path, error: nil)
      }
    }
  }

  private func deliverIncomingThemeResult(generation: Int, eventId: String, path: String?, error: String?) {
    DispatchQueue.main.async { [weak self] in
      guard let self else { return }
      if self.themeImportGeneration != generation {
        if let path {
          try? FileManager.default.removeItem(atPath: path)
        }
        return
      }
      var payload: [String: Any] = [
        "type": "theme_file",
        "id": eventId,
      ]
      if let path { payload["path"] = path }
      if let error { payload["error"] = error }
      self.pendingDeepLink = payload
      self.dispatchPendingDeepLink()
    }
  }

  private func registerWidgetChannel(_ messenger: FlutterBinaryMessenger) {
    FlutterMethodChannel(name: Self.widgetChannel, binaryMessenger: messenger)
      .setMethodCallHandler { [weak self] call, result in
        guard self != nil else {
          result(FlutterError(code: "APP_DELEGATE_GONE", message: nil, details: nil))
          return
        }
        guard call.method == "updateWidget" else {
          result(FlutterMethodNotImplemented)
          return
        }

        guard let arguments = call.arguments as? [String: Any] else {
          result(FlutterError(code: "INVALID_ARGUMENTS", message: "小组件同步参数无效", details: nil))
          return
        }
        guard let defaults = HomeWidgetSharedStore.open() else {
          result(FlutterError(
            code: "WIDGET_APP_GROUP_UNAVAILABLE",
            message: "小组件共享存储不可用，请使用主 App 与小组件均具有相同 App Group 权限的签名重新安装",
            details: nil
          ))
          return
        }
        HomeWidgetSharedStore.write(arguments, to: defaults)
        defaults.synchronize()
        if #available(iOS 14.0, *) {
          WidgetCenter.shared.reloadTimelines(ofKind: "CourseScheduleWidget")
          WidgetCenter.shared.reloadTimelines(ofKind: "ExamScheduleWidget")
        }
        result(nil)
      }
  }

  private func registerAppIconChannel(_ messenger: FlutterBinaryMessenger) {
    // 维护者备选源图合入前仅打包默认主图标（nil）。
    let bundledAlternateIcons: [String: String?] = [
      "default": nil,
    ]
    FlutterMethodChannel(name: Self.appIconChannel, binaryMessenger: messenger)
      .setMethodCallHandler { call, result in
        switch call.method {
        case "setDesired":
          let args = call.arguments as? [String: Any]
          let rawId = (args?["id"] as? String) ?? "default"
          let targetName = bundledAlternateIcons[rawId] ?? nil
          guard UIApplication.shared.supportsAlternateIcons else {
            result(nil)
            return
          }
          if UIApplication.shared.alternateIconName == targetName {
            result(nil)
            return
          }
          UIApplication.shared.setAlternateIconName(targetName) { error in
            if let error {
              result(FlutterError(code: "ICON_CHANGE_FAILED", message: error.localizedDescription, details: nil))
            } else {
              result(nil)
            }
          }
        case "current":
          let currentAlt = UIApplication.shared.alternateIconName
          let activeId = bundledAlternateIcons.first(where: { $0.value == currentAlt })?.key ?? "default"
          result([
            "activeId": activeId,
            "desiredId": activeId,
            "themed": false,
            "sdkInt": 0,
            "pinShortcutSupported": false,
          ])
        case "requestPinThemeShortcut":
          result([
            "status": "unsupported",
            "message": "iOS 不支持创建自定义桌面快捷方式",
          ])
        case "openShortcutPermissionSettings":
          result(false)
        default:
          result(FlutterMethodNotImplemented)
        }
      }
  }

  private func registerDeepLinkChannel(_ messenger: FlutterBinaryMessenger) {
    deepLinkChannelInstance = FlutterMethodChannel(
      name: Self.deepLinkChannel,
      binaryMessenger: messenger
    )
    deepLinkChannelInstance?.setMethodCallHandler { [weak self] call, result in
      guard let self else {
        result(FlutterError(code: "APP_DELEGATE_GONE", message: nil, details: nil))
        return
      }
      switch call.method {
      case "getPendingDeepLink":
        result(self.pendingDeepLink)
      case "ackPendingDeepLink":
        let acknowledged = (call.arguments as? [String: Any])?["link"] as? String
        if acknowledged == nil {
          self.pendingDeepLink = nil
        } else if let str = self.pendingDeepLink as? String, str == acknowledged {
          self.pendingDeepLink = nil
        } else if let map = self.pendingDeepLink as? [String: Any], (map["id"] as? String) == acknowledged {
          self.pendingDeepLink = nil
        }
        result(nil)
      default:
        result(FlutterMethodNotImplemented)
      }
    }
  }

  private func registerPushChannel(_ messenger: FlutterBinaryMessenger) {
    FlutterMethodChannel(name: Self.pushChannel, binaryMessenger: messenger)
      .setMethodCallHandler { call, result in
        switch call.method {
        case "setPushOptIn", "syncAlias", "clearAlias":
          // JPush alias/开关由 Dart 端 JPushClient 执行；此通道保留给现有
          // Android-first 调用方，避免 iOS 因通道缺失阻断推送登记。
          result(true)
        case "openAppNotificationSettings", "openNotificationChannelSettings":
          guard let settingsURL = URL(string: UIApplication.openSettingsURLString) else {
            result(false)
            return
          }
          UIApplication.shared.open(settingsURL) { opened in result(opened) }
        case "getPushDiagnostics":
          UNUserNotificationCenter.current().getNotificationSettings { settings in
            let status = settings.authorizationStatus
            var enabled = status == .authorized || status == .provisional
            if #available(iOS 14.0, *), status == .ephemeral {
              enabled = true
            }
            result([
              "notificationsEnabled": enabled,
              "privateMessageChannelExists": true,
              "privateMessageChannelBlocked": false,
            ])
          }
        default:
          result(FlutterMethodNotImplemented)
        }
      }
  }

  private func dispatchPendingDeepLink() {
    guard let pendingDeepLink else { return }
    deepLinkChannelInstance?.invokeMethod("onDeepLink", arguments: pendingDeepLink)
  }
}
