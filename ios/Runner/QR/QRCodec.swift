import CommonCrypto
import CryptoKit
import Foundation
import Security
import zlib

// Only fixed error codes cross the channel. JSON and crypto errors may contain private data.
enum QRFailure: String, Error {
    case invalid, capacity, crypto, camera, launch, save, file, busy
}

enum QRCodec {
    static let maxText = 2953
    static let friendLimit = 256 * 1024
    static let settingsLimit = 64 * 1024
    private static let friend = "NCF1:"
    private static let plain = "NCS1:"
    private static let encrypted = "NCE1:"
    private static let saltLength = 16
    private static let headerLength = saltLength + 12
    private static let tagLength = 16
    private static let packetLimit = (maxText - 5) / 4 * 3

    static func encodeFriend(_ document: String) throws -> String {
        guard !document.isEmpty, document.utf8.count <= friendLimit else { throw QRFailure.capacity }
        let payload = try compress(Data(document.utf8), level: Z_DEFAULT_COMPRESSION, limit: packetLimit)
        return friend + payload.base64EncodedString()
    }

    static func decodeFriend(_ text: String) throws -> String {
        guard text.hasPrefix(friend), text.utf8.count <= maxText else { throw QRFailure.invalid }
        let bytes = try packet(text, failure: .invalid)
        let raw = try decompress(bytes, limit: friendLimit)
        guard let document = String(data: raw, encoding: .utf8) else { throw QRFailure.invalid }
        // FriendPlan.decode validates the schedule structure and its SHA-256 digest in Dart.
        return document
    }

    static func checkSettings(_ text: String) throws -> String {
        let secure = text.hasPrefix(encrypted)
        guard secure || text.hasPrefix(plain) else { throw QRFailure.invalid }
        guard text.utf8.count <= maxText else { throw secure ? QRFailure.crypto : QRFailure.invalid }
        return text
    }

    static func encodeSettings(_ document: String, password: String?) throws -> String {
        guard document.utf8.count <= settingsLimit else { throw QRFailure.capacity }
        var raw = Data(document.utf8)
        defer { raw.resetBytes(in: 0..<raw.count) }
        try validate(raw, secure: password != nil)
        let overhead = password == nil ? tagLength : headerLength + tagLength
        var payload = try compress(raw, level: Z_BEST_COMPRESSION, limit: packetLimit - overhead)
        defer { payload.resetBytes(in: 0..<payload.count) }
        guard let password = password else {
            return plain + (checksum(payload) + payload).base64EncodedString()
        }
        var header = Data(count: headerLength)
        let status = header.withUnsafeMutableBytes { bytes in
            SecRandomCopyBytes(kSecRandomDefault, headerLength, bytes.baseAddress!)
        }
        guard status == errSecSuccess else { throw QRFailure.crypto }
        do {
            let key = try derive(password, header: header)
            let box = try AES.GCM.seal(payload, using: key,
                                       nonce: AES.GCM.Nonce(data: header.dropFirst(saltLength)),
                                       authenticating: Data(encrypted.utf8) + header)
            return encrypted + (header + box.ciphertext + box.tag).base64EncodedString()
        } catch { throw QRFailure.crypto }
    }

    static func decodeSettings(_ text: String, password: String?) throws -> String {
        let secure = try checkSettings(text).hasPrefix(encrypted)
        let bytes = try packet(text, failure: secure ? .crypto : .invalid)
        var payload: Data
        if secure {
            guard let password = password, bytes.count > headerLength + tagLength else {
                throw QRFailure.crypto
            }
            let header = bytes.prefix(headerLength)
            do {
                let key = try derive(password, header: header)
                // CryptoKit's combined representation starts at the 12-byte nonce.
                let box = try AES.GCM.SealedBox(combined: Data(bytes.dropFirst(saltLength)))
                payload = try AES.GCM.open(box, using: key, authenticating: Data(encrypted.utf8) + header)
            } catch { throw QRFailure.crypto }
        } else {
            guard bytes.count > tagLength else { throw QRFailure.invalid }
            payload = Data(bytes.dropFirst(tagLength))
            guard bytes.prefix(tagLength) == checksum(payload) else { throw QRFailure.invalid }
        }
        defer { payload.resetBytes(in: 0..<payload.count) }
        var raw = try decompress(payload, limit: settingsLimit)
        defer { raw.resetBytes(in: 0..<raw.count) }
        guard let document = String(data: raw, encoding: .utf8) else { throw QRFailure.invalid }
        try validate(raw, secure: secure)
        return document
    }

