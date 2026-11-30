import Cocoa
import FlutterMacOS

@main
class AppDelegate: FlutterAppDelegate {
  override func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
    return true
  }

  override func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool {
    return true
  }

  // Open With ADB UI, double-click an .apk, or files dropped on the Dock icon.
  // spec/features/context-menu.md
  override func application(_ application: NSApplication, open urls: [URL]) {
    super.application(application, open: urls)
    IncomingFiles.shared.deliver(action: "open", urls: urls)
  }
}

/// Hands files from Finder to Dart over the `adb_ui/incoming` channel, keeping those that
/// arrive before Flutter is ready. Also the provider of the Finder Quick Actions (NSServices
/// in Info.plist). See spec/features/context-menu.md.
class IncomingFiles: NSObject {
  static let shared = IncomingFiles()

  private var channel: FlutterMethodChannel?
  private var pending: [[String: Any]] = []
  private var ready = false

  func attach(to controller: FlutterViewController) {
    let channel = FlutterMethodChannel(name: "adb_ui/incoming", binaryMessenger: controller.engine.binaryMessenger)
    channel.setMethodCallHandler { [weak self] call, result in
      guard let self = self else { return }
      if call.method == "ready" {
        self.ready = true
        result(self.pending)
        self.pending.removeAll()
      } else {
        result(FlutterMethodNotImplemented)
      }
    }
    self.channel = channel
    NSApp.servicesProvider = self
    NSUpdateDynamicServices()
  }

  func deliver(action: String, urls: [URL]) {
    let paths = urls.filter { $0.isFileURL }.map { $0.path }
    if paths.isEmpty { return }
    let request: [String: Any] = ["action": action, "paths": paths]
    if ready, let channel = channel {
      channel.invokeMethod("files", arguments: request)
    } else {
      pending.append(request)
    }
  }

  private func urls(from pboard: NSPasteboard) -> [URL] {
    return pboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
  }

  // NSMessage installApk in Info.plist.
  @objc func installApk(_ pboard: NSPasteboard, userData: String?, error: AutoreleasingUnsafeMutablePointer<NSString>) {
    deliver(action: "install", urls: urls(from: pboard))
  }

  // NSMessage sendFiles in Info.plist.
  @objc func sendFiles(_ pboard: NSPasteboard, userData: String?, error: AutoreleasingUnsafeMutablePointer<NSString>) {
    deliver(action: "send", urls: urls(from: pboard))
  }
}
