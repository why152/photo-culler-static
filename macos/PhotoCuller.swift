import SwiftUI
import UniformTypeIdentifiers

@main
struct PhotoCuller: App {
    @StateObject private var review = ReviewModel()
    var body: some Scene {
        Window("照片筛选", id: "review") {
            ReviewScreen(review: review)
                .onOpenURL { review.open($0) }
                .onAppear { NSApp.setActivationPolicy(.regular); NSApp.activate(ignoringOtherApps: true) }
        }
        .defaultSize(width: 1080, height: 740)
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("打开照片文件夹…") { pickFolder(review) }.keyboardShortcut("o")
            }
        }
    }
}

@MainActor private func pickFolder(_ review: ReviewModel) {
    let panel = NSOpenPanel()
    panel.canChooseFiles = false; panel.canChooseDirectories = true
    panel.allowsMultipleSelection = false; panel.prompt = "开始选片"
    if panel.runModal() == .OK, let url = panel.url { review.open(url) }
}

private struct ReviewScreen: View {
    @ObservedObject var review: ReviewModel
    @FocusState private var focused: Bool
    @State private var zoom: CGFloat = 1
    @State private var pan: CGSize = .zero
    @GestureState private var drag: CGSize = .zero
    @State private var targeted = false
    var body: some View {
        VStack(spacing: 0) {
            if let moment = review.current, let frame = review.frame {
                HSplitView {
                    sidebar.frame(minWidth: 170, idealWidth: 213, maxWidth: 270)
                    VStack(spacing: 0) {
                        HStack {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(frame.url.lastPathComponent).font(.headline).lineLimit(1).truncationMode(.middle)
                                Text("第 \(review.position + 1) 组 · 组内 \(review.member + 1) / \(moment.frames.count)")
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            Button(zoom == 1 ? "放大" : "适合窗口") { changeZoom() }
                            Button { review.select(review.position - 1) } label: { Image(systemName: "chevron.up") }
                                .disabled(review.position == 0).help("上一组 ↑")
                            Button { review.select(review.position + 1) } label: { Image(systemName: "chevron.down") }
                                .disabled(review.position + 1 >= review.moments.count).help("下一组 ↓")
                        }.padding(14)
                        GeometryReader { geo in
                            ZStack {
                                Color.black
                                PhotoImage(frame: frame, size: zoom > 1 ? 3200 : 1600)
                                    .frame(width: geo.size.width, height: geo.size.height)
                                    .scaleEffect(zoom)
                                    .offset(bounded(pan + drag, size: geo.size, aspect: frame.aspect))
                            }
                            .contentShape(Rectangle()).clipped()
                            .gesture(DragGesture().updating($drag) { value, state, _ in
                                if zoom > 1 { state = value.translation }
                            }.onEnded { value in
                                pan = bounded(pan + value.translation, size: geo.size, aspect: frame.aspect)
                            })
                            .onTapGesture(count: 2) { changeZoom() }
                        }
                        HStack {
                            Button { review.browse(-1) } label: { Image(systemName: "arrow.left") }
                                .disabled(review.member == 0).help("组内上一张 ←")
                            Button { review.browse(1) } label: { Image(systemName: "arrow.right") }
                                .disabled(review.member + 1 >= moment.frames.count).help("组内下一张 →")
                            let choice = review.choice(moment)
                            Text(choice.kept.contains(frame.id) ? "已留" : "未留").foregroundStyle(.secondary)
                            Spacer()
                            Button(choice.kept.contains(frame.id) ? "取消留这张" : "也留这张") { review.keep(only: false) }
                            Button("只留这张") { review.keep(only: true) }.buttonStyle(.borderedProminent)
                        }.padding(14)
                    }.frame(minWidth: 480)
                }
            } else {
                Spacer()
                VStack(spacing: 15) {
                    if review.busy { ProgressView() } else {
                        Image(systemName: "rectangle.stack").font(.system(size: 38, weight: .light)).foregroundStyle(.secondary)
                    }
                    Text(review.busy ? "正在读取照片…" : (review.folder == nil ? "把照片文件夹拖到这里" : "没有可预览的照片"))
                        .font(.title2.weight(.medium))
                    if !review.busy { Button("选择照片文件夹…") { pickFolder(review) }.controlSize(.large) }
                }
                Spacer()
            }
            Divider()
            HStack {
                Image(systemName: "folder")
                Text(review.folder?.lastPathComponent ?? "照片筛选").lineLimit(1)
                if review.folder != nil {
                    Text("· \(review.moments.count) 组")
                    if review.busy { ProgressView().controlSize(.mini); Text("正在分组") }
                    if review.skipped > 0 { Text("· \(review.skipped) 项读取失败") }
                }
                Spacer()
                if review.folder != nil { Button("更换文件夹…") { pickFolder(review) } }
            }.font(.caption).foregroundStyle(.secondary).padding(.horizontal, 14).padding(.vertical, 7)
        }
        .frame(minWidth: 700, minHeight: 430).preferredColorScheme(.dark)
        .focusable().focusEffectDisabled().focused($focused)
        .onAppear { focused = true }
        .onChange(of: review.position) { _, _ in zoom = 1; pan = .zero; focused = true }
        .onChange(of: review.folder) { _, _ in zoom = 1; pan = .zero; focused = true }
        .onKeyPress(keys: [.leftArrow,.rightArrow,.upArrow,.downArrow], phases: [.down,.repeat]) { key in
            switch key.key {
            case .leftArrow: review.browse(-1)
            case .rightArrow: review.browse(1)
            case .upArrow: review.select(review.position - 1)
            default: review.select(review.position + 1)
            }
            return .handled
        }
        .onDrop(of: [UTType.fileURL.identifier], isTargeted: $targeted) { items in
            guard let item = items.first else { return false }
            item.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { value, _ in
                let url = (value as? URL) ?? (value as? Data).flatMap { URL(dataRepresentation: $0, relativeTo: nil) }
                Task { @MainActor in
                    if let url { review.open(url) } else { review.message = "未能读取拖入的文件夹。" }
                }
            }
            return true
        }
        .overlay { if targeted { RoundedRectangle(cornerRadius: 8).stroke(Color.accentColor, lineWidth: 3).allowsHitTesting(false) } }
        .alert("照片筛选", isPresented: Binding(get: { review.message != nil }, set: { if !$0 { review.message = nil } })) {
            Button("好") { review.message = nil }
        } message: { Text(review.message ?? "") }
    }