    private static func packet(_ text: String, failure: QRFailure) throws -> Data {
        let encoded = String(text.dropFirst(5))
        guard !encoded.isEmpty, let bytes = Data(base64Encoded: encoded),
              bytes.base64EncodedString() == encoded else { throw failure }
        return bytes
    }

    private static func checksum(_ payload: Data) -> Data {
        Data(SHA256.hash(data: Data(plain.utf8) + payload).prefix(tagLength))
    }

    private static func derive(_ password: String, header: Data) throws -> SymmetricKey {
        // Kotlin String.length counts UTF-16 code units. Use the original UTF-8 bytes for PBKDF2.
        guard (8...128).contains(password.utf16.count),
              !password.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw QRFailure.crypto }
        var secret = Array(password.utf8)
        var key = [UInt8](repeating: 0, count: 32)
        defer {
            secret.withUnsafeMutableBytes { _ = $0.initializeMemory(as: UInt8.self, repeating: 0) }
            key.withUnsafeMutableBytes { _ = $0.initializeMemory(as: UInt8.self, repeating: 0) }
        }
        let status = secret.withUnsafeBytes { input in
            header.withUnsafeBytes { salt in
                CCKeyDerivationPBKDF(CCPBKDFAlgorithm(kCCPBKDF2),
                                      input.bindMemory(to: Int8.self).baseAddress, input.count,
                                      salt.bindMemory(to: UInt8.self).baseAddress, saltLength,
                                      CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA256), 600_000, &key, 32)
            }
        }
        guard status == kCCSuccess else { throw QRFailure.crypto }
        return SymmetricKey(data: key)
    }

    // Dart owns the settings allowlist. Check decoded keys here too, including JSON escapes.
    private static func validate(_ raw: Data, secure: Bool) throws {
        guard let root = (try? JSONSerialization.jsonObject(with: raw)) as? [String: Any] else {
            throw QRFailure.invalid
        }
        func visit(_ value: Any, depth: Int) throws {
            guard depth <= 64 else { throw QRFailure.invalid }
            if let fields = value as? [String: Any] {
                for (name, child) in fields {
                    if !secure && name == "credentials" { throw QRFailure.invalid }
                    try visit(child, depth: depth + 1)
                }
            } else if let list = value as? [Any] {
                for child in list { try visit(child, depth: depth + 1) }
            }
        }
        try visit(root, depth: 0)
    }

    private static func compress(_ raw: Data, level: Int32, limit: Int) throws -> Data {
        var result = Data(count: limit)
        var size = uLongf(limit)
        let status = result.withUnsafeMutableBytes { output in
            raw.withUnsafeBytes { input in
                compress2(output.bindMemory(to: Bytef.self).baseAddress, &size,
                          input.bindMemory(to: Bytef.self).baseAddress, uLong(input.count), level)
            }
        }
        guard status == Z_OK else {
            result.resetBytes(in: 0..<result.count)
            throw QRFailure.capacity
        }
        result.count = Int(size)
        return result
    }

    private static func decompress(_ payload: Data, limit: Int) throws -> Data {
        var raw = Data(count: limit + 1)
        var stream = z_stream()
        guard inflateInit_(&stream, ZLIB_VERSION, Int32(MemoryLayout<z_stream>.size)) == Z_OK else {
            throw QRFailure.invalid
        }
        defer { inflateEnd(&stream) }
        let status = raw.withUnsafeMutableBytes { output in
            payload.withUnsafeBytes { input in
                stream.next_in = UnsafeMutablePointer(mutating: input.bindMemory(to: Bytef.self).baseAddress)
                stream.avail_in = uInt(input.count)
                stream.next_out = output.bindMemory(to: Bytef.self).baseAddress
                stream.avail_out = uInt(output.count)
                return inflate(&stream, Z_FINISH)
            }
        }
        guard status == Z_STREAM_END, stream.avail_in == 0, stream.total_out > 0,
              stream.total_out <= uLong(limit) else {
            raw.resetBytes(in: 0..<raw.count)
            throw QRFailure.invalid
        }
        raw.count = Int(stream.total_out)
        return raw
    }
}
