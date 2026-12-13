import Foundation
import ImageIO
import CoreGraphics
import CryptoKit

struct Frame: Identifiable {
    let url: URL
    let id: String
    let capture: Date?
    let aspect: Double
}

struct Evidence {
    let colors: [UInt8]
    let quality: Double

    init?(image: CGImage) {
        let side = 64
        var pixels = [UInt8](repeating: 0, count: side * side * 4)
        let drawn = pixels.withUnsafeMutableBytes { bytes -> Bool in
            guard let context = CGContext(data: bytes.baseAddress, width: side, height: side,
                bitsPerComponent: 8, bytesPerRow: side * 4, space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return false }
            context.interpolationQuality = .medium
            context.draw(image, in: CGRect(x: 0, y: 0, width: side, height: side))
            return true
        }
        guard drawn else { return nil }
        var cells = [Int](repeating: 0, count: 8 * 8 * 3)
        var luma = [Int](repeating: 0, count: side * side)
        var clipped = 0
        for y in 0..<side {
            for x in 0..<side {
                let i = y * side + x
                let cell = ((y / 8) * 8 + x / 8) * 3
                for channel in 0..<3 { cells[cell + channel] += Int(pixels[i * 4 + channel]) }
                let value = (Int(pixels[i*4]) * 3 + Int(pixels[i*4+1]) * 6 + Int(pixels[i*4+2])) / 10
                luma[i] = value
                if value < 8 || value > 247 { clipped += 1 }
            }
        }
        var edges = 0
        for y in 1..<side-1 {
            for x in 1..<side-1 {
                let i = y * side + x
                edges += min(120, abs(4*luma[i] - luma[i-1] - luma[i+1] - luma[i-side] - luma[i+side]))
            }
        }
        colors = cells.map { UInt8($0 / 64) }
        quality = Double(edges) / Double((side-2)*(side-2)) - 20 * Double(clipped) / Double(side*side)
    }

    func resembles(_ other: Self) -> Bool {
        var distance = 0
        for (a, b) in zip(colors, other.colors) { distance += abs(Int(a) - Int(b)) }
        return distance <= colors.count * 9
    }
}

struct Moment: Identifiable {
    let frames: [Frame]
    let suggested: String
    var id: String { frames[0].id }
}

enum PhotoLibrary {
    static let previews = Set(["jpg", "jpeg", "heic", "heif", "png", "webp", "tif", "tiff"])
    static let raw = Set(["rw2", "dng", "arw", "cr2", "cr3", "nef", "raf", "orf"])