    private var sidebar: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 6) {
                    ForEach(Array(review.moments.enumerated()), id: \.element.id) { i, moment in
                        let choice = review.choice(moment)
                        let rep = moment.frames.first { $0.id == choice.representative } ?? moment.frames[0]
                        Button {
                            review.select(i); focused = true
                        } label: {
                            HStack {
                                PhotoImage(frame: rep, size: 160, fill: true)
                                    .frame(width: 64, height: 48).clipped().cornerRadius(4)
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(rep.url.deletingPathExtension().lastPathComponent).lineLimit(1).truncationMode(.middle)
                                    Text("\(moment.frames.count) 张 · 留 \(choice.kept.count)").font(.caption).foregroundStyle(.secondary)
                                }
                                Spacer(minLength: 0)
                            }.padding(5).contentShape(Rectangle())
                                .background(i == review.position ? Color.accentColor.opacity(0.27) : Color.clear)
                                .cornerRadius(5)
                        }.buttonStyle(.plain).id(i)
                    }
                }.padding(6)
            }.onChange(of: review.position) { _, index in proxy.scrollTo(index) }
        }
    }
    private func changeZoom() { zoom = zoom == 1 ? 2.5 : 1; pan = .zero; focused = true }
    private func bounded(_ proposed: CGSize, size: CGSize, aspect: Double) -> CGSize {
        let width = min(size.width, size.height * aspect)
        let height = width / aspect
        let x = max(0, (width * zoom - size.width) / 2), y = max(0, (height * zoom - size.height) / 2)
        return CGSize(width: max(-x, min(x, proposed.width)), height: max(-y, min(y, proposed.height)))
    }
}

private func + (lhs: CGSize, rhs: CGSize) -> CGSize {
    CGSize(width: lhs.width + rhs.width, height: lhs.height + rhs.height)
}
