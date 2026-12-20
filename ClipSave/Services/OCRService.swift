import Foundation
import Vision
import CoreGraphics
import ImageIO

enum OCRService {
    static func recognize(imageData: Data) -> String {
        guard !imageData.isEmpty else { return "" }
        guard let source = CGImageSourceCreateWithData(imageData as CFData, nil),
              let cgImage = CGImageSourceCreateImageAtIndex(source, 0, nil) else { return "" }

        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = true
        request.recognitionLanguages = ["zh-Hans", "zh-Hant", "en-US"]

        let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
        do {
            try handler.perform([request])
        } catch {
            return ""
        }
        guard let observations = request.results, !observations.isEmpty else { return "" }

        let totalHeight = observations.reduce(CGFloat(0)) { $0 + $1.boundingBox.height }
        let avgHeight = totalHeight / CGFloat(observations.count)
        let rowTolerance = avgHeight * 0.4

        let sorted = observations.sorted { a, b in
            let ra = a.boundingBox
            let rb = b.boundingBox
            let cyA = ra.origin.y + ra.size.height / 2
            let cyB = rb.origin.y + rb.size.height / 2
            if abs(cyA - cyB) <= rowTolerance {
                let cxA = ra.origin.x + ra.size.width / 2
                let cxB = rb.origin.x + rb.size.width / 2
                if cxA < cxB { return true }
                if cxA > cxB { return false }
                return false
            }
            return cyA > cyB
        }

        var result = ""
        var lastY: CGFloat = -1
        for obs in sorted {
            guard let candidate = obs.topCandidates(1).first else { continue }
            let rect = obs.boundingBox
            let currentY = rect.origin.y + rect.size.height / 2
            if !result.isEmpty, lastY >= 0 {
                if abs(currentY - lastY) > rowTolerance {
                    result += "\n"
                } else {
                    result += " "
                }
            }
            result += candidate.string
            lastY = currentY
        }
        return result
    }
}
