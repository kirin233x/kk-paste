import Foundation

/// 8 位 RGBA 颜色（sRGB）。
public struct RGBAColor: Equatable, Hashable, Codable {
    public var r: UInt8
    public var g: UInt8
    public var b: UInt8
    public var a: UInt8

    public init(r: UInt8, g: UInt8, b: UInt8, a: UInt8 = 255) {
        self.r = r; self.g = g; self.b = b; self.a = a
    }

    public init(red: Double, green: Double, blue: Double, alpha: Double = 1) {
        func c(_ v: Double) -> UInt8 { UInt8(max(0, min(255, (v * 255).rounded()))) }
        self.init(r: c(red), g: c(green), b: c(blue), a: c(alpha))
    }

    public var redComponent: Double { Double(r) / 255 }
    public var greenComponent: Double { Double(g) / 255 }
    public var blueComponent: Double { Double(b) / 255 }
    public var alphaComponent: Double { Double(a) / 255 }

    /// HSV：h ∈ [0, 360)，s、v ∈ [0, 100]。
    public var hsv: (h: Double, s: Double, v: Double) {
        let (h, maxC, minC) = hueAndExtremes
        let s = maxC == 0 ? 0 : (maxC - minC) / maxC
        return (h, s * 100, maxC * 100)
    }

    /// HSL：h ∈ [0, 360)，s、l ∈ [0, 100]。
    public var hsl: (h: Double, s: Double, l: Double) {
        let (h, maxC, minC) = hueAndExtremes
        let l = (maxC + minC) / 2
        let d = maxC - minC
        let s = d == 0 ? 0 : d / (1 - abs(2 * l - 1))
        return (h, s * 100, l * 100)
    }

    private var hueAndExtremes: (Double, Double, Double) {
        let r = redComponent, g = greenComponent, b = blueComponent
        let maxC = max(r, g, b), minC = min(r, g, b)
        let d = maxC - minC
        var h: Double = 0
        if d != 0 {
            if maxC == r {
                h = 60 * ((g - b) / d).truncatingRemainder(dividingBy: 6)
            } else if maxC == g {
                h = 60 * ((b - r) / d + 2)
            } else {
                h = 60 * ((r - g) / d + 4)
            }
        }
        if h < 0 { h += 360 }
        return (h, maxC, minC)
    }

    public static func fromHSV(h: Double, s: Double, v: Double, alpha: Double = 1) -> RGBAColor {
        let s = s / 100, v = v / 100
        let c = v * s
        let (r1, g1, b1) = hueSector(h: h, c: c)
        let m = v - c
        return RGBAColor(red: r1 + m, green: g1 + m, blue: b1 + m, alpha: alpha)
    }

    public static func fromHSL(h: Double, s: Double, l: Double, alpha: Double = 1) -> RGBAColor {
        let s = s / 100, l = l / 100
        let c = (1 - abs(2 * l - 1)) * s
        let (r1, g1, b1) = hueSector(h: h, c: c)
        let m = l - c / 2
        return RGBAColor(red: r1 + m, green: g1 + m, blue: b1 + m, alpha: alpha)
    }

    private static func hueSector(h: Double, c: Double) -> (Double, Double, Double) {
        let hh = (h.truncatingRemainder(dividingBy: 360) + 360).truncatingRemainder(dividingBy: 360) / 60
        let x = c * (1 - abs(hh.truncatingRemainder(dividingBy: 2) - 1))
        switch hh {
        case 0..<1: return (c, x, 0)
        case 1..<2: return (x, c, 0)
        case 2..<3: return (0, c, x)
        case 3..<4: return (0, x, c)
        case 4..<5: return (x, 0, c)
        default: return (c, 0, x)
        }
    }
}

public enum ColorFormat: String, CaseIterable, Codable, Identifiable {
    case hex, rgb, hsv, hsl
    public var id: String { rawValue }

    public var title: String { rawValue.uppercased() }

    public var next: ColorFormat {
        let all = ColorFormat.allCases
        return all[(all.firstIndex(of: self)! + 1) % all.count]
    }

