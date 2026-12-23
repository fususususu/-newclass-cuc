import CoreImage
import Foundation
import ImageIO
import UniformTypeIdentifiers
import Vision

enum QRImage {
    static let limit = 16 * 1024 * 1024
    // QR images are small. Use a deterministic CPU renderer even without Metal.
    private static let context = CIContext(options: [.useSoftwareRenderer: true])

    static func render(_ text: String) throws -> Data {
        let bytes = Data(text.utf8)
        guard bytes.count <= QRCodec.maxText else { throw QRFailure.capacity }
        let filter = CIFilter(name: "CIQRCodeGenerator", parameters: [
            "inputMessage": bytes,
            "inputCorrectionLevel": bytes.count <= 2331 ? "M" : "L"
        ])
        guard let output = filter?.outputImage, !output.extent.isEmpty,
              let source = Self.context.createCGImage(output, from: output.extent) else {
            throw QRFailure.capacity
        }
        // Keep whole modules and at least four white modules on every edge.
        let size = 1080
        let scale = size / (source.width + 8)
        let side = scale * source.width
        let offset = (size - side) / 2
        guard scale > 0, let context = CGContext(data: nil, width: size, height: size,
            bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceGray(),
            bitmapInfo: CGImageAlphaInfo.none.rawValue) else { throw QRFailure.capacity }
        context.setFillColor(gray: 1, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: size, height: size))
        context.interpolationQuality = .none
        context.draw(source, in: CGRect(x: offset, y: offset, width: side, height: side))
        let png = NSMutableData()
        guard let image = context.makeImage(),
              let destination = CGImageDestinationCreateWithData(png, UTType.png.identifier as CFString, 1, nil)
        else { throw QRFailure.capacity }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else { throw QRFailure.capacity }
        return png as Data
    }

    static func scan(_ data: Data) throws -> String {
        guard data.count <= limit,
              let source = CGImageSourceCreateWithData(data as CFData, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int,
              let height = properties[kCGImagePropertyPixelHeight] as? Int,
              (1...32768).contains(width), (1...32768).contains(height) else { throw QRFailure.invalid }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: 2048
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
            throw QRFailure.invalid
        }
        // Core Image can decode a flat QR code without loading Vision's neural
        // detector. Keep Vision for photos with more difficult backgrounds.
        let detector = CIDetector(ofType: CIDetectorTypeQRCode, context: context,
                                  options: [CIDetectorAccuracy: CIDetectorAccuracyHigh])
        if let features = detector?.features(in: CIImage(cgImage: image)) as? [CIQRCodeFeature],
           let payload = features.compactMap({ $0.messageString }).first {
            return payload
        }
        let request = VNDetectBarcodesRequest()
        #if targetEnvironment(simulator)
        request.usesCPUOnly = true
        request.revision = VNDetectBarcodesRequestRevision1
        #endif
        request.symbologies = [.qr]
        try VNImageRequestHandler(cgImage: image, options: [:]).perform([request])
        guard let code = request.results?.first?.payloadStringValue else { throw QRFailure.invalid }
        return code
    }
}
