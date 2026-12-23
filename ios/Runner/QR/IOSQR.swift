import Flutter
import PhotosUI
import UIKit
import UniformTypeIdentifiers

final class IOSQR {
    private var channels: [FlutterMethodChannel] = []
    private var pending: QRRequest?

    init(messenger: FlutterBinaryMessenger) {
        for kind in QRKind.allCases {
            let channel = FlutterMethodChannel(name: kind.rawValue, binaryMessenger: messenger)
            channels.append(channel)
            channel.setMethodCallHandler { [weak self] call, reply in
                guard let self = self else {
                    reply(FlutterError(code: "detached", message: "请重新打开页面", details: nil))
                    return
                }
                guard self.pending == nil else {
                    reply(FlutterError(code: "busy", message: "请先完成上一次操作", details: nil))
                    return
                }
                let request = QRRequest(kind: kind) { [weak self] result in
                    self?.pending = nil
                    reply(result)
                }
                self.pending = request
                request.handle(call)
            }
        }
    }

    deinit { channels.forEach { $0.setMethodCallHandler(nil) } }
}

private enum QRKind: String, CaseIterable {
    case friends = "newclass/friends"
    case backup = "newclass/backup"

    func accept(_ text: String) throws -> String {
        switch self {
        case .friends: return try QRCodec.decodeFriend(text)
        case .backup: return try QRCodec.checkSettings(text)
        }
    }
}

