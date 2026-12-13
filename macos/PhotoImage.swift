import SwiftUI

private final class PreviewCache: @unchecked Sendable {
    static let shared = PreviewCache()
    let images = NSCache<NSString, CGImage>()
    private init() { images.totalCostLimit = 128 * 1024 * 1024 }
}

struct PhotoImage: View {
    let frame: Frame
    let size: Int
    var fill = false
    @State private var rendered: CGImage?
    @State private var renderedKey = ""
    @State private var failed = false
    private var key: String { frame.id + "-\(size)" }
    var body: some View {
        Group {
            if renderedKey == key, let rendered {
                Image(decorative: rendered, scale: 1).resizable().aspectRatio(contentMode: fill ? .fill : .fit)
            } else if failed && renderedKey == key {
                Image(systemName: "photo.badge.exclamationmark").accessibilityLabel("无法读取预览")
            } else { ProgressView().controlSize(.small) }
        }
        .task(id: key) {
            let requested = key
            let image: CGImage?
            if let cached = PreviewCache.shared.images.object(forKey: requested as NSString) { image = cached }
            else {
                let work = Task.detached(priority: size > 360 ? .userInitiated : .utility) {
                    guard !Task.isCancelled else { return nil as CGImage? }
                    return PhotoLibrary.thumbnail(frame.url, size: size)
                }
                image = await withTaskCancellationHandler(operation: { await work.value }, onCancel: { work.cancel() })
            }
            guard !Task.isCancelled else { return }
            if let image { PreviewCache.shared.images.setObject(image, forKey: requested as NSString, cost: image.bytesPerRow * image.height) }
            rendered = image; failed = image == nil; renderedKey = requested
        }
    }
}
