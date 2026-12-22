import Cocoa
import FlutterMacOS
import desktop_multi_window

@main
class AppDelegate: FlutterAppDelegate {
  private weak var previewWindow: NSWindow?
  private var shareChannel: FlutterMethodChannel?
  private var previewChannel: FlutterMethodChannel?
  private var previewObservers: [NSObjectProtocol] = []
  private var previewBoundsTimer: Timer?
  private var backgroundActivity: NSObjectProtocol?

  private static let handoffPasteboard = NSPasteboard(
    name: NSPasteboard.Name("com.afreto.todo.share"))
  private static let handoffType = NSPasteboard.PasteboardType("com.afreto.todo.shared-images")

  override func applicationDidFinishLaunching(_ notification: Notification) {
    backgroundActivity = ProcessInfo.processInfo.beginActivity(
      options: .userInitiatedAllowingIdleSystemSleep,
      reason: "后台同步与更新下载需保持运行, 禁用 App Nap")
    if let controller = mainFlutterWindow?.contentViewController as? FlutterViewController {
      let shareChannel = FlutterMethodChannel(
        name: "todo/share",
        binaryMessenger: controller.engine.binaryMessenger)
      self.shareChannel = shareChannel
      shareChannel.setMethodCallHandler { call, result in
        if call.method == "takePending" {
          result(Self.takeSharedImages())
          return
        }
        result(FlutterMethodNotImplemented)
      }
      let previewChannel = FlutterMethodChannel(
        name: "todo/preview_window",
        binaryMessenger: controller.engine.binaryMessenger)
      self.previewChannel = previewChannel
      previewChannel.setMethodCallHandler { [weak self] call, result in
        guard let self = self else {
          result(nil)
          return
        }
        switch call.method {
        case "configure":
          self.configurePreviewWindow(call.arguments as? [String: Any] ?? [:])
          result(nil)
        case "close":
          self.previewWindow?.close()
          result(nil)
        default:
          result(FlutterMethodNotImplemented)
        }
      }
      FlutterMultiWindowPlugin.setOnWindowCreatedCallback { [weak self] controller in
        let window = controller.view.window
          ?? NSApp.windows.first(where: { $0.contentViewController === controller })
        guard let window = window else {
          NSLog("fail, 预览窗创建回调拿不到窗口")
          return
        }
        self?.trackPreviewWindow(window)
      }
    }
    super.applicationDidFinishLaunching(notification)
  }

  override func application(_ application: NSApplication, open urls: [URL]) {
    if urls.contains(where: { $0.scheme == "afreto-todo" }) {
      shareChannel?.invokeMethod("pending", arguments: nil)
    }
    super.application(application, open: urls)
  }

  private static func takeSharedImages() -> [[String: Any]] {
    guard let entries = handoffPasteboard.propertyList(forType: handoffType) as? [[String: Any]]
    else {
      return []
    }
    handoffPasteboard.clearContents()
    var items: [[String: Any]] = []
    for entry in entries {
      guard let name = entry["name"] as? String, let data = entry["data"] as? Data else {
        NSLog("skip, 共享交接条目缺 name 或 data")
        continue
      }
      items.append(["name": name, "bytes": FlutterStandardTypedData(bytes: data)])
    }
    return items
  }

  private func trackPreviewWindow(_ window: NSWindow) {
    if previewWindow === window { return }
    untrackPreviewWindow()
    previewWindow = window
    window.isRestorable = false
    let center = NotificationCenter.default
    previewObservers.append(
      center.addObserver(
        forName: NSWindow.willCloseNotification, object: window, queue: .main
      ) { [weak self] _ in
        self?.reportPreviewBounds()
        self?.untrackPreviewWindow()
      })
    for name in [NSWindow.didMoveNotification, NSWindow.didResizeNotification] {
      previewObservers.append(
        center.addObserver(forName: name, object: window, queue: .main) { [weak self] _ in
          self?.schedulePreviewBoundsReport()
        })
    }
  }

  private func untrackPreviewWindow() {
    let center = NotificationCenter.default
    for observer in previewObservers { center.removeObserver(observer) }
    previewObservers = []
    previewBoundsTimer?.invalidate()
    previewBoundsTimer = nil
    previewWindow = nil
  }

  private func schedulePreviewBoundsReport() {
    previewBoundsTimer?.invalidate()
    previewBoundsTimer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: false) {
      [weak self] _ in
      self?.reportPreviewBounds()
    }
  }

  private func reportPreviewBounds() {
    guard let window = previewWindow, window.isVisible, !window.isMiniaturized else { return }
    let frame = window.frame
    guard frame.width > 0, frame.height > 0 else { return }
    previewChannel?.invokeMethod(
      "bounds",
      arguments: [
        "x": frame.minX, "y": frame.minY,
        "width": frame.width, "height": frame.height,
      ])
  }

  private func findPreviewWindow() -> NSWindow? {
    if let tracked = previewWindow { return tracked }
    return NSApp.windows.first(where: {
      $0.contentViewController is FlutterViewController && $0 !== mainFlutterWindow
    })
  }

  private func configurePreviewWindow(_ args: [String: Any]) {
    guard let window = findPreviewWindow() else {
      NSLog("fail, 配置预览窗找不到窗口, args: \(args)")
      return
    }
    trackPreviewWindow(window)
    if let title = args["title"] as? String { window.title = title }
    window.minSize = NSSize(width: 320, height: 240)
    let width = (args["width"] as? NSNumber)?.doubleValue
    let height = (args["height"] as? NSNumber)?.doubleValue
    if let x = (args["x"] as? NSNumber)?.doubleValue,
      let y = (args["y"] as? NSNumber)?.doubleValue,
      let width = width,
      let height = height {
      let restored = NSRect(x: x, y: y, width: width, height: height)
      if NSScreen.screens.contains(where: { $0.visibleFrame.intersects(restored) }) {
        window.setFrame(restored, display: false)
        return
      }
      NSLog("skip, 已存预览窗位置完全离屏回居中, x: \(x), y: \(y)")
    }
    if let width = width, let height = height {
      window.setContentSize(NSSize(width: width, height: height))
    }
    if let visible = (window.screen ?? NSScreen.main)?.visibleFrame {
      let frame = window.frame
      window.setFrameOrigin(
        NSPoint(x: visible.midX - frame.width / 2, y: visible.midY - frame.height / 2))
    } else {
      window.center()
    }
  }

  override func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
    return true
  }

  override func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool {
    return true
  }
}
