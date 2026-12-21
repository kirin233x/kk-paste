import AppKit
import CoreImage
import KKCore
import Vision

enum RecognitionError: LocalizedError {
    case failed(String)
    var errorDescription: String? {
        switch self { case .failed(let m): return m }
    }
}

/// Vision 文字识别（简体中文 + 英文）与条码识别。
enum Recognizer {
    /// 识别文字，返回按阅读顺序排好的文本。
    /// 长图切成重叠的横条并行识别（见 OCRTiling），比整张交给 Vision 快，也不容易漏字。
    static func recognizeText(in image: CGImage, automatic: Bool = false) async throws -> String {
        let tiles = OCRTiling.tiles(width: image.width, height: image.height)
        if tiles.count == 1 {
            return try await Task.detached(priority: .userInitiated) {
                TextLayout.text(try fragments(in: image, automatic: automatic, offsetY: 0))
            }.value
        }
        var all: [TextFragment] = []
        // 同时最多识别 3 块，避免长图一下子占满 CPU / 神经网络引擎
        for batch in stride(from: 0, to: tiles.count, by: 3).map({ Array(tiles[$0..<min($0 + 3, tiles.count)]) }) {
            try Task.checkCancellation()
            let parts = try await withThrowingTaskGroup(of: [TextFragment].self) { group in
                for tile in batch {
                    group.addTask(priority: .userInitiated) {
                        guard let crop = image.cropping(to: tile.rect) else { return [] }
                        let found = try fragments(in: crop, automatic: automatic, offsetY: tile.rect.minY)
                        return found.filter { tile.owns(midY: $0.box.midY) }
                    }
                }
                var out: [TextFragment] = []
                for try await f in group { out += f }
                return out
            }
            all += parts
        }
        return TextLayout.text(all)
    }

    /// 对一张图执行文字识别，返回片段（像素坐标，y 向下，并加上 offsetY）。
    private static func fragments(in image: CGImage, automatic: Bool, offsetY: CGFloat) throws -> [TextFragment] {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = true
        request.automaticallyDetectsLanguage = automatic
        if !automatic { request.recognitionLanguages = ["zh-Hans", "en-US"] }
        let handler = VNImageRequestHandler(cgImage: image, options: [:])
        do {
            try handler.perform([request])
        } catch {
            throw RecognitionError.failed("文字识别失败：\(error.localizedDescription)")
        }
        let w = CGFloat(image.width), h = CGFloat(image.height)
        return (request.results ?? []).compactMap { obs in
            guard let top = obs.topCandidates(1).first else { return nil }
            // Vision 归一化坐标原点在左下，转换为 y 向下的像素坐标
            let b = obs.boundingBox
            let rect = CGRect(x: b.minX * w, y: (1 - b.maxY) * h + offsetY, width: b.width * w, height: b.height * h)
            return TextFragment(text: top.string, box: rect)
        }
    }

    private static var prewarmed = false

    /// 预热：Vision 第一次识别要加载模型，要等好几秒。开始截图时在后台先跑一次很小的识别，
    /// 用户点「识别文字」时就不用再等模型加载。每次启动只做一次。
    @MainActor
    static func prewarmOnce() {
        guard !prewarmed else { return }
        prewarmed = true
        Task.detached(priority: .utility) {
            guard let ctx = CGContext(data: nil, width: 64, height: 32, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return }
            ctx.setFillColor(gray: 1, alpha: 1)
            ctx.fill(CGRect(x: 0, y: 0, width: 64, height: 32))
            guard let blank = ctx.makeImage() else { return }
            _ = try? fragments(in: blank, automatic: false, offsetY: 0)
        }
    }

    /// 识别条码 / 二维码；首次未识别到时反色重试（深色背景上的浅色码）。
    static func detectBarcodes(in image: CGImage) async throws -> [String] {
        try await Task.detached(priority: .userInitiated) {
            var payloads = try detect(image)
            if payloads.isEmpty, let inverted = invert(image) {
                payloads = try detect(inverted)
            }
            var seen = Set<String>()
            return payloads.filter { seen.insert($0).inserted }
        }.value
    }

    private static func detect(_ image: CGImage) throws -> [String] {
        let request = VNDetectBarcodesRequest()
        let handler = VNImageRequestHandler(cgImage: image, options: [:])
        do {
            try handler.perform([request])
        } catch {
            throw RecognitionError.failed("条码识别失败：\(error.localizedDescription)")
        }
        return (request.results ?? []).compactMap(\.payloadStringValue)
    }

    private static func invert(_ image: CGImage) -> CGImage? {
        let ci = CIImage(cgImage: image)
        guard let filter = CIFilter(name: "CIColorInvert") else { return nil }
        filter.setValue(ci, forKey: kCIInputImageKey)
        guard let out = filter.outputImage else { return nil }
        return CIContext().createCGImage(out, from: ci.extent)
    }

    /// 剪贴板中的图片（图像数据或图片文件）。
    static func clipboardImage() -> CGImage? {
        let pb = NSPasteboard.general
        if let urls = pb.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL],
           let url = urls.first, let src = CGImageSourceCreateWithURL(url as CFURL, nil),
           let img = CGImageSourceCreateImageAtIndex(src, 0, nil) {
            return img
        }
        if let image = NSImage(pasteboard: pb) {
            var rect = CGRect(origin: .zero, size: image.size)
            return image.cgImage(forProposedRect: &rect, context: nil, hints: nil)
        }
        return nil
    }
}
