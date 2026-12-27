import Flutter
import UIKit
import UserNotifications

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  private var platform: IOSPlatform?

  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    LegacyCleanup.run()
    UNUserNotificationCenter.current().delegate = self
    IOSBackground.registerBackground()
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    platform = IOSPlatform(messenger: engineBridge.applicationRegistrar.messenger())
  }

  func resumeServices() {
    platform?.resume()
  }
}
