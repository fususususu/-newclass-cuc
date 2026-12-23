import Foundation
import Testing
@testable import Runner

// JVM Deflater, PBKDF2WithHmacSHA256 and AES/GCM/NoPadding with the Android wire layout.
// The synthetic encrypted fixture uses salt 00...0f and nonce 10...1b.
struct QRTests {
    private let friend = #"["newclass-friends-1","2026-09-07",7,[[0,1,2,480,570,"数学","",""]],"5f8ea8ca5be373e4347115a1f97b9d646b4bc3dcad06dcadffb9b5093639c762"]"#
    private let friendCode = "NCF1:eJwVyrsJQzEMQNFdVMsg/yR7FuPC8gcC4RVxkUmyQrpAlkrmSB5cTnULHPPer21vs26XeYxtLCA4cmwoGxJAwVIILToMiTAKIXwf78/r+f/OakWIK82Weos6vfgZfBBrY7Mri+bBgTVo96O3QXy6lmaNlD373IUd1B+reich"
    private let plain = #"{"version":1,"items":{"cat":{"nickname":"小橘","enabled":true}}}"#
    private let plainCode = "NCS1:zGNmN1O7cH8IwVjjz9dxd3jaq1YqSy0qzszPU7Iy1FHKLEnNLVayqlZKTiwBUXmZydl5ibmpSlZKTzf0P1s5Q0lHKTUvMSknNUXJqqSoNLW2thYAFF8YqA=="
    private let secure = #"{"version":1,"items":{"cat":{"nickname":"小橘","enabled":true}},"credentials":{"account":"sample","password":"mock"}}"#
    private let secureCode = "NCE1:AAECAwQFBgcICQoLDA0ODxAREhMUFRYXGBkaG1CZkG9dVmmVAxOHuQMlDQcuuN/w8h1dA4FwFUSFsElAdeCFI4SMYjKwTuYA01SKgpzfUaz5K6dutf15oa6VzYge7MN1tpU1DkrpyvcSIgZO71wR+gRFoXZ01+nZZVW/LPWq40UpYQt46bvpDNmYSsKQxdywgNac8GeN00NF"
    private let phrase = "测试-QR-2026"

    @Test func androidVectors() throws {
        #expect(try QRCodec.decodeFriend(friendCode) == friend)
        #expect(try QRCodec.decodeSettings(plainCode, password: nil) == plain)
        #expect(try QRCodec.decodeSettings(secureCode, password: phrase) == secure)
        #expect(throws: QRFailure.invalid) { try QRCodec.decodeFriend(plainCode) }
        #expect(throws: QRFailure.invalid) { try QRCodec.decodeSettings(friendCode, password: nil) }
    }

    @Test func roundTripsAndImages() throws {
        let a = try QRCodec.encodeFriend(friend)
        let b = try QRCodec.encodeSettings(plain, password: nil)
        let c = try QRCodec.encodeSettings(secure, password: phrase)
        let d = try QRCodec.encodeSettings(secure, password: phrase)
        #expect(c != d)
        #expect(try QRCodec.decodeFriend(a) == friend)
        #expect(try QRCodec.decodeSettings(b, password: nil) == plain)
        #expect(try QRCodec.decodeSettings(c, password: phrase) == secure)
        for code in [a, b, c] {
            let png = try QRImage.render(code)
            #expect(try QRImage.scan(png) == code)
        }
    }

    @Test func authentication() throws {
        for bad in [nil, "short", "        ", String(repeating: "x", count: 129), "wrong-phrase"] {
            #expect(throws: QRFailure.crypto) { try QRCodec.decodeSettings(secureCode, password: bad) }
        }
        let bytes = try #require(Data(base64Encoded: String(secureCode.dropFirst(5))))
        for index in [0, 16, 28, bytes.count - 1] {
            var edited = bytes
            edited[index] ^= 1
            let code = "NCE1:" + edited.base64EncodedString()
            #expect(throws: QRFailure.crypto) { try QRCodec.decodeSettings(code, password: phrase) }
        }
    }

    @Test func invalidPackets() throws {
        for document in [secure, #"{"nested":[{"credent\u0069als":null}]}"#, "[]", "{}{}"] {
            #expect(throws: QRFailure.invalid) { try QRCodec.encodeSettings(document, password: nil) }
        }
        let forged = "NCS1:Qdss7XkaM+fdU5AYslfUDHjaHcuxEcIwEATAXi5WQqpunvcFGksvj16GwKMaSGmBjKagDmSijfbAjc1TNcRLQOosjnhApZ9Y0tWkEBGf9+P7eiKAJtfMBbG3nWMEaONC60nyv4pq3W12uJQtc5ZN3O+1zYNSdcUYPxq/KxQ="
        let trailing = "NCS1:QUmT69S7NXL4ddstqTyqOXjaq64FAAF1APkA"
        let oversized = "NCS1:GTHe4+rLejSPqb3wVnFJynja7cEBDQAwCAMwL5OBm7sgIXi/ENpOOpUHAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAADAbdkPKqsFOw=="
        for text in [forged, trailing, oversized, String(plainCode.dropLast()), "NCS1:!",
                     plainCode.replacingOccurrences(of: "zGNm", with: "aGNm")] {
            #expect(throws: QRFailure.invalid) { try QRCodec.decodeSettings(text, password: nil) }
        }
        #expect(throws: QRFailure.invalid) { try QRCodec.decodeFriend("NCF1:AAAA") }
        #expect(throws: QRFailure.crypto) { try QRCodec.checkSettings("NCE1:" + String(repeating: "a", count: 2949)) }
    }

    @Test func capacity() throws {
        let max = "{\"x\":\"" + String(repeating: "a", count: 65528) + "\"}"
        let code = try QRCodec.encodeSettings(max, password: nil)
        #expect(try QRCodec.decodeSettings(code, password: nil) == max)
        #expect(throws: QRFailure.capacity) { try QRCodec.encodeSettings(max + " ", password: nil) }
        let large = (0..<3000).map { String($0) }.joined(separator: ",")
        #expect(throws: QRFailure.capacity) { try QRCodec.encodeFriend(large) }
        #expect(throws: QRFailure.capacity) { try QRCodec.encodeSettings("{\"x\":\"\(large)\"}", password: phrase) }
    }
}
