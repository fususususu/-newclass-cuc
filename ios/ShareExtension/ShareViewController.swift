import UIKit
import UniformTypeIdentifiers

final class ShareViewController: UIViewController {
  private let status = UILabel()
  private let done = UIButton(type: .system)
  private var started = false

  override func viewDidLoad() {
    super.viewDidLoad()
    view.backgroundColor = .systemBackground
    status.text = "正在准备待办…"
    status.textAlignment = .center
    status.font = .preferredFont(forTextStyle: .body)
    status.adjustsFontForContentSizeCategory = true
    status.numberOfLines = 0
    done.setTitle("完成", for: .normal)
    done.addTarget(self, action: #selector(close), for: .touchUpInside)
    done.isHidden = true
    let stack = UIStackView(arrangedSubviews: [status, done])
    stack.axis = .vertical
    stack.spacing = 16
    stack.translatesAutoresizingMaskIntoConstraints = false
    view.addSubview(stack)
    NSLayoutConstraint.activate([
      stack.leadingAnchor.constraint(equalTo: view.layoutMarginsGuide.leadingAnchor),
      stack.trailingAnchor.constraint(equalTo: view.layoutMarginsGuide.trailingAnchor),
      stack.centerYAnchor.constraint(equalTo: view.safeAreaLayoutGuide.centerYAnchor),
    ])
    preferredContentSize = CGSize(width: 360, height: 200)
  }

  override func viewDidAppear(_ animated: Bool) {
    super.viewDidAppear(animated)
    guard !started else { return }
    started = true
    guard let group = IOSGroup.container else {
      return show("当前版本未启用应用共享，请在主应用中手动添加待办。")
    }
    let items = extensionContext?.inputItems as? [NSExtensionItem] ?? []
    let batch = ShareBatch(items)
    Task { [weak self] in
      let message = await batch.save(group: group)
      self?.show(message)
    }
  }

  private func show(_ message: String) {
    status.text = message
    done.isHidden = false
  }

  @objc private func close() {
    extensionContext?.completeRequest(returningItems: nil, completionHandler: nil)
  }
}

// Process providers one at a time to bound the extension's memory footprint.
private final class ShareBatch {
  private var providers: [NSItemProvider] = []
  private var payload = SharePayload()

  init(_ items: [NSExtensionItem]) {
    for item in items {
      if payload.subject.isEmpty, let title = item.attributedTitle?.string {
        payload.subject = String(decoding: title.utf8.prefix(512), as: UTF8.self)
      }
      if let text = item.attributedContentText?.string { append(text) }
      for provider in item.attachments ?? [] {
        if providers.count < SharePayload.fileLimit { providers.append(provider) }
        else { payload.skipped = true }
      }
    }
  }

  private func append(_ value: String) {
    if payload.text == value { return }
    let room = 8192 - payload.text.utf8.count
    guard room > 1 else { payload.skipped = true; return }
    let text = String(decoding: value.utf8.prefix(room - 1), as: UTF8.self)
    if text.utf8.count < value.utf8.count { payload.skipped = true }
    if !payload.text.isEmpty { payload.text += "\n" }
    payload.text += text
  }

  func save(group: URL) async -> String {
    do {
      let inbox = try SharePayload.inbox(group)
      let dir = inbox.appendingPathComponent("." + SharePayload.id() + ".part", isDirectory: true)
      try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: false)
      defer { try? FileManager.default.removeItem(at: dir) }
      for provider in providers {
        if let type = provider.registeredTypeIdentifiers.first(where: { identifier in
          guard let t = UTType(identifier) else { return false }
          return t.conforms(to: .image) || t.conforms(to: .pdf) ||
            ["doc", "docx"].contains(t.preferredFilenameExtension ?? "")
        }) {
          await addFile(provider, type, dir)
        } else if provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
          // File URLs supplied by other apps need a valid security scope. Never
          // interpret plain text or a web link as a path in our sandbox.
          let item = try? await provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil)
          guard let url = item as? URL, url.isFileURL, url.startAccessingSecurityScopedResource() else {
            payload.skipped = true
            continue
          }
          defer { url.stopAccessingSecurityScopedResource() }
          record(try? Self.copy(url, dir))
        } else if provider.hasItemConformingToTypeIdentifier(UTType.url.identifier) {
          let item = try? await provider.loadItem(forTypeIdentifier: UTType.url.identifier, options: nil)
          if let url = item as? URL, ["https", "http"].contains(url.scheme?.lowercased() ?? "") {
            append(url.absoluteString)
          } else { payload.skipped = true }
        } else if provider.hasItemConformingToTypeIdentifier(UTType.plainText.identifier) {
          let item = try? await provider.loadItem(forTypeIdentifier: UTType.plainText.identifier, options: nil)
          if let text = item as? String { append(text) }
          else if let text = item as? NSAttributedString { append(text.string) }
          else if let data = item as? Data, let text = String(data: data.prefix(8192), encoding: .utf8) {
            append(text)
          } else { payload.skipped = true }
        } else if provider.hasItemConformingToTypeIdentifier(UTType.data.identifier) {
          await addFile(provider, UTType.data.identifier, dir)
        } else { payload.skipped = true }
      }
      guard !payload.files.isEmpty || !payload.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ||
              !payload.subject.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
        return "请分享文字、链接或 20 MB 以内的图片、PDF 和 Word 文档。"
      }
      try payload.publish(from: dir)
      let message = "请打开主应用，编辑并保存待办。"
      return payload.skipped ? "部分内容无法导入。" + message : message
    } catch SharePayload.Failure.full {
      return "分享收件箱已满，请先打开主应用处理待办。"
    } catch { return "无法保存分享内容，请检查存储空间后重试。" }
  }

  private func record(_ name: String?) {
    if let name = name { payload.files.append(name) }
    else { payload.skipped = true }
  }

  private func addFile(_ provider: NSItemProvider, _ type: String, _ dir: URL) async {
    let name: String? = await withCheckedContinuation { completion in
      provider.loadFileRepresentation(forTypeIdentifier: type) { url, _ in
        // The temporary URL is only valid for the lifetime of this callback.
        let copy = url.flatMap { try? Self.copy($0, dir) }
        completion.resume(returning: copy)
      }
    }
    record(name)
  }

  private static func copy(_ url: URL, _ dir: URL) throws -> String {
    let bytes = try SharePayload.read(url)
    let ext = try SharePayload.detect(bytes)
    let name = SharePayload.id() + "." + ext
    try bytes.write(to: dir.appendingPathComponent(name), options: [.atomic, .completeFileProtection])
    return name
  }
}
