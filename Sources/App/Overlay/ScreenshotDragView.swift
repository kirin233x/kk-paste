import AppKit
import SwiftUI
import AVFoundation
import KKCore

/// 用 AppKit 启动真实文件拖拽，接收端无需理解 SwiftUI 的数据提供器。
struct ScreenshotDragView: NSViewRepresentable {
    let image: CGImage
    let file: () throws -> URL
    let dragging: (Bool) -> Void
    /// 双击：用系统「预览」打开。
    var openInPreview: (() -> Void)?

    func makeNSView(context: Context) -> Source {
        let view = Source()
        view.toolTip = "拖动图片到聊天输入框、网页上传区或 Finder；双击用「预览」打开"
        return view
    }

    func updateNSView(_ view: Source, context: Context) {
        view.image = NSImage(cgImage: image, size: NSSize(width: image.width, height: image.height))
        view.file = file
        view.dragging = dragging
        view.doubleClick = openInPreview
    }

    final class Source: NSView, NSDraggingSource {
        var image: NSImage? { didSet { needsDisplay = true } }
        override var mouseDownCanMoveWindow: Bool { false }

        override func draw(_ dirtyRect: NSRect) {
            guard let image else { return }
            image.draw(in: AVMakeRect(aspectRatio: image.size, insideRect: bounds))
        }

        var file: (() throws -> URL)?
        var dragging: ((Bool) -> Void)?
        private var start: NSPoint?
        private var cached: URL?

        var doubleClick: (() -> Void)?

        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override func mouseDown(with event: NSEvent) { start = event.locationInWindow }
        override func mouseUp(with event: NSEvent) {
            start = nil
            if event.clickCount == 2 { doubleClick?() }
        }

        override func mouseDragged(with event: NSEvent) {
            guard let origin = start, let image, let file,
                  hypot(event.locationInWindow.x - origin.x, event.locationInWindow.y - origin.y) >= 3 else { return }
            start = nil
            dragging?(true)
            do {
                let url: URL
                if let cached, FileManager.default.fileExists(atPath: cached.path) { url = cached }
                else { url = try file(); cached = url }
                let item = NSDraggingItem(pasteboardWriter: try PNGTransfer.item(for: url))
                let frame = AVMakeRect(aspectRatio: image.size, insideRect: bounds)
                item.setDraggingFrame(frame, contents: image)
                beginDraggingSession(with: [item], event: event, source: self)
            } catch {
                dragging?(false)
                Toast.show("无法拖出图片：\(error.localizedDescription)")
            }
        }

        func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
            .copy
        }

        func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) {
            dragging?(false)
        }
    }
}
