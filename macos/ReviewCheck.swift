import Foundation
import ImageIO
import UniformTypeIdentifiers
import CryptoKit

@main struct ReviewCheck {
    static func require(_ condition: Bool, _ label: String) throws {
        if !condition { throw NSError(domain: "ReviewCheck", code: 1, userInfo: [NSLocalizedDescriptionKey: label]) }
    }

    static func jpeg(_ url: URL, time: String?, blue: Bool = false) throws {
        let space = CGColorSpaceCreateDeviceRGB()
        let ctx = CGContext(data: nil, width: 160, height: 100, bitsPerComponent: 8, bytesPerRow: 0,
            space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        ctx.setFillColor(red: blue ? 0.1 : 0.8, green: 0.3, blue: blue ? 0.8 : 0.1, alpha: 1)
        ctx.fill(CGRect(x: 0, y: 0, width: 160, height: 100))
        ctx.setFillColor(CGColor(gray: 0.7, alpha: 1))
        ctx.fill(CGRect(x: 12, y: 10, width: 15, height: 64))
        let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.jpeg.identifier as CFString, 1, nil)!
        var props: [CFString: Any] = [:]
        if let time { props[kCGImagePropertyExifDictionary] = [kCGImagePropertyExifDateTimeOriginal: time] }
        CGImageDestinationAddImage(dest,ctx.makeImage()!,props as CFDictionary)
        try require(CGImageDestinationFinalize(dest),"Unable to generate fixture")
    }

    @MainActor static func wait(_ model: ReviewModel) async throws {
        for _ in 0..<300 where model.busy { try await Task.sleep(nanoseconds: 20_000_000) }
        try require(!model.busy && model.message == nil,model.message ?? "Scan timed out")
    }

    @MainActor static func main() async throws {
        let fm = FileManager.default
        let base = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let folder = base.appendingPathComponent("Camera")
        let support = base.appendingPathComponent("Decisions")
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: base) }
        try jpeg(folder.appendingPathComponent("A.JPG"),time:"2026:11:15 10:00:00")
        try jpeg(folder.appendingPathComponent("B.JPG"),time:"2026:11:15 10:00:01")
        try jpeg(folder.appendingPathComponent("C.JPG"),time:"2026:11:15 10:00:02",blue:true)
        try jpeg(folder.appendingPathComponent("D.JPG"),time:"2026:11:15 10:00:20")
        try jpeg(folder.appendingPathComponent("E.JPG"),time:nil)
        try jpeg(folder.appendingPathComponent("F.JPG"),time:nil)
        try Data([1,2]).write(to:folder.appendingPathComponent("damaged.jpg"))
        try Data([5,6]).write(to:folder.appendingPathComponent("A.XMP"))
        func originals() throws -> [String: SHA256.Digest] {
            Dictionary(uniqueKeysWithValues: try fm.contentsOfDirectory(atPath:folder.path).map { name in
                (name, SHA256.hash(data: try Data(contentsOf:folder.appendingPathComponent(name))))
            })
        }
        let before = try originals()
        let model = ReviewModel(support:support)
        model.open(folder)
        try await wait(model)
        try require(model.moments.map { $0.frames.count } == [2,1,1,1,1] && model.skipped == 1, "Unexpected burst membership or unreadable count")
        let first = model.moments[0]
        try require(model.frame?.url.lastPathComponent == "A.JPG", "Unstable tie break")
        model.browse(1)
        try require(model.frame?.url.lastPathComponent == "B.JPG", "Arrow browsing failed")
        try require(model.choice(first).representative == first.suggested && !fm.fileExists(atPath:support.path), "Browsing recorded a preference")
        model.keep(only:true)
        model.browse(-1)
        model.keep(only:false)
        try require(model.choice(first).kept.count == 2, "Second keeper missing")
        let second = ReviewModel(support:support)
        second.open(folder)
        try await wait(second)
        try require(second.frame?.url.lastPathComponent == "B.JPG" && second.choice(second.moments[0]).kept.count == 2, "Selections did not survive reopening")
        second.keep(only:false)
        try require(second.choice(second.moments[0]).representative == first.frames[0].id, "Representative should be a remaining keeper")
        second.select(1)
        second.keep(only:false)
        try require(second.choice(second.moments[1]).kept.isEmpty, "Could not skip singleton")
        try require(try originals() == before, "Source folder changed")
        print("PASS: grouping, distinct scene, EXIF gap, missing EXIF, unreadable file, browse, replace, keep both, reopen, skip, original hashes")
    }
}
