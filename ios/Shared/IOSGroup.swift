import Foundation

/// The standalone build never requests a shared container. The extension
/// build and its host must be re-signed with the same App Group.
enum IOSGroup {
  // Re-signers can supply their team's group without rebuilding the binaries.
  static let identifier = Bundle.main.object(forInfoDictionaryKey: "NewClassAppGroup") as? String
    ?? "group.com.adnogpu.newclass"
  static var container: URL? {
    #if NEWCLASS_EXTENDED
    return FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: identifier)
    #else
    return nil
    #endif
  }
  static var defaults: UserDefaults? {
    guard container != nil else { return nil }
    return UserDefaults(suiteName: identifier)
  }
}
