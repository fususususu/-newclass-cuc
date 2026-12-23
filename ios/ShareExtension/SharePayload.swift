import CoreGraphics
import Darwin
import Foundation
import ImageIO
import UniformTypeIdentifiers

// Shared by the extension and Runner. The receiving process validates the files
// again and creates its own names, even for data from the shared container.
struct SharePayload: Codable {
  static let byteLimit = 20 * 1024 * 1024
  static let fileLimit = 10
  static let documents = ["pdf", "doc", "docx"]
  static let images = ["jpg", "png", "gif", "webp", "heic"]
  enum Failure: Error { case invalid, full }

  var subject = ""
  var text = ""
  var files: [String] = []
  var skipped = false

  static func id() -> String { UUID().uuidString.lowercased() }

  static func valid(_ name: String, extensions: [String]) -> Bool {
    let parts = name.split(separator: ".", omittingEmptySubsequences: false)
    guard parts.count == 2, extensions.contains(String(parts[1])),
          let uuid = UUID(uuidString: String(parts[0])), uuid.uuidString.lowercased() == parts[0]
    else { return false }
    return uuid.uuid.6 >> 4 == 4 && uuid.uuid.8 >> 6 == 2
  }

  static func directory(_ url: URL, create: Bool = false) throws -> URL {
    let fm = FileManager.default
    if create && !fm.fileExists(atPath: url.path) {
      try fm.createDirectory(at: url, withIntermediateDirectories: true)
    }
    // attributesOfItem reports the link itself, unlike fileExists(isDirectory:).
    guard try fm.attributesOfItem(atPath: url.path)[.type] as? FileAttributeType == .typeDirectory
    else { throw Failure.invalid }
    return url
  }

