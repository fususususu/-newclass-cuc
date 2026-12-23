import Flutter
import PhotosUI
import QuickLook
import UIKit
import UniformTypeIdentifiers

final class IOSFiles: NSObject {
  private let tasks: FlutterMethodChannel
  private let wallpaper: FlutterMethodChannel
  private let store = IOSFileStore()
  private let worker = DispatchQueue(label: "newclass.files", qos: .userInitiated, autoreleaseFrequency: .workItem)
  private enum Operation { case image, wallpaper, document, preview, export, share }
  private var pending: (operation: Operation, result: FlutterResult)?
  private var exportURL: URL?
  private var previewSource: DocumentPreview?
  private weak var picker: UIViewController?

  init(messenger: FlutterBinaryMessenger) {
    tasks = FlutterMethodChannel(name: "newclass/taskFiles", binaryMessenger: messenger)
    wallpaper = FlutterMethodChannel(name: "newclass/wallpaper", binaryMessenger: messenger)
    super.init()
    tasks.setMethodCallHandler { [weak self] call, result in
      guard let self = self else { return result(FlutterMethodNotImplemented) }
      self.taskCall(call, result)
    }
    wallpaper.setMethodCallHandler { [weak self] call, result in
      guard let self = self else { return result(FlutterMethodNotImplemented) }
      self.wallpaperCall(call, result)
    }
  }

  func resume() {
    // Flutter also requests the inbox on initial registration. Never copy files
    // until it has a configured account and can protect the draft from cleanup.
    guard IOSGroup.container != nil else { return }
    tasks.invokeMethod("shareReady", arguments: nil)
  }

  func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) -> Bool {
    switch call.method {
    case "pickTaskImage": pickPhoto(.image, result)
    case "saveExport", "shareSemesterReport":
      let share = call.method == "shareSemesterReport"
      guard let args = call.arguments as? [String: Any],
            let data = args["bytes"] as? FlutterStandardTypedData,
            let name = share ? "学期回顾.png" : args["name"] as? String else {
        result(Self.error("无法读取导出内容"))
        return true
      }
      export(name, data.data, share, result)
    default: return false
    }
    return true
  }

  private static func error(_ message: String) -> FlutterError {
    FlutterError(code: "files", message: message, details: nil)
  }

  private func background(_ result: @escaping FlutterResult, work: @escaping () throws -> Any?) {
    worker.async {
      do {
        let value = try work()
        DispatchQueue.main.async { result(value) }
      } catch {
        DispatchQueue.main.async { result(Self.error("文件读写失败，请检查文件格式或存储空间")) }
      }
    }
  }

  private func taskCall(_ call: FlutterMethodCall, _ result: @escaping FlutterResult) {
    switch call.method {
    case "takeShare":
      let group = IOSGroup.container
      background(result) { [store] in try store.takeShare(group: group) }
    case "pickDocument":
      guard begin(.document, result) else { return }
      let types = [UTType.pdf] + ["doc", "docx"].compactMap { UTType(filenameExtension: $0) }
      let controller = UIDocumentPickerViewController(forOpeningContentTypes: types, asCopy: true)
      controller.delegate = self
      presentPicker(controller)
    case "openDocument":
      guard let name = call.arguments as? String else { return result(false) }
      guard begin(.preview, result) else { return }
      worker.async { [self] in
        let url = try? store.document(name)
        DispatchQueue.main.async { [self] in
          guard let url = url, QLPreviewController.canPreview(url as NSURL),
                let host = presenter() else { return finish(false) }
          previewSource = DocumentPreview(url)
          let preview = QLPreviewController()
          preview.dataSource = previewSource
          preview.delegate = self
          host.present(preview, animated: true) { self.finish(true) }
        }
      }
    default: result(FlutterMethodNotImplemented)
    }
  }

  private func wallpaperCall(_ call: FlutterMethodCall, _ result: @escaping FlutterResult) {
    switch call.method {
    case "pick": pickPhoto(.wallpaper, result)
    case "store":
      guard let bytes = call.arguments as? FlutterStandardTypedData else { return result(Self.error("图片无效")) }
      background(result) { [store] in try store.storeWallpaper(bytes.data) }
    case "read", "delete":
      guard let name = call.arguments as? String else { return result(Self.error("文件名无效")) }
      background(result) { [store] in
        let data = try store.wallpaper(name, delete: call.method == "delete")
        return data.map { FlutterStandardTypedData(bytes: $0) }
      }
    default: result(FlutterMethodNotImplemented)
    }
  }

  private func presenter() -> UIViewController? {
    guard let host = IOSPresentation.top(), host.viewIfLoaded?.window != nil,
          !host.isBeingDismissed, host.presentedViewController == nil else { return nil }
    return host
  }

  private func begin(_ operation: Operation, _ result: @escaping FlutterResult) -> Bool {
    guard pending == nil, previewSource == nil else {
      result(FlutterError(code: "busy", message: "请先完成当前文件操作", details: nil))
      return false
    }
    pending = (operation, result)
    return true
  }

  private func finish(_ value: Any?) {
    let reply = pending?.result
    pending = nil
    picker = nil
    if let url = exportURL {
      exportURL = nil
      worker.async { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
    }
    reply?(value)
  }

  private func presentPicker(_ controller: UIViewController) {
    guard let host = presenter() else { return finish(Self.error("无法打开系统选择器")) }
    picker = controller
    controller.presentationController?.delegate = self
    host.present(controller, animated: true)
  }

  private func pickPhoto(_ operation: Operation, _ result: @escaping FlutterResult) {
    guard begin(operation, result) else { return }
    var config = PHPickerConfiguration()
    config.filter = .images
    config.selectionLimit = 1
    let controller = PHPickerViewController(configuration: config)
    controller.delegate = self
    presentPicker(controller)
  }

  private func export(_ name: String, _ data: Data, _ share: Bool, _ result: @escaping FlutterResult) {
    guard begin(share ? .share : .export, result) else { return }
    worker.async { [self] in
      let url = try? IOSFileStore.prepareExport(name, data: data)
      DispatchQueue.main.async { [self] in
        guard let url = url else { return finish(Self.error("无法生成导出文件")) }
        exportURL = url
        if share {
          guard let host = presenter() else { return finish(false) }
          let sheet = UIActivityViewController(activityItems: [url], applicationActivities: nil)
          if let popover = sheet.popoverPresentationController {
            popover.sourceView = host.view
            popover.sourceRect = CGRect(x: host.view.bounds.midX, y: host.view.bounds.midY, width: 1, height: 1)
            popover.permittedArrowDirections = []
          }
          // Flutter asks whether the sheet launched. A user cancellation is not an error.
          sheet.completionWithItemsHandler = { [weak self] _, _, _, error in
            DispatchQueue.main.async { self?.finish(error == nil) }
          }
          host.present(sheet, animated: true)
        } else {
          let controller = UIDocumentPickerViewController(forExporting: [url], asCopy: true)
          controller.delegate = self
          presentPicker(controller)
        }
      }
    }
  }

  private func importFile(_ url: URL?, operation: Operation) {
    do {
      guard let url = url else { throw SharePayload.Failure.invalid }
      let data = try SharePayload.read(url)
      let value: Any
      if operation == .wallpaper {
        value = FlutterStandardTypedData(bytes: try IOSFileStore.normalize(data))
      } else {
        value = try store.attach(data, document: operation == .document).path
      }
      DispatchQueue.main.async { self.finish(value) }
    } catch {
      DispatchQueue.main.async { self.finish(Self.error("附件无法读取、格式不支持或超过 20 MB")) }
    }
  }
}

