import Cocoa
import FlutterMacOS

class MainFlutterWindow: NSWindow {
  override func awakeFromNib() {
    let flutterViewController = FlutterViewController()
    let windowFrame = self.frame
    self.contentViewController = flutterViewController
    self.setFrame(windowFrame, display: true)

    RegisterGeneratedPlugins(registry: flutterViewController)

    let fileChannel = FlutterMethodChannel(
      name: "todo/file",
      binaryMessenger: flutterViewController.engine.binaryMessenger)
    fileChannel.setMethodCallHandler { call, result in
      if call.method == "open" {
        guard let args = call.arguments as? [String: Any],
          let path = args["path"] as? String
        else {
          result(FlutterError(code: "bad_args", message: "path required", details: nil))
          return
        }
        let ok = NSWorkspace.shared.open(URL(fileURLWithPath: path))
        if ok {
          result(nil)
        } else {
          result(FlutterError(code: "open_failed", message: "NSWorkspace.open failed", details: nil))
        }
      } else {
        result(FlutterMethodNotImplemented)
      }
    }

    super.awakeFromNib()
  }
}
