import AVFoundation
import CoreImage
import CoreVideo

/// 预览、MP4 导出和 GIF 抽帧使用相同的时间线和合成指令。
public struct StudioOptions {
    public var aspect = 0
    public var background = 0
    public var zoom = 1.0
    public var cursorScale = 1.0
    public var smooth = true
    public var blur = false
    public var clicks = true
    public var resolution = 1.0
    public var cursorImage: CGImage?
    public var highlight = RGBAColor(r: 255, g: 168, b: 0)
    public var clickRadius = 32.0
    public var filled = true
    public var animated = true
    public init() {}

    public func canvas(for source: CGSize) -> CGSize {
        let ratio: CGFloat
        switch aspect {
        case 1: ratio = 16 / 9
        case 2: ratio = 1
        case 3: ratio = 9 / 16
        default: ratio = source.width / max(1, source.height)
        }
        let side = min(4096, max(source.width, source.height) * resolution)
        func even(_ v: CGFloat) -> Int { max(2, Int(v.rounded()) & ~1) }
        return CGSize(width: even(side * min(1, ratio)), height: even(side / max(1, ratio)))
    }

    public func composition(for asset: AVAsset, timeline: StudioTimeline) -> AVVideoComposition? {
        guard let track = asset.tracks(withMediaType: .video).first, asset.duration.isNumeric else { return nil }
        let out = AVMutableVideoComposition()
        let bounds = CGRect(origin: .zero, size: track.naturalSize).applying(track.preferredTransform)
        out.renderSize = canvas(for: bounds.size)
        out.frameDuration = CMTime(value: 1, timescale: CMTimeScale(min(60, max(1, track.nominalFrameRate == 0 ? 30 : track.nominalFrameRate.rounded()))))
        out.customVideoCompositorClass = StudioCompositor.self
        out.instructions = [StudioInstruction(track, duration: asset.duration, options: self, timeline: timeline)]
        return out
    }
}

private final class StudioInstruction: NSObject, AVVideoCompositionInstructionProtocol {
    let timeRange: CMTimeRange
    let enablePostProcessing = false
    let containsTweening = true
    let requiredSourceTrackIDs: [NSValue]?
    let passthroughTrackID = kCMPersistentTrackID_Invalid
    let trackID: CMPersistentTrackID
    let options: StudioOptions
    let timeline: StudioTimeline
    let transform: CGAffineTransform

    init(_ track: AVAssetTrack, duration: CMTime, options: StudioOptions, timeline: StudioTimeline) {
        trackID = track.trackID
        requiredSourceTrackIDs = [NSNumber(value: track.trackID)]
        timeRange = CMTimeRange(start: .zero, duration: duration)
        self.options = options
        self.timeline = timeline
        let flip = CGAffineTransform(scaleX: 1, y: -1)
        transform = flip.concatenating(track.preferredTransform).concatenating(flip)
        super.init()
    }
}

private final class StudioCompositor: NSObject, AVVideoCompositing {
    private let ci = CIContext(options: [.cacheIntermediates: false])
    private let queue = DispatchQueue(label: "com.kk.snappin.studio")
    private let format = kCVPixelBufferPixelFormatTypeKey as String
    var sourcePixelBufferAttributes: [String: Any]? {
        [format: [kCVPixelFormatType_32BGRA, kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
                  kCVPixelFormatType_420YpCbCr8BiPlanarFullRange]]
    }
    var requiredPixelBufferAttributesForRenderContext: [String: Any] { [format: kCVPixelFormatType_32BGRA] }
    func renderContextChanged(_ newRenderContext: AVVideoCompositionRenderContext) {}

    func startRequest(_ request: AVAsynchronousVideoCompositionRequest) {
        queue.async {
            autoreleasepool {
                guard let instruction = request.videoCompositionInstruction as? StudioInstruction,
                      let source = request.sourceFrame(byTrackID: instruction.trackID),
                      let buffer = request.renderContext.newPixelBuffer() else {
                    request.finish(with: CocoaError(.fileReadCorruptFile))
                    return
                }
                let canvas = CGRect(origin: .zero, size: request.renderContext.size)
                let src = CIImage(cvPixelBuffer: source).transformed(by: instruction.transform)
                let frame = Self.frame(src, instruction, canvas, request.compositionTime.seconds)
                self.ci.render(frame, to: buffer, bounds: canvas, colorSpace: CGColorSpace(name: CGColorSpace.sRGB))
                request.finish(withComposedVideoFrame: buffer)
            }
        }
    }

