import Foundation

/// 二进制属性列表。底图包含被马赛克、模糊等标注盖住的原始内容。
public struct ShotProject: Codable {
    public let version: Int
    public let png: Data
    public let document: AnnotationDocument
    public let rotation: Double
    public let flipH: Bool
    public let flipV: Bool
    public let grayscale: Bool
    public let invert: Bool

    public init(png: Data, document: AnnotationDocument, rotation: Double = 0, flipH: Bool = false,
                flipV: Bool = false, grayscale: Bool = false, invert: Bool = false) {
        version = 1
        self.png = png
        self.document = document
        self.rotation = rotation
        self.flipH = flipH
        self.flipV = flipV
        self.grayscale = grayscale
        self.invert = invert
    }

    public func encode() throws -> Data {
        let encoder = PropertyListEncoder()
        encoder.outputFormat = .binary
        return try encoder.encode(self)
    }

    public static func read(_ data: Data) throws -> Self {
        let file = try PropertyListDecoder().decode(Self.self, from: data)
        let doc = file.document
        guard file.version == 1, !file.png.isEmpty, abs(file.rotation) <= 1_000_000,
              doc.items.count <= 20_000, (0...1_000_000).contains(doc.nextCounter),
              Set(doc.items.map(\.id)).count == doc.items.count,
              doc.items.allSatisfy(valid) else { throw CocoaError(.fileReadCorruptFile) }
        return file
    }

    private static func valid(_ a: Annotation) -> Bool {
        let s = a.style
        guard a.points.count <= 200_000, a.text.utf8.count <= 100_000, a.rotation.isFinite,
              [s.lineWidth, s.fontSize, s.textStrokeWidth, s.cornerRadius, s.mosaicBlock, s.blurRadius,
               s.magnification].allSatisfy({ (0...4096).contains($0) }),
              s.magnification >= 1, s.mosaicBlock >= 1,
              a.points.allSatisfy({ abs($0.x) <= 100_000 && abs($0.y) <= 100_000 }) else { return false }
        switch a.tool {
        case .select: return false
        case .text: return a.points.count == 1
        case .counter: return (1...2).contains(a.points.count)
        case .magnifier: return a.points.count == 3
        case .pen, .polyline: return !a.points.isEmpty
        default: return a.isFreehandArea ? !a.points.isEmpty : a.points.count >= 2
        }
    }
}
