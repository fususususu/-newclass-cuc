import Foundation
import ImageIO
import UIKit

struct IOSFileStore {
  typealias Failure = SharePayload.Failure
  private let support: URL?

  // Match path_provider_foundation's exact spelling, including any sandbox aliases.
  init(support: URL? = nil) {
    self.support = support ?? NSSearchPathForDirectoriesInDomains(
      .applicationSupportDirectory, .userDomainMask, true).first.map { URL(fileURLWithPath: $0, isDirectory: true) }
  }

  private func folder(_ name: String) throws -> URL {
    guard let support = support else { throw Failure.invalid }
    let root = try SharePayload.directory(support, create: true)
    return try SharePayload.directory(root.appendingPathComponent(name, isDirectory: true), create: true)
  }

  private func save(_ data: Data, ext: String, in folderName: String) throws -> URL {
    let url = try folder(folderName).appendingPathComponent(SharePayload.id() + "." + ext)
    try data.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    return url
  }

  func attach(_ data: Data, document: Bool) throws -> URL {
    let ext = try SharePayload.detect(data, document: document)
    return try save(data, ext: ext, in: "task_images")
  }

  func document(_ name: String) throws -> URL {
    guard SharePayload.valid(name, extensions: SharePayload.documents) else { throw Failure.invalid }
    let url = try folder("task_images").appendingPathComponent(name)
    let data = try SharePayload.read(url)
    guard try SharePayload.detect(data, document: true) == url.pathExtension else { throw Failure.invalid }
    return url
  }

  // Called only from takeShare, while Dart's draft protection is active. The
  // channel's serial queue keeps two reads from consuming the same batch.
  func takeShare(group: URL?) throws -> [String: Any]? {
    guard let group = group else { return nil }
    let inbox = try SharePayload.inbox(group)
    guard let item = try SharePayload.pending(in: inbox).first else { return nil }
    let fm = FileManager.default
    var payload = SharePayload(skipped: true)
    if let directory = try? SharePayload.directory(item),
       let bytes = try? SharePayload.read(directory.appendingPathComponent("manifest.json"), limit: 64 * 1024),
       let parsed = try? JSONDecoder().decode(SharePayload.self, from: bytes),
       parsed.files.count <= SharePayload.fileLimit, Set(parsed.files).count == parsed.files.count {
      payload = parsed
    }
    var copies: [URL] = []
    do {
      for name in payload.files {
        try autoreleasepool {
          guard SharePayload.valid(name, extensions: SharePayload.images + SharePayload.documents),
                let bytes = try? SharePayload.read(item.appendingPathComponent(name)),
                let ext = try? SharePayload.detect(bytes), name.hasSuffix("." + ext) else {
            payload.skipped = true
            return
          }
          copies.append(try save(bytes, ext: ext, in: "task_images"))
        }
      }
      // Remove from the queue in one rename. On write failure keep the original
      // batch intact so the next foreground transition can retry it.
      let consumed = inbox.appendingPathComponent("." + SharePayload.id() + ".consumed")
      try fm.moveItem(at: item, to: consumed)
      try? fm.removeItem(at: consumed)
    } catch {
      for file in copies { try? fm.removeItem(at: file) }
      throw error
    }
    return ["subject": payload.subject, "text": payload.text, "files": copies.map(\.path),
            "skipped": payload.skipped]
  }

  // Decode a single, oriented thumbnail, excluding EXIF, GPS and animation.
  static func normalize(_ data: Data) throws -> Data {
    let image = try SharePayload.image(data, pixels: 100_000_000)
    let scale = min(1, sqrt(6_000_000 / Double(image.width * image.height)))
    let side = min(3072, Int(Double(max(image.width, image.height)) * scale))
    let options: [CFString: Any] = [
      kCGImageSourceCreateThumbnailFromImageAlways: true,
      kCGImageSourceCreateThumbnailWithTransform: true,
      kCGImageSourceThumbnailMaxPixelSize: side,
      kCGImageSourceShouldCacheImmediately: true,
    ]
    guard let thumb = CGImageSourceCreateThumbnailAtIndex(image.source, 0, options as CFDictionary),
          let result = UIImage(cgImage: thumb).jpegData(compressionQuality: 0.93) else { throw Failure.invalid }
    return result
  }

  private func validateWallpaper(_ data: Data) throws {
    guard !data.isEmpty, data.count <= SharePayload.byteLimit else { throw Failure.invalid }
    let image = try SharePayload.image(data, pixels: 6_010_000)
    guard image.ext == "jpg", max(image.width, image.height) <= 3072 else { throw Failure.invalid }
  }

  func storeWallpaper(_ data: Data) throws -> String {
    try validateWallpaper(data)
    return try save(data, ext: "jpg", in: "wallpaper_images").lastPathComponent
  }

  func wallpaper(_ name: String, delete: Bool) throws -> Data? {
    guard SharePayload.valid(name, extensions: ["jpg"]) else { throw Failure.invalid }
    let url = try folder("wallpaper_images").appendingPathComponent(name)
    if delete {
      let fm = FileManager.default
      do {
        guard try fm.attributesOfItem(atPath: url.path)[.type] as? FileAttributeType == .typeRegular
        else { throw Failure.invalid }
        try fm.removeItem(at: url)
      } catch CocoaError.fileNoSuchFile, CocoaError.fileReadNoSuchFile { return nil }
      return nil
    }
    let data = try SharePayload.read(url)
    try validateWallpaper(data)
    return data
  }

  static func prepareExport(_ name: String, data: Data) throws -> URL {
    guard !name.hasPrefix("."), name.utf8.count <= 200,
          name.rangeOfCharacter(from: CharacterSet(charactersIn: "/\\:").union(.controlCharacters)) == nil,
          !data.isEmpty, data.count <= 32 * 1024 * 1024 else { throw Failure.invalid }
    if name.hasSuffix(".png") {
      guard try SharePayload.image(data).ext == "png" else { throw Failure.invalid }
    } else if name.hasSuffix(".ics") {
      guard data.starts(with: "BEGIN:VCALENDAR\r\n".utf8),
            data.suffix(15).elementsEqual("END:VCALENDAR\r\n".utf8) else { throw Failure.invalid }
    } else if name == "newclass-diagnostics.txt" {
      guard data.count <= 8192,
            String(data: data, encoding: .utf8)?.hasPrefix("newclass 诊断报告\n") == true else { throw Failure.invalid }
    } else { throw Failure.invalid }
    let fm = FileManager.default
    let dir = fm.temporaryDirectory.appendingPathComponent(SharePayload.id(), isDirectory: true)
    try fm.createDirectory(at: dir, withIntermediateDirectories: false)
    do {
      let url = dir.appendingPathComponent(name)
      try data.write(to: url, options: [.atomic, .completeFileProtection])
      return url
    } catch {
      try? fm.removeItem(at: dir)
      throw error
    }
  }
}
