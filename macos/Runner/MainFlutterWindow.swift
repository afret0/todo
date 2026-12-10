import Cocoa
import FlutterMacOS

class MainFlutterWindow: NSWindow {
  private var pasteKeyMonitor: Any?
  private var commandSeenInEventStream = false
  private var pasteChannel: FlutterMethodChannel?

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

    pasteChannel = FlutterMethodChannel(
      name: "todo/synthetic_paste",
      binaryMessenger: flutterViewController.engine.binaryMessenger)
    pasteKeyMonitor = NSEvent.addLocalMonitorForEvents(
      matching: [.keyDown, .keyUp, .flagsChanged]
    ) { [weak self] event in
      guard let self = self else { return event }
      guard event.window === self else { return event }
      if event.type == .flagsChanged {
        self.commandSeenInEventStream = event.modifierFlags.contains(.command)
        return event
      }
      let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
      guard flags.contains(.command),
        !flags.contains(.control), !flags.contains(.option),
        let key = event.charactersIgnoringModifiers?.lowercased(),
        key == "v" || key == "a" || key == "c" || key == "x" || key == "z",
        !self.commandSeenInEventStream
      else { return event }
      if event.type == .keyDown {
        let method: String
        switch key {
        case "v": method = "paste"
        case "a": method = "selectAll"
        case "c": method = "copy"
        case "x": method = "cut"
        default: method = flags.contains(.shift) ? "redo" : "undo"
        }
        NSLog("todo: synthetic Cmd+\(key.uppercased()) intercepted, dispatching \(method)")
        self.pasteChannel?.invokeMethod(method, arguments: nil)
      }
      return nil
    }

    super.awakeFromNib()
  }

  deinit {
    if let monitor = pasteKeyMonitor {
      NSEvent.removeMonitor(monitor)
    }
  }
}
