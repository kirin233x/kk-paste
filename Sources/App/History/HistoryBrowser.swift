import AppKit
import SwiftUI
import KKCore

@MainActor
final class HistoryBrowser: NSWindowController, NSWindowDelegate {
    private static var instance: HistoryBrowser?

    static func show(app: AppController) {
        if instance == nil {
            let view = BrowserView(app: app)
            let w = NSWindow(contentViewController: NSHostingController(rootView: view))
            w.isReleasedWhenClosed = false
            w.title = "截图历史"
            w.center()
            instance = HistoryBrowser(window: w)
            w.delegate = instance
        }
        NSApp.activate()
        instance?.window?.makeKeyAndOrderFront(nil)
    }

    func windowWillClose(_ notification: Notification) { Self.instance = nil }
}

@MainActor
private struct BrowserView: View {
    let app: AppController
    @State private var items = [HistoryEntry]()
    @State private var selected = Set<UUID>()
    @State private var search = ""
    @State private var filter = 0

    private func caption(_ e: HistoryEntry) -> String {
        let date = e.date.formatted(date: .numeric, time: .shortened)
        return "\(date)   \(Int(e.imageSize.width))×\(Int(e.imageSize.height))"
    }
    private var visible: [HistoryEntry] {
        items.filter { e in
            if !search.isEmpty && !caption(e).localizedCaseInsensitiveContains(search) { return false }
            if filter == 1 { return Calendar.current.isDateInToday(e.date) }
            if filter == 2 { return e.imageSize.width >= e.imageSize.height }
            if filter == 3 { return e.imageSize.width < e.imageSize.height }
            return true
        }
    }
    private var chosen: [HistoryEntry] { visible.filter { selected.contains($0.id) } }
    private func image(_ e: HistoryEntry) -> CGImage? {
        ImageCodec.load(app.history.store.finalURL(for: e))
    }
    private func refresh() {
        items = app.history.entries
        selected.formIntersection(items.map(\.id))
    }
    private func edit(_ entry: HistoryEntry) {
        if let img = image(entry) { app.pins.edit(img, document: nil) }
    }
    private func remove() {
        let list = chosen
        guard !list.isEmpty, Alerts.confirm(title: "删除 \(list.count) 条截图历史？",
            message: "将移除历史中的底图和成图。另存的文件不受影响。", confirm: "删除") else { return }
        for e in list { app.history.store.remove(e.id) }
        NotificationCenter.default.post(name: .kkHistoryDidChange, object: nil)
    }

    var body: some View {
        VStack(spacing: 12) {
            HStack {
                TextField("按日期、时间或图片尺寸查找", text: $search)
                Picker("", selection: $filter) {
                    Text("全部").tag(0)
                    Text("今天").tag(1)
                    Text("横图").tag(2)
                    Text("竖图").tag(3)
                }.pickerStyle(.segmented).frame(width: 240)
            }
            List(visible, selection: $selected) { e in
                HStack(spacing: 18) {
                    if let cg = ImageCodec.thumbnail(app.history.store.finalURL(for: e), maxPixel: 224) {
                        Image(decorative: cg, scale: 2).resizable().scaledToFit().frame(width: 112, height: 68)
                    }
                    Text(caption(e)).monospacedDigit()
                    Spacer()
                    Button("标注") { edit(e) }.buttonStyle(.borderless)
                }.contentShape(Rectangle()).onTapGesture(count: 2) { edit(e) }
            }
            HStack {
                Text("已选 \(chosen.count) / \(visible.count)").foregroundStyle(.secondary)
                Spacer()
                Button("删除", role: .destructive) { remove() }.disabled(chosen.isEmpty)
                Button("贴出") {
                    for e in chosen {
                        if let img = image(e) { app.pins.pin(image: img, scale: e.displayScale) }
                    }
                }.disabled(chosen.isEmpty)
                Button("背景与拼图") { app.openLayout(chosen.compactMap(image)) }.disabled(chosen.isEmpty)
                Button("复制") {
                    if let e = chosen.first, let img = image(e) { app.output.copy(img) }
                }.disabled(chosen.count != 1)
            }
        }
        .padding(16).frame(width: 630, height: 510)
        .onAppear { refresh() }
        .onReceive(NotificationCenter.default.publisher(for: .kkHistoryDidChange)) { _ in refresh() }
    }
}