    public func string(for c: RGBAColor) -> String {
        switch self {
        case .hex:
            let base = String(format: "#%02X%02X%02X", c.r, c.g, c.b)
            return c.a == 255 ? base : base + String(format: "%02X", c.a)
        case .rgb:
            return c.a == 255 ? "rgb(\(c.r), \(c.g), \(c.b))"
                : "rgba(\(c.r), \(c.g), \(c.b), \(Self.trim(c.alphaComponent)))"
        case .hsv:
            let v = c.hsv
            return "hsv(\(Int(v.h.rounded()) % 360), \(Int(v.s.rounded()))%, \(Int(v.v.rounded()))%)"
        case .hsl:
            let v = c.hsl
            return c.a == 255
                ? "hsl(\(Int(v.h.rounded()) % 360), \(Int(v.s.rounded()))%, \(Int(v.l.rounded()))%)"
                : "hsla(\(Int(v.h.rounded()) % 360), \(Int(v.s.rounded()))%, \(Int(v.l.rounded()))%, \(Self.trim(c.alphaComponent)))"
        }
    }

    private static func trim(_ v: Double) -> String {
        var s = String(format: "%.2f", v)
        while s.hasSuffix("0") { s.removeLast() }
        if s.hasSuffix(".") { s.removeLast() }
        return s
    }
}

/// 解析颜色字符串：#RGB、#RRGGBB、#RRGGBBAA、rgb()/rgba()、hsl()/hsla()、hsv()。
public enum ColorParser {
    public static func parse(_ input: String) -> RGBAColor? {
        let s = input.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !s.isEmpty, s.count <= 64 else { return nil }
        if let c = parseHex(s) { return c }
        if let (name, values) = parseFunction(s) {
            switch name {
            case "rgb", "rgba":
                guard values.count == 3 || values.count == 4 else { return nil }
                guard let r = channel(values[0]), let g = channel(values[1]), let b = channel(values[2]) else { return nil }
                let a = values.count == 4 ? alpha(values[3]) : 1
                guard let a else { return nil }
                return RGBAColor(red: r, green: g, blue: b, alpha: a)
            case "hsl", "hsla", "hsv", "hsb":
                guard values.count == 3 || values.count == 4,
                      let h = Double(values[0].replacingOccurrences(of: "deg", with: "")),
                      let s2 = percent(values[1]), let x = percent(values[2]) else { return nil }
                let a = values.count == 4 ? alpha(values[3]) : 1
                guard let a else { return nil }
                return name.hasPrefix("hsl") ? .fromHSL(h: h, s: s2, l: x, alpha: a) : .fromHSV(h: h, s: s2, v: x, alpha: a)
            default:
                return nil
            }
        }
        return nil
    }

    private static func parseHex(_ s: String) -> RGBAColor? {
        var hex = s
        if hex.hasPrefix("#") { hex.removeFirst() } else if hex.hasPrefix("0x") { hex.removeFirst(2) } else { return nil }
        guard hex.allSatisfy({ $0.isHexDigit }) else { return nil }
        if hex.count == 3 || hex.count == 4 { hex = hex.map { "\($0)\($0)" }.joined() }
        guard hex.count == 6 || hex.count == 8, let v = UInt64(hex, radix: 16) else { return nil }
        if hex.count == 6 {
            return RGBAColor(r: UInt8((v >> 16) & 0xFF), g: UInt8((v >> 8) & 0xFF), b: UInt8(v & 0xFF))
        }
        return RGBAColor(r: UInt8((v >> 24) & 0xFF), g: UInt8((v >> 16) & 0xFF), b: UInt8((v >> 8) & 0xFF), a: UInt8(v & 0xFF))
    }

    private static func parseFunction(_ s: String) -> (String, [String])? {
        guard let open = s.firstIndex(of: "("), s.hasSuffix(")") else { return nil }
        let name = String(s[..<open]).trimmingCharacters(in: .whitespaces)
        let inner = s[s.index(after: open)..<s.index(before: s.endIndex)]
        let parts = inner.replacingOccurrences(of: "/", with: ",")
            .split(whereSeparator: { $0 == "," || $0 == " " })
            .map { String($0) }
            .filter { !$0.isEmpty }
        return (name, parts)
    }

    private static func channel(_ v: String) -> Double? {
        if v.hasSuffix("%") { return percent(v).map { $0 / 100 } }
        guard let d = Double(v), d >= 0, d <= 255 else { return nil }
        return d / 255
    }

    private static func percent(_ v: String) -> Double? {
        guard let d = Double(v.replacingOccurrences(of: "%", with: "")), d >= 0, d <= 100 else { return nil }
        return d
    }

    private static func alpha(_ v: String) -> Double? {
        if v.hasSuffix("%") { return percent(v).map { $0 / 100 } }
        guard let d = Double(v), d >= 0, d <= 1 else { return nil }
        return d
    }
}
