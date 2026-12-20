import AppKit
import Foundation
import ImageIO
import UniformTypeIdentifiers

final class ClipboardMonitor {
    static let shared = ClipboardMonitor()

    var onChanged: (() -> Void)?
    var onItemSaved: ((ClipboardItem) -> Void)?
    var onOCRUpdated: ((String, String) -> Void)?

    private var timer: Timer?
    private var lastChangeCount = 0
    private let processQueue = DispatchQueue(label: "com.snso.clipsave.clipboard-process", qos: .userInitiated)
    private var lastTextContent = ""
    private var lastImageHash = ""
    private var lastFileHash = ""
    private var started = false

    private enum Snapshot {
        case image(Data, String)
        case files([String], String)
        case text(String, String)
        case none
    }

    func start() {
        guard !started else { return }
        started = true
        lastChangeCount = 0
        let t = Timer(timeInterval: 0.08, repeats: true) { [weak self] _ in
            self?.tick()
        }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        started = false
    }

    private func tick() {
        let pb = NSPasteboard.general
        let current = pb.changeCount
        if current == lastChangeCount { return }
        lastChangeCount = current
        let source = NSWorkspace.shared.frontmostApplication?.localizedName ?? "Unknown"
        let snapshot = captureSnapshot(pb, source: source)
        processQueue.async { [weak self] in
            self?.process(snapshot)
        }
    }

    private func captureSnapshot(_ pb: NSPasteboard, source: String) -> Snapshot {
        let imageTypes = [
            "public.tiff", "public.png", "public.jpeg", "com.compuserve.gif",
            "public.image", "com.apple.pict", "com.microsoft.bmp"
        ]
        for typeName in imageTypes {
            if let data = pb.data(forType: NSPasteboard.PasteboardType(typeName)), !data.isEmpty {
                return .image(data, source)
            }
        }
        if let image = NSImage(pasteboard: pb), let tiff = image.tiffRepresentation, !tiff.isEmpty {
            return .image(tiff, source)
        }

        var urls = pb.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
        if urls.isEmpty {
            let legacy = NSPasteboard.PasteboardType("NSFilenamesPboardType")
            if let list = pb.propertyList(forType: legacy) as? [String] {
                urls = list.map { URL(fileURLWithPath: $0) }
            }
        }
        let paths = urls.filter { $0.isFileURL }.map { $0.path }
        if !paths.isEmpty {
            return .files(paths, source)
        }

        if let text = pb.string(forType: .string), !text.isEmpty {
            return .text(text, source)
        }
        return .none
    }

    private func process(_ snapshot: Snapshot) {
        switch snapshot {
        case .none:
            return
        case .image(let rawData, let source):
            guard let converted = Self.convertToPNG(rawData) else { return }
            let hash = ClipboardContentHelper.sha256Hex(converted.png)
            if hash == lastImageHash { return }
            lastImageHash = hash
            lastTextContent = ""
            lastFileHash = ""
            handleImage(png: converted.png, width: converted.width, height: converted.height,
                        format: converted.format, hash: hash, source: source)
        case .files(let paths, let source):
            guard let data = try? JSONSerialization.data(withJSONObject: paths, options: [.withoutEscapingSlashes]),
                  let fileJSON = String(data: data, encoding: .utf8) else { return }
            let fileHash = ClipboardContentHelper.filePathsHash(fileJSON)
            if fileHash == lastFileHash { return }
            lastFileHash = fileHash
            lastTextContent = ""
            lastImageHash = ""
            handleFiles(fileJSON: fileJSON, paths: paths, hash: fileHash, source: source)
        case .text(let content, let source):
            if content == lastTextContent { return }
            lastTextContent = content
            lastImageHash = ""
            lastFileHash = ""
            handleText(content, source: source)
        }
    }

    private func handleText(_ content: String, source: String) {
        let now = Date()
        var item = ClipboardItem(
            id: "\(Int64(now.timeIntervalSince1970 * 1_000_000_000))",
            content: content,
            contentType: ClipboardContentHelper.detectContentType(content),
            contentHash: "",
            imageData: nil,
            filePaths: "",
            fileInfo: "",
            timestamp: now,
            source: source,
            charCount: content.count,
            wordCount: ClipboardContentHelper.countWords(content),
            isFavorite: 0,
            ocrText: ""
        )
        item.contentHash = ClipboardContentHelper.contentHash(for: item)
        let saved = Database.shared.saveClipboardItem(item)
        item.id = saved.id
        DispatchQueue.main.async { [weak self] in
            self?.onItemSaved?(item)
            self?.onChanged?()
        }
    }

