import CFNetwork
import Cocoa
import FlutterMacOS

@main
class AppDelegate: FlutterAppDelegate {
  private var pendingDirectoryResult: FlutterResult?
  private var securityScopedURLs: [String: [URL]] = [:]

  override func applicationDidFinishLaunching(_ notification: Notification) {
    if let controller = mainFlutterWindow?.contentViewController as? FlutterViewController {
      let channel = FlutterMethodChannel(
        name: "venera/method_channel",
        binaryMessenger: controller.engine.binaryMessenger
      )
      channel.setMethodCallHandler { [weak self] call, result in
        guard let self else { result(FlutterError(code: "UNAVAILABLE", message: "App delegate unavailable", details: nil)); return }
        switch call.method {
        case "getProxy":
          result(Self.systemProxyAddress())
        case "getDirectoryPath":
          self.presentDirectoryPicker(result: result)
        case "stopAccessingSecurityScopedResource":
          self.stopAccessingDirectory(path: call.arguments as? String)
          result(nil)
        default:
          result(FlutterMethodNotImplemented)
        }
      }

      let clipboardChannel = FlutterMethodChannel(
        name: "venera/clipboard",
        binaryMessenger: controller.engine.binaryMessenger
      )
      clipboardChannel.setMethodCallHandler { call, result in
        guard call.method == "writeImageToClipboard" else {
          result(FlutterMethodNotImplemented)
          return
        }
        guard let arguments = call.arguments as? [String: Any],
              let data = arguments["data"] as? FlutterStandardTypedData,
              let image = NSImage(data: data.data) else {
          result(FlutterError(code: "INVALID_IMAGE", message: "Could not read image data", details: nil))
          return
        }
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        result(pasteboard.writeObjects([image]))
      }
    }
    super.applicationDidFinishLaunching(notification)
  }

  private static func systemProxyAddress() -> String {
    guard let settings = CFNetworkCopySystemProxySettings()?.takeRetainedValue() as? [String: Any] else { return "" }
    let candidates: [(String, String, String)] = [
      (kCFNetworkProxiesHTTPEnable as String, kCFNetworkProxiesHTTPProxy as String, kCFNetworkProxiesHTTPPort as String),
      (kCFNetworkProxiesHTTPSEnable as String, kCFNetworkProxiesHTTPSProxy as String, kCFNetworkProxiesHTTPSPort as String),
      (kCFNetworkProxiesSOCKSEnable as String, kCFNetworkProxiesSOCKSProxy as String, kCFNetworkProxiesSOCKSPort as String),
    ]
    for (enabledKey, hostKey, portKey) in candidates {
      guard (settings[enabledKey] as? NSNumber)?.boolValue == true,
            let host = settings[hostKey] as? String,
            let port = settings[portKey] as? NSNumber,
            !host.isEmpty,
            port.intValue > 0,
            port.intValue <= 65535 else { continue }
      let formattedHost = host.contains(":") && !host.hasPrefix("[") ? "[\(host)]" : host
      return "\(formattedHost):\(port.intValue)"
    }
    return ""
  }

  private func presentDirectoryPicker(result: @escaping FlutterResult) {
    guard pendingDirectoryResult == nil else {
      result(FlutterError(code: "PICKER_BUSY", message: "A directory picker is already open", details: nil))
      return
    }
    pendingDirectoryResult = result
    let panel = NSOpenPanel()
    panel.canChooseDirectories = true
    panel.canChooseFiles = false
    panel.allowsMultipleSelection = false
    panel.begin { [weak self] response in
      guard let self else { return }
      guard response == .OK, let url = panel.urls.first,
            url.startAccessingSecurityScopedResource() else {
        self.finishDirectoryPicker(nil)
        return
      }
      guard self.pendingDirectoryResult != nil else {
        url.stopAccessingSecurityScopedResource()
        return
      }
      self.securityScopedURLs[url.path, default: []].append(url)
      self.finishDirectoryPicker(url.path)
    }
  }

  private func finishDirectoryPicker(_ value: Any?) {
    let callback = pendingDirectoryResult
    pendingDirectoryResult = nil
    callback?(value)
  }

  private func stopAccessingDirectory(path: String?) {
    guard let path, var urls = securityScopedURLs[path], let url = urls.popLast() else { return }
    url.stopAccessingSecurityScopedResource()
    if urls.isEmpty {
      securityScopedURLs.removeValue(forKey: path)
    } else {
      securityScopedURLs[path] = urls
    }
  }

  override func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
    true
  }
}