extension IOSFiles: PHPickerViewControllerDelegate, UIDocumentPickerDelegate, UIAdaptivePresentationControllerDelegate {
  func picker(_ picker: PHPickerViewController, didFinishPicking results: [PHPickerResult]) {
    guard picker === self.picker, let operation = pending?.operation else { return }
    self.picker = nil
    picker.dismiss(animated: true)
    guard let provider = results.first?.itemProvider else { return finish(nil) }
    provider.loadFileRepresentation(forTypeIdentifier: UTType.image.identifier) { [self] url, _ in
      // Provider URLs expire when this block returns.
      importFile(url, operation: operation)
    }
  }

  func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
    guard controller === picker, let operation = pending?.operation else { return }
    picker = nil
    if operation == .export { return finish(!urls.isEmpty) }
    guard let url = urls.first else { return finish(nil) }
    worker.async { [self] in
      // asCopy gives us an app-owned temporary copy, never the user's original.
      defer { try? FileManager.default.removeItem(at: url) }
      importFile(url, operation: operation)
    }
  }

  func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
    if controller === picker { cancel() }
  }

  func presentationControllerDidDismiss(_ presentationController: UIPresentationController) {
    if presentationController.presentedViewController === picker { cancel() }
  }

  private func cancel() { finish(pending?.operation == .export ? false : nil) }
}

extension IOSFiles: QLPreviewControllerDelegate {
  func previewControllerDidDismiss(_ controller: QLPreviewController) { previewSource = nil }
}

private final class DocumentPreview: NSObject, QLPreviewControllerDataSource {
  private let item: NSURL
  init(_ url: URL) { item = url as NSURL }
  func numberOfPreviewItems(in controller: QLPreviewController) -> Int { 1 }
  func previewController(_ controller: QLPreviewController, previewItemAt index: Int) -> QLPreviewItem { item }
}
