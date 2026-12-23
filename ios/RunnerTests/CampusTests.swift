import Flutter
import XCTest
@testable import Runner

final class CampusTests: XCTestCase {
  func testIdentityRoutesAreFixedAndDeclared() {
    let schemes = Bundle.main.object(forInfoDictionaryKey: "LSApplicationQueriesSchemes") as? [String]
    for target in ["pinduoduo", "taobao"] {
      XCTAssertTrue(schemes?.contains(target) == true)
      XCTAssertEqual(IOSCampus.identityURL(target)?.scheme, target)
    }
    XCTAssertEqual(IOSCampus.identityURL("pinduoduo")?.query, "tab=ID_CODE")
    XCTAssertEqual(IOSCampus.identityURL("taobao")?.host, "m.taobao.com")
    XCTAssertNil(IOSCampus.identityURL("taobao://other"))
    XCTAssertNil(IOSCampus.identityURL("unknown"))
  }

  func testUnavailableAppAndInvalidTargetNeverOpen() {
    let campus = IOSCampus(canOpen: { _ in false }, open: { _, _ in XCTFail("Unexpected handoff") })
    for (target, code) in [("pinduoduo", "activity_not_found"), ("other", "bad_args")] {
      let call = FlutterMethodCall(methodName: "openCampusIdentity", arguments: ["target": target])
      var error: FlutterError?
      let handled = campus.handle(call) { error = $0 as? FlutterError }
      XCTAssertTrue(handled)
      XCTAssertEqual(error?.code, code)
    }
  }

  func testHandoffWaitsForSystemResult() {
    var finish: ((Bool) -> Void)?
    let campus = IOSCampus(canOpen: { _ in true }, open: { url, callback in
      XCTAssertEqual(url, IOSCampus.identityURL("taobao"))
      finish = callback
    })
    let call = FlutterMethodCall(methodName: "openCampusIdentity", arguments: [
      "target": "taobao", "url": "other://ignored",
    ])
    var responses: [Bool] = []
    let handled = campus.handle(call) { if let value = $0 as? Bool { responses.append(value) } }
    XCTAssertTrue(handled)
    XCTAssertTrue(responses.isEmpty)
    finish?(false)
    XCTAssertEqual(responses, [false])
  }

  func testInvalidPreviewAndUnsupportedMethods() {
    let campus = IOSCampus()
    var shown: Bool?
    let preview = FlutterMethodCall(methodName: "showCaptchaPreview", arguments: nil)
    let handled = campus.handle(preview) { shown = $0 as? Bool }
    XCTAssertTrue(handled)
    XCTAssertEqual(shown, false)
    for method in ["pinCampusIdentity", "ocrCaptcha", "unknown"] {
      let call = FlutterMethodCall(methodName: method, arguments: nil)
      let claimed = campus.handle(call) { _ in XCTFail("Unexpected response") }
      XCTAssertFalse(claimed)
    }
  }
}
