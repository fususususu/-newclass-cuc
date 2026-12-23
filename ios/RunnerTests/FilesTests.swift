import UIKit
import XCTest
@testable import Runner

final class FilesTests: XCTestCase {
  private let fm = FileManager.default
  private let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)

  override func setUpWithError() throws {
    try fm.createDirectory(at: root, withIntermediateDirectories: false)
  }

  override func tearDownWithError() throws {
    try fm.removeItem(at: root)
  }

  private func sample() -> Data {
    UIGraphicsImageRenderer(size: CGSize(width: 12, height: 8)).pngData { context in
      UIColor.red.setFill()
      context.fill(CGRect(x: 0, y: 0, width: 12, height: 8))
    }
  }

  func testShareIsPublishedOnceAndImportedAsNewPrivateCopy() throws {
    let store = IOSFileStore(support: root)
    XCTAssertNil(try store.takeShare(group: nil))
    let inbox = try SharePayload.inbox(root)
    let staging = inbox.appendingPathComponent(".test.part")
    try fm.createDirectory(at: staging, withIntermediateDirectories: false)
    let name = SharePayload.id() + ".png"
    let bytes = sample()
    try bytes.write(to: staging.appendingPathComponent(name))
    XCTAssertNil(try store.takeShare(group: root))
    try SharePayload(text: "实验", files: [name, "../" + name]).publish(from: staging)
    let draft = try XCTUnwrap(store.takeShare(group: root))
    XCTAssertEqual(draft["text"] as? String, "实验")
    XCTAssertEqual(draft["skipped"] as? Bool, true)
    let files = try XCTUnwrap(draft["files"] as? [String])
    XCTAssertEqual(files.count, 1)
    let copy = URL(fileURLWithPath: try XCTUnwrap(files.first))
    XCTAssertNotEqual(copy.lastPathComponent, name)
    XCTAssertEqual(copy.deletingLastPathComponent().lastPathComponent, "task_images")
    XCTAssertEqual(try SharePayload.read(copy), bytes)
    XCTAssertNil(try store.takeShare(group: root))
  }

  func testRejectsLinksAndMalformedDocuments() throws {
    let store = IOSFileStore(support: root)
    let file = root.appendingPathComponent("source")
    try sample().write(to: file)
    let link = root.appendingPathComponent("link")
    try fm.createSymbolicLink(at: link, withDestinationURL: file)
    XCTAssertThrowsError(try SharePayload.read(link))
    XCTAssertThrowsError(try SharePayload.read(file, limit: 1))
    XCTAssertThrowsError(try store.attach(sample(), document: true))
    XCTAssertThrowsError(try store.document("../" + SharePayload.id() + ".docx"))
    XCTAssertThrowsError(try SharePayload.detect(Data("%PDF-no-pages".utf8), document: true))
    XCTAssertThrowsError(try SharePayload.detect(Data("PK\u{03}\u{04}word/document.xml".utf8), document: true))
    try fm.createSymbolicLink(at: root.appendingPathComponent("task_images"), withDestinationURL: root)
    XCTAssertThrowsError(try store.attach(sample(), document: false))
  }

  func testDiagnosticTextExport() throws {
    let name = "newclass-diagnostics.txt"
    let bytes = Data("newclass 诊断报告\n系统调度 RUNNING".utf8)
    let url = try IOSFileStore.prepareExport(name, data: bytes)
    defer { try? fm.removeItem(at: url.deletingLastPathComponent()) }
    XCTAssertEqual(try Data(contentsOf: url), bytes)
    XCTAssertThrowsError(try IOSFileStore.prepareExport("other.txt", data: bytes))
    XCTAssertThrowsError(try IOSFileStore.prepareExport(name, data: sample()))
    XCTAssertThrowsError(try IOSFileStore.prepareExport(name, data: bytes + Data(count: 8192)))
  }

  func testPrivateWallpaperAndExportValidation() throws {
    let store = IOSFileStore(support: root)
    let png = sample()
    let jpeg = try IOSFileStore.normalize(png)
    XCTAssertThrowsError(try store.storeWallpaper(png))
    let name = try store.storeWallpaper(jpeg)
    XCTAssertTrue(SharePayload.valid(name, extensions: ["jpg"]))
    XCTAssertEqual(try store.wallpaper(name, delete: false), jpeg)
    XCTAssertThrowsError(try store.wallpaper("../" + name, delete: true))
    XCTAssertNil(try store.wallpaper(name, delete: true))
    XCTAssertThrowsError(try store.wallpaper(name, delete: false))
    XCTAssertThrowsError(try IOSFileStore.prepareExport("../课表.png", data: png))
    XCTAssertThrowsError(try IOSFileStore.prepareExport("课表.ics", data: png))
    let calendar = Data("BEGIN:VCALENDAR\r\nEND:VCALENDAR\r\n".utf8)
    let url = try IOSFileStore.prepareExport("学期课表.ics", data: calendar)
    defer { try? fm.removeItem(at: url.deletingLastPathComponent()) }
    XCTAssertEqual(try SharePayload.read(url), calendar)
  }
}
