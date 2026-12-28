import Flutter
import UIKit

enum IOSPresentation {
  static func top() -> UIViewController? {
    let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
      .first { $0.activationState == .foregroundActive }
    var view = scene?.windows.first(where: { $0.isKeyWindow })?.rootViewController
    while let next = view?.presentedViewController { view = next }
    return view
  }
}

enum IOSLaunch {
  private static var pending: String?
  private static var channel: FlutterMethodChannel?

  static func attach(_ messenger: FlutterBinaryMessenger) {
    channel = nil
    let launch = FlutterMethodChannel(name: "newclass/launch", binaryMessenger: messenger)
    launch.setMethodCallHandler { call, result in
      guard call.method == "ready" else { result(FlutterMethodNotImplemented); return }
      channel = launch
      let initial = pending
      pending = nil
      result(initial)
    }
  }

  // Scene callbacks may arrive before the Flutter navigator has a listener.
  @discardableResult static func receive(_ raw: String?) -> Bool {
    guard let raw, raw.utf8.count < 4096, let url = URL(string: raw), url.scheme == "newclass",
          let host = url.host, url.user == nil, url.password == nil, url.port == nil,
          ["schedule", "week", "study", "tasks", "calendar", "cat", "changes",
           "identity", "pickup", "settings", "update"].contains(host) else { return false }
    if let channel { channel.invokeMethod("open", arguments: raw) }
    else { pending = raw }
    return true
  }
}

@MainActor
final class IOSPlatform {
  private let native: FlutterMethodChannel
  private let files: IOSFiles
  private let campus = IOSCampus()
  private let qr: IOSQR
  private let background: IOSBackground
  private let widgets: IOSWidgets

  init(messenger: FlutterBinaryMessenger) {
    native = FlutterMethodChannel(name: "newclass/native", binaryMessenger: messenger)
    background = IOSBackground(messenger: messenger)
    widgets = IOSWidgets(messenger: messenger)
    files = IOSFiles(messenger: messenger)
    qr = IOSQR(messenger: messenger)
    IOSLaunch.attach(messenger)
    native.setMethodCallHandler { [weak self] call, result in
      guard let self else { result(FlutterMethodNotImplemented); return }
      switch call.method {
      case "appVersion":
        let info = Bundle.main.infoDictionary ?? [:]
        #if NEWCLASS_EXTENDED
        let extended = true
        #else
        let extended = false
        #endif
        result(["name": info["CFBundleShortVersionString"] as? String ?? "",
                "code": Int(info["CFBundleVersion"] as? String ?? "") ?? 0,
                "extended": extended] as [String: Any])
      case "openIOSRelease":
        let url = URL(string: "https://github.com/fususususu/-newclass-cuc/releases/tag/ios-unsigned")!
        UIApplication.shared.open(url, options: [:]) { result($0) }
      default:
        if self.files.handle(call, result: result) || self.campus.handle(call, result: result)
          || self.background.handle(call, result: result) { return }
        result(FlutterMethodNotImplemented)
      }
    }
  }

  func resume() {
    IOSBackground.submit()
    files.resume()
  }
}
