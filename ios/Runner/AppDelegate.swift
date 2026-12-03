import CFNetwork
import Flutter
import Foundation
import UIKit
import UniformTypeIdentifiers

@main
@objc class AppDelegate: FlutterAppDelegate, UIDocumentPickerDelegate {
  private var pendingDirectoryResult: FlutterResult?
  private var securityScopedURLs: [String: [URL]] = [:]

  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    GeneratedPluginRegistrant.register(with: self)

    if let controller = window?.rootViewController as? FlutterViewController {
      let channel = FlutterMethodChannel(
        name: "venera/method_channel",
        binaryMessenger: controller.binaryMessenger
      )
      channel.setMethodCallHandler { [weak self] call, result in
        guard let self else { result(FlutterError(code: "UNAVAILABLE", message: "App delegate unavailable", details: nil)); return }
        switch call.method {
        case "getProxy":
          result(Self.systemProxyAddress())
        case "setScreenOn":
          UIApplication.shared.isIdleTimerDisabled = (call.arguments as? Bool) ?? false
          result(nil)
        case "getDirectoryPath", "selectDirectory":
          self.presentDirectoryPicker(result: result)
        case "stopAccessingSecurityScopedResource":
          self.stopAccessingDirectory(path: call.arguments as? String)
          result(nil)
        default:
          result(FlutterMethodNotImplemented)
        }
      }
    }
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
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
    guard let presenter = window?.rootViewController else {
      result(FlutterError(code: "NO_PRESENTER", message: "Could not present the directory picker", details: nil))
      return
    }
    pendingDirectoryResult = result
    let picker = UIDocumentPickerViewController(forOpeningContentTypes: [UTType.folder], asCopy: false)
    picker.delegate = self
    picker.allowsMultipleSelection = false
    picker.modalPresentationStyle = .formSheet
    presenter.present(picker, animated: true)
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

  func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
    guard let url = urls.first, url.startAccessingSecurityScopedResource() else {
      finishDirectoryPicker(nil)
      return
    }
    guard pendingDirectoryResult != nil else {
      url.stopAccessingSecurityScopedResource()
      return
    }
    securityScopedURLs[url.path, default: []].append(url)
    finishDirectoryPicker(url.path)
  }

  func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
    finishDirectoryPicker(nil)
  }
}
