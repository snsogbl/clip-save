import Foundation
import CoreImage
import CoreImage.CIFilterBuiltins
import AppKit
import ImageIO

enum QRCodeService {
    private static let ciContext = CIContext()

    static func recognize(in imageData: Data) -> String? {
        guard let source = CGImageSourceCreateWithData(imageData as CFData, nil),
              let cgImage = CGImageSourceCreateImageAtIndex(source, 0, nil) else { return nil }
        let ciImage = CIImage(cgImage: cgImage)
        let detector = CIDetector(ofType: CIDetectorTypeQRCode,
                                  context: nil,
                                  options: [CIDetectorAccuracy: CIDetectorAccuracyHigh])
        guard let features = detector?.features(in: ciImage) else { return nil }
        for feature in features {
            if let qr = feature as? CIQRCodeFeature, let message = qr.messageString, !message.isEmpty {
                return message
            }
        }
        return nil
    }

    static func detect(in imageData: Data) -> Bool {
        recognize(in: imageData) != nil
    }

    static func generate(content: String, size: Int = 256) -> Data? {
        guard !content.isEmpty, let data = content.data(using: .utf8) else { return nil }
        let filter = CIFilter.qrCodeGenerator()
        filter.message = data
        filter.correctionLevel = "M"
        guard let output = filter.outputImage else { return nil }
        let extent = output.extent
        let moduleCount = Int(extent.width)
        guard moduleCount > 0 else { return nil }
        let target = max(64, size)
        let quiet = 4
        let totalModules = moduleCount + quiet * 2
        let scale = max(1, target / totalModules)
        let imageSize = totalModules * scale
        let padding = (target - imageSize) / 2

        let colorSpace = CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(data: nil, width: target, height: target, bitsPerComponent: 8,
                                  bytesPerRow: 0, space: colorSpace,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: target, height: target))
        ctx.interpolationQuality = .none

        if let cg = ciContext.createCGImage(output, from: extent) {
            let drawRect = CGRect(x: padding + quiet * scale, y: padding + quiet * scale,
                                  width: moduleCount * scale, height: moduleCount * scale)
            // CI image coordinates are bottom-left; CGContext here is bottom-left too.
            ctx.draw(cg, in: drawRect)
        }
        guard let result = ctx.makeImage() else { return nil }
        return ClipboardMonitor.encodePNG(result)
    }
}
