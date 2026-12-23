import Flutter
import UIKit
import WidgetKit

@MainActor
final class IOSWidgets {
    private let channel: FlutterMethodChannel
    private var reload: DispatchWorkItem?

    init(messenger: FlutterBinaryMessenger) {
        channel = FlutterMethodChannel(name: "newclass/iosWidgets", binaryMessenger: messenger)
        channel.setMethodCallHandler { [weak self] call, reply in
            guard let self else { reply(FlutterMethodNotImplemented); return }
            switch call.method {
            case "publish":
                guard let args = call.arguments as? [String: Any],
                      let key = args["key"] as? String, let data = args["data"] as? String else {
                    reply(FlutterError(code: "invalid", message: "缺少组件数据", details: nil))
                    return
                }
                self.store(key: key, data: data)
                reply(nil)
            case "status":
                reply(["available": IOSGroup.container != nil])
            default:
                reply(FlutterMethodNotImplemented)
            }
        }
    }

    private func store(key: String, data: String) {
        // Keep a stable file name across weather cache schema versions.
        let projection = key.contains("weather") ? CampusProjection.weather : CampusProjection(rawValue: key)
        guard let projection, let url = projection.file else { return }
        let bytes = Data(data.utf8)
        guard (try? Data(contentsOf: url)) != bytes else { return }
        do {
            try bytes.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        } catch {
            // A failed account reset must not leave the previous projection on screen.
            try? FileManager.default.removeItem(at: url)
        }
        reload?.cancel()
        if UIApplication.shared.applicationState == .active {
            let work = DispatchWorkItem { WidgetCenter.shared.reloadAllTimelines() }
            reload = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25, execute: work)
        } else {
            // Submit before the background task completes and iOS suspends the engine.
            reload = nil
            WidgetCenter.shared.reloadAllTimelines()
        }
    }
}
