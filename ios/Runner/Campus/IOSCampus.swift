import Flutter
import ImageIO
import UIKit

// Flutter dispatches this channel on the main queue.
final class IOSCampus {
  typealias OpenURL = (URL, @escaping (Bool) -> Void) -> Void

  private let canOpen: (URL) -> Bool
  private let open: OpenURL

  init(
    canOpen: ((URL) -> Bool)? = nil,
    open: OpenURL? = nil
  ) {
    self.canOpen = canOpen ?? { UIApplication.shared.canOpenURL($0) }
    self.open = open ?? { url, completion in
      UIApplication.shared.open(url, options: [:], completionHandler: completion)
    }
  }

  func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) -> Bool {
    let args = call.arguments as? [String: Any]
    switch call.method {
    case "openCampusIdentity":
      guard let target = args?["target"] as? String, let url = Self.identityURL(target) else {
        result(FlutterError(code: "bad_args", message: "未知的取件应用", details: nil))
        return true
      }
      guard canOpen(url) else {
        result(FlutterError(code: "activity_not_found", message: "无法打开取件应用", details: nil))
        return true
      }
      // iOS can confirm the handoff only. The destination app controls routing.
      open(url) { accepted in result(accepted) }
    case "showCaptchaPreview":
      guard let bytes = args?["bytes"] as? FlutterStandardTypedData,
            let image = Self.previewImage(bytes.data),
            let presenter = IOSPresentation.top(), presenter.viewIfLoaded?.window != nil,
            !presenter.isBeingDismissed, presenter.presentedViewController == nil else {
        result(false)
        return true
      }
      let preview = UINavigationController(rootViewController: CampusImagePreview(image: image))
      preview.modalPresentationStyle = .fullScreen
      presenter.present(preview, animated: true)
      result(true)
    default:
      return false
    }
    return true
  }

  // Fixed routes shared with CampusShortcuts. Never forward a caller-provided URL.
  static func identityURL(_ target: String) -> URL? {
    switch target {
    case "pinduoduo":
      return URL(string: "pinduoduo://com.xunmeng.pinduoduo/mdkd/package?tab=ID_CODE")
    case "taobao":
      return URL(string: "taobao://m.taobao.com/tbopen/index.html?h5Url="
        + "https%3A%2F%2Fpages-fast.m.taobao.com%2Fwow%2Fz%2Funiapp%2F1011717"
        + "%2Flast-mile-fe%2Fend-collect-platform%2Fidentity-code%3Fx-ssr%3Dtrue")
    default:
      return nil
    }
  }

  // Display only. Keep the image in memory and bound the decoded size.
  private static func previewImage(_ data: Data) -> UIImage? {
    guard !data.isEmpty, data.count <= 1024 * 1024,
          let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
    let options: [CFString: Any] = [
      kCGImageSourceCreateThumbnailFromImageAlways: true,
      kCGImageSourceCreateThumbnailWithTransform: true,
      kCGImageSourceThumbnailMaxPixelSize: 1024,
    ]
    guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    else { return nil }
    return UIImage(cgImage: image)
  }
}

private final class CampusImagePreview: UIViewController, UIScrollViewDelegate {
  private let scroll = UIScrollView()
  private let picture: UIImageView

  init(image: UIImage) {
    picture = UIImageView(image: image)
    super.init(nibName: nil, bundle: nil)
    title = "双指缩放验证码"
    navigationItem.rightBarButtonItem = UIBarButtonItem(
      barButtonSystemItem: .done, target: self, action: #selector(closePreview))
  }

  required init?(coder: NSCoder) { return nil }

  override func viewDidLoad() {
    super.viewDidLoad()
    view.backgroundColor = .white
    scroll.delegate = self
    scroll.contentInsetAdjustmentBehavior = .never
    scroll.maximumZoomScale = 5
    picture.contentMode = .scaleAspectFit
    picture.accessibilityLabel = "验证码"
    picture.isAccessibilityElement = true
    view.addSubview(scroll)
    scroll.addSubview(picture)
  }

  override func viewDidLayoutSubviews() {
    super.viewDidLayoutSubviews()
    let frame = view.safeAreaLayoutGuide.layoutFrame
    guard scroll.frame != frame else { return }
    scroll.zoomScale = 1
    scroll.frame = frame
    picture.frame = scroll.bounds
    scroll.contentSize = frame.size
  }

  func viewForZooming(in scrollView: UIScrollView) -> UIView? { picture }

  @objc private func closePreview() { dismiss(animated: true) }
}
