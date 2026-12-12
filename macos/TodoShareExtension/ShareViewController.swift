import Cocoa
import UniformTypeIdentifiers

class ShareViewController: NSViewController {
  private static let handoffPasteboardName = NSPasteboard.Name("com.afreto.todo.share")
  private static let handoffType = NSPasteboard.PasteboardType("com.afreto.todo.shared-images")

  override func loadView() {
    view = NSView(frame: NSRect(x: 0, y: 0, width: 1, height: 1))
  }

  override func viewDidLoad() {
    super.viewDidLoad()
    let providers = (extensionContext?.inputItems as? [NSExtensionItem])?
      .flatMap { $0.attachments ?? [] } ?? []
    let imageProviders = providers.filter {
      $0.hasItemConformingToTypeIdentifier(UTType.image.identifier)
    }
    guard !imageProviders.isEmpty else {
      NSLog("skip, 共享内容无图片, providers: \(providers.count)")
      extensionContext?.cancelRequest(withError: NSError(domain: "com.afreto.todo.share", code: 1))
      return
    }
    Task {
      var entries: [[String: Any]] = []
      for provider in imageProviders {
        do {
          let entry: [String: Any] = try await withCheckedThrowingContinuation { continuation in
            _ = provider.loadFileRepresentation(forTypeIdentifier: UTType.image.identifier) { url, error in
              if let error = error {
                continuation.resume(throwing: error)
                return
              }
              guard let url = url else {
                continuation.resume(throwing: NSError(domain: "com.afreto.todo.share", code: 3))
                return
              }
              do {
                let data = try Data(contentsOf: url)
                continuation.resume(returning: ["name": Self.itemName(provider, url: url), "data": data])
              } catch {
                continuation.resume(throwing: error)
              }
            }
          }
          entries.append(entry)
        } catch {
          NSLog("fail, 读取共享图片失败, err: \(error)")
        }
      }
      await MainActor.run {
        self.finish(entries: entries)
      }
    }
  }

  private func finish(entries: [[String: Any]]) {
    guard !entries.isEmpty else {
      extensionContext?.cancelRequest(withError: NSError(domain: "com.afreto.todo.share", code: 2))
      return
    }
    let pasteboard = NSPasteboard(name: Self.handoffPasteboardName)
    pasteboard.clearContents()
    pasteboard.setPropertyList(entries, forType: Self.handoffType)
    if let url = URL(string: "afreto-todo://share") {
      NSWorkspace.shared.open(url)
    }
    extensionContext?.completeRequest(returningItems: [])
  }

  private static func itemName(_ provider: NSItemProvider, url: URL) -> String {
    let ext = url.pathExtension.isEmpty ? "png" : url.pathExtension
    let suggested = provider.suggestedName ?? "分享图片-\(Int(Date().timeIntervalSince1970))"
    if suggested.lowercased().hasSuffix(".\(ext.lowercased())") {
      return suggested
    }
    return "\(suggested).\(ext)"
  }
}