  static func read(_ url: URL, limit: Int = byteLimit) throws -> Data {
    guard url.isFileURL else { throw Failure.invalid }
    let fd = open(url.path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
    guard fd >= 0 else { throw Failure.invalid }
    let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
    defer { try? handle.close() }
    var info = stat()
    guard fstat(fd, &info) == 0, (info.st_mode & mode_t(S_IFMT)) == mode_t(S_IFREG),
          info.st_size > 0, info.st_size <= limit,
          let data = try handle.read(upToCount: Int(info.st_size) + 1), data.count == info.st_size
    else { throw Failure.invalid }
    return data
  }

  static func image(_ data: Data, pixels: Int = 64_000_000) throws -> (
    source: CGImageSource, ext: String, width: Int, height: Int
  ) {
    guard let source = CGImageSourceCreateWithData(data as CFData, nil),
          let type = CGImageSourceGetType(source),
          let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
          let w = properties[kCGImagePropertyPixelWidth] as? Int,
          let h = properties[kCGImagePropertyPixelHeight] as? Int,
          w > 0, h > 0, w <= pixels / h,
          CGImageSourceGetStatusAtIndex(source, 0) == .statusComplete
    else { throw Failure.invalid }
    let formats = [UTType.jpeg.identifier: "jpg", UTType.png.identifier: "png",
                   UTType.gif.identifier: "gif", UTType.webP.identifier: "webp",
                   UTType.heic.identifier: "heic", UTType.heif.identifier: "heic"]
    guard let ext = formats[type as String] else { throw Failure.invalid }
    return (source, ext, w, h)
  }

  static func detect(_ data: Data, document: Bool? = nil) throws -> String {
    guard !data.isEmpty, data.count <= byteLimit else { throw Failure.invalid }
    if document != false {
      if data.starts(with: "%PDF-".utf8), let provider = CGDataProvider(data: data as CFData),
         let pdf = CGPDFDocument(provider), pdf.numberOfPages > 0 { return "pdf" }
      if data.starts(with: [0xd0, 0xcf, 0x11, 0xe0, 0xa1, 0xb1, 0x1a, 0xe1]),
         data.count >= 1024, data[28] == 0xfe, data[29] == 0xff {
        // Look for a WordDocument stream in an aligned OLE directory entry.
        let marker = Data("WordDocument\0".utf8.flatMap { [$0, UInt8(0)] })
        for i in stride(from: 512, through: data.count - 128, by: 128)
          where data[i + 66] == 2 && data[i + 64] == marker.count && data[i + 65] == 0 {
          if data[i..<(i + marker.count)] == marker { return "doc" }
        }
      }
      if data.starts(with: [80, 75, 3, 4]), isWordPackage(data) { return "docx" }
    }
    guard document != true else { throw Failure.invalid }
    return try image(data).ext
  }

  // Inspect the ZIP central directory and corresponding local headers without
  // inflating any sender-controlled streams. Reject split, encrypted and ZIP64 archives.
  private static func isWordPackage(_ data: Data) -> Bool {
    guard data.count >= 22 else { return false }
    func u16(_ i: Int) -> Int { Int(data[i]) | (Int(data[i + 1]) << 8) }
    func u32(_ i: Int) -> Int { u16(i) | (u16(i + 2) << 16) }
    let end = data.count - 22
    guard let footer = stride(from: end, through: max(0, end - 65535), by: -1).first(where: {
      u32($0) == 0x06054b50 && $0 + u16($0 + 20) == end
    }) else { return false }
    let count = u16(footer + 10), start = u32(footer + 16)
    guard u32(footer + 4) == 0, u16(footer + 8) == count, (2...4096).contains(count),
          start + u32(footer + 12) == footer else { return false }
    var i = start, expanded = 0
    var entries = Set<String>()
    for _ in 0..<count {
      guard i + 46 <= footer, u32(i) == 0x02014b50, u16(i + 8) & 1 == 0,
            [0, 8].contains(u16(i + 10)), u16(i + 34) == 0 else { return false }
      let length = u16(i + 28), local = u32(i + 42)
      let next = i + 46 + length + u16(i + 30) + u16(i + 32)
      expanded += u32(i + 24)
      guard expanded <= 128 * 1024 * 1024, (1...1024).contains(length), next <= footer,
            local + 30 <= start, u32(local) == 0x04034b50, u16(local + 26) == length,
            u16(local + 6) == u16(i + 8), u16(local + 8) == u16(i + 10),
            local + 30 + length + u16(local + 28) + u32(i + 20) <= start else { return false }
      let name = data[(i + 46)..<(i + 46 + length)]
      guard name == data[(local + 30)..<(local + 30 + length)],
            let path = String(data: name, encoding: .utf8), !path.hasPrefix("/"),
            !path.contains("\\"), !path.contains("\0"), !path.split(separator: "/").contains(".."),
            !path.lowercased().hasSuffix("vbaproject.bin"), entries.insert(path).inserted
      else { return false }
      i = next
    }
    return i == footer && entries.contains("[Content_Types].xml") && entries.contains("word/document.xml")
  }

  static func inbox(_ group: URL) throws -> URL {
    try directory(group.appendingPathComponent("TaskInbox", isDirectory: true), create: true)
  }

  static func pending(in inbox: URL) throws -> [URL] {
    let urls = try FileManager.default.contentsOfDirectory(at: inbox,
      includingPropertiesForKeys: [.creationDateKey], options: [.skipsHiddenFiles])
    return urls.filter { valid($0.lastPathComponent, extensions: ["ready"]) }.sorted {
      let a = try? $0.resourceValues(forKeys: [.creationDateKey]).creationDate
      let b = try? $1.resourceValues(forKeys: [.creationDateKey]).creationDate
      return (a ?? .distantPast) < (b ?? .distantPast)
    }
  }

  func publish(from staging: URL) throws {
    let inbox = staging.deletingLastPathComponent()
    guard try Self.pending(in: inbox).count < 10 else { throw Failure.full }
    try JSONEncoder().encode(self).write(to: staging.appendingPathComponent("manifest.json"), options: .atomic)
    // Same parent, so the rename publishes the entire batch at once.
    try FileManager.default.moveItem(at: staging, to: inbox.appendingPathComponent(Self.id() + ".ready"))
  }
}