    private func handleFiles(fileJSON: String, paths: [String], hash: String, source: String) {
        let infos = paths.map { ClipboardContentHelper.makeFileInfo(path: $0) }
        guard let infoData = try? JSONEncoder().encode(infos),
              let infoJSON = String(data: infoData, encoding: .utf8) else { return }
        let content = ClipboardContentHelper.makeDisplayDescription(for: paths, infos: infos)
        let now = Date()
        var item = ClipboardItem(
            id: "\(Int64(now.timeIntervalSince1970 * 1_000_000_000))",
            content: content,
            contentType: "File",
            contentHash: "",
            imageData: nil,
            filePaths: fileJSON,
            fileInfo: infoJSON,
            timestamp: now,
            source: source,
            charCount: content.count,
            wordCount: paths.count,
            isFavorite: 0,
            ocrText: ""
        )
        item.contentHash = hash
        let saved = Database.shared.saveClipboardItem(item)
        item.id = saved.id
        DispatchQueue.main.async { [weak self] in
            self?.onItemSaved?(item)
            self?.onChanged?()
        }
    }

    private func handleImage(png: Data, width: Int, height: Int, format: String, hash: String, source: String) {
        let now = Date()
        let desc = "图片 \(width)x\(height) (\(format))"
        var item = ClipboardItem(
            id: "\(Int64(now.timeIntervalSince1970 * 1_000_000_000))",
            content: desc,
            contentType: "Image",
            contentHash: hash,
            imageData: png,
            filePaths: "",
            fileInfo: "",
            timestamp: now,
            source: source,
            charCount: png.count,
            wordCount: 0,
            isFavorite: 0,
            ocrText: ""
        )
        let saved = Database.shared.saveClipboardItem(item)
        item.id = saved.id

        let existingOCR = Database.shared.existingOCRText(contentHash: hash)
        if !existingOCR.isEmpty {
            if let current = Database.shared.clipboardItem(id: saved.id), current.ocrText.isEmpty {
                Database.shared.updateOCRText(id: saved.id, text: existingOCR)
                item.ocrText = existingOCR
            } else if let current = Database.shared.clipboardItem(id: saved.id) {
                item.ocrText = current.ocrText
            }
            DispatchQueue.main.async { [weak self] in
                self?.onItemSaved?(item)
                self?.onOCRUpdated?(item.id, item.ocrText)
                self?.onChanged?()
            }
            return
        }

        DispatchQueue.main.async { [weak self] in
            self?.onItemSaved?(item)
            self?.onChanged?()
        }

        let itemID = saved.id
        let ocrData = png
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let text = OCRService.recognize(imageData: ocrData)
            if text.isEmpty { return }
            Database.shared.updateOCRText(id: itemID, text: text)
            DispatchQueue.main.async {
                self?.onOCRUpdated?(itemID, text)
                self?.onChanged?()
            }
        }
    }

    static func convertToPNG(_ data: Data) -> (png: Data, width: Int, height: Int, format: String)? {
        if let source = CGImageSourceCreateWithData(data as CFData, nil) {
            if let cgImage = CGImageSourceCreateImageAtIndex(source, 0, nil) {
                let width = cgImage.width
                let height = cgImage.height
                var format = "png"
                if let uti = CGImageSourceGetType(source) as String? {
                    format = formatName(fromUTI: uti)
                }
                if let png = encodePNG(cgImage) {
                    return (png, width, height, format)
                }
            }
        }
        if let image = NSImage(data: data), let tiff = image.tiffRepresentation,
           let rep = NSBitmapImageRep(data: tiff), let png = rep.representation(using: .png, properties: [:]) {
            return (png, rep.pixelsWide, rep.pixelsHigh, "png")
        }
        return nil
    }

    private static func formatName(fromUTI uti: String) -> String {
        let lower = uti.lowercased()
        if lower.contains("jpeg") || lower.contains("jpg") { return "jpeg" }
        if lower.contains("gif") { return "gif" }
        if lower.contains("tiff") { return "tiff" }
        if lower.contains("bmp") { return "bmp" }
        if lower.contains("webp") { return "webp" }
        return "png"
    }

    static func encodePNG(_ image: CGImage) -> Data? {
        let out = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(out, UTType.png.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(dest, image, nil)
        guard CGImageDestinationFinalize(dest) else { return nil }
        return out as Data
    }
}
