import Flutter
import UIKit

class SceneDelegate: FlutterSceneDelegate {
  override func scene(_ scene: UIScene, willConnectTo session: UISceneSession,
    options connectionOptions: UIScene.ConnectionOptions) {
    super.scene(scene, willConnectTo: session, options: connectionOptions)
    if let item = connectionOptions.shortcutItem {
      IOSLaunch.receive(item.type)
    } else if let url = connectionOptions.urlContexts.first?.url {
      IOSLaunch.receive(url.absoluteString)
    }
  }

  override func sceneDidBecomeActive(_ scene: UIScene) {
    super.sceneDidBecomeActive(scene)
    (UIApplication.shared.delegate as? AppDelegate)?.resumeServices()
  }

  override func scene(_ scene: UIScene, openURLContexts contexts: Set<UIOpenURLContext>) {
    if !IOSLaunch.receive(contexts.first?.url.absoluteString) {
      super.scene(scene, openURLContexts: contexts)
    }
  }

  override func windowScene(_ windowScene: UIWindowScene,
    performActionFor shortcutItem: UIApplicationShortcutItem,
    completionHandler: @escaping (Bool) -> Void) {
    completionHandler(IOSLaunch.receive(shortcutItem.type))
  }
}
