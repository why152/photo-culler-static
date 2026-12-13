import SwiftUI
import CryptoKit

struct Choice: Codable, Equatable {
    var representative: String
    var kept: Set<String>
}

@MainActor
final class ReviewModel: ObservableObject {
    @Published private(set) var moments: [Moment] = []
    @Published private(set) var folder: URL?
    @Published var position = 0
    @Published var member = 0
    @Published var busy = false
    @Published var skipped = 0
    @Published var message: String?
    @Published private var choices: [String: Choice] = [:]
    private var sessionFile: URL?
    private var scan: Task<Void, Never>?
    private var generation = UUID()
    private let support: URL

    init(support: URL = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
         .appendingPathComponent("PhotoCullerNative", isDirectory: true)) { self.support = support }

    var current: Moment? { moments.indices.contains(position) ? moments[position] : nil }
    var frame: Frame? {
        guard let current, current.frames.indices.contains(member) else { return nil }
        return current.frames[member]
    }

    func choice(_ moment: Moment) -> Choice {
        let ids = Set(moment.frames.map(\.id))
        if var saved = choices[moment.id], ids.contains(saved.representative) {
            saved.kept.formIntersection(ids)
            return saved
        }
        return Choice(representative: moment.suggested, kept: [moment.suggested])
    }

    func open(_ url: URL) {
        let directory = url.standardizedFileURL.resolvingSymlinksInPath()
        guard (try? directory.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true else {
            message = "请选择或拖入一个照片文件夹。"; return
        }
        let key = SHA256.hash(data: Data(directory.path.utf8)).map { String(format: "%02x", $0) }.joined()
        let file = support.appendingPathComponent(key + ".json")
        do {
            choices = FileManager.default.fileExists(atPath: file.path)
                ? try JSONDecoder().decode([String: Choice].self, from: Data(contentsOf: file)) : [:]
        } catch {
            message = "无法读取这个文件夹的选片记录：" + error.localizedDescription
            return
        }
        scan?.cancel()
        generation = UUID()
        let token = generation
        folder = directory; sessionFile = file; moments = []; position = 0; member = 0
        busy = true; skipped = 0; message = nil
        scan = Task.detached(priority: .userInitiated) { [weak self] in
            do {
                try await PhotoLibrary.scan(directory) { [weak self] batch, skipped, done in
                    await self?.append(batch, skipped: skipped, done: done, generation: token)
                }
            } catch is CancellationError { }
            catch { await self?.fail(error, generation: token) }
        }
    }

    private func append(_ batch: [Moment], skipped: Int, done: Bool, generation token: UUID) {
        guard generation == token else { return }
        let first = moments.isEmpty
        moments.append(contentsOf: batch)
        self.skipped = skipped; busy = !done
        if first, !moments.isEmpty { select(0) }
    }

    private func fail(_ error: Error, generation token: UUID) {
        guard generation == token else { return }
        busy = false; message = error.localizedDescription
    }

    func select(_ index: Int) {
        guard moments.indices.contains(index) else { return }
        position = index
        let moment = moments[index]
        member = moment.frames.firstIndex { $0.id == choice(moment).representative } ?? 0
    }

    func browse(_ step: Int) {
        guard let current, current.frames.indices.contains(member + step) else { return }
        member += step
    }

    func keep(only: Bool) {
        guard let current, let frame else { return }
        var next = choice(current)
        if only { next = Choice(representative: frame.id, kept: [frame.id]) }
        else if next.kept.contains(frame.id) {
            next.kept.remove(frame.id)
            if next.representative == frame.id, let other = current.frames.first(where: { next.kept.contains($0.id) }) {
                next.representative = other.id
            }
        } else {
            if next.kept.isEmpty { next.representative = frame.id }
            next.kept.insert(frame.id)
        }
        guard let sessionFile else { return }
        var updated = choices
        updated[current.id] = next
        do {
            try FileManager.default.createDirectory(at: support, withIntermediateDirectories: true)
            try JSONEncoder().encode(updated).write(to: sessionFile, options: .atomic)
            choices = updated
        } catch { message = "选片记录保存失败：" + error.localizedDescription }
    }
}