    static func thumbnail(_ url: URL, size: Int) -> CGImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL,
            [kCGImageSourceShouldCache: false] as CFDictionary) else { return nil }
        return CGImageSourceCreateThumbnailAtIndex(source, 0, [
            (size > 360 ? kCGImageSourceCreateThumbnailFromImageAlways : kCGImageSourceCreateThumbnailFromImageIfAbsent): true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: size,
            kCGImageSourceShouldCacheImmediately: true
        ] as CFDictionary)
    }

    static func scan(_ folder: URL, update: ([Moment], Int, Bool) async -> Void) async throws {
        let keys: Set<URLResourceKey> = [.isRegularFileKey, .isDirectoryKey, .isSymbolicLinkKey,
                                         .fileSizeKey, .contentModificationDateKey]
        var unreadable = 0
        guard let files = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: Array(keys),
            options: [.skipsHiddenFiles, .skipsPackageDescendants], errorHandler: { _, _ in
                unreadable += 1
                return true
            }) else { throw CocoaError(.fileReadNoPermission) }
        let clock = DateFormatter()
        clock.locale = Locale(identifier: "en_US_POSIX")
        clock.timeZone = TimeZone(secondsFromGMT: 0)
        clock.dateFormat = "yyyy:MM:dd HH:mm:ss"
        var sources: [Frame] = []
        // A successfully indexed camera JPEG supplies the preview for its RAW companion.
        var jpegStems = Set<URL>()
        for case let url as URL in files {
            try Task.checkCancellation()
            let ext = url.pathExtension.lowercased()
            guard let info = try? url.resourceValues(forKeys: keys) else { unreadable += 1; continue }
            if info.isSymbolicLink == true { files.skipDescendants(); continue }
            if info.isDirectory == true {
                if url.lastPathComponent.hasPrefix("_PhotoCull") { files.skipDescendants() }
                continue
            }
            guard info.isRegularFile == true, previews.contains(ext) || raw.contains(ext) else { continue }
            let frame: Frame? = autoreleasepool {
                guard let source = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary),
                      let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
                      let w = props[kCGImagePropertyPixelWidth] as? Int,
                      let h = props[kCGImagePropertyPixelHeight] as? Int, min(w,h) > 0 else { return nil }
                let exif = props[kCGImagePropertyExifDictionary] as? [CFString: Any]
                var capture = (exif?[kCGImagePropertyExifDateTimeOriginal] as? String).flatMap { clock.date(from: $0) }
                if let date = capture, let digits = exif?[kCGImagePropertyExifSubsecTimeOriginal] as? String,
                   digits.allSatisfy(\.isNumber), let fraction = Double("0." + digits) {
                    capture = date.addingTimeInterval(fraction)
                }
                let orientation = props[kCGImagePropertyOrientation] as? Int ?? 1
                let aspect = (5...8).contains(orientation) ? Double(h)/Double(w) : Double(w)/Double(h)
                let fingerprint = url.path + "\u{0}" + String(info.fileSize ?? -1) + "\u{0}" +
                    String(info.contentModificationDate?.timeIntervalSince1970 ?? 0)
                return Frame(url: url, id: SHA256.hash(data: Data(fingerprint.utf8)).map { String(format:"%02x",$0) }.joined(),
                             capture: capture, aspect: aspect)
            }
            if let frame {
                sources.append(frame)
                if ["jpg","jpeg"].contains(ext) { jpegStems.insert(url.deletingPathExtension()) }
            } else { unreadable += 1 }
        }
        sources.removeAll { raw.contains($0.url.pathExtension.lowercased()) && jpegStems.contains($0.url.deletingPathExtension()) }
        sources.sort {
            let a = $0.capture ?? .distantFuture, b = $1.capture ?? .distantFuture
            return a == b ? $0.url.path < $1.url.path : a < b
        }
        var stack: [(Frame, Evidence)] = []
        var batch: [Moment] = []
        func finishStack() {
            guard var best = stack.first else { return }
            for entry in stack.dropFirst() where entry.1.quality > best.1.quality { best = entry }
            batch.append(Moment(frames: stack.map { $0.0 }, suggested: best.0.id))
            stack.removeAll(keepingCapacity: true)
        }
        var lastUpdate = Date.distantPast
        for frame in sources {
            try Task.checkCancellation()
            let evidence = autoreleasepool { thumbnail(frame.url, size: 160).flatMap(Evidence.init) }
            guard let evidence else { unreadable += 1; continue }
            let related: Bool
            if let first = stack.first?.0, let start = first.capture, let time = frame.capture {
                related = first.url.deletingLastPathComponent() == frame.url.deletingLastPathComponent()
                    && time.timeIntervalSince(start) <= 3 && stack.count < 24
                    && stack.allSatisfy { abs($0.0.aspect/frame.aspect - 1) < 0.02 && $0.1.resembles(evidence) }
            } else { related = false }
            if !related { finishStack() }
            stack.append((frame, evidence))
            if !batch.isEmpty, Date().timeIntervalSince(lastUpdate) >= 0.15 {
                await update(batch, unreadable, false)
                batch.removeAll(keepingCapacity: true)
                lastUpdate = Date()
            }
        }
        finishStack()
        try Task.checkCancellation()
        await update(batch, unreadable, true)
    }
}