    private static func frame(_ src: CIImage, _ job: StudioInstruction, _ canvas: CGRect, _ t: Double) -> CIImage {
        let o = job.options, timeline = job.timeline
        var image = src.transformed(by: CGAffineTransform(translationX: -src.extent.minX, y: -src.extent.minY))
        let b = image.extent
        func pixel(_ p: CGPoint) -> CGPoint { CGPoint(x: p.x * b.width, y: (1 - p.y) * b.height) }
        if o.clicks, let click = timeline.lastClick(at: t), t - click.time < 0.45 {
            let k = (t - click.time) / 0.45
            let r = o.clickRadius * (o.animated ? 0.3 + 0.7 * k : 1)
            let c = o.highlight
            let alpha = c.alphaComponent * (o.animated ? 1 - k : 1)
            let center = CIVector(cgPoint: pixel(click.point))
            func disk(_ radius: Double, _ opacity: Double) -> CIImage? {
                let color = CIColor(red: c.redComponent, green: c.greenComponent, blue: c.blueComponent, alpha: opacity)
                return CIFilter(name: "CIRadialGradient", parameters: ["inputCenter": center, "inputRadius0": max(0, radius - 1),
                    "inputRadius1": radius, "inputColor0": color, "inputColor1": CIColor.clear])?.outputImage?.cropped(to: b)
            }
            if let outer = disk(r, alpha), let inside = disk(max(1, r - 3), o.filled ? 0.6 : 1) {
                image = outer.applyingFilter("CISourceOutCompositing", parameters: [kCIInputBackgroundImageKey: inside])
                    .composited(over: image)
            }
        }
        if let pointer = o.cursorImage, o.cursorScale > 0, let point = timeline.pointer(at: t, smooth: o.smooth) {
            let pos = pixel(point)
            let scale = o.cursorScale * min(64, max(22, b.height * 0.037)) / CGFloat(pointer.height)
            var cursor = CIImage(cgImage: pointer).transformed(by: CGAffineTransform(scaleX: scale, y: scale))
            cursor = cursor.transformed(by: CGAffineTransform(translationX: pos.x, y: pos.y - cursor.extent.height))
            if o.blur, let prev = timeline.pointer(at: t - 1 / 60, smooth: o.smooth) {
                let dx = pos.x - pixel(prev).x, dy = pos.y - pixel(prev).y
                let radius = min(16, hypot(dx, dy) / 3)
                if radius > 0.5 {
                    cursor = cursor.applyingFilter("CIMotionBlur", parameters: [kCIInputRadiusKey: radius,
                                                                                 kCIInputAngleKey: atan2(dy, dx)])
                }
            }
            image = cursor.composited(over: image).cropped(to: b)
        }
        let focus = timeline.zoom(at: t, factor: o.zoom)
        let center = pixel(focus.center)
        let fit = min(canvas.width / b.width, canvas.height / b.height) * (o.background == 0 ? 1 : 0.88)
        let viewport = CGRect(x: canvas.midX - b.width * fit / 2, y: canvas.midY - b.height * fit / 2,
                              width: b.width * fit, height: b.height * fit)
        let transform = CGAffineTransform(translationX: canvas.midX, y: canvas.midY)
            .scaledBy(x: fit * focus.scale, y: fit * focus.scale).translatedBy(x: -center.x, y: -center.y)
        let layer = image.clampedToExtent().transformed(by: transform).cropped(to: viewport)
        var bg = CIImage(color: .black).cropped(to: canvas)
        if o.background == 1 {
            bg = CIImage(color: CIColor(red: 0.93, green: 0.94, blue: 0.97)).cropped(to: canvas)
        } else if o.background == 2 {
            let params: [String: Any] = ["inputPoint0": CIVector(x: 0, y: 0), "inputPoint1": CIVector(x: canvas.width, y: canvas.height),
                                         "inputColor0": CIColor(red: 0.18, green: 0.14, blue: 0.48),
                                         "inputColor1": CIColor(red: 0.18, green: 0.65, blue: 0.92)]
            bg = CIFilter(name: "CILinearGradient", parameters: params)?.outputImage?.cropped(to: canvas) ?? bg
        }
        if o.background != 0 {
            let shadow = CIImage(color: CIColor(red: 0, green: 0, blue: 0, alpha: 0.35))
                .cropped(to: viewport.offsetBy(dx: 0, dy: -canvas.height * 0.009))
                .applyingGaussianBlur(sigma: canvas.height * 0.016)
            bg = shadow.composited(over: bg)
        }
        return layer.composited(over: bg).cropped(to: canvas)
    }
}