private final class QRRequest: NSObject, UIDocumentPickerDelegate, PHPickerViewControllerDelegate,
                               UIAdaptivePresentationControllerDelegate {
    private let kind: QRKind
    private var reply: FlutterResult?
    private var exporting: URL?
    private var importingFile = false
    private var pickerResponded = false
    private static let worker = DispatchQueue(label: "newclass.qr.transport", qos: .userInitiated)

    init(kind: QRKind, reply: @escaping FlutterResult) {
        self.kind = kind
        self.reply = reply
    }

    func handle(_ call: FlutterMethodCall) {
        let args = call.arguments as? [String: Any] ?? [:]
        switch (kind, call.method) {
        case (.friends, "qr"):
            background {
                guard let document = args["document"] as? String else { throw QRFailure.invalid }
                do {
                    let png = try QRImage.render(QRCodec.encodeFriend(document))
                    return FlutterStandardTypedData(bytes: png)
                } catch QRFailure.capacity { return nil } // Offer full JSON export in Dart.
            }
        case (.backup, "generate"), (.backup, "decode"):
            background {
                let password = args["password"] as? String
                if args["password"] != nil && password == nil { throw QRFailure.crypto }
                if call.method == "decode" {
                    guard let code = args["code"] as? String else { throw QRFailure.invalid }
                    return try QRCodec.decodeSettings(code, password: password)
                }
                guard let document = args["document"] as? String else { throw QRFailure.invalid }
                let code = try QRCodec.encodeSettings(document, password: password)
                return try FlutterStandardTypedData(bytes: QRImage.render(code))
            }
        case (_, "scan"):
            let scanner = QRScanner(label: kind == .friends ? "好友课表" : "个人设置") { [weak self] result in
                guard let self = self else { return }
                switch result {
                case .success(let text?): self.background { try self.kind.accept(text) }
                case .success(nil): self.finish(nil)
                case .failure(let failure): self.fail(failure)
                }
            }
            present(scanner)
        case (_, "image"): chooseImage()
        case (.friends, "file"):
            importingFile = true
            openDocument()
        case (_, "saveImage"), (.friends, "saveFile"):
            guard let bytes = (args["bytes"] as? FlutterStandardTypedData)?.data else { fail(.save); return }
            export(bytes, image: call.method == "saveImage")
        default: finish(FlutterMethodNotImplemented)
        }
    }

    private func background(_ task: @escaping () throws -> Any?) {
        Self.worker.async {
            do {
                let value = try autoreleasepool(invoking: task)
                DispatchQueue.main.async { self.finish(value) }
            } catch {
                let failure = error as? QRFailure ?? .invalid
                DispatchQueue.main.async { self.fail(failure) }
            }
        }
    }

    private func present(_ controller: UIViewController) {
        guard let top = IOSPresentation.top(), top.viewIfLoaded?.window != nil,
              !top.isBeingDismissed, top.presentedViewController == nil else { fail(.launch); return }
        top.present(controller, animated: true)
        controller.presentationController?.delegate = self
    }

    private func finish(_ value: Any?) {
        guard let reply = reply else { return }
        self.reply = nil
        if let directory = exporting { try? FileManager.default.removeItem(at: directory) }
        reply(value)
    }

    private func fail(_ error: QRFailure) {
        let message: String
        switch error {
        case .camera: message = "相机不可用，请检查权限或从图片导入"
        case .launch: message = "无法打开扫码或文件选择器"
        case .file: message = "文件读取失败，请选择不超过 256 KB 的好友课表文件"
        case .save: message = "保存失败，请检查可用空间和文件权限"
        default: message = "无法处理二维码，请使用清晰原图或好友课表文件"
        }
        let code = kind == .friends && error == .invalid ? "friends" : error.rawValue
        finish(FlutterError(code: code, message: kind == .friends ? message : nil, details: nil))
    }

    private func chooseImage() {
        let sheet = UIAlertController(title: "选择二维码图片", message: nil, preferredStyle: .alert)
        for title in ["照片", "文件"] {
            sheet.addAction(UIAlertAction(title: title, style: .default) { [weak self, weak sheet] _ in
                let open = {
                    guard let self = self, self.reply != nil else { return }
                    if title == "照片" { self.openPhotos() } else { self.openDocument() }
                }
                if let transition = sheet?.transitionCoordinator {
                    transition.animate(alongsideTransition: nil) { _ in open() }
                } else { DispatchQueue.main.async(execute: open) }
            })
        }
        sheet.addAction(UIAlertAction(title: "取消", style: .cancel) { [weak self] _ in self?.finish(nil) })
        present(sheet)
    }

    private func openPhotos() {
        var configuration = PHPickerConfiguration()
        configuration.filter = .images
        configuration.selectionLimit = 1
        configuration.preferredAssetRepresentationMode = .current
        let picker = PHPickerViewController(configuration: configuration)
        picker.delegate = self
        present(picker)
    }

    func picker(_ picker: PHPickerViewController, didFinishPicking results: [PHPickerResult]) {
        pickerResponded = true
        picker.dismiss(animated: true) {
            guard let provider = results.first?.itemProvider else { self.finish(nil); return }
            provider.loadFileRepresentation(forTypeIdentifier: UTType.image.identifier) { url, _ in
                // The provider deletes its temporary file when this callback returns.
                guard let url = url, let data = try? Self.read(url, limit: QRImage.limit) else {
                    DispatchQueue.main.async { self.fail(.invalid) }
                    return
                }
                self.background { try self.kind.accept(QRImage.scan(data)) }
            }
        }
    }

    private func openDocument() {
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: [importingFile ? .data : .image], asCopy: false)
        picker.delegate = self
        present(picker)
    }

    private func export(_ bytes: Data, image: Bool) {
        guard !bytes.isEmpty, bytes.count <= (image ? QRImage.limit : QRCodec.friendLimit) else {
            fail(.save); return
        }
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let name = image ? (kind == .friends ? "好友课表.png" : "newclass-设置.png") : "好友课表.json"
        let file = directory.appendingPathComponent(name)
        exporting = directory
        Self.worker.async {
            do {
                try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
                try bytes.write(to: file, options: [.atomic, .completeFileProtection])
                DispatchQueue.main.async {
                    let picker = UIDocumentPickerViewController(forExporting: [file], asCopy: true)
                    picker.delegate = self
                    self.present(picker)
                }
            } catch { DispatchQueue.main.async { self.fail(.save) } }
        }
    }

    func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
        pickerResponded = true
        guard let url = urls.first else { cancel(); return }
        if exporting != nil { finish(true); return }
        let file = importingFile
        background {
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            var data: Data?
            var error: NSError?
            NSFileCoordinator().coordinate(readingItemAt: url, options: [], error: &error) { local in
                data = try? Self.read(local, limit: file ? QRCodec.friendLimit : QRImage.limit)
            }
            guard error == nil, let data = data else { throw file ? QRFailure.file : QRFailure.invalid }
            if file {
                guard let text = String(data: data, encoding: .utf8) else { throw QRFailure.file }
                return text
            }
            return try self.kind.accept(QRImage.scan(data))
        }
    }

    private static func read(_ url: URL, limit: Int) throws -> Data {
        guard url.isFileURL, try url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true else {
            throw QRFailure.file
        }
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var data = Data()
        while let chunk = try handle.read(upToCount: min(65536, limit + 1 - data.count)), !chunk.isEmpty {
            guard data.count + chunk.count <= limit else { throw QRFailure.file }
            data.append(chunk)
        }
        guard !data.isEmpty else { throw QRFailure.file }
        return data
    }

    func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) { cancel() }

    func presentationControllerDidDismiss(_ presentationController: UIPresentationController) {
        if !pickerResponded { cancel() }
    }

    private func cancel() {
        if exporting != nil && kind == .backup { finish(false) } else { finish(nil) }
    }
}
