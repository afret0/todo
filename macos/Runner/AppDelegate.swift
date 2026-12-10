import Cocoa
import FlutterMacOS

@main
class AppDelegate: FlutterAppDelegate {
  private weak var previewWindow: NSWindow?

  override func applicationDidFinishLaunching(_ notification: Notification) {
    if let controller = mainWindow()?.contentViewController as? FlutterViewController {
      let previewChannel = FlutterMethodChannel(
        name: "todo/preview_window",
        binaryMessenger: controller.engine.binaryMessenger)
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
          self.previewWindow = nil
          result(nil)
        default:
          result(FlutterMethodNotImplemented)
        }
      }
    }
    super.applicationDidFinishLaunching(notification)
  }

  private func mainWindow() -> NSWindow? {
    return NSApp.windows.first(where: {
      $0.contentViewController is FlutterViewController && $0 !== previewWindow
    })
  }

  private func findPreviewWindow() -> NSWindow? {
    if let tracked = previewWindow { return tracked }
    let main = mainWindow()
    return NSApp.windows.first(where: {
      $0.contentViewController is FlutterViewController && $0 !== main
    })
  }

  private func configurePreviewWindow(_ args: [String: Any]) {
    guard let window = findPreviewWindow() else { return }
    previewWindow = window
    window.isRestorable = false
    if let title = args["title"] as? String { window.title = title }
    window.minSize = NSSize(width: 320, height: 240)
    if let width = (args["width"] as? NSNumber)?.doubleValue,
      let height = (args["height"] as? NSNumber)?.doubleValue {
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
