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
    static func recognizeText(in image: CGImage, automatic: Bool = false) async throws -> String {
        try await Task.detached(priority: .userInitiated) {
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
            let fragments: [TextFragment] = (request.results ?? []).compactMap { obs in
                guard let top = obs.topCandidates(1).first else { return nil }
                // Vision 归一化坐标原点在左下，转换为 y 向下的像素坐标
                let b = obs.boundingBox
                let rect = CGRect(x: b.minX * w, y: (1 - b.maxY) * h, width: b.width * w, height: b.height * h)
                return TextFragment(text: top.string, box: rect)
            }
            return TextLayout.text(fragments)
        }.value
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
